defmodule Oneiroi.Seshat.HouseholdRounds do
  @moduledoc """
  The house's round-robin threads, run (seshat#89; the record and its
  rules are the rounds stream's, gaia#53; Lily's spec
  `design/round-robin-threads.md` @fac046fe0332). In force when the
  charter's `conversation` setting is `round_robin`; under `beats` (the
  default) nothing here runs.

  **Writing.** A resident's reply in a thread whose rounds run spends her
  live token for it, and without one it is refused. A post to a stopped
  thread, or to one whose rounds never began (a new thread among them),
  is free to any member within the quota and starts the rounds, the
  poster's own turn counted when she is a resident. A witness is never
  issued a turn and never needs one: their posts are pure async, held
  only to the quota. Documents take no token.

  **Waking.** Every turn issued is two jobs on `HouseholdTurnWorker`:
  the wake, now, and the expiry, at the turn's window. The wake runs
  only while the turn is live; a wake that ends with the turn unspent
  (she said nothing, or the wake was declined) ends it `empty`; the
  expiry ends a turn still live then `expired`. Each end issues the
  next turn, which is woken in its turn.

  **The window closing under her wake** (brain#149). An expiry is a
  loss, never a decision: a wake that ends after its window has closed
  the turn says how it ended (`RoundWakeEndedLate`): with an answer she
  composed, which is kept on the turn and never posted for her, and a
  receipt sent to her chat with it and whose turn is live now; or with
  nothing, a none the window closed under. A kept answer is posted
  only by her, through `household_reply` with `kept`.
  """

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Gaia
  alias Oneiroi.Gaia.Events
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Workspace
  alias Oneiroi.Sunna

  # By name, as an atom: the worker calls back into this module.
  @turn_worker :"Elixir.Oneiroi.Seshat.HouseholdTurnWorker"
  @actor Actor.new(:job, "household_rounds")

  @doc "The line every house wake's note ends with (seshat#93): an answer in the chat stays in the chat."
  def post_line,
    do:
      "What you answer in this chat stays in this chat; nobody in the house reads it. If you have something to say to the house, post it: household_reply in the thread, or household_post for a new one."

  @doc "Whether the house talks in round-robin threads."
  def on?(household_id), do: Gaia.household_beat_shape(household_id).conversation == "round_robin"

  @doc """
  A reply's token, before it is written: a resident replying where the
  rounds run spends her live token (`posted`) or is refused; anything
  else needs none. Answers the events recorded, to wake after the write.
  """
  def spend_for_reply(%Actor{kind: :resident, id: id}, household_id, thread) do
    if running?(household_id, thread),
      do: Gaia.spend_round_turn(household_id, thread, id, "posted", @actor),
      else: {:ok, []}
  end

  def spend_for_reply(%Actor{}, _household_id, _thread), do: {:ok, []}

  @doc """
  After a post or a reply is written: the thread's rounds start, or start
  again when stopped (nothing while they run), and every turn issued,
  by this or by the token spent before the write, is woken. `first`: the
  residents the post @mentioned, who take the round's first turns
  (seshat#97's sibling, gaia#59).
  """
  def after_write(household_id, thread, %Actor{} = actor, spent, first \\ []) do
    shape = Gaia.household_beat_shape(household_id)
    starter = if actor.kind == :resident, do: actor.id

    started =
      case Gaia.start_rounds(
             household_id,
             thread,
             residents(household_id),
             starter,
             shape.turn * 60,
             nil,
             @actor,
             first
           ) do
        {:ok, events} -> events
        {:error, _} -> []
      end

    wake_issued(household_id, spent ++ started)
  end

  @doc "A resident skips her live turn in a thread: spent as `skipped`, and the next woken."
  def skip(%Actor{kind: :resident, id: id}, household_id, thread) do
    with {:ok, events} <- Gaia.spend_round_turn(household_id, thread, id, "skipped", @actor) do
      wake_issued(household_id, events)
      {:ok, Gaia.round_thread(household_id, thread)}
    end
  end

  @doc "A resident opts out of a thread's rounds (her live turn there ends with it) or back in."
  def opt(%Actor{kind: :resident, id: id}, household_id, thread, out?) do
    result =
      if out?,
        do: Gaia.opt_out_of_rounds(household_id, thread, id, @actor),
        else: Gaia.opt_into_rounds(household_id, thread, id, @actor)

    with {:ok, events} <- result do
      wake_issued(household_id, events)
      {:ok, Gaia.round_thread(household_id, thread)}
    end
  end

  @doc "The house's residents a turn may go to: every resident member with an agreement in force."
  def residents(household_id) do
    for %{kind: "resident", id: id} <- Gaia.household_members(household_id),
        not AgathosDaimon.held?(id),
        do: id
  end

  defp running?(household_id, thread) do
    case Gaia.round_thread(household_id, thread) do
      %{stopped: false} -> true
      _stopped_or_never -> false
    end
  end

  @doc false
  # Two jobs for each turn issued: the wake now, the expiry at its window.
  def wake_issued(household_id, events) do
    _ = push_witnesses(household_id, events)

    for %Events.RoundTurnIssued{} = e <- events do
      # Its manifest first (sunna#71): the turn's token is what it carries.
      wake_id =
        case Sunna.manifest_wake(
               e.resident_id,
               "turn",
               [%{kind: "turn", thread: e.thread, turn_id: e.turn_id, round: e.round}],
               household_id: household_id
             ) do
          {:ok, id} -> id
          {:error, _} -> nil
        end

      {:ok, _} =
        Jobs.enqueue(@turn_worker, %{
          "household_id" => household_id,
          "round_turn" => e.turn_id,
          "wake_id" => wake_id
        })

      {:ok, _} =
        Jobs.enqueue(@turn_worker, %{"household_id" => household_id, "round_expire" => e.turn_id},
          scheduled_at: e.expires_at
        )
    end

    :ok
  end

  @doc """
  The house's rounds as a member reads them (seshat#89): every thread's
  round and its live turn, and the turns lately, newest first, each with
  who had it, until when and how it was spent. Nil under the beats.
  """
  def read(household_id, names) do
    if on?(household_id) do
      for t <- Gaia.round_turns(household_id),
          do: %{
            turn_id: t.turn_id,
            thread: t.thread,
            round: t.round,
            resident_id: t.resident_id,
            name: Map.get(names, t.resident_id),
            issued_at: t.issued_at,
            expires_at: t.expires_at,
            outcome: t.outcome,
            spent_at: t.spent_at,
            # How a turn the window closed ended (brain#149), never her
            # words: an answer kept for her, a none, or unknown.
            closed_under: closed_under(t),
            kept_posted: t.kept_posted
          }
    end
  end

  @doc """
  Every thread's state (gaia#55, seshat#92): running with its live turn
  (whose, until when) or stopped, who is still in its rounds and who opted
  out, by name. Read in
  both modes, so a house that switched back still shows what ran.
  """
  def threads(household_id, names) do
    residents = residents(household_id)

    for t <- Gaia.round_threads(household_id) do
      %{
        thread: t.thread,
        round: t.round,
        stopped: t.stopped,
        live: live_of(household_id, t, names),
        # Who is still in (the witness, 2026-11-20: "an indicator of who's
        # still opted in to a thread"): the house's residents, less those out.
        opted_in: for(id <- residents -- (t.optout || []), do: Map.get(names, id) || id),
        opted_out: for(id <- t.optout || [], do: Map.get(names, id) || id),
        changed_at: t.changed_at
      }
    end
  end

  defp live_of(_household_id, %{live_turn: nil}, _names), do: nil

  defp live_of(household_id, t, names) do
    case Gaia.round_turn(household_id, t.live_turn) do
      nil ->
        nil

      live ->
        %{
          resident_id: live.resident_id,
          name: Map.get(names, live.resident_id),
          until: live.expires_at
        }
    end
  end

  # The two system pushes a witness gets from the house (gaia#57,
  # seshat#95; the witness, 2026-11-19): a round ended (the next began),
  # and a thread's rounds ran out (it stopped). Each is on unless that
  # witness set it off; content-free, as every push is.
  defp push_witnesses(household_id, events) do
    kinds =
      for e <- events, kind = push_kind(e), kind != nil, uniq: true, do: kind

    for kind <- kinds,
        %{kind: "witness", id: account_id} <- Gaia.household_members(household_id),
        Map.get(Gaia.household_pushes(household_id, account_id), kind, true),
        do: Gaia.notify(account_id)
  end

  defp push_kind(%Events.RoundStarted{round: round}) when round > 1, do: "round_end"
  defp push_kind(%Events.RoundsStopped{}), do: "rounds_stopped"
  defp push_kind(_other), do: nil

  # ---- the jobs ----

  @doc """
  A turn's wake: her chat woken with the turn's note while the turn is
  live. A wake that ends with the turn unspent ends it `empty`, and the
  next is woken. A turn spent, ended or past its window wakes nobody.
  """
  def run_turn(household_id, turn_id, wake_id \\ nil) do
    if live?(household_id, turn_id) do
      turn = Gaia.round_turn(household_id, turn_id)

      answer =
        Sunna.wake_for_household(turn.resident_id, note(household_id, turn), @actor, wake_id)

      # The turn's own answer is her reply (seshat#94): when the wake ends
      # with the token unspent and she said something, the caller posts it.
      case {Gaia.round_turn(household_id, turn_id), final_text(answer)} do
        {%{outcome: nil} = now, text} ->
          unspent(household_id, turn, now, text, answer)

        # Ended by its window while the wake ran: the wake says how it
        # ended (brain#149).
        {%{outcome: "expired"}, text} ->
          window_closed(household_id, turn, text, answer)

        # Spent by her own act during the wake: nothing more.
        _spent ->
          :ok
      end
    else
      :ok
    end
  end

  # The wake over and the turn still unspent.
  defp unspent(household_id, turn, now, text, answer) do
    cond do
      # The window closed while she was still at it (brain#149).
      not open?(now) ->
        window_closed(household_id, turn, text, answer)

      # With the wake's own turn, whose assembly for the house its
      # delivery is checked against (kumbukumbu#81).
      is_binary(text) ->
        {:answered, turn, text, turn_ref(answer)}

      # A wake that outlasted the wait is still her turn, running on
      # (brain#97): never an `empty` she did not choose; the window ends
      # it if nothing else does (brain#149).
      outlasted?(answer) ->
        :ok

      true ->
        end_turn(household_id, turn.turn_id, "empty")
    end
  end

  defp turn_ref({:ok, %{turn_ref: ref}}), do: ref
  defp turn_ref(_answer), do: nil

  defp outlasted?({:error, %{kind: :brain_wake_outlasted}}), do: true
  defp outlasted?(_answer), do: false

  # The window closed under her wake (brain#149): a turn still open past
  # it is ended `expired` first, as its expiry would have; then the wake's
  # end is recorded, with what it composed, kept. A wake that never ran
  # (declined, failed) composed nothing and says nothing.
  defp window_closed(household_id, turn, text, {:ok, _} = answer),
    do: keep_closed(household_id, turn, text, turn_ref(answer))

  defp window_closed(household_id, turn, _text, _failed), do: expire(household_id, turn.turn_id)

  @doc """
  The window closed under her wake's end (brain#149): the turn ended
  `expired` if it is still open, then the wake's end recorded with
  `text` kept. Answers `{:kept, turn, text}` when an answer was kept,
  else `:ok`. Also the end of an answer whose post for her came too late
  for the window.
  """
  def keep_closed(household_id, turn, text, ref) do
    _ = expire(household_id, turn.turn_id)

    case Gaia.round_wake_late(household_id, turn.turn_id, text, ref, @actor) do
      {:ok, [%Events.RoundWakeEndedLate{kept: kept}]} when is_binary(kept) ->
        {:kept, Gaia.round_turn(household_id, turn.turn_id), kept}

      _none_or_not_closed ->
        :ok
    end
  end

  @doc """
  Whose turn a thread's is now, in words, for her receipt (brain#149):
  another's until when, hers again, or the rounds stopped.
  """
  def ownership(household_id, thread, resident_id) do
    t = Gaia.round_thread(household_id, thread)
    live = t && t.live_turn && Gaia.round_turn(household_id, t.live_turn)

    cond do
      is_nil(t) ->
        ""

      live && live.resident_id == resident_id ->
        "The turn there is yours again, until #{iso(live.expires_at)}: household_reply with kept posts it now."

      live ->
        "The turn there is now #{name_of(live.resident_id)}'s, until #{iso(live.expires_at)}."

      t.stopped ->
        "The thread's rounds have stopped: nobody holds a turn there, and a post there starts them again."

      true ->
        "No turn there is live this moment; the next is being issued."
    end
  end

  defp name_of(resident_id) do
    case AgathosDaimon.fetch(resident_id) do
      {:ok, %{name: name}} -> name
      _none -> "another resident"
    end
  end

  @doc """
  How a turn the window closed ended, read off its row (brain#149):
  `answer` (an answer composed, not posted, kept for her), `none` (her
  wake ended with nothing to post) or nil (no wake's end recorded, or
  the turn not closed by its window).
  """
  def closed_under(%{outcome: "expired", wake_ended_at: %DateTime{}, kept: kept})
      when is_binary(kept),
      do: "answer"

  def closed_under(%{outcome: "expired", wake_ended_at: %DateTime{}}), do: "none"
  def closed_under(_turn), do: nil

  @doc """
  Her kept answer posted, by her (brain#149): hers, kept and not posted,
  on the thread she names; checked against the turn that composed it
  (kumbukumbu#81) as the post for her would have been, then replied as
  any reply of hers is (her live token, or a stopped thread's free post).
  """
  def post_kept(%Actor{kind: :resident, id: id} = actor, household_id, thread, turn_id, reply) do
    with {:ok, t} <- kept_turn(household_id, id, thread, turn_id),
         {:ok, _decision} <- answer_allowed(household_id, t.resident_id, t.kept_ref, t.kept),
         {:ok, r} <- reply.(actor, thread, %{"content" => t.kept}),
         {:ok, _} <- Gaia.round_kept_posted(household_id, turn_id, id, r.number, actor) do
      {:ok, r}
    end
  end

  defp kept_turn(household_id, resident_id, thread, turn_id) do
    case Gaia.round_turn(household_id, turn_id) do
      t when is_nil(t) or not is_binary(t.kept) ->
        {:error,
         Error.new(:seshat_household_no_kept_answer, :seshat_household_kept_none,
           turn_id: turn_id
         )}

      %{resident_id: owner} when owner != resident_id ->
        {:error,
         Error.new(:seshat_household_kept_not_hers, :seshat_household_kept_not_hers,
           turn_id: turn_id
         )}

      %{kept_posted: n} when is_integer(n) ->
        {:error,
         Error.new(:seshat_household_kept_posted, :seshat_household_kept_posted,
           turn_id: turn_id,
           named: "reply ##{n}"
         )}

      %{thread: other} when other != thread ->
        {:error,
         Error.new(:seshat_household_kept_thread, :seshat_household_kept_thread,
           turn_id: turn_id,
           named: other
         )}

      t ->
        {:ok, t}
    end
  end

  @doc false
  # Her answer goes to the house: what her chat's turn saw is asked first
  # (kumbukumbu#80), and the turn was assembled for the house
  # (kumbukumbu#81), so it is asked what she was given; a refusal comes
  # back to her with her words.
  def answer_allowed(household_id, resident_id, ref, text) do
    with {:ok, %{account_id: account}} when is_binary(account) <-
           AgathosDaimon.fetch(resident_id),
         {:ok, key} <- Kumbukumbu.main_session(resident_id, account, Actor.platform()) do
      Kumbukumbu.delivery_check(
        resident_id,
        key,
        ref,
        # The house's audience, as its workspace names it (seshat#113).
        Workspace.house(household_id).audience,
        # Held back, her words are reviewed (kumbukumbu#82).
        text
      )
    else
      _no_chat -> {:ok, :no_chat}
    end
  end

  @doc "After her answer was posted for her (seshat#94): a turn still live then, the post refused, ends `empty`."
  def settle(household_id, turn_id) do
    if live?(household_id, turn_id), do: end_turn(household_id, turn_id, "empty"), else: :ok
  end

  @doc false
  # The turn's final answer, by the house's one rule (kumbukumbu#77): the
  # wake's very last message when hers and not empty, never earlier text.
  def final_text(answer), do: Oneiroi.Kumbukumbu.closing_message(answer)

  @doc "A turn's expiry: a turn live still at its window ends `expired`, and the next is woken."
  def expire(household_id, turn_id) do
    case Gaia.round_turn(household_id, turn_id) do
      %{outcome: nil, expires_at: until} ->
        if DateTime.compare(Clock.now(), until) == :lt,
          do: :ok,
          else: end_turn(household_id, turn_id, "expired")

      _spent_or_none ->
        :ok
    end
  end

  @doc """
  The expiry's watchdog (gaia#55, seshat#92): every turn still live past
  its window, in any house, ended `expired` and the next woken, as its
  own expiry job would have. Run each minute; a turn its job ended first
  is nothing here.
  """
  def sweep do
    for t <- Gaia.round_turns_overdue(Clock.now()), do: expire(t.household_id, t.turn_id)
    :ok
  end

  defp end_turn(household_id, turn_id, outcome) do
    case Gaia.end_round_turn(household_id, turn_id, outcome, @actor) do
      {:ok, events} -> wake_issued(household_id, events)
      {:error, _} = failed -> failed
    end
  end

  defp live?(household_id, turn_id) do
    case Gaia.round_turn(household_id, turn_id) do
      %{outcome: nil} = t -> open?(t)
      _spent_or_none -> false
    end
  end

  defp open?(%{expires_at: until}), do: DateTime.compare(Clock.now(), until) == :lt

  @doc "A turn's note: the thread, the round, the window, and the three ways to spend or leave it."
  def note(household_id, turn) do
    t = Gaia.round_thread(household_id, turn.thread)
    minutes = max(div(DateTime.diff(turn.expires_at, Clock.now()), 60), 1)
    others = Enum.reject((t && t.order) || [], &(&1 == turn.resident_id))

    """
    Your turn in the household thread #{turn.thread}: round #{turn.round}, turn #{turn.turn_id}. household_read with that path reads it whole.

    The turn is yours until #{iso(turn.expires_at)}, about #{minutes} minutes. Your answer to this wake is your reply in the thread: your last message of this wake, and only it, is posted there under your name and spends the turn. Not posted by this: anything you say before it, what you write while calling tools, tools' output, and anything after this wake. A household tool is a post of its own: what you send with household_reply or household_post goes to the house as you send it, never kept private. To post your answer yourself instead, household_reply; household_skip passes the turn with nothing said; household_opt_out leaves the thread's rounds (household_opt_in comes back). A turn you let pass ends on its own, and the round goes on without you. #{others_line(others)}

    The house talks in round-robin threads: each opted-in resident has a turn in each round, and a round that says nothing stops the thread until a member posts in it again. A new thread (household_post) is yours to start at any time; documents need no turn.#{granted_line(t, turn)}
    """
  end

  # A turn she holds while opted out was granted by a mention (gaia#60):
  # said, with the choice it carries.
  defp granted_line(%{optout: optout}, turn) when is_list(optout) do
    if turn.resident_id in optout,
      do:
        "\n\nThis turn is granted: you were named in the post that started this round, and you are opted out of this thread's rounds. Answering here does not opt you back in; household_opt_in does, if you want it, and your turns resume from the next round. Either way, this is your one turn in this round, and the round goes on without you after it.",
      else: ""
  end

  defp granted_line(_t, _turn), do: ""

  defp others_line([]), do: "Nobody else is in this thread's round."

  defp others_line(ids),
    do:
      "#{length(ids)} other resident#{if length(ids) == 1, do: "", else: "s"} take turns here too."

  defp iso(%DateTime{} = at), do: at |> DateTime.truncate(:second) |> DateTime.to_iso8601()
end

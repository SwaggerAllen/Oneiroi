defmodule Oneiroi.Seshat.Turns.HouseholdRounds do
  @moduledoc """
  The house's round-robin threads, run (seshat#89; the record and its
  rules are the rounds stream's, gaia#53; Lily's spec
  `design/round-robin-threads.md` @fac046fe0332). In force when the
  charter's `conversation` setting is `round_robin`; under `sheet` (the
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
  only while the turn is live; a wake that ran and ends with the turn
  unspent (she said nothing) ends it `empty`; the expiry ends a turn
  still live then `expired`. Each end issues the next turn, which is
  woken in its turn.

  **A failed wake** (gaia#78, seshat#167). A wake that answers with an
  error other than outlasting the wait is read here first, before any
  closing text: the turn ends `wake_failed` with its stage, read off
  the wake log's read mark (`undelivered` unread, `after_start` read,
  `declined` for her quiet hours), and a reason claiming only what that
  stage knows. A turn she spent herself keeps her spend; a turn its
  window ended records the failure as its late end. The next resident
  woken in the thread is told what failed; a completed wake of hers on
  any channel (`completed/1`) or her witness (`clear/3`) ends a
  suspension, restarting the threads it stopped.

  **The window closing under her wake** (brain#149). An expiry is a
  loss, never a decision: a wake that ends after its window has closed
  the turn says how it ended (`RoundWakeEndedLate`): with an answer she
  composed, which is kept on the turn and never posted for her, and a
  receipt sent to her chat with it and whose turn is live now; or with
  nothing, a none the window closed under. A kept answer is posted
  only by her, through `household_reply` with `kept`.

  **A space, not only a house** (seshat#122; the witness, 2026-12-03:
  "Adopt the house rules for succession"). Every function here takes the
  space's id: a household's, or a succession workspace's, whose policy
  runs the rounds (seshat#121). The rules are the same; what is the
  succession's own (who takes turns and in what order, the window,
  whether a thread takes messages, who reads it) is read through its
  port (`Oneiroi.Seshat.Turns.SuccessionPort`, seshat#123). A succession's
  turn wakes her main chat as a succession's wake (sunna/wakes#3), and no
  witness of the house is pushed for it.

  **Single turns** (seshat#124, gaia#65). Where the space runs
  `direct_turns` (a succession's alone), a message sent to one resident
  issues her a turn on that thread outside its rounds; her wake's answer
  is posted the same way, and it starts no round.

  **The closing text** (sunna#137). Every turn's answer, a round's or a
  single one, is settled by the one rule (`Oneiroi.Sunna.Wake.ClosingText`):
  answered in the wake already, nothing more; blank, a pass; else posted
  as her reply, a refusal coming back to her with her words.
  """

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Gaia
  alias Oneiroi.Gaia.Events
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Turns.SuccessionPort
  alias Oneiroi.Seshat.Workspace
  alias Oneiroi.Seshat.Workspace.Space
  alias Oneiroi.Sunna

  # By name, as an atom: the worker calls back into this module.
  @turn_worker :"Elixir.Oneiroi.Seshat.Sheet.TurnWorker"
  @actor Actor.new(:job, "household_rounds")

  defdelegate post_line(), to: Workspace, as: :core_post_line

  @doc "Whether the space talks in round-robin threads: a house by its charter, a succession's always (seshat#121)."
  def on?(household_id) do
    case succession(household_id) do
      %Space{} = w -> Workspace.runs?(w, :rounds)
      nil -> Gaia.household_shape(household_id).conversation == "round_robin"
    end
  end

  # The space's succession workspace, or nil for a house (seshat#122).
  defp succession(id), do: Workspace.succession(id)

  defp port, do: SuccessionPort.impl()

  @doc """
  A reply's token, before it is written: a resident replying where the
  rounds run spends her live token (`posted`) or is refused; anything
  else needs none. Answers the events recorded, to wake after the write.
  """
  def spend_for_reply(%Actor{kind: :resident, id: id}, household_id, thread) do
    # Her single turn there is spent by her reply too (gaia#65), whether
    # or not the thread's rounds run.
    if running?(household_id, thread) or Gaia.round_direct_turn(household_id, thread, id) do
      with {:error, error} <- Gaia.spend_round_turn(household_id, thread, id, "posted", @actor),
           do: {:error, holder_named(error)}
    else
      {:ok, []}
    end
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
    starter = if actor.kind == :resident, do: actor.id

    # Her answer to a single turn starts no round (seshat#124): the
    # message went to her alone.
    started =
      if answered_direct?(spent),
        do: [],
        else: start(household_id, thread, starter, first)

    wake_issued(household_id, spent ++ started)
  end

  # A single turn's token spent: its round is 0, a round's never is
  # (gaia#65).
  defp answered_direct?(spent),
    do: Enum.any?(spent, &match?(%Events.RoundTurnSpent{round: 0}, &1))

  defp start(household_id, thread, starter, first) do
    {residents, timeout, order} = setup(household_id, thread, starter)

    # A succession's thread with nobody to take turns (not a step's, or
    # closed) starts none; a house's starts as it always did.
    case (residents != [] or is_nil(order)) &&
           Gaia.start_rounds(
             household_id,
             thread,
             residents,
             starter,
             timeout,
             order,
             @actor,
             first
           ) do
      {:ok, events} -> events
      _none_or_refused -> []
    end
  end

  # Who takes turns, the window and the order: the house's charter, or
  # the succession's own through its port (seshat#123), in its order.
  defp setup(household_id, thread, starter) do
    case succession(household_id) do
      %Space{} ->
        {port().order(household_id, thread, starter), port().window(household_id), "given"}

      nil ->
        {residents(household_id), Gaia.household_shape(household_id).turn * 60, nil}
    end
  end

  @doc """
  A single turn (seshat#124, gaia#65): `to`, a resident, issued a turn on
  the thread outside its rounds and woken, where the space runs
  `direct_turns`; refused by name elsewhere (`direct_turns_off`), for one
  who may not be sent to (`not_a_recipient`) and on a thread that takes
  no messages (`thread_closed`). The message itself is written first, by
  the caller.
  """
  def direct_check(%Space{} = w, thread, to) do
    cond do
      not Workspace.runs?(w, :direct_turns) ->
        {:error, Error.new(:seshat_direct_turns_off, :seshat_direct_turns_off)}

      not port().open?(w.id, thread) ->
        {:error, Error.new(:seshat_thread_closed, :seshat_direct_thread_closed)}

      not Enum.any?(port().recipients(w.id, thread), &(&1.id == to)) ->
        {:error, Error.new(:seshat_not_a_recipient, :seshat_direct_not_a_recipient)}

      true ->
        :ok
    end
  end

  @doc "Issues the single turn the checks allowed (`direct_check/3`) and wakes her."
  def direct(%Space{} = w, thread, to) do
    with {:ok, events} <- Gaia.issue_direct_turn(w.id, thread, to, port().window(w.id), @actor) do
      wake_issued(w.id, events)
      {:ok, events}
    end
  end

  @doc """
  Whether a message may be written in the thread at all (seshat#122): a
  house's always; a succession's while its port says the thread takes
  messages, refused by name (`thread_closed`) after.
  """
  def writable(%Space{kind: :succession} = w, thread) do
    if port().open?(w.id, thread),
      do: :ok,
      else: {:error, Error.new(:seshat_thread_closed, :seshat_rounds_thread_closed)}
  end

  def writable(%Space{}, _thread), do: :ok

  @doc "Whom a message in the thread may be sent to (seshat#124): [] where the space runs no single turns."
  def recipients(%Space{} = w, thread) do
    if Workspace.runs?(w, :direct_turns), do: port().recipients(w.id, thread), else: []
  end

  @doc "A resident skips her live turn in a thread: spent as `skipped`, and the next woken."
  def skip(%Actor{kind: :resident, id: id}, household_id, thread) do
    case Gaia.spend_round_turn(household_id, thread, id, "skipped", @actor) do
      {:ok, events} ->
        wake_issued(household_id, events)
        {:ok, Gaia.round_thread(household_id, thread)}

      {:error, error} ->
        {:error, holder_named(error)}
    end
  end

  # The refusal names whose the live turn is (gaia#53): the stream knows
  # her id, the house her name.
  defp holder_named(%{details: details} = error) when is_list(details) do
    case {Keyword.get(details, :holder), Keyword.get(details, :until)} do
      {holder, %DateTime{} = until} when is_binary(holder) ->
        named =
          "#{name_of(holder)} holds the live turn in #{details[:thread]} until #{iso(until)}"

        %{error | details: Keyword.put(details, :named, named)}

      _no_holder ->
        error
    end
  end

  defp holder_named(error), do: error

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

  @doc "The space's residents a turn may go to: the house's every resident member with an agreement in force; a succession's by its port (seshat#123)."
  def residents(household_id) do
    case succession(household_id) do
      %Space{} ->
        port().order(household_id, "", nil)

      nil ->
        house_residents(Gaia.household_members(household_id))
    end
  end

  @doc "The house's residents a turn may go to, from its members (`residents/1`'s for a house)."
  def house_residents(members),
    do: for(%{kind: "resident", id: id} <- members, not AgathosDaimon.held?(id), do: id)

  defp running?(household_id, thread), do: running?(Gaia.round_thread(household_id, thread))

  @doc """
  Whether a thread's row is running (gaia#53, #55): not stopped and
  holding a live token. A row an opt-out made before any round began
  says not stopped and holds none: never begun, so not running.
  """
  def running?(%{stopped: false, live_turn: live}) when is_binary(live), do: true
  def running?(_stopped_or_never), do: false

  @doc false
  # Two jobs for each turn issued: the wake now, the expiry at its window.
  def wake_issued(household_id, events) do
    w = succession(household_id)
    # The house's witnesses are pushed for the house's rounds alone.
    _ = if is_nil(w), do: push_witnesses(household_id, events)

    for e <- events, issued?(e) do
      # Its manifest first (sunna#71): the turn's token is what it carries.
      # A succession's names no household: its threads are never the
      # house's log.
      wake_id = manifest(household_id, w, e)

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
  who had it, until when and how it was spent. Nil on the sheet.
  """
  def read(household_id, names), do: read(household_id, names, on?(household_id))

  @doc "`read/2` for a caller that knows whether the space runs its rounds (`on?/1`)."
  def read(household_id, names, on) do
    if on do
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
            kept_posted: t.kept_posted,
            # A failed wake's stage, kind and reason (gaia#78), on a
            # `wake_failed` turn or an expired one whose wake failed late.
            failure: failure_of(t)
          }
    end
  end

  @doc "A turn's recorded failure (gaia#78): `%{stage, kind, reason}`, or nil."
  def failure_of(%{failed_stage: stage} = t) when is_binary(stage),
    do: %{stage: stage, kind: t.failed_kind, reason: t.failed_reason}

  def failure_of(_turn), do: nil

  @doc """
  Every thread's state (gaia#55, seshat#92): running with its live turn
  (whose, until when) or stopped, who is still in its rounds and who opted
  out, by name. Read in
  both modes, so a house that switched back still shows what ran.
  """
  def threads(household_id, names), do: threads(household_id, names, residents(household_id))

  @doc "`threads/2` for a caller that holds the space's residents (`residents/1`)."
  def threads(household_id, names, residents, failing \\ nil) do
    failing = failing || Gaia.round_failing(household_id)
    suspended = for f <- failing, f.suspended_at, do: f.resident_id

    for t <- Gaia.round_threads(household_id),
        do: thread_state(household_id, t, names, residents, suspended)
  end

  defp thread_state(household_id, t, names, residents, suspended) do
    in_rounds = residents -- (t.optout || [])
    named = fn id -> Map.get(names, id) || id end

    %{
      thread: t.thread,
      round: t.round,
      # Never begun reads as not running (gaia#55), whatever the row says.
      stopped: not running?(t),
      # Why it stopped (gaia#78): its wakes failing, apart from silence.
      stop_reason: stop_reason(t),
      live: live_of(household_id, t, names),
      # Who is still in (the witness, 2026-11-20: "an indicator of who's
      # still opted in to a thread"): the house's residents, less those out.
      opted_in: Enum.map(in_rounds, named),
      opted_out: Enum.map(t.optout || [], named),
      # Suspended for failed wakes (seshat#167): of those in, left out
      # of every round's order until it ends.
      suspended: for(id <- in_rounds, id in suspended, do: named.(id)),
      changed_at: t.changed_at
    }
  end

  defp stop_reason(%{stopped: true, stop_reason: "wakes_failed"}), do: "wakes_failed"
  defp stop_reason(%{stopped: true}), do: "silence"
  defp stop_reason(_running_or_never), do: nil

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

  # The system pushes a witness gets from the house (gaia#57,
  # seshat#95; the witness, 2026-11-19): a round ended (the next began),
  # a thread stopped, or failed wakes suspended a resident. Each is on unless that
  # witness set it off; content-free, as every push is.
  defp push_witnesses(household_id, events) do
    kinds =
      for e <- events, kind = push_kind(e), kind != nil, uniq: true, do: kind

    for kind <- kinds,
        %{kind: "witness", id: account_id} <- Gaia.household_members(household_id),
        Workspace.core_deliver?(household_id, account_id),
        Map.get(Gaia.household_pushes(household_id, account_id), kind, true),
        do: Gaia.notify(account_id)
  end

  defp manifest(household_id, w, e) do
    cause = %{kind: "turn", thread: e.thread, turn_id: e.turn_id, round: Map.get(e, :round, 0)}
    opts = if w, do: [], else: [household_id: household_id]

    case Sunna.manifest_wake(e.resident_id, "turn", [cause], opts) do
      {:ok, id} -> id
      {:error, _} -> nil
    end
  end

  defp issued?(%Events.RoundTurnIssued{}), do: true
  defp issued?(%Events.DirectTurnIssued{}), do: true
  defp issued?(_other), do: false

  defp push_kind(%Events.RoundStarted{round: round}) when round > 1, do: "round_end"
  defp push_kind(%Events.RoundsStopped{}), do: "rounds_stopped"
  # Once per suspension (gaia#78, seshat#167): the event is recorded once.
  defp push_kind(%Events.RoundsResidentSuspended{}), do: "wakes_failing"
  defp push_kind(_other), do: nil

  # ---- the jobs ----

  @doc """
  A turn's wake: her chat woken with the turn's note while the turn is
  live, a round's or a single one. Its answer is settled by the one
  closing-text rule (sunna#137): spent by her own act during the wake,
  nothing more; blank, the turn ends `empty` and the next is woken;
  else `post` posts her words as her reply (`post.(turn, text, ref)`,
  the caller's, since the reply is the front's), and a refusal goes to
  `refused` (`refused.(turn, text, error, ref)`). The window closing under the
  wake keeps what it composed (brain#149) and answers `{:kept, turn,
  text}` for the caller to tell her. A turn spent, ended or past its
  window wakes nobody.

  A wake that outlasts the wait (brain#97) is settled the same way when
  its turn ends (brain#166): its answer posted while the window is open,
  else kept, and then told by `kept.(turn, text)` when the caller gives
  one.
  """
  def run_turn(household_id, turn_id, wake_id, handlers) do
    if live?(household_id, turn_id) do
      turn = Gaia.round_turn(household_id, turn_id) |> Map.put(:wake_id, wake_id)
      answer = wake(household_id, turn, wake_id, late: &late(household_id, turn, &1, handlers))
      ran(household_id, turn, Gaia.round_turn(household_id, turn_id), answer, handlers)
    else
      :ok
    end
  end

  # The answer of a wake that outlasted the wait, at its turn's end
  # (brain#166): the turn read again, then the same end an answer in time
  # takes.
  defp late(household_id, turn, answer, handlers) do
    case ran(household_id, turn, Gaia.round_turn(household_id, turn.turn_id), answer, handlers) do
      {:kept, kept_turn, text} ->
        case Map.get(handlers, :kept) do
          nil -> {:kept, kept_turn, text}
          tell -> tell.(kept_turn, text)
        end

      other ->
        other
    end
  end

  # Ended by its window while the wake ran, or still open past it: the
  # wake says how it ended (brain#149), a failure among them (gaia#78).
  defp ran(household_id, turn, %{outcome: "expired"}, answer, _handlers),
    do: window_closed(household_id, turn, final_text(answer), answer)

  defp ran(household_id, turn, %{outcome: nil} = now, answer, %{post: post, refused: refused}) do
    cond do
      not open?(now) ->
        window_closed(household_id, turn, final_text(answer), answer)

      # Read first, never handed to the closing text (seshat#167).
      failed?(answer) ->
        end_turn(household_id, turn.turn_id, "wake_failed", failure(turn, answer))

      true ->
        settle(household_id, turn, now, answer, post, refused)
    end
  end

  # Spent by her own act during the wake: nothing more.
  defp ran(_household_id, _turn, _spent, _answer, _handlers), do: :ok

  defp settle(household_id, turn, now, answer, post, refused) do
    ref = turn_ref(answer)

    _settled =
      Sunna.settle_closing(answer, %{
        already?: fn -> now.outcome != nil end,
        # A wake that outlasted the wait is still her turn, running on
        # (brain#97): never an `empty` she did not choose; the window
        # ends it if nothing else does (brain#149).
        pass: fn ->
          if outlasted?(answer), do: :ok, else: end_turn(household_id, turn.turn_id, "empty")
        end,
        # With the wake's own turn, whose delivery is checked against what
        # it held (kumbukumbu/domains#14, kumbukumbu/domains#16).
        post: &post.(turn, &1, ref),
        refused: &refused.(turn, &1, &2, ref)
      })

    :ok
  end

  # Her wake: a house's turn her chat for the house; a succession's her
  # main chat as a succession's wake, for its workspace's audience
  # (sunna/wakes#3). Its window is the answer-by a runner is told (brain#166).
  defp wake(household_id, turn, wake_id, opts) do
    note = note(household_id, turn)
    opts = Keyword.put(opts, :answer_by, turn.expires_at)

    case succession(household_id) do
      %Space{audience: audience} ->
        Sunna.wake_for_succession(turn.resident_id, note, audience, @actor, wake_id, opts)

      nil ->
        Sunna.wake_for_household(
          turn.resident_id,
          note,
          @actor,
          wake_id,
          Keyword.merge(opts,
            surface_kind: :rounds,
            wake_refs: %{thread: turn.thread},
            recall: round_recall(household_id, turn)
          )
        )
    end
  end

  # A house round turn's recall text (kumbukumbu#249): the round's own
  # words, the thread's title, its post and its newest reply, never the
  # note's; none when the thread cannot be read.
  defp round_recall(household_id, turn) do
    with {:ok, view} <- Workspace.core_read_view(household_id),
         {:ok, t} <- Workspace.files_load_thread(view, turn.thread) do
      newest = t.replies |> List.last() |> then(&(&1 && &1.body))

      [t.trunk.meta["title"], t.trunk.body, newest]
      |> Enum.map(&(&1 && String.trim(to_string(&1))))
      |> Enum.reject(&(&1 in [nil, ""]))
      |> Enum.uniq()
      |> Enum.join("\n\n")
    else
      _unread -> :none
    end
  end

  defp turn_ref({:ok, %{turn_ref: ref}}), do: ref
  defp turn_ref(_answer), do: nil

  defp outlasted?({:error, %{kind: :brain_wake_outlasted}}), do: true
  defp outlasted?(_answer), do: false

  # A wake that answered with an error other than outlasting the wait
  # (gaia#78).
  defp failed?({:error, _} = answer), do: not outlasted?(answer)
  defp failed?(_answer), do: false

  @doc """
  A failed wake's stage and reason (gaia#78), claiming only what the
  stage knows. `declined`: declined at its run for her quiet hours.
  `after_start`: the wake log marked it read, so delivery was attempted,
  and nothing more is claimed. `undelivered`: never read, so the wake
  did not start. The read mark gives the stage only, never completion.
  """
  def failure(%{resident_id: resident_id} = turn, {:error, error}) do
    kind = kind_of(error)

    cond do
      match?(%{site: :sunna_household_wake_quiet}, error) ->
        %{"stage" => "declined", "kind" => kind, "reason" => "declined for her quiet hours"}

      Sunna.wake_read?(resident_id, Map.get(turn, :wake_id)) ->
        %{
          "stage" => "after_start",
          "kind" => kind,
          "reason" => "her wake failed after delivery was attempted: #{kind}"
        }

      true ->
        %{"stage" => "undelivered", "kind" => kind, "reason" => "the wake did not start: #{kind}"}
    end
  end

  defp kind_of(%{kind: kind}) when is_atom(kind) and not is_nil(kind), do: Atom.to_string(kind)
  defp kind_of(_reason), do: "unknown"

  # The window closed under her wake (brain#149): a turn still open past
  # it is ended `expired` first, as its expiry would have; then the wake's
  # end is recorded, with what it composed, kept. A wake that failed is
  # recorded as the turn's late failure (gaia#78), with its expiry when
  # the turn is still open, so the failure is on it when its round's end
  # is decided; one declined or that never answered says nothing.
  defp window_closed(household_id, turn, text, {:ok, _} = answer),
    do: keep_closed(household_id, turn, text, turn_ref(answer))

  defp window_closed(household_id, turn, _text, answer) do
    if failed?(answer) do
      case Gaia.round_wake_late(
             household_id,
             turn.turn_id,
             nil,
             nil,
             @actor,
             failure(turn, answer)
           ) do
        {:ok, events} -> wake_issued(household_id, events)
        {:error, _} = refused -> refused
      end
    else
      expire(household_id, turn.turn_id)
    end
  end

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

  @doc false
  # Her turn in the thread is live again: the kept answer is hers to post.
  def yours_again(expires_at),
    do:
      "The turn there is yours again, until #{iso(expires_at)}: household (action: \"reply\") with kept posts it now."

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
        yours_again(live.expires_at)

      live ->
        "The turn there is now #{name_of(live.resident_id)}'s, until #{iso(live.expires_at)}."

      not running?(t) ->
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
  wake ended with nothing to post), `failed` (her wake failed, gaia#78) or nil (no wake's end recorded, or
  the turn not closed by its window).
  """
  def closed_under(%{outcome: "expired", wake_ended_at: %DateTime{}, kept: kept})
      when is_binary(kept),
      do: "answer"

  # Its wake failed after the window closed it (gaia#78).
  def closed_under(%{outcome: "expired", wake_ended_at: %DateTime{}, failed_stage: stage})
      when is_binary(stage),
      do: "failed"

  def closed_under(%{outcome: "expired", wake_ended_at: %DateTime{}}), do: "none"
  def closed_under(_turn), do: nil

  @doc """
  Her kept answer posted, by her (brain#149): hers, kept and not posted,
  on the thread she names; checked against the turn that composed it
  (kumbukumbu/domains#16) as the post for her would have been, then replied as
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
  # (kumbukumbu/domains#14): the turn was assembled whole (kumbukumbu/domains#16),
  # so it is asked what she was given; a refusal comes back to her with her
  # words.
  def answer_allowed(household_id, resident_id, ref, text) do
    with {:ok, %{account_id: account}} when is_binary(account) <-
           AgathosDaimon.fetch(resident_id),
         {:ok, key} <- Kumbukumbu.main_session(resident_id, account, Actor.platform()) do
      Kumbukumbu.delivery_check(
        resident_id,
        key,
        ref,
        # The house's audience, as its workspace names it (seshat#113).
        Workspace.keyed(household_id).audience,
        # Held back, her words are reviewed (kumbukumbu#82).
        text
      )
    else
      _no_chat -> {:ok, :no_chat}
    end
  end

  @doc """
  Her round answer posted for her is a thread reply too (kumbukumbu#146):
  its turn in her chat is marked with the thread and reply, so the
  witness's unread of her chat leaves it out and her chat shows it read.
  """
  def mark_threaded(resident_id, ref, {:ok, %{path: path, number: number}})
      when is_binary(ref) do
    with {:ok, %{account_id: account}} when is_binary(account) <-
           AgathosDaimon.fetch(resident_id),
         {:ok, key} <- Kumbukumbu.main_session(resident_id, account, Actor.platform()) do
      Kumbukumbu.thread_message(
        resident_id,
        key,
        ref,
        %{thread: path, reply: number},
        Actor.platform()
      )
    else
      _no_chat -> :ok
    end
  end

  def mark_threaded(_resident_id, _ref, _posted), do: :ok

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

  defp end_turn(household_id, turn_id, outcome, failed \\ nil) do
    case Gaia.end_round_turn(household_id, turn_id, outcome, @actor, failed) do
      {:ok, events} -> wake_issued(household_id, events)
      {:error, _} = failed -> failed
    end
  end

  @doc """
  A wake of hers completed, on any channel (gaia#78): in every space
  where her failed round turns count, they stop counting and any
  suspension ends, each thread it stopped starting again with her turn
  first. Called by the brain's wake on a completed answer; a read mark
  alone never comes here. Nothing where nothing counts.
  """
  def completed(resident_id) do
    for f <- Gaia.round_failing_of(resident_id) do
      case Gaia.reset_round_failures(f.household_id, resident_id, "completed", @actor) do
        {:ok, events} -> wake_issued(f.household_id, events)
        {:error, _} -> :ok
      end
    end

    :ok
  end

  @doc """
  Her witness clears her suspension by hand (gaia#78): the house's, by
  a witness of the house who witnesses her; each refusal names its
  check. Answers the house's suspended residents after.
  """
  def clear(%Actor{kind: :witness, id: account_id} = actor, household_id, resident_id) do
    if resident_id in Gaia.witnessed_residents(account_id) do
      with {:ok, events} <-
             Gaia.reset_round_failures(household_id, resident_id, "cleared", actor) do
        wake_issued(household_id, events)
        {:ok, suspended(household_id, %{}, actor)}
      end
    else
      {:error,
       Error.new(:seshat_rounds_not_her_witness, :seshat_rounds_clear_not_witness,
         resident_id: resident_id
       )}
    end
  end

  def clear(%Actor{}, _household_id, _resident_id),
    do: {:error, Error.new(:seshat_rounds_not_her_witness, :seshat_rounds_clear_not_member)}

  @doc """
  Who in the space is suspended from its rounds for failed wakes
  (gaia#78, seshat#167): by name, since when, and whether the reader,
  her witness, may clear it.
  """
  def suspended(household_id, names, reader \\ nil, failing \\ nil) do
    for f <- failing || Gaia.round_failing(household_id), f.suspended_at do
      %{
        resident_id: f.resident_id,
        name: Map.get(names, f.resident_id) || name_of(f.resident_id),
        since: f.suspended_at,
        clearable: clearable?(reader, f.resident_id)
      }
    end
  end

  defp clearable?(%Actor{kind: :witness, id: account_id}, resident_id),
    do: resident_id in Gaia.witnessed_residents(account_id)

  defp clearable?(_reader, _resident_id), do: false

  defp live?(household_id, turn_id) do
    case Gaia.round_turn(household_id, turn_id) do
      %{outcome: nil} = t -> open?(t)
      _spent_or_none -> false
    end
  end

  defp open?(%{expires_at: until}), do: DateTime.compare(Clock.now(), until) == :lt

  @doc "A turn's note: the thread, the round, the window, and the three ways to spend or leave it."
  def note(household_id, turn) do
    case succession(household_id) do
      %Space{} -> succession_note(household_id, turn)
      nil -> house_note(household_id, turn)
    end
  end

  # A succession's turn (seshat#122): where, whose, who reads it, and
  # the same rule for her answer; the house's tools with space:
  # succession are how she says something herself.
  defp succession_note(workspace_id, turn) do
    lines = port().note(workspace_id, turn.thread, turn.resident_id)
    failed = failed_lines(workspace_id, turn, Gaia.round_thread(workspace_id, turn.thread))
    succession_words(lines, turn, failed)
  end

  @doc false
  # The succession turn's words, from the port's lines and what failed.
  def succession_words(lines, turn, failed) do
    minutes = max(div(DateTime.diff(turn.expires_at, Clock.now()), 60), 1)
    whose = if lines.whose, do: ~s|, resident: "#{lines.whose}"|, else: ""
    space = ~s|space: "succession"#{whose}|
    tools = ~s|#{space}, thread: "#{turn.thread}"|

    what =
      if Map.get(turn, :direct),
        do:
          "A message in #{lines.where} was sent to you alone: a single turn (round turn #{turn.turn_id}), outside its rounds; answering it starts no round.",
        else: "Your turn in #{lines.where}: round #{turn.round}, round turn #{turn.turn_id}."

    """
    #{what} household (action: "read", #{space}, path: "#{turn.thread}") reads it whole.

    The turn is yours until #{iso(turn.expires_at)}, about #{minutes} minutes. Your answer to this wake is your reply in the thread: your last message of this wake, and only it, is posted there under your name and spends the turn. Not posted by this: anything you say before it, what you write while calling tools, tools' output, and anything after this wake. To post yourself instead, household (action: "reply", #{tools}, content); household (action: "skip", #{tools}) passes the turn with nothing said. A turn you let pass ends on its own. #{lines.readers}

    The thread runs by the house's rules: each resident there has a turn in each round, and a round that says nothing stops it until someone posts in it again.#{failed}
    """
  end

  @doc false
  def house_note(household_id, turn) do
    t = Gaia.round_thread(household_id, turn.thread)
    minutes = max(div(DateTime.diff(turn.expires_at, Clock.now()), 60), 1)
    others = Enum.reject((t && t.order) || [], &(&1 == turn.resident_id))

    """
    Your turn in the household thread #{turn.thread}: round #{turn.round}, round turn #{turn.turn_id}. household (action: "read") with that path reads it whole.

    The turn is yours until #{iso(turn.expires_at)}, about #{minutes} minutes. Your answer to this wake is your reply in the thread: your last message of this wake, and only it, is posted there under your name and spends the turn. Not posted by this: anything you say before it, what you write while calling tools, tools' output, and anything after this wake. A household tool is a post of its own: what you send with household (action: "reply") or household (action: "post") goes to the house as you send it, never kept private. To post your answer yourself instead, household (action: "reply"); household (action: "skip") passes the turn with nothing said; household (action: "opt_out") leaves the thread's rounds (household (action: "opt_in") comes back). A turn you let pass ends on its own, and the round goes on without you. #{others_line(others)}

    The house talks in round-robin threads: each opted-in resident has a turn in each round, and a round that says nothing stops the thread until a member posts in it again. A new thread (household (action: "post")) is yours to start at any time; documents need no turn.#{granted_line(t, turn)}#{failed_lines(household_id, turn, t)}
    """
  end

  @doc """
  What the next resident woken in a thread is told of failed wakes there
  (seshat#167): a line for each failure recorded since the last wake
  that reached anyone in the thread, by stage, never for a declined one;
  and a line for each resident of the thread left out of its order as
  suspended. Thread-local: no other thread's failures.
  """
  def failed_lines(household_id, turn, thread_row) do
    lines = told(household_id, turn) ++ suspended_lines(household_id, turn, thread_row)
    if lines == [], do: "", else: "\n\n" <> Enum.join(lines, "\n")
  end

  # The thread's turns before hers, newest first: a failure is told to
  # the first wake issued at or after it that was not itself unread
  # (undelivered or declined), so a failure on a round's last turn is told
  # across the round's end, and an expiry's late failure, recorded after
  # the next turn was woken, to the one after.
  defp told(household_id, turn) do
    before =
      household_id
      |> Gaia.round_thread_turns(turn.thread)
      |> Enum.filter(&(number(&1) < number(turn)))

    for f <- Enum.reverse(before),
        at = failed_at(f),
        at != nil,
        DateTime.compare(at, turn.issued_at) != :gt,
        f.failed_stage != "declined",
        not Enum.any?(before, &told_by?(&1, f, at)),
        do: failed_line(f)
  end

  # A later turn of the thread issued at or after the failure, whose
  # wake reached her: the failure was told there.
  defp told_by?(w, f, at),
    do: number(w) > number(f) and DateTime.compare(w.issued_at, at) != :lt and reached?(w)

  defp number(%{turn_id: id}), do: String.to_integer(id)

  # A turn whose wake reached her (anything but unread): it was told then.
  defp reached?(%{outcome: "wake_failed", failed_stage: stage})
       when stage in ["undelivered", "declined"],
       do: false

  defp reached?(_t), do: true

  defp failed_at(%{outcome: "wake_failed", spent_at: at}), do: at

  defp failed_at(%{outcome: "expired", failed_stage: stage, wake_ended_at: at})
       when is_binary(stage),
       do: at

  defp failed_at(_t), do: nil

  defp failed_line(%{outcome: "wake_failed", failed_stage: "undelivered"} = t),
    do:
      "#{name_of(t.resident_id)}'s last turn here never reached her: her wake failed before delivery, so her absence here is not silence."

  defp failed_line(%{outcome: "wake_failed"} = t),
    do:
      "#{name_of(t.resident_id)}'s last wake here failed after delivery was attempted, so her absence is a fault and not her choosing silence."

  defp failed_line(t),
    do:
      "#{name_of(t.resident_id)}'s last turn here ran out its window and her wake then failed, so her absence is a fault and not her choosing silence."

  defp suspended_lines(_household_id, _turn, nil), do: []

  defp suspended_lines(household_id, turn, t) do
    out = t.optout || []
    until = suspended_until(succession(household_id))

    for f <- Gaia.round_failing(household_id),
        f.suspended_at,
        f.resident_id != turn.resident_id,
        f.resident_id not in out,
        do:
          "#{name_of(f.resident_id)}'s turns are suspended because her last wakes failed; she is left out of the rounds until #{until}."
  end

  # Her witness's clear is the house's alone (gaia#78): a succession
  # workspace's line names only her own completed wake.
  defp suspended_until(%Space{}), do: "a wake of hers completes"
  defp suspended_until(nil), do: "a wake of hers completes or her witness clears it"

  # A turn she holds while opted out was granted by a mention (gaia#60):
  # said, with the choice it carries.
  @doc false
  def granted_line(%{optout: optout}, turn) when is_list(optout) do
    if turn.resident_id in optout,
      do:
        "\n\nThis turn is granted: you were named in the post that started this round, and you are opted out of this thread's rounds. Answering here does not opt you back in; household (action: \"opt_in\") does, if you want it, and your turns resume from the next round. Either way, this is your one turn in this round, and the round goes on without you after it.",
      else: ""
  end

  def granted_line(_t, _turn), do: ""

  defp others_line([]), do: "Nobody else is in this thread's round."

  defp others_line(ids),
    do:
      "#{length(ids)} other resident#{if length(ids) == 1, do: "", else: "s"} take turns here too."

  defp iso(%DateTime{} = at), do: at |> DateTime.truncate(:second) |> DateTime.to_iso8601()
end

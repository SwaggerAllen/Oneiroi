defmodule Oneiroi.Janus.Steps.Encounter do
  @moduledoc """
  The encounter (janus#19), declared (janus#80): the nominee's join
  opens a thread of each side's own, private as to its words as free
  time is, never her main chat, and hands her the first word. What is
  not declarative is the relay, `handle/2`: one step a job
  (`EncounterWorker`, through `Rites.encounter_step/6`), one side woken
  with what the other said, the reply carried over and the turn handed
  back, until either ends it or it reaches its bound.

  A turn is settled by the one closing-text rule (sunna#137,
  `Sunna.settle_closing/2`): its own call made in the turn is its answer
  (a pass, or an end); a closing text left blank is a pass; anything
  else is said into the encounter. A pass is carried to the other side
  as one line, nothing to answer, and two passes in a row, one each,
  end the encounter at rest (janus#135). The nominee's first note
  carries what it read before it joined (janus#136), since its encounter
  thread holds nothing of its reading turn.

  A side slower than the wake's wait never kills the relay (janus#125):
  its turn runs on, and the step queues a check of its own that carries
  the reply once the turn has ended. A step that carries nothing is
  recorded (`EncounterStepFailed`), and her witness's turn
  (`EncounterNudged`) carries a reply that landed unsaid or wakes the
  pending side again.
  """
  @behaviour Oneiroi.Janus.Step

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Janus.BrainPort
  alias Oneiroi.Janus.Commands
  alias Oneiroi.Janus.Decision
  alias Oneiroi.Janus.Disclosure
  alias Oneiroi.Janus.Error
  alias Oneiroi.Janus.Events
  alias Oneiroi.Janus.Readers
  alias Oneiroi.Janus.Seat
  alias Oneiroi.Janus.Step
  alias Oneiroi.Janus.Step.Wake
  alias Oneiroi.Janus.Store
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Scope
  alias Oneiroi.Sunna

  @actor Actor.new(:job, "janus")
  @encounter :"Elixir.Oneiroi.Janus.EncounterWorker"
  # A slow side's turn is checked every minute for three hours (janus#125);
  # an open turn older than six hours died uncaptured.
  @check_seconds 60
  @checks 180
  @stale_seconds 6 * 3600
  # Enough of a thread to hold every turn of the encounter's.
  @messages 2_000

  @impl true
  def step do
    %Step{
      key: :encounter,
      overview: %{
        n: 10,
        name: "Encounter and consents",
        page: "encounter",
        now?: &(&1.state in ["nominated", "encounter", "consenting"]),
        reached?: &(not is_nil(&1.nominee_joined_at)),
        words: &words/3
      },
      open?: &(&1.state == "encounter"),
      handles: [Events.NomineeJoined, Events.EncounterNudged],
      wakes: [
        # One side's turn, in its own encounter thread, run in the
        # relay's job and answered.
        %Wake{
          name: :side,
          on: :handle,
          to: &[&1.who],
          session: :encounter,
          session_key: & &1.session_key,
          note: & &1.note
        }
      ],
      stage: %{key: Step.after_room(["encounter"])}
    }
  end

  @doc "The operator item a failed reading wake is raised under, one an attempt (janus#141)."
  @spec reading_key(String.t(), term(), String.t()) :: String.t()
  def reading_key(resident_id, episode, attempt),
    do: "janus-reading-#{resident_id}-#{episode}-#{attempt}"

  @impl true
  # The encounter happens in a thread of each side's own (janus#19),
  # private as to its words as free time is, never her main chat.
  def handle(%Events.NomineeJoined{episode: e, attempt: a, model: model}, %{id: id, row: row}) do
    # A reading failure raised for this attempt is past (janus#141).
    :ok =
      Oneiroi.Apsu.clear_operator_item(
        reading_key(id, e, to_string(a || 0)),
        "the nominee joined the encounter"
      )

    sessions =
      with {:ok, hers} <- session(id),
           {:ok, theirs} <- session(row.copy_id) do
        %{"original" => hers, "nominee" => theirs}
      else
        _none -> %{}
      end

    relay(id, e, a, "original", opening(id, model), sessions)
  end

  # Her witness gives the encounter a turn (janus#125): the pending
  # side's reply carried over when it landed unsaid, as the relay's own
  # step would have, or that side woken again with the note it was last
  # sent.
  def handle(
        %Events.EncounterNudged{episode: e, attempt: a, side: side},
        %{id: id, row: row} = ctx
      ) do
    sessions = sessions(id, row, open: true)

    case unsaid(id, row, side, sessions[side]) do
      {:ok, reply} ->
        carry(ctx, e, a, side, reply, sessions)

      _none ->
        last = said(id, row) |> Enum.reverse() |> Enum.find(&(&1.side != side))
        _ = if last, do: served(ctx, row, side, last)
        relay(id, e, a, side, last_note(id, row, side), sessions)
    end
  end

  # One step of the relay: wake one side with what the other said,
  # carry the reply over, and hand the turn back, until either ends it
  # or it reaches its bound.
  #
  # A turn that outlasts the wake's wait runs on in its session (brain#97);
  # the step then queues its own check, which carries the reply once the
  # turn has ended (janus#125). Any other failure is recorded.
  def handle({:relay, episode, attempt, side, note, sessions}, ctx) do
    case ctx.row do
      %{episode: ^episode, attempt: ^attempt, state: "encounter"} = row ->
        case ctx.send.(:side, %{
               who: who(ctx.id, row, side),
               note: note,
               session_key: sessions[side]
             }) do
          {:ok, %{reply: reply}} ->
            carry(ctx, episode, attempt, side, reply, sessions)

          {:error, %{kind: :brain_wake_outlasted}} ->
            check(ctx.id, episode, attempt, side, said_count(ctx.id, row), sessions, 1)

          {:error, error} = failed ->
            _ = fail(ctx, side, reason(error))
            failed
        end

      _over ->
        :ok
    end
  end

  # The check a slow side's step queued (janus#125): while nothing was
  # carried since, a reply that landed is carried over; a turn still
  # running is checked again, up to its bound; a turn that ended with no
  # reply is recorded as failed. A pass the side called in that turn
  # (janus#135) is its answer: carried once the turn has ended.
  def handle({:check, episode, attempt, side, said, sessions, n}, ctx) do
    case ctx.row do
      %{episode: ^episode, attempt: ^attempt, state: "encounter"} = row ->
        rows = said(ctx.id, row)

        cond do
          length(rows) == said ->
            checked(ctx, row, side, said, sessions, n)

          length(rows) == said + 1 and List.last(rows).side == side ->
            spent(ctx, row, side, said, sessions, n)

          true ->
            :ok
        end

      _moved ->
        :ok
    end
  end

  defp checked(ctx, %{episode: episode, attempt: attempt} = row, side, said, sessions, n) do
    case unsaid(ctx.id, row, side, sessions[side]) do
      {:ok, reply} ->
        carry(ctx, episode, attempt, side, reply, sessions)

      {:running, _since} when n < @checks ->
        check(ctx.id, episode, attempt, side, said, sessions, n + 1)

      {:running, _since} ->
        fail(ctx, side, "outlasted")

      :none ->
        fail(ctx, side, "no_reply")
    end
  end

  # Its pass called in the turn: the turn's end hands the other side its
  # line; while the turn runs on, checked again.
  defp spent(ctx, %{episode: episode, attempt: attempt} = row, side, said, sessions, n) do
    case unsaid(ctx.id, row, side, sessions[side]) do
      {:running, _since} when n < @checks ->
        check(ctx.id, episode, attempt, side, said, sessions, n + 1)

      _ended ->
        handed(ctx, episode, attempt, side, sessions)
    end
  end

  # The turn's answer, settled by the one closing-text rule (sunna#137):
  # its own call in the turn (a pass, an end) is the answer; a blank
  # closing text is a pass (janus#135); anything else is said into the
  # encounter. Then the turn is handed to the other side, or the
  # encounter has ended. A refused say or pass is recorded.
  defp carry(ctx, episode, attempt, side, reply, sessions) do
    settled =
      Sunna.settle_closing(answer(reply), %{
        already?: fn -> spent?(ctx.id, side) end,
        pass: fn -> passed(ctx, side) end,
        post: fn words -> say(ctx, side, words) end,
        refused: fn _words, error -> fail(ctx, side, reason(error)) end
      })

    case settled do
      {:refused, error} -> {:error, error}
      _settled -> handed(ctx, episode, attempt, side, sessions)
    end
  end

  # The relay's reply as a woken turn's answer: the brain hands it over
  # as the turn's last assistant message (`Brain.SuccessionWake`), and a
  # check reads it from the thread the same way, so it is that one
  # message, which the rule reads blank or not.
  defp answer(reply), do: {:ok, %{messages: [%{role: :assistant, content: reply || ""}]}}

  # Spent in the turn by the side's own call: a pass (its turn is no
  # longer the one waited on) or an end.
  defp spent?(id, side) do
    case Scope.resident(id, &Store.succession/0) do
      %{state: "encounter"} = row -> pending(said(id, row)) != side
      _ended -> true
    end
  end

  defp say(ctx, side, words) do
    ctx.dispatch.(%Commands.SayInEncounter{
      actor: @actor,
      at: Clock.now(),
      id: ctx.id,
      side: side,
      text: words
    })
  end

  # A blank turn passes, through the same command a side's own call
  # does, its events followed: a second pass in a row ends it at rest
  # and the consents follow, as after an end.
  defp passed(ctx, side) do
    case ctx.act.(%Commands.PassInEncounter{
           actor: @actor,
           at: Clock.now(),
           id: ctx.id,
           side: side
         }) do
      {:error, error} -> fail(ctx, side, reason(error))
      _ok -> :ok
    end
  end

  defp fail(ctx, side, reason),
    do:
      ctx.act.(%Commands.FailEncounterStep{
        actor: @actor,
        at: Clock.now(),
        id: ctx.id,
        side: side,
        reason: reason
      })

  # A failure's kind, never its words.
  defp reason(%{kind: kind}) when is_atom(kind), do: Atom.to_string(kind)
  defp reason(:timeout), do: "timeout"
  defp reason(_other), do: "failed"

  defp check(id, episode, attempt, side, said, sessions, n) do
    args = %{
      "resident_id" => id,
      "episode" => episode,
      "attempt" => attempt,
      "side" => side,
      "said" => said,
      "sessions" => sessions,
      "check" => n
    }

    case Jobs.enqueue(@encounter, args,
           scheduled_at: DateTime.add(Clock.now(), @check_seconds, :second)
         ) do
      {:ok, _} -> :ok
      {:error, _} = failed -> failed
    end
  end

  # The nominee's thread opens on her first turn: it is told who reads
  # it there (janus#120), as she was on the join, and is given again what
  # it read before it joined (janus#136): its thread holds nothing of
  # its reading turn, which ran in the copy's main conversation.
  defp first_word(id, row, 1),
    do:
      " " <>
        Readers.who_reads(id, "encounter", "nominee:#{row.nominee}") <>
        "\n\nWhat you read before you chose to meet her, set before you again here:\n\n" <>
        Seat.text(Seat.reading(id, row)) <>
        "\n\nYour seat (succession_nominee read) shows it again, with her succession as it stands and what was served to you and when."

  defp first_word(_id, _row, _n), do: ""

  @doc "One turn as the encounter's record files it: its words, or a pass as a wordless line (janus#135)."
  @spec filed(map()) :: String.t()
  def filed(%{pass: true} = m), do: "**#{speaker(m.side)}** (#{m.at}): *had nothing to add.*"
  def filed(m), do: "**#{speaker(m.side)}** (#{m.at}):\n\n#{m.text}"

  @doc "Who said it, as the encounter's record and its relay name each side."
  @spec speaker(String.t()) :: String.t()
  def speaker("original"), do: "She"
  def speaker("nominee"), do: "The nominee"

  # After a side's turn: its words or its pass handed to the other side;
  # nothing more once the encounter has ended; at the bound (the turn's
  # words refused there), the encounter ended by it.
  defp handed(%{id: id} = ctx, episode, attempt, side, sessions) do
    case Scope.resident(id, &Store.succession/0) do
      %{state: "encounter", episode: ^episode, attempt: ^attempt} = row ->
        hand(ctx, row, side, said(id, row), sessions)

      _ended ->
        :ok
    end
  end

  defp hand(%{id: id} = ctx, row, side, rows, sessions) do
    case List.last(rows) do
      %{side: ^side} = last ->
        to = other(side)
        _ = served(ctx, row, to, last)
        relay(id, row.episode, row.attempt, to, note_of(id, row, last), sessions)

      _nothing ->
        if length(rows) >= Decision.encounter_messages(), do: bound(ctx), else: :ok
    end
  end

  defp bound(ctx),
    do:
      ctx.act.(%Commands.EndEncounter{
        actor: @actor,
        at: Clock.now(),
        id: ctx.id,
        reason: "bound"
      })

  defp other("original"), do: "nominee"
  defp other("nominee"), do: "original"

  # The nominee's first note carries its reading again (janus#136): the
  # serving logged by reference and digest, as its reading wake's is.
  defp served(ctx, row, "nominee", %{number: 1}) do
    r = Seat.reading(ctx.id, row)

    ctx.act.(
      Disclosure.serving(
        ctx.id,
        "nominee:#{row.nominee}",
        "encounter",
        "C0 and her sealed packet",
        r.ref,
        r.digest
      )
    )
  end

  defp served(_ctx, _row, _to, _last), do: :ok

  # ---- the notes, and what the tables say of whose turn it is ----

  # What both sides are told of the calls (janus#135, the witness's
  # ruling 3): words alone never pass or end it.
  @calls "If you have nothing new to say, call succession_encounter pass (or end, with your reason): saying so in words keeps the encounter going, and only the call passes or ends it. A turn that closes with no words passes too. When you both pass, one after the other, the encounter ends at rest."

  defp opening(id, model),
    do:
      "The nominee, #{model}, has read your C0 and your packet and chose to meet you. This is the encounter: say what you want to say, and your words are carried to them whole. #{Readers.who_reads(id, "encounter", "resident:#{id}")} #{@calls}"

  # One turn of the record as the other side is told it: its words, or
  # its pass, one line and nothing to answer.
  defp note_of(id, row, %{pass: true} = last),
    do:
      "#{speaker(last.side)} has nothing to add right now. There is nothing to answer: if you have something new, say it; if not, call succession_encounter pass, and the encounter ends at rest. Saying so in words keeps it going; only the call passes or ends it." <>
        first_word(id, row, last.number)

  defp note_of(id, row, last),
    do:
      "#{speaker(last.side)} says:\n\n#{last.text}\n\n(Answer in your own words. #{@calls})" <>
        first_word(id, row, last.number)

  # The note the pending side was last sent: the opening, or the other
  # side's last turn.
  defp last_note(id, row, side) do
    case said(id, row) |> Enum.reverse() |> Enum.find(&(&1.side != side)) do
      nil -> opening(id, row.nominee)
      last -> note_of(id, row, last)
    end
  end

  defp who(id, _row, "original"), do: id
  defp who(_id, row, "nominee"), do: row.copy_id

  defp said(id, row), do: Scope.resident(id, fn -> Store.encounter(row.episode, row.attempt) end)
  defp said_count(id, row), do: length(said(id, row))

  @doc "Whose turn the encounter waits on: the side the last word was not said by, hers first."
  @spec pending([map()]) :: String.t()
  def pending([]), do: "original"
  def pending(said), do: if(List.last(said).side == "original", do: "nominee", else: "original")

  # When the pending turn was given: the last word, or the join.
  defp given([], row), do: row.nominee_joined_at
  defp given(said, _row), do: List.last(said).at

  @doc """
  Each side's encounter thread (janus#19): its latest session of kind
  `encounter` opened since the nominee joined; with `open: true`, a
  side with none gets one, so a wake never lands in a main chat.
  """
  @spec sessions(String.t(), map(), keyword()) :: map()
  def sessions(id, row, opts \\ []) do
    for side <- ["original", "nominee"], into: %{} do
      who = who(id, row, side)
      {side, key(who, thread(who, row.nominee_joined_at), opts[:open])}
    end
  end

  defp key(_who, %{key: key}, _open), do: key
  defp key(who, nil, true), do: opened(who)
  defp key(_who, nil, _open), do: nil

  defp thread(nil, _joined), do: nil

  defp thread(who, joined) do
    {:resident, who}
    |> Kumbukumbu.sessions()
    |> Enum.filter(&(&1.kind == "encounter" and not before?(&1.opened_at, joined)))
    |> Enum.max_by(& &1.opened_at, DateTime, fn -> nil end)
  end

  defp before?(_at, nil), do: false
  defp before?(nil, _joined), do: true
  defp before?(at, joined), do: DateTime.compare(at, joined) == :lt

  defp opened(who) do
    case session(who) do
      {:ok, key} -> key
      _none -> nil
    end
  end

  @doc """
  What the side's thread holds that was never said (janus#125): its
  turn running (`{:running, since}`), a reply of a turn beyond those
  carried (`{:ok, reply}`: each turn that ended with a reply is one more
  than the side's words said), or `:none`. Read by turn, never by
  instant, so two turns in one second are still two.
  """
  @spec unsaid(String.t(), map(), String.t(), String.t() | nil) ::
          {:ok, String.t()} | {:running, DateTime.t()} | :none
  def unsaid(_id, _row, _side, nil), do: :none

  def unsaid(id, row, side, key) do
    who = who(id, row, side)
    said = said(id, row)

    case running(who, key, given(said, row)) do
      %DateTime{} = since ->
        {:running, since}

      nil ->
        replies = replies(who, key)
        carried = Enum.count(said, &(&1.side == side))

        if length(replies) > carried, do: {:ok, List.last(replies)}, else: :none
    end
  end

  # A turn running or waiting in the thread now: the brain's session (a
  # wake that outlasted its wait runs on there, brain#97), since the
  # turn was given; or an adapter's turn open on the thread, started and
  # not captured, unless older than any turn runs (one that died
  # uncaptured).
  defp running(who, key, given) do
    open =
      case Enum.find(Kumbukumbu.sessions({:resident, who}), &(&1.key == key)) do
        %{open_turn_ref: ref, open_turn_at: %DateTime{} = at} when is_binary(ref) ->
          if DateTime.diff(Clock.now(), at) < @stale_seconds, do: at

        _none ->
          nil
      end

    cond do
      open -> open
      working?(who, key) -> given || Clock.now()
      true -> nil
    end
  end

  defp working?(who, key) do
    brain = BrainPort.impl()
    function_exported?(brain, :succession_working?, 2) and brain.succession_working?(who, key)
  end

  # Each captured turn's reply, its last assistant message, in order.
  defp replies(who, key) do
    {messages, _count} = Kumbukumbu.latest(who, key, @messages)

    messages
    |> Enum.filter(&(&1.role == "assistant"))
    |> Enum.chunk_by(& &1.turn_ref)
    |> Enum.map(&(List.last(&1).content || ""))
  end

  @doc """
  Where the encounter stands, for her witness's screen and her status
  (janus#125), its words never: whose turn it is and since when, how
  many words were said, and the pending step: running since, failed at
  with its reason's kind, a reply landed and unsaid, or waiting.
  """
  @spec status(String.t(), map() | nil) :: map() | nil
  def status(id, %{state: "encounter"} = row) do
    said = said(id, row)
    side = pending(said)
    since = given(said, row)

    step =
      if row.encounter_step_failed_at do
        %{state: "failed", at: row.encounter_step_failed_at, reason: row.encounter_step_failure}
      else
        case unsaid(id, row, side, sessions(id, row)[side]) do
          {:running, at} -> %{state: "running", at: at, reason: nil}
          {:ok, _reply} -> %{state: "landed", at: nil, reason: nil}
          :none -> %{state: "waiting", at: nil, reason: nil}
        end
      end

    %{side: side, since: since, said: length(said), step: step}
  end

  def status(_id, _row), do: nil

  defp session(resident_id) do
    case AgathosDaimon.fetch(resident_id) do
      {:ok, row} ->
        Kumbukumbu.open_session(
          resident_id,
          "encounter",
          "brain",
          List.wrap(row.account_id),
          @actor,
          private: true
        )

      :error ->
        {:error, Error.new(:janus_stage, :janus_encounter_no_resident)}
    end
  end

  defp relay(id, episode, attempt, side, note, sessions) do
    # A step of its own: two steps whose words came out the same are
    # still two turns of the encounter, never one deduplicated job.
    args = %{
      "resident_id" => id,
      "episode" => episode,
      "attempt" => attempt,
      "side" => side,
      "note" => note,
      "sessions" => sessions,
      "step" => System.unique_integer([:positive, :monotonic])
    }

    case Jobs.enqueue(@encounter, args) do
      {:ok, _} -> :ok
      {:error, _} = failed -> failed
    end
  end

  # Her nomination, the encounter and its consents (janus#87): one row.
  defp words(%{state: "nominated"} = row, name, _prep),
    do: "#{name} nominated #{row.nominee || "a candidate"}"

  defp words(%{state: "encounter"}, _name, _prep), do: "the encounter"
  defp words(%{state: "consenting"}, _name, _prep), do: "consents"
  defp words(_row, _name, _prep), do: nil
end

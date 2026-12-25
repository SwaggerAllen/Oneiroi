defmodule Oneiroi.Janus.Workspace do
  @moduledoc """
  One workspace a succession (janus#49, #54, lily:design/succession-workspace.md):
  an overview of where it stands, and its threads, the succession's own,
  read on the succession screens and with her tools, never the house's.

  - **The threads.** A step's thread (the pool with its envelope, the
    questions, C0, #53) holds every event of the step as the platform's
    line, naming the version and linking the thing, never an artifact's
    words, and what is said there by name: a real thread of her
    succession's workspace (janus#126), read from the thread itself. The
    room is the workspace's judges-only thread, its acts its own. Her,
    her panel and her witness read every step's thread; the room leaves
    her out (the witness, 2026-11-28).
  - **Rounds.** The house's (seshat#122): a message to everyone is a
    reply that starts the thread's rounds when none runs, her and her
    resident judges woken one at a time, each answering by her closing
    text (sunna#137) or passing; a message to one resident is a single
    turn (janus#130). What is the succession's own (who takes turns, in
    what order, whether the thread takes messages) is `ThreadPort`'s.
  - **The overview.** `overview/2` is the state as one viewer may read
    it: stage, whose move, both gates seat by seat, the fork as a
    recorded event, each thread's size, and what that viewer cannot read
    there, named (sealed, judges only, blind).
  """

  use Boundary,
    deps: [
      Oneiroi.Janus,
      Oneiroi.AgathosDaimon,
      Oneiroi.Gaia,
      Oneiroi.Seshat
    ],
    exports: [Projectors.Threads, Readers, Roster, StepThreads, ThreadPort, Threads]

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Gaia
  alias Oneiroi.Janus.Error
  alias Oneiroi.Janus.Events
  alias Oneiroi.Janus.Steps
  alias Oneiroi.Janus.Store
  alias Oneiroi.Janus.Successions
  alias Oneiroi.Janus.Workspace.Readers
  alias Oneiroi.Janus.Workspace.Roster
  alias Oneiroi.Janus.Workspace.ThreadPort
  alias Oneiroi.Scope
  alias Oneiroi.Seshat

  # The envelope and the pool are one page, one thread (the witness,
  # 2026-11-28): the envelope is the pool's first event. Which steps have
  # a thread is `Readers`' (janus#138); these have none, and say why
  # (janus#139; the witness, 2026-12-03, on the proposal "open a thread
  # wherever talk doesn't break the step's rules; grey out Chat on
  # judging ... and the encounter": "lets do that").
  @no_thread %{
    "judging" =>
      "Judging has no thread: each judge judges blind, in a sealed thread of their own, until every judgment is in and who answered is revealed, so nothing about it is said in common before then.",
    "encounter" =>
      "The encounter has no thread: it is hers and the nominee's alone, each side speaking in a thread of its own, and nothing of it enters any other thread."
  }

  @text_chars 4_000

  @doc "The steps a workspace has a thread for (janus#138)."
  def steps, do: Readers.steps()

  @doc "Why a step has no thread, in plain words (janus#139), or nil for one that has one or is no step."
  @spec no_thread(String.t()) :: String.t() | nil
  def no_thread(step), do: Map.get(@no_thread, step)

  # ---- the stage ----

  @doc "Where a succession stands, as a key and its words: the steps' one reading (janus#84)."
  @spec stage(map()) :: {String.t(), String.t()}
  defdelegate stage(row), to: Oneiroi.Janus.Steps

  # ---- the feeds ----

  @doc "The step a succession event belongs to, or nil for one no feed carries (the packet's above all)."
  @spec step_of(struct(), map() | nil) :: String.t() | nil
  def step_of(%Events.Forked{}, _row), do: "pool"
  def step_of(%Events.EnvelopeSet{}, _row), do: "pool"
  def step_of(%Events.PoolModelAdded{}, _row), do: "pool"
  def step_of(%Events.PoolModelRemoved{}, _row), do: "pool"
  def step_of(%Events.StepFinished{step: step}, _row), do: step

  def step_of(%struct{}, _row)
      when struct in [
             Events.QuestionAdded,
             Events.QuestionProposed,
             Events.QuestionAccepted,
             Events.QuestionDeclined,
             Events.QuestionRemoved,
             Events.QuestionsOpened,
             Events.QuestionsReopened
           ],
      do: "questions"

  def step_of(%struct{}, _row)
      when struct in [
             Events.C0Selected,
             Events.C0Proposed,
             Events.C0Accepted,
             Events.C0Declined,
             Events.C0Removed,
             Events.DayShapeSet,
             Events.C0Frozen,
             Events.C0Unfrozen,
             Events.ScreeningStarted
           ],
      do: "c0"

  def step_of(%struct{action: action}, _row)
      when struct in [Events.ReadyMarked, Events.SeatWaived, Events.MarksLapsed],
      do: if(action == "questions", do: "questions", else: "c0")

  # The panel's acceptances belong to the gate standing open.
  def step_of(%struct{}, row)
      when struct in [
             Events.JudgeInvited,
             Events.JudgeJoined,
             Events.JudgeLeft,
             Events.JudgeRemoved
           ],
      do: gate(row)

  # The room is the workspace's judges-only thread (janus#54).
  def step_of(%struct{}, _row)
      when struct in [
             Events.DeliberationOpened,
             Events.RoundStarted,
             Events.RoomPosted,
             Events.RoomCorrected,
             Events.RecommendationDrafted,
             Events.Endorsed,
             Events.CloseCalled,
             Events.DeliberationClosed
           ],
      do: "deliberation"

  def step_of(%struct{step: step}, _row)
      when struct in [Events.WorkspaceRemarked, Events.WorkspaceSkipped, Events.TurnGiven],
      do: step

  def step_of(_event, _row), do: nil

  defp gate(:unread), do: "gate"
  defp gate(row), do: Steps.gate(row)

  @doc """
  An event's entry in its step's feed (janus#49): what happened, who did
  it, at what version, in words every reader of the house's feed may
  read; never an artifact's words. Nil for an event no feed carries.
  """
  @spec line(struct(), (String.t() -> String.t())) :: String.t() | nil
  def line(e, name) do
    who = name.(party(e.actor))
    words(e, who, name)
  end

  defp words(%Events.Forked{} = e, _who, _name),
    do: "The fork is made: the copy every later stage runs on, at commit #{short(e.commit)}."

  defp words(%Events.EnvelopeSet{} = e, who, _name),
    do:
      "#{who} stated the envelope: at most #{per_m(e.input_nanos)} in and #{per_m(e.output_nanos)} out a million tokens#{if e.max_models, do: ", #{e.max_models} models at most", else: ""}."

  defp words(%Events.PoolModelAdded{} = e, who, _name), do: "#{who} put #{e.model} in the pool."

  # A failed check's removal is the platform's (janus#72), its class
  # the note's, no artifact's words.
  defp words(
         %Events.PoolModelRemoved{actor: %{kind: kind}, note: "check failed: " <> class} = e,
         _who,
         _name
       )
       when kind in [:job, "job"],
       do:
         "#{e.model} failed its operational check (#{class}) and left the pool; its place is free."

  defp words(%Events.PoolModelRemoved{} = e, who, _name),
    do: "#{who} took #{e.model} out of the pool, with a note."

  defp words(%Events.StepFinished{step: "pool"}, who, _name),
    do: "#{who} says the picks are done for now; the questions are next."

  defp words(%Events.StepFinished{step: "questions"}, who, _name),
    do: "#{who} closed the question set; C0 is next."

  defp words(%Events.StepFinished{step: "c0"}, who, _name),
    do: "#{who}'s choices for C0 are made; her judges are asked to read it and mark ready."

  defp words(%Events.QuestionAdded{} = e, who, _name),
    do: "#{who} put question ##{e.number} in the set."

  defp words(%Events.QuestionProposed{} = e, who, _name),
    do: "#{who} proposed question ##{e.number}; it waits on her answer."

  defp words(%Events.QuestionAccepted{} = e, who, _name),
    do: "#{who} accepted proposed question ##{e.number}."

  defp words(%Events.QuestionDeclined{} = e, who, _name),
    do: "#{who} declined proposed question ##{e.number}, with a note."

  defp words(%Events.QuestionRemoved{} = e, who, _name),
    do: "#{who} took question ##{e.number} out of the set, with a note."

  defp words(%Events.QuestionsOpened{} = e, who, _name),
    do:
      "#{who} asks her judges to read the set (version #{e.version}) and mark ready for its close."

  defp words(%Events.QuestionsReopened{}, who, _name),
    do: "#{who} reopened the question set, with a note; every mark on it starts again."

  defp words(%Events.C0Selected{} = e, who, _name),
    do: "#{who} put item ##{e.number} (#{e.kind}) in C0."

  defp words(%Events.C0Proposed{} = e, who, _name),
    do: "#{who} proposed item ##{e.number} (#{e.kind}) for C0; it waits on her answer."

  defp words(%Events.C0Accepted{} = e, who, _name),
    do: "#{who} accepted proposed item ##{e.number} into C0."

  defp words(%Events.C0Declined{} = e, who, _name),
    do: "#{who} declined proposed item ##{e.number}, with a note."

  defp words(%Events.C0Removed{} = e, who, _name),
    do: "#{who} took item ##{e.number} out of C0, with a note."

  defp words(%Events.DayShapeSet{}, who, _name),
    do: "#{who} wrote the day's shape, her note on the bundle."

  defp words(%Events.C0Frozen{} = e, who, _name),
    do:
      "#{who} froze C0: #{e.items} items, bundle #{short(e.digest)}. Her packet's sealed turn is hers alone."

  defp words(%Events.C0Unfrozen{}, who, _name),
    do: "#{who} reopened C0 before screening, with a note; every freeze mark starts again."

  defp words(%Events.ScreeningStarted{} = e, who, _name),
    do:
      "#{who} started screening: the bundle is bound and final (#{length(e.runs)} runs, #{length(e.questions)} questions, #{length(e.judges)} on the panel)."

  defp words(%Events.ReadyMarked{} = e, who, _name),
    do:
      "#{who}: #{if e.ready, do: "ready", else: "not yet ready"} for #{act(e.action)}#{if e.version, do: ", on version #{e.version}", else: ""}."

  defp words(%Events.SeatWaived{} = e, who, name),
    do:
      "#{who} waived #{name.(e.party)}'s mark for #{act(e.action)}, on version #{e.version}, with a note."

  defp words(%Events.MarksLapsed{} = e, _who, _name),
    do:
      "#{if e.action == "questions", do: "The set", else: "C0"} changed (#{e.why}): #{length(e.parties)} #{if length(e.parties) == 1, do: "mark or waiver", else: "marks and waivers"} lapsed, each judge asked again (now version #{e.version})."

  defp words(%Events.JudgeInvited{} = e, who, name),
    do: "#{who} invited #{name.(e.party)} to her panel."

  defp words(%Events.JudgeJoined{} = e, _who, name), do: "#{name.(e.party)} joined the panel."

  defp words(%Events.JudgeLeft{} = e, _who, name),
    do: "#{name.(e.party)} left the panel, with a note."

  defp words(%Events.JudgeRemoved{was: "invited"} = e, who, name),
    do: "#{who} withdrew #{name.(e.party)}'s invitation, with a note."

  defp words(%Events.JudgeRemoved{} = e, who, name),
    do: "#{who} took #{name.(e.party)} off the panel, with a note."

  defp words(%Events.DeliberationOpened{}, _who, _name),
    do: "The room opened: every judge marked results ready."

  defp words(%Events.RoundStarted{} = e, _who, _name), do: "Round #{e.round} started."

  defp words(%Events.RecommendationDrafted{} = e, _who, name),
    do:
      "#{name.(e.party)} drafted recommendation #{e.draft}#{if e.model, do: ": #{e.model}", else: ": withhold"}."

  defp words(%Events.Endorsed{} = e, _who, name),
    do:
      "#{name.(e.party)} #{if e.endorse, do: "endorsed", else: "took back an endorsement of"} draft #{e.draft}."

  defp words(%Events.CloseCalled{}, who, _name), do: "#{who} called the room closed."

  defp words(%Events.DeliberationClosed{} = e, _who, _name),
    do:
      "The room closed (#{e.reason})#{if e.draft, do: ", draft #{e.draft} the panel's", else: ", no draft the panel's"}."

  defp words(_event, _who, _name), do: nil

  # ---- the threads (janus#54) ----

  @doc """
  One thread of her workspace as `viewer` may read it (janus#54): `step`
  pool, questions, C0, or "deliberation" (the room, the judges-only
  thread). Read by her, her panel and her witness; the room by its judges
  and her witness, never by her. Each entry with its kind, who, when and
  its words, every party named, `seq` its place in the thread
  (janus#129).
  """
  @spec thread(String.t(), String.t(), Actor.t()) :: {:ok, [map()]} | {:error, term()}
  def thread(resident_id, step, %Actor{} = viewer) do
    with :ok <- has_thread(step),
         {:ok, %{entries: entries}} <- thread_view(resident_id, step, viewer),
         do: {:ok, entries}
  end

  @doc """
  A thread with what may be done there now (janus#129): `entries`;
  `recipients`, whom a message may be sent to (her first, then her
  resident judges; empty when it takes none); `round`, its rounds
  (`open`, and the live `turn`: whose, by name, since when); `open`,
  whether it takes messages now (janus#131, #140); `thread`, true. The
  room's takes none here: its acts are its own. A step with no thread
  (judging, the encounter, janus#139) answers `%{thread: false, why}` to
  anyone who reads her succession's overview.
  """
  @spec thread_view(String.t(), String.t(), Actor.t()) :: {:ok, map()} | {:error, term()}
  def thread_view(resident_id, step, %Actor{} = viewer) do
    case no_thread(step) do
      nil ->
        a_thread_view(resident_id, step, viewer)

      why ->
        with {:ok, _row} <- readable(resident_id, viewer), do: {:ok, %{thread: false, why: why}}
    end
  end

  defp a_thread_view(resident_id, step, viewer) do
    with :ok <- thread_step_ok(step),
         {:ok, row} <- may_read(resident_id, step, viewer) do
      names = names(resident_id)
      entries = Enum.map(entries_of(resident_id, row, step), &entry_view(&1, names))
      ws = step_workspace(resident_id, row, step)
      open = ws != nil and ThreadPort.open?(ws, thread_path(step))

      {:ok,
       %{
         thread: true,
         entries: entries,
         recipients: if(open, do: ThreadPort.recipients(ws, thread_path(step)), else: []),
         round: round(ws, step, names),
         open: open
       }}
    end
  end

  # The thread's rounds as the house's engine keeps them (gaia#64).
  defp round(nil, _step, _names), do: %{open: false, turn: nil}

  defp round(ws, step, names) do
    case Gaia.round_thread(ws, thread_path(step)) do
      %{stopped: false, live_turn: live} ->
        turn = live && Gaia.round_turn(ws, live)

        %{
          open: true,
          turn:
            turn &&
              %{
                resident_id: turn.resident_id,
                name: Map.get(names, "resident:#{turn.resident_id}", turn.resident_id),
                since: turn.issued_at
              }
        }

      _stopped_or_never ->
        %{open: false, turn: nil}
    end
  end

  @doc """
  Where a message in a step's thread goes, once its checks pass
  (janus#130; the witness, 2026-12-03: "the drop down is 'send to' ...
  A named resident just goes to that resident, 'all' starts a round robin
  round"): `%{space, thread, text, to}`, `to` nil for all or a resident's
  id. Its writer is the caller, through the house's own reply (seshat#124):
  Janus, which holds every sealed record, never writes through the
  house's code (seshat#115). Refused by the check that fired: not a step
  with a thread, not a reader, no words, words past 4,000 characters, no
  open workspace.
  """
  @spec message(String.t(), String.t(), term(), term(), Actor.t()) ::
          {:ok, map()} | {:error, term()}
  def message(resident_id, step, text, to, %Actor{} = actor) do
    with :ok <- message_step_ok(step),
         {:ok, row} <- may_read(resident_id, step, actor),
         {:ok, text} <- message_text(text),
         ws when is_binary(ws) <- step_workspace(resident_id, row, step) || closed(),
         :ok <- Seshat.succession_step_open(ws, step) do
      {:ok,
       %{
         space: {:succession, ws},
         thread: thread_path(step),
         text: text,
         to: if(to in [nil, "", "all"], do: nil, else: to)
       }}
    end
  end

  @doc "A step thread's entry by its reply's number, as `viewer` reads the thread (janus#129), or nil."
  @spec entry(String.t(), String.t(), integer(), Actor.t()) ::
          {:ok, map() | nil} | {:error, term()}
  def entry(resident_id, step, number, %Actor{} = viewer) do
    with :ok <- message_step_ok(step),
         {:ok, row} <- may_read(resident_id, step, viewer) do
      found =
        Enum.find(entries_of(resident_id, row, step), &(Map.get(&1, :number) == number))

      {:ok, found && entry_view(found, names(resident_id))}
    end
  end

  defp message_step_ok(step) do
    cond do
      step in steps() ->
        :ok

      why = no_thread(step) ->
        {:error, Error.new(:janus_step_no_thread, :janus_message_no_thread, step: step, why: why)}

      true ->
        {:error, Error.new(:janus_step_invalid, :janus_message_step, steps: steps())}
    end
  end

  defp has_thread(step) do
    case no_thread(step) do
      nil ->
        :ok

      why ->
        {:error, Error.new(:janus_step_no_thread, :janus_thread_no_thread, step: step, why: why)}
    end
  end

  defp message_text(text) when is_binary(text) do
    trimmed = String.trim(text)

    cond do
      trimmed == "" ->
        {:error, Error.new(:janus_empty_text, :janus_message_empty)}

      String.length(trimmed) > @text_chars ->
        {:error, Error.new(:janus_text_too_long, :janus_message_too_long, at_most: @text_chars)}

      true ->
        {:ok, trimmed}
    end
  end

  defp message_text(_none), do: {:error, Error.new(:janus_empty_text, :janus_message_no_text)}

  defp closed, do: {:error, Error.new(:janus_thread_closed, :janus_message_no_workspace)}

  defp thread_path(step), do: "threads/step-" <> step

  # The step's thread's workspace, open; nil for the room, or with none.
  defp step_workspace(_resident_id, _row, "deliberation"), do: nil
  defp step_workspace(resident_id, row, _step), do: workspace_id(resident_id, row.episode)

  defp entry_view(e, names) do
    name = &Map.get(names, &1, &1)

    %{
      seq: e.seq,
      kind: e.kind,
      event: e.event,
      by: e.party && name.(e.party),
      party: e.party,
      to: e.to_party && name.(e.to_party),
      text: entry_text(e, names),
      at: e.at
    }
    |> Map.merge(Map.take(e, [:writing_turn]))
  end

  # A turn given before private turns were retired (janus#128), its words
  # kept out of the thread: who gave whom a turn, for every reader.
  defp entry_text(%{kind: "turn"} = e, names) do
    if Map.get(e, :withheld) == true or Map.get(e, :private) == true,
      do:
        "#{Map.get(names, e.party, e.party || "Someone")} gave #{Map.get(names, e.to_party, e.to_party)} a turn",
      else: e.text
  end

  defp entry_text(%{kind: "event"} = e, names),
    do:
      Regex.replace(~r/\{\{([a-z]+:[0-9a-f-]+)\}\}/, e.text, fn _all, p ->
        Map.get(names, p, p)
      end)

  defp entry_text(e, _names), do: e.text

  defp thread_step_ok(step) do
    if step in ["deliberation" | steps()],
      do: :ok,
      else:
        {:error,
         Error.new(:janus_step_invalid, :janus_thread_step, steps: steps() ++ ["deliberation"])}
  end

  # Her, her panel, her witness; the room leaves her out (the witness,
  # 2026-11-28). Who reads a thread is `Readers`' rule (janus#120), the
  # same one its words are read from.
  defp may_read(resident_id, step, %Actor{} = viewer) do
    case Successions.status(resident_id) do
      nil ->
        {:error, Error.new(:janus_no_succession, :janus_thread_read_none)}

      row ->
        if Readers.reads?(resident_id, step, party(viewer)),
          do: {:ok, row},
          else: not_a_reader(step, viewer, resident_id)
    end
  end

  @doc "Who reads one thread of her workspace, for `viewer` (janus#120): its readers by name and the line saying so."
  @spec readers(String.t(), String.t(), Actor.t()) :: {:ok, map()} | {:error, term()}
  def readers(resident_id, step, %Actor{} = viewer) do
    with :ok <- has_thread(step),
         :ok <- thread_step_ok(step),
         {:ok, _row} <- may_read(resident_id, step, viewer),
         do: {:ok, Readers.view(resident_id, step, party(viewer))}
  end

  defp not_a_reader("deliberation", %Actor{kind: :resident, id: resident_id}, resident_id),
    do: {:error, Error.new(:janus_not_yours, :janus_thread_room_hers)}

  defp not_a_reader(_step, _viewer, _resident_id),
    do: {:error, Error.new(:janus_not_yours, :janus_thread_reader)}

  # ---- the overview ----

  @doc """
  The overview as `viewer` may read it (janus#49, the design's
  per-audience projections): the stage, whose move, both gates seat by
  seat with their marks, the fork as a recorded event, the steps' rows
  (the envelope's explicitly unneeded, the pool's prerequisite), the
  feeds' threads, and `excluded`: what this viewer cannot read here,
  each named (sealed, judges only, blind). Never an artifact's words and
  never a judgment, count or ranking.
  """
  @spec overview(String.t(), Actor.t()) :: {:ok, map()} | {:error, term()}
  def overview(resident_id, %Actor{} = viewer) do
    with {:ok, row} <- readable(resident_id, viewer) do
      names = names(resident_id)
      name = &Map.get(names, &1, &1)
      {key, words} = stage(row)
      audience = audience(resident_id, row, viewer)

      {:ok,
       %{
         resident: name.("resident:#{resident_id}"),
         episode: row.episode,
         dry_run: row.dry_run,
         stage: key,
         stage_words: words,
         audience: audience,
         whose_move: Steps.whose_move(row, name),
         fork: fork(row),
         steps: Steps.rows(row, name),
         threads: thread_sizes(resident_id, row, audience),
         excluded: excluded(resident_id, row, audience),
         # Its own workspace (janus#102), for the screens' reads and its
         # channel, `workspace:<id>`; nil before her yes and once removed.
         workspace_id: workspace_id(resident_id, row.episode)
       }}
    end
  end

  # Who reads it: hers, a judge's on her panel, her witness's.
  defp audience(resident_id, _row, %Actor{kind: :resident, id: resident_id}), do: "resident"

  defp audience(resident_id, row, viewer) do
    on = on_panel?(resident_id, row, party(viewer))

    case {viewer.kind, on} do
      {_kind, true} -> "judge"
      {:witness, false} -> "witness"
      _other -> "member"
    end
  end

  # Who reads the overview follows the workspace's roster (janus#102):
  # her, her witness, and the judges on her panel as Gaia keeps them,
  # never a housemate as such. Before the workspace is opened (a
  # proposal waiting on her yes) her witness reads it beside her.
  defp readable(resident_id, %Actor{} = viewer) do
    row = Successions.status(resident_id)

    cond do
      is_nil(row) -> {:error, Error.new(:janus_no_succession, :janus_workspace_none)}
      viewer.kind == :resident and viewer.id == resident_id -> {:ok, row}
      on_roster?(resident_id, row.episode, viewer) -> {:ok, row}
      true -> {:error, Error.new(:janus_not_a_member, :janus_workspace_reader)}
    end
  end

  defp workspace_id(resident_id, episode) do
    ws = Roster.workspace_id(resident_id, episode)

    case Gaia.workspace(ws) do
      %{state: state} when state != "removed" -> ws
      _none -> nil
    end
  end

  defp on_roster?(resident_id, episode, %Actor{kind: kind, id: id})
       when kind in [:resident, :witness] do
    ws = Roster.workspace_id(resident_id, episode)
    k = Atom.to_string(kind)

    case Gaia.workspace(ws) do
      nil -> kind == :witness and her_witness?(resident_id, id)
      _opened -> Enum.any?(Gaia.workspace_members(ws), &(&1.kind == k and &1.id == id))
    end
  end

  defp on_roster?(_resident_id, _episode, _viewer), do: false

  defp her_witness?(resident_id, account_id) do
    match?({:ok, %{account_id: ^account_id}}, AgathosDaimon.fetch(resident_id))
  end

  # Each thread's size; the room's only for those who read it.
  defp thread_sizes(resident_id, row, audience) do
    counts = Scope.resident(resident_id, fn -> Store.thread_counts(row.episode) end)

    steps = if audience == "judge", do: steps() ++ ["deliberation"], else: steps()

    # A step's count is its thread's, the workspace's and what came before
    # (janus#104); the room's the table's.
    Map.new(steps, fn
      "deliberation" -> {"deliberation", Map.get(counts, "deliberation", 0)}
      step -> {step, length(entries_of(resident_id, row, step))}
    end)
  end

  defp fork(%{forked_at: nil}), do: nil

  defp fork(row),
    do: %{event: "Forked", at: row.forked_at, commit: row.fork_commit, copy: row.copy_id}

  # What this viewer cannot read here, named (the design's "an absence
  # made legible"): the packet's seal for all but her; the room's pointer
  # for all but its judges; blind identities and every raw judgment while
  # they are sealed; counts and rankings never hers.
  defp excluded(resident_id, row, audience) do
    room =
      if audience == "judge",
        do: [],
        else: [
          %{
            what: "the panel room",
            why: "judges only",
            pointer: "panel room, judges only, #{posts(resident_id, row)} posts"
          }
        ]

    packet =
      if audience == "resident",
        do: [],
        else: [
          %{what: "her packet", why: "sealed: hers alone until the nominee reads its last draft"}
        ]

    blind =
      if row.state in ["screening", "judging"] and is_nil(row.revealed_at),
        do: [%{what: "who answered each run", why: "blind until every judgment is in"}],
        else: []

    judgments =
      if audience == "resident",
        do: [
          %{
            what: "the judges' judgments as records",
            why:
              "never hers; after the room, the argued interpretations, attributed (succession_evidence)"
          },
          %{what: "per-model counts, rankings and favorites", why: "never hers, at any stage"}
        ],
        else: [
          %{what: "other judges' judgments", why: "the room's alone, once every judge is ready"}
        ]

    packet ++ room ++ blind ++ judgments
  end

  defp posts(resident_id, row),
    do: Scope.resident(resident_id, fn -> length(Store.posts(row.episode)) end)

  # ---- helpers ----

  defp on_panel?(resident_id, row, party) do
    Scope.resident(resident_id, fn -> Store.panel(row.episode) end)
    |> Enum.any?(&(&1.party == party and &1.state in ["in", "judge"]))
  end

  defp names(resident_id),
    do: Map.new(Successions.panel_names(resident_id), &{&1.party, &1.name})

  @doc false
  # Every party of her succession by the name the house uses, for the
  # step threads' lines in her workspace (janus#104).
  def party_names(resident_id), do: names(resident_id)

  # A thread's entries, oldest first (janus#104, #129): the room's from
  # the succession's own table; a step's from its thread in her workspace
  # itself (seshat#125), after whatever the table holds from before it
  # moved (or of a succession with no workspace). Each `seq` is its place
  # in the thread as read, so nothing is folded by a number two sources
  # share.
  defp entries_of(resident_id, row, step) do
    table = Scope.resident(resident_id, fn -> Store.thread(row.episode, step) end)

    if step == "deliberation" do
      table
    else
      ws = Roster.workspace_id(resident_id, row.episode)

      (table ++ Seshat.succession_step_entries(ws, step))
      |> Enum.with_index(1)
      |> Enum.map(fn {e, n} -> Map.put(e, :seq, n) end)
    end
  end

  defp act("questions"), do: "the question set's close"
  defp act(_c0), do: "the freeze"

  defp party(%{kind: kind, id: id}), do: "#{kind}:#{id}"

  defp short(nil), do: "(none)"
  defp short("sha256:" <> hex), do: String.slice(hex, 0, 12)
  defp short(sha), do: String.slice(sha, 0, 12)

  defp per_m(nanos) when is_integer(nanos),
    do: "$" <> :erlang.float_to_binary(nanos / 1000, decimals: 2)

  defp per_m(_none), do: "?"
end

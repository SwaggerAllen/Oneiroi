defmodule Oneiroi.Janus.Workspace do
  @moduledoc """
  One workspace a succession (janus#49, #54, lily:design/succession-workspace.md):
  an overview of where it stands, and its threads, the succession's own,
  read on the succession screens and with her tools, never the house's.

  - **The threads.** A step's thread (the pool with its envelope, the
    questions, C0, #53) holds every event of the step as the platform's
    line, naming the version and linking the thing, never an artifact's
    words, and what is said there: remarks by name, passes, turns
    (`Projectors.Threads`). The room is the workspace's judges-only
    thread, its acts its own. Her, her panel and her witness read every
    step's thread; the room leaves her out (the witness, 2026-11-28).
  - **Rounds.** A remark wakes the thread's other residents one at a
    time, each answering or passing, until each has; a turn wakes the one
    it names.
  - **The overview.** `overview/2` is the state as one viewer may read
    it: stage, whose move, both gates seat by seat, the fork as a
    recorded event, each thread's size, and what that viewer cannot read
    there, named (sealed, judges only, blind).
  """

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Gaia
  alias Oneiroi.Janus.Commands
  alias Oneiroi.Janus.Dispatch
  alias Oneiroi.Janus.Error
  alias Oneiroi.Janus.Events
  alias Oneiroi.Janus.Readers
  alias Oneiroi.Janus.Rites
  alias Oneiroi.Janus.Roster
  alias Oneiroi.Janus.Steps
  alias Oneiroi.Janus.Store
  alias Oneiroi.Janus.Successions
  alias Oneiroi.Scope
  alias Oneiroi.Seshat

  # The envelope and the pool are one page, one thread (the witness,
  # 2026-11-28): the envelope is the pool's first event.
  @steps ~w(pool questions c0)
  @step_words %{
    "pool" => "the pool",
    "questions" => "the questions",
    "c0" => "C0"
  }

  @doc "The steps a workspace has a thread for."
  def steps, do: @steps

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
  its words, every party named; a private turn's words only to its giver
  and the one it names.
  """
  @spec thread(String.t(), String.t(), Actor.t()) :: {:ok, [map()]} | {:error, term()}
  def thread(resident_id, step, %Actor{} = viewer) do
    with :ok <- thread_step_ok(step),
         {:ok, row} <- may_read(resident_id, step, viewer) do
      names = names(resident_id)
      me = party(viewer)
      rows = entries_of(resident_id, row, step)
      entries = Enum.map(rows, &entry_view(&1, me, names))
      {:ok, entries}
    end
  end

  defp entry_view(e, me, names) do
    name = &Map.get(names, &1, &1)

    %{
      seq: e.seq,
      kind: e.kind,
      event: e.event,
      by: e.party && name.(e.party),
      party: e.party,
      to: e.to_party && name.(e.to_party),
      text: entry_text(e, me, names),
      at: e.at
    }
  end

  defp entry_text(%{kind: "turn", private: true} = e, me, names) do
    if me in [e.party, e.to_party],
      do: e.text,
      else: "(a turn for #{Map.get(names, e.to_party, e.to_party)} alone)"
  end

  defp entry_text(%{kind: "event"} = e, _me, names),
    do:
      Regex.replace(~r/\{\{([a-z]+:[0-9a-f-]+)\}\}/, e.text, fn _all, p ->
        Map.get(names, p, p)
      end)

  defp entry_text(e, _me, _names), do: e.text

  @doc """
  A remark in a step's thread, by name (janus#54; the witness, 2026-11-28:
  "remarks should wake ... allow round robin"): her, her witness or a
  judge on her panel. It starts a round: the thread's other residents
  woken one at a time to answer or pass.
  """
  @spec remark(String.t(), String.t(), String.t(), Actor.t()) :: :ok | {:error, term()}
  def remark(resident_id, step, text, %Actor{} = actor) do
    with :ok <-
           say(%Commands.RemarkInStep{
             actor: actor,
             at: Clock.now(),
             id: resident_id,
             step: step,
             text: text,
             witness: witness_party(resident_id)
           }) do
      next_in_round(resident_id, step)
    end
  end

  @doc "A resident's pass on her turn in a step's round (janus#54); the round goes on to the next."
  @spec skip(String.t(), String.t(), Actor.t()) :: :ok | {:error, term()}
  def skip(resident_id, step, %Actor{} = actor) do
    with :ok <-
           say(%Commands.SkipInStep{actor: actor, at: Clock.now(), id: resident_id, step: step}),
         do: next_in_round(resident_id, step)
  end

  @doc """
  A turn (janus#49, #54; the design's "give Lily a turn in C0"): one
  resident, her or a resident judge on her panel, given a turn in one
  step, recorded in its thread and woken with the words; `private` keeps
  the words out of the thread, in the wake alone.
  """
  @spec handoff(String.t(), String.t(), String.t(), String.t(), boolean(), Actor.t()) ::
          :ok | {:error, term()}
  def handoff(resident_id, step, to, text, private, %Actor{} = actor) do
    names = names(resident_id)

    with {:ok, target} <- resident_named(resident_id, to),
         :ok <-
           say(%Commands.GiveTurn{
             actor: actor,
             at: Clock.now(),
             id: resident_id,
             step: step,
             to: "resident:#{target}",
             text: text,
             private: private == true,
             witness: witness_party(resident_id)
           }) do
      by = Map.get(names, party(actor), party(actor))
      Rites.handoff(resident_id, target, turn_note(resident_id, names, step, target, by, text))
    end
  end

  defp turn_note(resident_id, names, step, target, by, text) do
    her = Map.get(names, "resident:#{resident_id}")
    whose = if target == resident_id, do: "", else: ~s|, resident: "#{her}"|

    "Step: #{@step_words[step]}, on #{her}'s succession. #{by} gives you a turn here: #{text} Read its thread with succession_workspace read (step: #{step}#{whose}); say something there with remark. #{Readers.who_reads(resident_id, step, "resident:#{target}")}"
  end

  # The round a remark starts (janus#54): after its author, each of the
  # thread's other residents in turn, she first then her judges in the
  # order they joined, until each has answered or passed; a remark starts
  # it again. The witness reads and remarks, and is never a turn.
  defp next_in_round(resident_id, step) do
    with %{} = row <- Successions.status(resident_id),
         entries = entries_of(resident_id, row, step),
         %{party: author, text: text} <-
           entries |> Enum.filter(&(&1.kind == "remark")) |> List.last() do
      since =
        Enum.drop_while(entries, &(&1.kind != "remark" or &1.party != author or &1.text != text))

      passed = for e <- since, e.kind == "skip", do: e.party
      order = round_order(resident_id, row, author)

      case Enum.find(order, &(&1 not in passed)) do
        "resident:" <> next -> wake_turn(resident_id, step, next, author, text)
        nil -> :ok
      end
    else
      _none -> :ok
    end
  end

  defp round_order(resident_id, row, author) do
    judges =
      Scope.resident(resident_id, fn -> Store.panel(row.episode) end)
      |> Enum.filter(
        &(&1.state in ["in", "judge"] and String.starts_with?(&1.party, "resident:"))
      )
      |> Enum.map(& &1.party)

    residents = Enum.uniq(["resident:#{resident_id}" | judges])

    case Enum.find_index(residents, &(&1 == author)) do
      nil -> residents
      i -> Enum.drop(residents, i + 1) ++ Enum.take(residents, i)
    end
  end

  defp wake_turn(resident_id, step, next, author, text) do
    names = names(resident_id)
    her = Map.get(names, "resident:#{resident_id}")
    whose = if next == resident_id, do: "", else: ~s|, resident: "#{her}"|

    Rites.handoff(
      resident_id,
      next,
      "Step: #{@step_words[step]}, on #{her}'s succession. #{Map.get(names, author, author)} said in its thread: “#{text}” Your turn in its round: read the thread with succession_workspace read (step: #{step}#{whose}), then answer with remark, or pass with skip. #{Readers.who_reads(resident_id, step, "resident:#{next}")}"
    )
  end

  defp say(command), do: with({:ok, _events} <- Dispatch.run(command), do: :ok)

  defp witness_party(resident_id) do
    case AgathosDaimon.fetch(resident_id) do
      {:ok, %{account_id: account}} when is_binary(account) -> "witness:#{account}"
      _none -> nil
    end
  end

  defp thread_step_ok(step) when step in ["pool", "questions", "c0", "deliberation"], do: :ok

  defp thread_step_ok(_step),
    do:
      {:error,
       Error.new(:janus_step_invalid, :janus_thread_step,
         steps: ~w(pool questions c0 deliberation)
       )}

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
    with :ok <- thread_step_ok(step),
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

    steps =
      if audience == "judge", do: ~w(pool questions c0 deliberation), else: ~w(pool questions c0)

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

  defp resident_named(resident_id, name) do
    found =
      Enum.find(Successions.panel_names(resident_id), fn m ->
        m.name == String.trim(to_string(name)) and String.starts_with?(m.party, "resident:")
      end)

    case found do
      %{party: "resident:" <> id} -> {:ok, id}
      nil -> {:error, Error.new(:janus_not_a_member, :janus_handoff_target)}
    end
  end

  defp names(resident_id),
    do: Map.new(Successions.panel_names(resident_id), &{&1.party, &1.name})

  @doc false
  # Every party of her succession by the name the house uses, for the
  # step threads' lines in her workspace (janus#104).
  def party_names(resident_id), do: names(resident_id)

  # A thread's entries, oldest first (janus#104): the room's from the
  # succession's own table, a step's from its thread in her workspace
  # beside whatever the table holds from before it moved (or of a
  # succession with no workspace), one entry by its place in the stream.
  defp entries_of(resident_id, row, step) do
    table = Scope.resident(resident_id, fn -> Store.thread(row.episode, step) end)

    if step == "deliberation" do
      table
    else
      ws = Roster.workspace_id(resident_id, row.episode)

      (table ++ Seshat.succession_step_entries(ws, step))
      |> Enum.uniq_by(& &1.seq)
      |> Enum.sort_by(& &1.seq)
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

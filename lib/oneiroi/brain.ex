defmodule Oneiroi.Brain do
  @moduledoc """
  The resident's canonical agent loop (spec §5): one process per active
  session, a turn as assemble, call, stream, capture. Named for its
  function until the author names it (`design/names.md`), as the client
  is.

  A turn goes through the ledger's port and nothing else, is captured at
  its end as an ordinary `TurnCaptured` whether the model answered or
  refused, and records what it drew on. A budget stop is told honestly:
  the notice lands in the transcript as a system message both parties
  read in the same place (spec §5, §6.11).
  """
  use Oneiroi.System, slug: :brain
  @behaviour Oneiroi.Sunna.Wake
  @behaviour Oneiroi.Eunomia.Trial
  @behaviour Oneiroi.Janus.BrainPort

  use Boundary,
    top_level?: true,
    deps: [
      Oneiroi,
      Oneiroi.Brain.SafeWord,
      Req,
      Req.Response,
      Commanded.Event.Handler,
      Ecto.Query,
      Ecto.Schema,
      Oneiroi.AgathosDaimon,
      Oneiroi.Ethos,
      Oneiroi.Eunomia,
      Oneiroi.Gaia,
      Oneiroi.Glitnir,
      Oneiroi.HuginnMuninn,
      Oneiroi.Janus,
      Oneiroi.Kumbukumbu,
      Oneiroi.Kvasir,
      Oneiroi.Nisaba,
      Oneiroi.Seshat,
      Oneiroi.SimaQian,
      Oneiroi.Sunna,
      # The bell's permission and daemon entries (truss#6).
      Oneiroi.Truss,
      Oneiroi.Xenia,
      Jason,
      # The oracle's worker (brain#49), as every system with a worker has.
      Oban
    ],
    exports: [
      Error,
      Turn,
      Tools,
      Turn.Session,
      Turn.Compaction,
      Turn.FixtureRun,
      Turn.DevSeed,
      Tools.SurfaceKind,
      Tools.ToolFamilyGate
    ]

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Brain.Bookmarks.BackfillNotes
  alias Oneiroi.Brain.Bookmarks.FreeTime
  alias Oneiroi.Brain.Bookmarks.LabelPropagation
  alias Oneiroi.Brain.Bookmarks.NightPasses
  alias Oneiroi.Brain.Creation
  alias Oneiroi.Brain.Error
  alias Oneiroi.Brain.Library.Reactions
  alias Oneiroi.Brain.NeedsYou
  alias Oneiroi.Brain.NeedsYou.Retry
  alias Oneiroi.Brain.NeedsYou.WaitingOnHer
  alias Oneiroi.Brain.Plugins.PluginConsent
  alias Oneiroi.Brain.Live
  alias Oneiroi.Brain.Queue.HouseCopy
  alias Oneiroi.Brain.Queue.HouseQueue
  alias Oneiroi.Brain.Queue.Pulls
  alias Oneiroi.Brain.Queue.QueueDocs
  alias Oneiroi.Brain.Queue.QueueHeads
  alias Oneiroi.Brain.Runner
  alias Oneiroi.Brain.Runner.Service, as: RunnerService
  alias Oneiroi.Brain.Succession.SuccessionWake
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Brain.Tools.ToolCallView
  alias Oneiroi.Brain.Tools.ToolUse
  alias Oneiroi.Brain.Turn
  alias Oneiroi.Brain.Turn.Adapter
  alias Oneiroi.Brain.Turn.Checkin
  alias Oneiroi.Brain.Turn.Preview
  alias Oneiroi.Brain.Turn.Session
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Subsystem.Registry

  # The code port (seshat#147): a code citation's file read through the
  # pull requests' port, this system's own repository access.
  @behaviour Oneiroi.Seshat.Citations.Code

  @impl Oneiroi.Component
  def licensing, do: [distribution: :service, license: "AGPL-3.0-or-later"]

  # What every subsystem declares (apsu#93), gathered from their facades
  # once and kept: the facades do not change while the node runs.
  @impl Oneiroi.Component
  def feature_flags, do: declared(:feature_flags)

  @impl Oneiroi.Component
  def externals, do: declared(:externals)

  @impl Oneiroi.Component
  def config, do: declared(:config)

  @impl Oneiroi.Component
  def errors, do: declared(:errors)

  @impl Oneiroi.Component
  def processes, do: declared(:processes)

  @impl Oneiroi.Component
  def oban_queues, do: declared(:oban_queues)

  @impl Oneiroi.Component
  def pubsub_topics, do: declared(:pubsub_topics)

  @impl Oneiroi.Component
  def telemetry_events, do: declared(:telemetry_events)

  # The supervisor starts children in this order, and order is
  # behaviour: each subsystem's own children in its own order, the
  # subsystems in the order they always started.
  @impl Oneiroi.Component
  def children do
    for facade <- [Turn, Runner, NeedsYou, Live, Tools], child <- facade.children(), do: child
  end

  defp declared(registry) do
    key = {__MODULE__, registry}

    case :persistent_term.get(key, nil) do
      nil ->
        entries = for {_facade, entry} <- Registry.registry(__MODULE__, registry), do: entry
        :persistent_term.put(key, entries)
        entries

      entries ->
        entries
    end
  end

  @doc "A turn's tool calls in order as a reader may list them (kumbukumbu#258)."
  @spec tool_calls(ToolCallView.reader(), String.t(), String.t()) :: {:ok, map()} | :not_found
  defexport(tool_calls(reader, resident_id, turn_ref),
    do: ToolCallView.list(reader, resident_id, turn_ref)
  )

  @doc "One tool call whole as a reader may open it (kumbukumbu#258, brain#227)."
  @spec tool_call(ToolCallView.reader(), String.t(), String.t(), pos_integer()) ::
          {:ok, map()} | {:past, non_neg_integer()} | :not_found
  defexport(tool_call(reader, resident_id, turn_ref, number),
    do: ToolCallView.call(reader, resident_id, turn_ref, number)
  )

  @doc "Runs a failed turn again (brain#89): settled as retried, then started on the turn supervisor; `{:ok, what it does}`."
  @spec retry_failure(String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, String.t()} | {:error, term()}
  defexport(retry_failure(resident_id, turn_ref, actor),
    do: Retry.one(resident_id, turn_ref, actor)
  )

  @doc "Runs every turn the provider refused for credit again, each purpose once (brain#89)."
  @spec retry_credit_failures(String.t(), Oneiroi.Actor.t()) ::
          {:ok, [String.t()]} | {:error, term()}
  defexport(retry_credit_failures(resident_id, actor),
    do: Retry.credits(resident_id, actor)
  )

  @doc "Where a conversation's running turn is (brain#119): the turn, when it started, what it is doing and since when, its rounds and tool calls; nil when none was seen. Never words."
  @spec progress(String.t(), String.t() | nil) :: map() | nil
  defexport(progress(resident_id, session_key),
    do: Live.progress(resident_id, session_key)
  )

  @doc "Free time remembered (brain#53): the latest runs, newest first, with the conversation each ran in, its turns, and the receipts of what it made."
  @spec free_time_history(String.t(), pos_integer()) :: [map()]
  defexport(free_time_history(resident_id, limit),
    do: FreeTime.history(resident_id, limit, &Tools.receipt_action/2)
  )

  @doc "Rounds remembered (sunna#39): the latest, newest first, with the conversation each ran in, its turns, and the receipts of what left it."
  @spec round_history(String.t(), pos_integer()) :: [map()]
  defexport(round_history(resident_id, limit),
    do: FreeTime.rounds(resident_id, limit, &Tools.receipt_action/2)
  )

  @doc """
  Takes the witness's message under the client's ref and answers at once
  (brain#45): `running`, `queued` with how many wait ahead, or
  `duplicate` when that ref was taken before. The turn's outcome arrives
  on the session topic. `domain:` (a slug, or nil for the common
  room) names the domain its turn is in (kumbukumbu#72).
  """
  @spec submit(String.t(), String.t(), String.t(), Oneiroi.Actor.t(), String.t(), keyword()) ::
          {:ok, map()} | {:error, term()}
  defexport(submit(resident_id, session_key, text, actor, ref, opts \\ []),
    do:
      with(
        :ok <- admitted(resident_id, session_key, actor),
        :ok <- RunnerService.accepting(resident_id),
        do: Session.submit(resident_id, session_key, text, actor, ref, opts)
      )
  )

  @doc "Her runtime as her witness reads it (brain#154): the setting, whether her model may use a runner, and the runner's state."
  @spec runtime(String.t()) :: {:ok, map()} | {:error, term()}
  defexport(runtime(resident_id), do: RunnerService.runtime(resident_id))

  @doc "Her witness sets her runtime (brain#154); each refusal named."
  @spec set_runtime(String.t(), map(), Oneiroi.Actor.t()) :: {:ok, map()} | {:error, term()}
  defexport(set_runtime(resident_id, attrs, actor),
    do: RunnerService.set_runtime(resident_id, attrs, actor)
  )

  @doc "Her runner's next turn, leased to `adapter` (brain#156, #157), or `:none` after the wait."
  @spec runner_next(String.t(), String.t(), integer() | nil) :: {:ok, map()} | :none
  defexport(runner_next(resident_id, adapter, wait),
    do: RunnerService.next(resident_id, adapter, wait)
  )

  @doc "Starts a leased turn: its context, opened as the platform's turn opens (brain#156)."
  @spec runner_start(String.t(), String.t(), String.t()) :: {:ok, map()} | {:error, term()}
  defexport(runner_start(resident_id, ref, adapter),
    do: RunnerService.start(resident_id, ref, adapter)
  )

  @doc "What a leased turn is doing, said to the app (brain#156)."
  @spec runner_status(String.t(), String.t(), String.t(), String.t(), String.t() | nil) ::
          :ok | {:error, term()}
  defexport(runner_status(resident_id, ref, adapter, state, tool),
    do: RunnerService.status(resident_id, ref, adapter, state, tool)
  )

  @doc "Ends a leased turn with her words, captured into its conversation (brain#159)."
  @spec runner_complete(String.t(), String.t(), String.t(), map()) :: :ok | {:error, term()}
  defexport(runner_complete(resident_id, ref, adapter, done),
    do: RunnerService.complete(resident_id, ref, adapter, done)
  )

  @doc "A leased turn the runner could not run: what was done with it (brain#157, #158)."
  @spec runner_failed(String.t(), String.t(), String.t(), String.t(), DateTime.t() | nil) ::
          {:ok, String.t()} | {:error, term()}
  defexport(runner_failed(resident_id, ref, adapter, reason, reset_at),
    do: RunnerService.failed(resident_id, ref, adapter, reason, reset_at)
  )

  @doc "Her runner is alive (brain#158)."
  @spec runner_heartbeat(String.t(), String.t(), map()) :: {:ok, map()} | {:error, term()}
  defexport(runner_heartbeat(resident_id, adapter, beat),
    do: RunnerService.heartbeat(resident_id, adapter, beat)
  )

  @doc "The runner turn an MCP call belongs to (kumbukumbu#41, brain#155, #172): the one its run's MCP config pins, refused by name when its adapter does not hold it; else the one named, else its newest held; nil when it holds none."
  @spec runner_turn(String.t(), String.t(), String.t() | nil, String.t() | nil, String.t() | nil) ::
          {:ok, map()} | {:error, term()} | {:safe_word, String.t()} | nil
  defexport(runner_turn(resident_id, adapter, named, pinned, label \\ nil),
    do: RunnerService.turn_for(resident_id, adapter, named, pinned, label)
  )

  @doc "The first tools/list served for the selected runner lease (brain#216)."
  @spec runner_listing(String.t(), String.t(), String.t() | nil, String.t() | nil) ::
          {:ok, list()} | {:error, term()} | {:safe_word, String.t()} | nil
  defexport(runner_listing(resident_id, adapter, named, pinned),
    do: RunnerService.listing(resident_id, adapter, named, pinned)
  )

  @doc "Keeps a tool call her runner turn made through MCP, for its capture (brain#159)."
  @spec runner_tool_called(String.t(), String.t(), map()) :: :ok
  defexport(runner_tool_called(resident_id, ref, record),
    do: RunnerService.tool_called(resident_id, ref, record)
  )

  @doc "The plugin catalog with the resident's state and every proposal (brain#68)."
  @spec plugins(String.t()) :: map()
  defexport(plugins(resident_id), do: PluginConsent.list(resident_id))

  @doc "Proposes a change to a plugin: install, remove, on or off, with its why (brain#68)."
  @spec propose_plugin(String.t(), String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, pos_integer()} | {:error, term()}
  defexport(propose_plugin(resident_id, key, change, note, actor),
    do: PluginConsent.propose(resident_id, key, change, note, actor)
  )

  @doc "Answers a plugin proposal, agreed or declined, with a note (brain#68)."
  @spec answer_plugin(String.t(), pos_integer(), boolean(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(answer_plugin(resident_id, number, agree, note, actor),
    do: PluginConsent.answer(resident_id, number, agree, note, actor)
  )

  @doc "Switches an installable plugin off at once, either party's alone (brain#68, position #68)."
  @spec switch_plugin_off(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(switch_plugin_off(resident_id, key, note, actor),
    do: PluginConsent.switch_off(resident_id, key, note, actor)
  )

  @doc "Everything waiting on the witness's decision across the systems, oldest first (brain#65); it only shows."
  @spec needs_you(String.t()) :: [map()]
  defexport(needs_you(resident_id), do: NeedsYou.list(resident_id))

  @doc "Takes a house queue activity (sunna#80), its artifact's head read now for the pin guard."
  @spec queue_take(String.t(), pos_integer(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_take(household_id, task, act, actor),
    do: HouseQueue.take(household_id, task, act, actor)
  )

  @doc "Finishes a house queue activity, its artifact's head read now; `pin` defaults to it."
  @spec queue_finish(String.t(), pos_integer(), String.t(), map(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_finish(household_id, task, act, attrs, actor),
    do: HouseQueue.finish(household_id, task, act, attrs, actor)
  )

  @doc "Decides a house queue review on what the reviewer read, the head read now beside it."
  @spec queue_decide(String.t(), pos_integer(), String.t(), map(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_decide(household_id, task, act, attrs, actor),
    do: HouseQueue.decide(household_id, task, act, attrs, actor)
  )

  @doc "Fills a task's open slot with its citation; a pull request's base is read now and checked against the merge's reviews on the slot (sunna#161)."
  @spec queue_fill_slot(String.t(), pos_integer(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_fill_slot(household_id, task, slot, artifact, actor),
    do: HouseQueue.fill_slot(household_id, task, slot, artifact, actor)
  )

  @doc "Attaches a pull request to a merge's review (sunna#139), its head read now; one approved and waiting settles at once when it has merged."
  @spec queue_attach_pr(String.t(), pos_integer(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(queue_attach_pr(household_id, task, act, artifact, actor),
    do: HouseQueue.attach_pr(household_id, task, act, artifact, actor)
  )

  @doc "Registers the calling process as watching the resident's bell (brain#94): its list is computed once a burst of notices and broadcast on the `needs_you` topic as `{resident_id, entries}`."
  @spec watch_needs_you(String.t()) :: :ok
  defexport(watch_needs_you(resident_id), do: NeedsYou.Live.watch(resident_id))

  @doc "Everything waiting on the resident, oldest first (brain#76): the witness's proposals she has not answered, his unread letters, the files his lease holds her from; it only shows."
  @spec waiting_on_her(String.t()) :: [map()]
  defexport(waiting_on_her(resident_id), do: WaitingOnHer.list(resident_id))

  @doc "Stops the turn running in a session (brain#61): `by` is `:witness` (his Stop); `{:error, _}` when nothing runs."
  @spec stop(String.t(), String.t(), atom()) :: :ok | {:error, term()}
  defexport(stop(resident_id, session_key, by), do: Session.stop(resident_id, session_key, by))

  @doc "What a session is generating now (brain#114): the running turn's ref and those queued behind it."
  @spec working(String.t(), String.t()) :: %{running: String.t() | nil, queued: [String.t()]}
  defexport(working(resident_id, session_key), do: Session.working(resident_id, session_key))

  @doc "Runs one turn of a session: the witness's text in, the resident's reply captured and streamed."
  @spec turn(String.t(), String.t(), String.t(), Oneiroi.Actor.t(), keyword()) ::
          {:ok, map()} | {:error, term()}
  defexport(turn(resident_id, session_key, text, actor, opts \\ []),
    do: turn_admitted(resident_id, session_key, text, actor, opts)
  )

  # A forming resident speaks only in the witness's regression sessions
  # (agathos-daimon#46); woken, the witness's own turns reach them.
  defp turn_admitted(resident_id, session_key, text, actor, opts) do
    with :ok <- admitted(resident_id, session_key, actor),
         do: Session.turn(resident_id, session_key, text, actor, opts)
  end

  # Whether a turn may run (agathos-daimon#46), by the chat's queue or
  # straight: open, anyone the route admits; woken but not yet agreed,
  # the witness alone; forming, the witness in a regression session alone.
  defp admitted(resident_id, session_key, actor) do
    case {AgathosDaimon.admission(resident_id), actor} do
      {:open, _actor} ->
        :ok

      {:witness_only, %{kind: :witness}} ->
        :ok

      {:forming, %{kind: :witness}} ->
        if Kumbukumbu.session_kind(resident_id, session_key) == "regression",
          do: :ok,
          else: {:error, Error.new(:brain_resident_guarded, :brain_turn_forming)}

      {admission, _actor} ->
        {:error, Error.new(:brain_resident_guarded, :brain_turn_guarded, admission: admission)}
    end
  end

  @doc "Wakes the resident in a session with the core's note (spec §6.7, §8): a turn answered under the purpose given, the note captured as a system message ahead of the reply."
  @spec wake(String.t(), String.t(), String.t(), atom()) :: {:ok, map()} | {:error, term()}
  @impl Oneiroi.Sunna.Wake
  defexport(wake(resident_id, session_key, note, purpose),
    do: wake_admitted(resident_id, session_key, note, purpose, [])
  )

  @doc "A wake whose answer reaches an audience past the dyad (kumbukumbu#81): her context assembled for it; `late` settles an answer that outlasts the wait (brain#166)."
  @impl Oneiroi.Sunna.Wake
  defexport(wake_for(resident_id, session_key, note, purpose, opts),
    do:
      wake_admitted(
        resident_id,
        session_key,
        note,
        purpose,
        Keyword.take(opts, [
          :audience,
          :sealed,
          :late,
          :answer_by,
          :surface_kind,
          :surface_additions,
          :wake_refs,
          :recall
        ])
      )
  )

  # Every wake the platform makes passes here (agathos-daimon#46): a
  # resident formed through the creation flow is woken by nothing but
  # the witness's own words until their first agreement is in force.
  defp wake_admitted(resident_id, session_key, note, purpose, opts) do
    case AgathosDaimon.admission(resident_id) do
      :open ->
        Session.wake(resident_id, session_key, note, purpose, opts)

      admission ->
        {:error, Error.new(:brain_resident_guarded, :brain_wake_guarded, admission: admission)}
    end
  end

  @impl Oneiroi.Sunna.Wake
  @doc "A promote-to-house activity done by the platform, no turn (sunna#104): her document at its approved revision."
  defexport(promote_activity(resident_id, household_id, task, act),
    do: HouseQueue.promote_activity(resident_id, household_id, task, act)
  )

  @impl Oneiroi.Sunna.Wake
  @doc "The one decision on a promote-to-house step on a house copy (sunna#214): skip, refresh or block, as its holder."
  defexport(promote_decision(resident_id, household_id, task, act),
    do: HouseCopy.decide(resident_id, household_id, task, act)
  )

  @impl Oneiroi.Sunna.Wake
  @doc "The refresh sunna#214 decided: her file promoted at the draft head, done only when the copy then holds it."
  defexport(promote_refresh(resident_id, household_id, task, act, refresh),
    do: HouseQueue.refresh_copy(resident_id, household_id, task, act, refresh)
  )

  @impl Oneiroi.Sunna.Wake
  @doc "One part of a check-in's note (sunna#28), read from records now; nil for a key the brain does not read."
  defexport(checkin_part(resident_id, key),
    do: Checkin.part(resident_id, key, &Tools.receipt_action/2)
  )

  @impl Oneiroi.Sunna.Wake
  @doc "Whether a digest is asked and not yet compiled or failed (sunna#61): the check-in that asked it waits on it."
  defexport(digest_pending?(resident_id), do: Checkin.digest_pending?(resident_id))

  @impl Oneiroi.Sunna.Wake
  @doc "The note for a pass of the memory backfill (sunna#59, brain#96): scenes, domains or people for a past day, from its transcripts' shape and scene rows; :skip when the day gives it nothing."
  defexport(backfill_note(resident_id, pass, day, n, lists),
    do: BackfillNotes.note(resident_id, pass, day, n, lists)
  )

  @doc "Whether each citation named to the house queue is a file that exists (sunna#95): `:ok` or the refusal, naming what was meant."
  @spec queue_document_check(String.t(), [String.t()]) :: :ok | {:error, term()}
  defexport(queue_document_check(household_id, citations),
    do: QueueDocs.check_all(household_id, citations)
  )

  @doc "The citations a task opening names (sunna#95): its slots', links' and given layers' artifacts."
  @spec queue_document_citations(map()) :: [String.t()]
  defexport(queue_document_citations(attrs), do: QueueDocs.of_opening(attrs))

  @doc "A refused document in words, naming what was meant when the house holds it (sunna#95)."
  @spec queue_document_said(Oneiroi.Error.t()) :: String.t()
  defexport(queue_document_said(error), do: QueueDocs.said(error))

  @impl Oneiroi.Sunna.Wake
  @doc "The conversations of a past day the backfill's domains pass has not yet named (sunna#89)."
  defexport(backfill_left(resident_id, day), do: BackfillNotes.left(resident_id, day))

  @impl Oneiroi.Sunna.Wake
  @doc "The labels a record her turn wrote carries (kumbukumbu#112, #134): its turn's domain, its citations and its feedback; a letter wake's reply is written with them."
  defexport(written_labels(resident_id, session_key, turn_ref, text),
    do: LabelPropagation.written(resident_id, session_key, turn_ref, text)
  )

  @impl Oneiroi.Sunna.Wake
  @doc "The backfill's labels pass over a range of past days (kumbukumbu#101): its records labelled again from their turns and their citations, deterministically; `{:ok, changed}`."
  defexport(backfill_labels(resident_id, from_day, to_day),
    do: LabelPropagation.run(resident_id, from_day, to_day)
  )

  @impl Oneiroi.Sunna.Wake
  @doc "The note for a night pass after the scene pass (sunna#57, brain#91): the people or behaviour pass, from the day's scene rows; :skip when the day gives it nothing."
  defexport(night_pass_note(resident_id, pass, day, n),
    do: NightPasses.note(resident_id, pass, day, n)
  )

  @doc "Answers a regression trial (spec §6.4, eunomia#10): the prompt as a turn in a fresh session, with the resident's memory and every tool, the reads real and the writes answered and never recorded; nothing captured, billed under regression. The reply comes back with the trace of the loop's tool calls, for the witness's card alone (eunomia#31)."
  @spec trial(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, Oneiroi.Nisaba.Provider.Result.t(), [Oneiroi.Eunomia.Trial.step()]}
          | {:error, term()}
  @impl Oneiroi.Eunomia.Trial
  defexport(trial(resident_id, model, prompt, actor),
    do: Turn.trial(resident_id, model, prompt, actor)
  )

  @doc "A succession's screening run (janus#12, brain#122): a regression trial's turn on the fork copy, billed under `succession`."
  @spec succession_trial(String.t(), String.t(), String.t(), Oneiroi.Actor.t(), keyword()) ::
          {:ok, Oneiroi.Nisaba.Provider.Result.t(), list()} | {:error, term()}
  @impl Oneiroi.Janus.BrainPort
  defexport(succession_trial(resident_id, model, prompt, actor, opts),
    do:
      Turn.trial(
        resident_id,
        model,
        prompt,
        actor,
        Keyword.merge(
          [purpose: :succession, surface_kind: :succession],
          Keyword.take(opts, [:ledger, :c0, :surface_kind])
        )
      )
  )

  @doc "A pull request of the platform's own repository's head commit (sunna#110): `{:ok, sha}`, `:other` for another repository."
  @spec pr_head(String.t(), term()) :: {:ok, String.t()} | :other | {:error, term()}
  defexport(pr_head(repo, number), do: Pulls.head(repo, number))

  @doc "The commit that last changed a house or member resident's document, as a review's decision reads it (sunna#98, #112); nil when it cannot be read."
  @spec queue_head(String.t(), String.t()) :: String.t() | nil
  defexport(queue_head(household_id, citation),
    do: QueueHeads.head(household_id, citation)
  )

  @doc "Her own chat model, her pin or the brain's default: a succession's baseline runs on it (brain#122)."
  @spec succession_model(String.t()) :: String.t() | nil
  @impl Oneiroi.Janus.BrainPort
  defexport(succession_model(resident_id),
    do:
      case Oneiroi.AgathosDaimon.fetch(resident_id) do
        {:ok, row} -> Turn.model_for(row)
        :error -> nil
      end
  )

  @doc "Wakes a resident in her main conversation with a succession's note (brain#122): a turn billed under `succession`."
  @spec succession_wake(String.t(), String.t()) :: {:ok, map()} | {:error, term()}
  @impl Oneiroi.Janus.BrainPort
  defexport(succession_wake(resident_id, note),
    do: SuccessionWake.wake(resident_id, note)
  )

  @doc "Wakes a resident in a thread of its own with a succession's note (brain#122): the encounter's, each side's (janus#19)."
  @spec succession_wake(String.t(), String.t(), String.t()) :: {:ok, map()} | {:error, term()}
  @impl Oneiroi.Janus.BrainPort
  defexport(succession_wake(resident_id, note, session),
    do: SuccessionWake.wake(resident_id, note, session)
  )

  @doc "A succession's wake with `late:`, its caller's settle for an answer that outlasts the wait (brain#166); in her main conversation when `session` is nil."
  @spec succession_wake(String.t(), String.t(), String.t() | nil, keyword()) ::
          {:ok, map()} | {:error, term()}
  @impl Oneiroi.Janus.BrainPort
  defexport(succession_wake(resident_id, note, session, opts),
    do: SuccessionWake.wake(resident_id, note, session, opts)
  )

  @doc "Whether a turn runs or waits in a session now (sunna#193): a work turn's next waits for one that outlasted its wait."
  @spec session_working?(String.t(), String.t()) :: boolean()
  @impl Oneiroi.Sunna.Wake
  defexport(session_working?(resident_id, session_key),
    do:
      case Session.working(resident_id, session_key) do
        %{running: nil, queued: []} -> false
        _working -> true
      end
  )

  @doc "Whether a turn runs or waits in a session now (janus#125): a succession's wake that outlasted its wait runs on."
  @spec succession_working?(String.t(), String.t()) :: boolean()
  @impl Oneiroi.Janus.BrainPort
  defexport(succession_working?(resident_id, session),
    do:
      case Session.working(resident_id, session) do
        %{running: nil, queued: []} -> false
        _working -> true
      end
  )

  @doc "The witness's preview of the next turn of a session (brain#41): the turn's own assembly as a dry run, every section in order with its tokens and reason and its words only where the witness already reads them elsewhere; nothing recorded, nothing billed, no model called."
  @spec preview(String.t(), String.t(), String.t(), Oneiroi.Actor.t(), keyword()) ::
          {:ok, map()} | {:error, term()}
  defexport(preview(resident_id, session_key, text, actor, opts \\ []),
    do: Preview.preview(resident_id, session_key, text, actor, opts)
  )

  @doc "An adapter's session prefix (spec §8, brain#42): the prompt, the identity files and the contract, by the function the turn's assembly opens with, in parts the runtime can take; records nothing."
  @spec adapter_prefix(String.t(), Oneiroi.Brain.Turn.Adapter.opts()) ::
          {:ok, map()} | {:error, term()}
  defexport(adapter_prefix(resident_id, opts), do: Adapter.prefix(resident_id, opts))

  @doc "Starts an adapter's turn with the witness's words and returns its per-turn context (spec §8, brain#42), recording `ContextAssembled` with what it hands over."
  @spec adapter_turn(
          String.t(),
          String.t(),
          String.t(),
          Oneiroi.Actor.t(),
          Oneiroi.Brain.Turn.Adapter.opts()
        ) ::
          {:ok, map()} | {:error, term()}
  defexport(adapter_turn(resident_id, session_key, text, actor, opts),
    do: Adapter.turn(resident_id, session_key, text, actor, opts)
  )

  @doc "Drafts an identity file from the witness's prompt under the drafting purpose; returned, not written."
  @spec draft(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(draft(resident_id, file, prompt, actor),
    do: Creation.draft(resident_id, file, prompt, actor)
  )

  @doc "The generator (agathos-daimon#39): a draft of every gift's file from the witness's prompt, under drafting; returned, not written."
  @spec generate_gifts(String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(generate_gifts(resident_id, prompt, actor),
    do: Creation.generate(resident_id, prompt, actor)
  )

  @doc "Suggested trials (agathos-daimon#42): drafted from her files written so far and the witness's `note`, returned, never kept."
  @spec suggest_trials(String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(suggest_trials(resident_id, note, actor),
    do: Creation.suggest_trials(resident_id, note, actor)
  )

  @doc "Get a read (agathos-daimon#40): notes on one gift's draft against its guidance, under drafting, recorded beside the seeds."
  @spec read_gift(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(read_gift(resident_id, file, content, actor),
    do: Creation.read(resident_id, file, content, actor)
  )

  @doc "The reacts' vocabulary, `[{emoji, meaning}]`, from REACTIONS.md or the seed (kumbukumbu#56, brain#73)."
  @spec react_vocabulary(String.t()) :: [{String.t(), String.t()}]
  defexport(react_vocabulary(resident_id), do: Reactions.vocabulary(resident_id))

  @doc "Writes the reacts' vocabulary as REACTIONS.md, either party (brain#73)."
  @spec set_react_vocabulary(String.t(), [{String.t(), String.t()}], Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(set_react_vocabulary(resident_id, pairs, actor),
    do: Reactions.set_vocabulary(resident_id, pairs, actor)
  )

  @doc """
  A code citation's file (seshat#146, #147, `Oneiroi.Seshat.Citations.Code`): its
  words at a commit of the platform's own repository, or on its default
  branch when `ref` is nil, read through the pull requests' port with
  the witness's GitHub read token (gaia#24) when he has one.
  """
  @impl Oneiroi.Seshat.Citations.Code
  @spec code_file(String.t() | nil, String.t(), String.t(), String.t() | nil) ::
          {:ok, binary()} | :absent | :unreachable_commit | :unreachable_repository
  defexport(code_file(account_id, repo, path, ref),
    do: Pulls.file_at(repo, path, ref, account_id && Oneiroi.Gaia.github_token_for(account_id))
  )

  @doc "The head commit of the platform repository's default branch (seshat#171, `Oneiroi.Seshat.Citations.Code`)."
  @impl Oneiroi.Seshat.Citations.Code
  @spec code_head(String.t() | nil, String.t()) :: {:ok, String.t()} | :unreachable_repository
  defexport(code_head(account_id, repo),
    do: Pulls.default_head(repo, account_id && Oneiroi.Gaia.github_token_for(account_id))
  )

  @doc "Whether a repository is the one the pull requests' port reads (`BRAIN_PULLS_REPO`, seshat#147)."
  @impl Oneiroi.Seshat.Citations.Code
  @spec code_repo?(String.t()) :: boolean()
  defexport(code_repo?(repo),
    do: String.downcase(to_string(repo)) == String.downcase(Pulls.own_repo())
  )

  @doc "The repository the legacy `github:pr/<n>` names (`BRAIN_PULLS_REPO`): the code port's, for the citations' canonical form (sunna#212, seshat#148)."
  @impl Oneiroi.Seshat.Citations.Code
  @spec pulls_repo() :: String.t() | nil
  defexport(pulls_repo(), do: Pulls.own_repo())

  @doc "Reports after web authorization, subject to the current agreement on each read (brain#214)."
  @spec tool_use({:witness | :household, String.t()} | :platform) :: [map()] | nil
  defexport tool_use(audience) do
    case audience do
      {:witness, id} -> ToolUse.witness(id)
      {:household, account} -> ToolUse.household(account)
      :platform -> ToolUse.platform()
    end
  end
end

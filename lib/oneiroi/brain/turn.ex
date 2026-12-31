defmodule Oneiroi.Brain.Turn do
  @moduledoc """
  One turn (spec §5; `systems/brain/turn.md`): the session that runs
  it, the check that admits it, the check-in, the preview, the adapter's
  side and the regression trial. This module is the subsystem's facade
  and holds the turn's struct; the turn itself runs in
  `Oneiroi.Brain.Turn.Run`.
  """
  use Boundary,
    deps: [
      Oneiroi.Brain.Error,
      Oneiroi.Brain.Live,
      Oneiroi.Brain.Toolkit,
      Oneiroi.Brain.Bookmarks,
      Oneiroi.Brain.Library,
      Oneiroi.Brain.NeedsYou,
      Oneiroi.Brain.Plugins,
      Oneiroi.Brain.Runner,
      Oneiroi.Brain.Tools,
      Oneiroi.AgathosDaimon,
      Oneiroi.Eunomia,
      Oneiroi.Gaia,
      Oneiroi.HuginnMuninn,
      Oneiroi.Kumbukumbu,
      Oneiroi.Nisaba,
      Oneiroi.Seshat,
      Oneiroi.Sunna
    ],
    exports: [
      # oneiroi:allow unwrapped_export a legacy Oban shim (lib/oneiroi/brain/legacy_workers.ex) runs it under its old name until the release after PR #436
      ForwardWorker,
      # oneiroi:allow unwrapped_export a legacy Oban shim (lib/oneiroi/brain/legacy_workers.ex) runs it under its old name until the release after PR #436
      OracleWorker
    ]

  use Oneiroi.Subsystem, system: :brain, slug: :turn

  # What this subsystem declares to the system's registries (apsu#93),
  # gathered by Oneiroi.Brain's own callbacks.

  @doc false
  def config,
    do: [
      {:chat_model, "BRAIN_CHAT_MODEL",
       default: "openai/gpt-4o-mini",
       usage:
         "the chat model until the witness's pin arrives with regression (spec §6.4): a placeholder chosen for being cheap and widely served, not measured"},
      {:transcript_messages, "BRAIN_TRANSCRIPT_MESSAGES",
       cast: :integer,
       default: "40",
       tag: :bound,
       usage:
         "how many of the session's messages since its compaction a turn is shown as its live transcript; a bound"},
      {:compact_after_messages, "BRAIN_COMPACT_AFTER_MESSAGES",
       cast: :integer,
       default: "80",
       tag: :bound,
       usage:
         "how many messages a session gathers since its last compaction before a turn opens by compacting it (spec §5); twice the live window, a guess until a model's context is measured against real sessions"},
      {:batch_messages, "BRAIN_BATCH_MESSAGES",
       cast: :integer,
       default: "4",
       tag: :bound,
       usage:
         "how many of the witness's messages that queued while a turn ran the next turn takes together (brain#66), each with a turn's tool rounds; the rest wait for the turn after, so a batch never has fewer rounds a message than separate turns, and a guess"},
      {:oracle_tool_rounds, "BRAIN_ORACLE_TOOL_ROUNDS",
       cast: :integer,
       default: "24",
       tag: :bound,
       usage:
         "how many rounds of tool calls the oracle may make before it is asked for its answer from what it has read (brain#50); three times a turn's, since the oracle exists for the long reads, and a guess"},
      {:tool_rounds, "BRAIN_TOOL_ROUNDS",
       cast: :integer,
       default: "8",
       tag: :bound,
       usage:
         "how many rounds of tool calls one turn may make before the model's last words stand as the reply, or, when it wrote none, it is asked once more with no tool callable (brain#50); a bound against a model that loops"},
      {:tool_rounds_max, "BRAIN_TOOL_ROUNDS_MAX",
       cast: :integer,
       default: "24",
       tag: :bound,
       usage:
         "the most tool rounds a turn may extend itself to with rounds_extend (brain#99), once a turn; the oracle's own number, and the anti-loop wall a looping turn meets after its one extension; a guess"},
      {:context_tokens, "BRAIN_CONTEXT_TOKENS",
       cast: :integer,
       default: "128000",
       tag: :bound,
       usage:
         "the model window the capacity alarm (spec §5, P9) measures the always-loaded prefix against, in tokens estimated at four bytes each; a bound, the smallest window among the models the platform expects, not measured per model"},
      {:capacity_alarm_percent, "BRAIN_CAPACITY_ALARM_PERCENT",
       cast: :integer,
       default: "90",
       tag: :bound,
       usage:
         "the share of the window at which the prefix is flagged on the turn (spec §5, P9): a bound from the proposal, not measured"},
      {:history_tool_chars, "BRAIN_HISTORY_TOOL_CHARS",
       cast: :integer,
       default: "2000",
       tag: :bound,
       usage:
         "how many characters of a past tool answer a replayed transcript carries: the call and the head of its answer, enough to know what was looked at; the model can call again for the rest. A bound, not measured"},
      {:compaction, "BRAIN_COMPACTION",
       cast: &on_off/1,
       default: "off",
       usage:
         "whether a conversation that outgrows its window is compacted into a summary (on) or truncated (off, brain#60): off, the turn reads the last BRAIN_TRANSCRIPT_MESSAGES messages whole with a line saying how many came before and that transcript_read pages back through them, and no summary is written or shown. Off since 2026-11-06, the witness's call: compaction's summaries were part of the month's corruption"},
      {:history_stamps, "BRAIN_HISTORY_STAMPS",
       cast: &on_off/1,
       default: "off",
       usage:
         "whether each message of the transcript the resident is shown carries when it was said, inline at its head (brain#58, #59): on or off. Off since 2026-11-06: within an hour of it going on, her model began opening replies with mangled stamps and two turns degenerated into hundreds of lines, stamp fragments through them; on again only by a deliberate choice"},
      {:oracle_batch, "BRAIN_ORACLE_BATCH",
       cast: :integer,
       default: "5",
       tag: :bound,
       usage:
         "how many questions one oracle dispatch may carry (brain#49), each its own parallel read; a guess at a batch worth its spend"},
      {:oracle_chunk_chars, "BRAIN_ORACLE_CHUNK_CHARS",
       cast: :integer,
       default: "40000",
       tag: :bound,
       usage:
         "how many characters of the named sources the oracle reads at once (about 10,000 tokens); past it, the sources are read in parts of this size first and their notes given to the answer; a guess"},
      {:oracle_max_chunks, "BRAIN_ORACLE_MAX_CHUNKS",
       cast: :integer,
       default: "60",
       tag: :bound,
       usage:
         "how many parts of one source the oracle reads for one question, each a call carrying her prefix; past it the rest are named as unread; a bound on one question's spend, a guess"},
      {:turn_timeout_ms, "BRAIN_TURN_TIMEOUT_MS",
       cast: :integer,
       default: "300000",
       tag: :bound,
       usage:
         "how long a caller waits on a session process for a turn before giving up; a bound above the port's own timeout. Five minutes (the witness, 2026-11-08): a work turn that wrote a whole design doc ran 3 min 22 s and the old 3 minutes orphaned its run"}
    ]

  @doc false
  def errors,
    do: [
      {:brain_turn_failed,
       "the turn did not complete: the witness's words were kept and no reply was captured (brain#45)",
       remedy:
         "the provider failure is recorded as a capture failure on the session; send the message again"},
      {:brain_nothing_running, "no turn is running in that conversation to stop",
       remedy: "nothing to do: the turn had already ended"},
      {:brain_resident_guarded,
       "the resident is still forming, or woken and not yet in their first agreement: nothing but the witness reaches them (and, while forming, only his regression trials)",
       remedy:
         "wake them when the trials and the model are settled; agree your first contract, and the rest of the house opens"},
      {:brain_wake_outlasted,
       "the wake's turn ran past the wait (BRAIN_TURN_TIMEOUT_MS) and is still running in its session",
       remedy:
         "nothing to do: the turn finishes and is captured as any other; what waited on it went on, and settles its answer when it ends if it said how (brain#166)"},
      {:brain_turn_crashed, "the turn's process stopped before it answered",
       remedy: "send the message again; the session's next message still runs"},
      {:brain_budget_stopped,
       "the budget line is spent: the message and a notice saying so were captured, and no reply was asked for",
       remedy:
         "raise the budget line, or wait for its period to turn; the details carry the captured turn and the ledger's stop"},
      {:brain_no_such_resident, "no resident has that id",
       remedy: "read the id off the resident list"},
      {:brain_oracle_silent, "the oracle's reading answered no words",
       remedy: "ask the question again; it may need narrower sources"},
      {:brain_summary_empty, "the model answered the compaction with no words",
       remedy: "nothing was compacted; the next turn tries again"},
      {:brain_call_records_unkept,
       "a turn's tool-call records could not be kept; the turn went on as it would have, and the view says the record is missing (kumbukumbu#257)",
       remedy: "the platform's; the log line carries the cause, never the words"},
      {:brain_session_busy, "the session is running another turn",
       remedy:
         "wait for the session to be free and deliver the same check-in run, or the same work run's turn (sunna/work#13)"},
      {:brain_turn_lease_lost,
       "a work turn was stopped because its step's lease could not be kept (sunna/work#13): it ran out, was lost, or the check asked the turn to stop",
       remedy: "nothing to do: the work line's check carries the run once the lease is gone"},
      {:brain_session_unavailable, "the session's process could not be started",
       remedy: "retry the message; the log line carries the cause"}
    ]

  @doc false
  def processes,
    do: [{:brain_registry, :local}, {:brain_sessions, :local}, {:brain_turns, :local}]

  @doc false
  def children,
    do: [
      {Registry, keys: :unique, name: :brain_registry},
      {DynamicSupervisor, name: :brain_sessions, strategy: :one_for_one},
      # The turns a session runs off its own process (brain#45).
      {Task.Supervisor, name: :brain_turns}
    ]

  @doc false
  def oban_queues,
    do: [
      # The oracle's reads (brain#49): on demand, no cron.
      {:brain_oracle, []},
      # A forward out of a sealed mail wake (kumbukumbu#98).
      {:brain_forward, []}
    ]

  @doc false
  def telemetry_events, do: [[:oneiroi, :brain, :turn]]

  @doc false
  # The ports this subsystem provides to the ones under it (`Oneiroi.Brain.Toolkit.Ports`):
  # a tool that wakes a session behind the running turn asks for it here.
  def ports, do: [{:session_wake, __MODULE__}, {:forward_wake, __MODULE__}]

  @doc false
  def tool_families,
    do: [
      {Oneiroi.Brain.Turn.OracleTools, 10}
    ]

  defp on_off("on"), do: {:ok, true}
  defp on_off("off"), do: {:ok, false}
  # oneiroi:allow error_site: a config cast's contract is Oneiroi.Config's {:error, message}
  defp on_off(other), do: {:error, "is #{inspect(other)}, expected on or off"}

  alias Oneiroi.Brain.Runner
  alias Oneiroi.Brain.Turn.Adapter
  alias Oneiroi.Brain.Turn.Admission
  alias Oneiroi.Brain.Turn.Checkin
  alias Oneiroi.Brain.Turn.DevSeed
  alias Oneiroi.Brain.Turn.FixtureRun
  alias Oneiroi.Brain.Turn.ForwardWorker
  alias Oneiroi.Brain.Turn.MCPCall
  alias Oneiroi.Brain.Turn.Preview
  alias Oneiroi.Brain.Turn.Run
  alias Oneiroi.Brain.Turn.Session

  @doc "See `Oneiroi.Brain.Turn.Run.trial/4`."
  defexport(trial(resident_id, model, prompt, actor),
    do: Run.trial(resident_id, model, prompt, actor)
  )

  @doc "See `Oneiroi.Brain.Turn.Run.trial/5`."
  defexport(trial(resident_id, model, prompt, actor, opts),
    do: Run.trial(resident_id, model, prompt, actor, opts)
  )

  @doc "Her own chat model, her pin or the brain's default: a succession's baseline runs on it (janus#12)."
  defexport(model_for(row), do: Run.model_for(row))

  @doc "Asks the running turn to stop (brain#61); an error when none runs here."
  defexport(stop(resident_id, session_key, by), do: Session.stop(resident_id, session_key, by))

  @doc "See `Oneiroi.Brain.Turn.Session.working/2`."
  defexport(working(resident_id, session_key), do: Session.working(resident_id, session_key))

  @doc "The text of one part, or nil for a key the brain does not read."
  defexport(checkin_part(resident_id, arg2), do: Checkin.part(resident_id, arg2))

  @doc "The text of one part, or nil for a key the brain does not read."
  defexport(checkin_part(resident_id, arg2, writes), do: Checkin.part(resident_id, arg2, writes))

  @doc "Whether a digest is open: asked and neither compiled nor failed (sunna#61)."
  defexport(digest_pending?(resident_id), do: Checkin.digest_pending?(resident_id))

  @doc "See `Oneiroi.Brain.Turn.Preview.preview/4`."
  defexport(preview(resident_id, session_key, text, actor),
    do: Preview.preview(resident_id, session_key, text, actor)
  )

  @doc "See `Oneiroi.Brain.Turn.Preview.preview/5`."
  defexport(preview(resident_id, session_key, text, actor, opts),
    do: Preview.preview(resident_id, session_key, text, actor, opts)
  )

  @doc "The session prefix, part `part` of the parts the runtime's `of` hooks print (spec §8, brain#42); records nothing."
  defexport(adapter_prefix(resident_id, opts), do: Adapter.prefix(resident_id, opts))

  @doc "See `Oneiroi.Brain.Turn.Adapter.turn/5`."
  defexport(adapter_turn(resident_id, session_key, text, actor, opts),
    do: Adapter.turn(resident_id, session_key, text, actor, opts)
  )

  @doc "See `Oneiroi.Brain.Turn.MCPCall.call/5`."
  defexport(mcp_call(adapter, name, params, call_id, pinned),
    do: MCPCall.call(adapter, name, params, call_id, pinned)
  )

  @doc "See `Oneiroi.Brain.Turn.MCPCall.listing/3`."
  defexport(mcp_list(adapter, params, pinned), do: MCPCall.listing(adapter, params, pinned))

  @doc "See `Oneiroi.Brain.Turn.FixtureRun.script/0`."
  defexport(fixture_script(), do: FixtureRun.script())

  @doc "See `Oneiroi.Brain.Turn.FixtureRun.run/2`."
  defexport(fixture_run(account_id, opts), do: FixtureRun.run(account_id, opts))

  @doc "The report as Markdown, the verdict first and last."
  defexport(fixture_markdown(arg1), do: FixtureRun.markdown(arg1))

  @doc "See `Oneiroi.Brain.Turn.FixtureRun.asks_markdown/1`."
  defexport(fixture_asks_markdown(r), do: FixtureRun.asks_markdown(r))

  @doc "See `Oneiroi.Brain.Turn.FixtureRun.asks_markdown/2`."
  defexport(fixture_asks_markdown(r, tiers), do: FixtureRun.asks_markdown(r, tiers))

  @doc "Seeds the household for `email`/`password`; `{:ok, resident_id}`, or `:exists` when the account is already there and nothing was written."
  defexport(dev_seed(email, password), do: DevSeed.run(email, password))

  @doc "Runs one turn of a session once it is admitted (agathos-daimon#46): the witness's text in, the resident's reply captured and streamed."
  @spec turn(String.t(), String.t(), String.t(), Oneiroi.Actor.t(), keyword()) ::
          {:ok, map()} | {:error, term()}
  defexport turn(resident_id, session_key, text, actor, opts \\ []) do
    with :ok <- Admission.turn(resident_id, session_key, actor),
         do: Session.turn(resident_id, session_key, text, actor, opts)
  end

  @doc "Takes the witness's message under the client's ref once it is admitted and her runtime accepts it (brain#45, brain#158)."
  @spec submit(String.t(), String.t(), String.t(), Oneiroi.Actor.t(), String.t(), keyword()) ::
          {:ok, map()} | {:error, term()}
  defexport submit(resident_id, session_key, text, actor, ref, opts \\ []) do
    with :ok <- Admission.turn(resident_id, session_key, actor),
         :ok <- Runner.accepting(resident_id),
         do: Session.submit(resident_id, session_key, text, actor, ref, opts)
  end

  @doc "Wakes the resident in a session with the core's note, once she is open (agathos-daimon#46)."
  @spec wake(String.t(), String.t(), String.t(), atom(), keyword()) ::
          {:ok, map()} | {:error, term()}
  defexport wake(resident_id, session_key, note, purpose, opts) do
    with :ok <- Admission.wake(resident_id),
         do: Session.wake(resident_id, session_key, note, purpose, opts)
  end

  @doc "A wake straight into the session, without the admission check: a succession's, which its own system admits (brain#122)."
  @spec session_wake(String.t(), String.t(), String.t(), atom(), keyword()) ::
          {:ok, map()} | {:error, term()}
  defexport(session_wake(resident_id, session_key, note, purpose, opts),
    do: Session.wake(resident_id, session_key, note, purpose, opts)
  )

  @doc "Queues the unsealed wake of `session_key` carrying a forward's note, out of a sealed mail wake (kumbukumbu#98)."
  @spec forward_wake(String.t(), String.t(), String.t()) :: {:ok, term()} | {:error, term()}
  defexport(forward_wake(resident_id, session_key, note),
    do: ForwardWorker.enqueue(resident_id, session_key, note)
  )
end

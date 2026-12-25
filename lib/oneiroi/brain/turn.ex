defmodule Oneiroi.Brain.Turn do
  @moduledoc """
  One turn (spec §5): compact if the session has outgrown its window,
  assemble the context, call the model through the ledger's port with
  the resident's tools and the reply streamed as it arrives, run the
  tool calls against the core, capture the turn, record what it drew on.

  The context is the brain's prompt file with the resident's name, the
  bookmark index under its budget (kumbukumbu#20), the
  compaction summary when there is one, and the live transcript since
  it; the identity files and the behaviours join it in the slices that
  build them, each as another recorded injection. Token counts on the
  injections are estimated at four bytes a token and the reason says so.

  A turn opens with the witness's words or with a note of the core's: a
  wake (spec §6.7, §8) is the same turn with a system message in the
  witness's place, answered under the purpose the caller names, so a
  check-in's answer bills as chat and free time as free time.

  Three endings. A reply, refusal included, is captured as an ordinary
  turn, with each tool call the model made captured as a `tool` message
  before it. A budget stop captures the witness's message and an honest
  notice as a system message, which is how both parties see it in the
  same place. A provider failure captures nothing and records a capture
  failure the witness can mark lost.

  A regression trial (`trial/4`, eunomia#10) is the same turn in a fresh
  session that nobody opened: the same assembly, memory retrieval
  included, and the same tool loop, with the reads real and every tool
  that would change anything answered as on success and recorded nowhere
  (`Oneiroi.Brain.Tools.trial/3`). It is never captured, records no
  context, broadcasts nothing, compacts nothing and carries no notice,
  and every call it makes, embeddings included, bills under `regression`.
  """
  use Boundary,
    deps: [
      Oneiroi.Brain.Error,
      Oneiroi.Brain.Live,
      Oneiroi.Brain.Toolkit,
      Oneiroi.Brain,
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
      Adapter,
      Checkin,
      Compaction,
      DevSeed,
      FixtureRun,
      ForwardWorker,
      OracleWorker,
      Preview,
      Session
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
       remedy: "wait for the session to be free and deliver the same check-in run"},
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
  def tool_families,
    do: [
      {Oneiroi.Brain.Turn.OracleTools, 10}
    ]

  defp on_off("on"), do: {:ok, true}
  defp on_off("off"), do: {:ok, false}
  # oneiroi:allow error_site: a config cast's contract is Oneiroi.Config's {:error, message}
  defp on_off(other), do: {:error, "is #{inspect(other)}, expected on or off"}

  # The rows that fingerprint a turn's input rather than name something
  # it drew on (kumbukumbu#120): never counted as drawn on.
  @fingerprints ["withheld", "context"]

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Error
  alias Oneiroi.Brain.Library.Reactions
  alias Oneiroi.Brain.Live
  alias Oneiroi.Brain.NeedsYou.WaitingOnHer
  alias Oneiroi.Brain.Plugins
  alias Oneiroi.Brain.Plugins.Plugin
  alias Oneiroi.Brain.Runner
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Brain.Tools.Surface
  alias Oneiroi.Brain.Tools.SurfaceKind
  alias Oneiroi.Brain.Turn.Assembly
  alias Oneiroi.Brain.Turn.CallRecords
  alias Oneiroi.Brain.Turn.Capture
  alias Oneiroi.Brain.Turn.Compaction
  alias Oneiroi.Brain.Turn.Loop
  alias Oneiroi.Brain.Turn.Notices
  alias Oneiroi.Brain.Turn.Presentations
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat.Library.NounBook

  require Logger

  # The summary is machine-state (spec §5, P1 and P24): the header marks
  # it as the machinery's in the context itself, so the resident reads it
  # as a record and never as its own words.
  # The turn as it runs (brain#140): one struct where it was a map of
  # optional keys, and one `mode` where five flags said what kind of
  # turn it was. `:chat` is a conversation's turn; `:housekeeping` a
  # night pass's (brain#91), offered the tools every turn is (brain#176);
  # `:trial` a regression trial's (eunomia#10), its writes answered and
  # never run; `:oracle`
  # the oracle's (brain#49), reading and never writing; `:preview` the
  # witness's dry run (brain#41), assembled and never sent. `guarded?`
  # is apart from the mode: a resident not yet agreed (agathos-daimon#46)
  # has chat and housekeeping turns both.
  # Reach evidence has independent build and action lifetimes within a turn.
  # credo:disable-for-next-line Credo.Check.Warning.StructFieldAmount
  defstruct [
    :resident_id,
    :session_key,
    :turn_ref,
    :started_at,
    :model,
    :resident,
    :purpose,
    :audience,
    :sealed,
    :opening,
    # What its recall reads (kumbukumbu#249): nil, the opening's words
    # whole; `:none`, nothing; or the text a platform-written opening
    # names as its own.
    :recall,
    :slug,
    :payer,
    :ledger,
    :c0,
    :extended_to,
    :common_us,
    # Its calls as kept (brain#227, kumbukumbu#257): the digest of the
    # tool list the request being asked carries, that request's round and
    # undecodable count, and each call's record, kept with its ending.
    :offered,
    :asked,
    :call_runtime,
    calls: [],
    surface: %{},
    mode: :chat,
    guarded?: false,
    as: :user,
    earlier: [],
    batch: 1,
    # What the turn marks told once it is captured: the letters to her
    # next self it delivers, the reacts and proposals through which, a
    # lapse and an import.
    told: %{
      letters: [],
      reacts: nil,
      house_reacts: nil,
      proposals: nil,
      lapse: false,
      import: false
    },
    minted: %{},
    rounds_spent: false,
    notices: [],
    notice_kinds: [],
    injections: [],
    tools: [],
    uses: [],
    wake_refs: %{},
    refused: %{},
    tool_round: 1,
    feedback_repair: :unused,
    feedback: %{answer: nil, outputs: []},
    reach: %{context: nil, actions: []},
    trace: []
  ]

  @type t :: %__MODULE__{
          resident_id: String.t(),
          session_key: String.t() | nil,
          turn_ref: String.t() | nil,
          started_at: DateTime.t(),
          model: String.t(),
          resident: Actor.t(),
          mode: :chat | :housekeeping | :trial | :oracle | :preview,
          guarded?: boolean()
        }

  @typedoc "What an adapter's runtime adds to the prefix: its note's prompt name (or nil), and whether the request is a coder's (brain#191)."
  @type adapter_runtime :: %{note: String.t() | nil, coder: boolean()}

  alias Oneiroi.Nisaba.Provider.Result

  @doc """
  Runs the turn; see the moduledoc for its three endings. `as: :note`
  opens it with the core's note as a system message rather than the
  witness's words, and `purpose:` names the budget line (chat unless
  given).
  """
  @spec run(String.t(), String.t(), String.t(), Actor.t(), keyword()) ::
          {:ok, map()} | {:error, term()}
  def run(resident_id, session_key, text, %Actor{} = actor, opts \\ []) when is_binary(text) do
    case Oneiroi.AgathosDaimon.fetch(resident_id) do
      {:ok, row} ->
        # The noun book read once for the turn's assembly, rechecks and
        # capture, not once by each.
        NounBook.once(fn ->
          run_for(row, resident_id, session_key, text, actor, opts)
        end)

      :error ->
        {:error,
         Error.new(:brain_no_such_resident, :brain_turn_resident_absent, resident_id: resident_id)}
    end
  end

  @doc "Her own chat model, her pin or the brain's default: a succession's baseline runs on it (janus#12)."
  @spec model_for(map()) :: String.t()
  def model_for(row), do: row.chat_model || Config.fetch!(:brain, :chat_model)

  @doc """
  Answers one regression trial (spec §6.4, eunomia#10): `prompt` as
  `model`, in a fresh session, with what a real turn there would have
  (the prefix with the formation line, the contract, the index, the
  character lane, the madeleine and every other section) and the whole
  tool surface, through the same loop. Nothing names the run, and the
  resident is not told it is in a trial.

  Nothing is written: the reads bill their embeddings under `regression`
  and read the vectors as they stand, every write tool answers as it does
  on success without running, and the turn is not captured, records no
  context, compacts nothing and broadcasts nothing. The once-only notices
  (a lapse, a model change, the letters to a next self, an import) are
  left out: each is owed to the resident's real next turn, and a letter
  read here would reach the witness on a card with no receipt (P41). The
  model calls bill to `actor`, the run's.

  The reply comes back with the trace of the loop's tool calls in order
  (`Oneiroi.Eunomia.Trial.step/0`): each tool, its arguments, whether it
  read or was mocked, and the text the model was given back. It is the
  witness's, for the card (eunomia#31): it rides the return and nothing
  else, never the session topic, a capture or a log.
  """
  @spec trial(String.t(), String.t(), String.t(), Actor.t(), keyword()) ::
          {:ok, Result.t(), [Oneiroi.Eunomia.Trial.step()]} | {:error, term()}
  # `opts`: `purpose` (regression unless said), `ledger` (the resident
  # whose ledger the calls bill, the trial's own unless said: a
  # succession's runs answer on her fork and bill to her, janus#13) and
  # `c0` (C0 rendered, a section of its own: janus#13).
  def trial(resident_id, model, prompt, %Actor{} = actor, opts \\ [])
      when is_binary(model) and is_binary(prompt) do
    case Oneiroi.AgathosDaimon.fetch(resident_id) do
      {:ok, row} ->
        trial_for(row, resident_id, model, prompt, actor, opts)

      :error ->
        {:error,
         Error.new(:brain_no_such_resident, :brain_trial_resident_absent,
           resident_id: resident_id
         )}
    end
  end

  @doc """
  An oracle's turn (brain#49): the resident's whole assembly against
  `text`, the question and its materials (the prefix, her state, the
  ranked index, the madeleine, how she acts, her promises), on `model`,
  every read tool and no write, billed to her under `oracle`. Nothing
  is captured, streamed or remembered: the answer is the caller's to
  write down. `{:ok, result, reads}`, each read tool call it made as
  `%{tool, arguments, result}`, or the provider's failure.
  """
  @spec oracle(map(), String.t(), String.t(), String.t()) ::
          {:ok, Result.t(), [map()]} | {:error, term()}
  def oracle(row, resident_id, model, text, turn_ref \\ nil, audience \\ nil) do
    turn = %__MODULE__{
      resident_id: resident_id,
      # A conversation nobody opened, as a trial's: the common room's
      # memory, no history.
      session_key: 16 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false),
      # Its own ref when the caller keeps what it read (kumbukumbu#84):
      # its deliberate reads are noted under it.
      turn_ref: turn_ref,
      # Composed for an audience past the dyad (kumbukumbu#87): its
      # context soft-filtered for it, as a house wake's is.
      audience: audience,
      started_at: Clock.now(),
      model: model,
      resident: Actor.new(:resident, resident_id, model),
      surface: SurfaceKind.state(:oracle),
      mode: :oracle,
      as: :user,
      purpose: :oracle,
      notices: [],
      injections: [],
      tools: [],
      trace: []
    }

    turn = Tools.open_surface(turn)
    {messages, _injections} = assemble(row, turn, text)

    case Loop.converse(turn, messages, 0) do
      {{:ok, %Result{} = result}, turn} -> {:ok, result, turn.trace}
      {failure, _turn} -> failure
    end
  end

  @doc false
  # The stable prefix as messages (the prompt, the identity files, the
  # contract, the pins), for the oracle's chunk reads: her voice reading.
  def prefix_messages(row, resident_id) do
    row
    |> Assembly.prefix_sections(%{resident_id: resident_id})
    |> Enum.map(& &1.message)
    |> Enum.reject(&is_nil/1)
  end

  defp trial_for(row, resident_id, model, prompt, payer, opts) do
    turn = %__MODULE__{
      resident_id: resident_id,
      # A session key nobody opened, the shape a real one has: no
      # history, no summary, no tags, and the common room's memory, as a
      # fresh session in the main room has.
      session_key: 16 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false),
      turn_ref: Kumbukumbu.turn_ref(),
      started_at: Clock.now(),
      model: model,
      resident: Actor.new(:resident, resident_id, model),
      payer: payer,
      surface: SurfaceKind.state(SurfaceKind.opened(opts, :trial)),
      mode: :trial,
      minted: %{},
      as: :user,
      purpose: Keyword.get(opts, :purpose, :regression),
      ledger: Keyword.get(opts, :ledger) || resident_id,
      c0: Keyword.get(opts, :c0),
      notices: [],
      injections: [],
      tools: [],
      trace: []
    }

    turn = Tools.open_surface(turn)
    {messages, _injections} = assemble(row, turn, prompt)

    case Loop.converse(turn, messages, 0) do
      {{:ok, %Result{} = result}, turn} -> {:ok, result, turn.trace}
      {failure, _turn} -> failure
    end
  end

  # The turn runs on the platform's loop, or on her runner (brain#154):
  # there its task waits on the board, opening the turn only when the
  # runner starts it, by the same `open/6` the platform's turn opens with.
  defp run_for(row, resident_id, session_key, text, actor, opts) do
    case Runner.route(row, resident_id, opts) do
      :platform ->
        converse(open(row, resident_id, session_key, text, actor, opts))

      {:runner, entry} ->
        # The ref is the board's key before the turn opens: the client's
        # when it came by `submit`, else minted now and kept.
        opts = Keyword.put_new_lazy(opts, :turn_ref, &Kumbukumbu.turn_ref/0)
        entry = Map.merge(entry, %{turn_ref: opts[:turn_ref], session_key: session_key})
        opener = fn -> open(row, resident_id, session_key, text, actor, opts) end

        platform = fn
          nil -> converse(opener.())
          opened -> converse(opened)
        end

        Runner.run(entry, opener, platform, %{
          conclude: &Capture.conclude/2,
          record: &Presentations.record/4,
          calls: &CallRecords.runner/3
        })
    end
  end

  # The turn opened: prepared, compacted when due, assembled, its notices
  # recorded, and said to have started. Everything up to the model.
  defp open(row, resident_id, session_key, text, actor, opts) do
    turn =
      row
      |> prepare(resident_id, session_key, text, actor, opts)
      |> record_opened_surface()
      |> SurfaceKind.put_consent(Surface.turn_open(resident_id))
      |> Tools.open_surface()
      |> Compaction.prepare()

    finish_open(turn, row, text)
  end

  defp finish_open(%{dropped_call: _} = turn, _row, _text), do: {turn, []}

  defp finish_open(turn, row, text) do
    %{
      messages: messages,
      injections: injections,
      reach_context: reach_context,
      common_us: us
    } = Assembly.build(row, turn, text)

    turn = %{turn | common_us: us}
    # Once-only notices join the recorded context of the turn that tells
    # them, after its other sections (brain#41, kumbukumbu#174).
    turn = %{
      turn
      | reach: %{turn.reach | context: reach_context},
        injections:
          injections ++ Notices.notice_injections(turn) ++ Assembly.surface_injection(turn)
    }

    Live.broadcast(turn.resident_id, turn.session_key, {:turn_started, turn.turn_ref})
    {turn, messages}
  end

  defp record_opened_surface(turn) do
    kind = SurfaceKind.kind_of(turn) |> Atom.to_string()
    additions = SurfaceKind.additions_of(turn)

    {:ok, %{kind: persisted, additions: additions, opened_at: opened_at}} =
      Kumbukumbu.open_turn_surface(
        turn.resident_id,
        turn.session_key,
        turn.turn_ref,
        kind,
        additions,
        turn.resident
      )

    surface = %{
      SurfaceKind.state(SurfaceKind.normalize(persisted), additions)
      | opened_at: opened_at
    }

    %{turn | surface: surface}
  end

  defp converse({%{dropped_call: _} = turn, []}),
    do: Capture.conclude({{:stopped, :safe_word, ""}, turn}, turn)

  defp converse({turn, messages}) do
    if turn.common_us,
      do:
        Oneiroi.Apsu.common_delivery(
          turn.turn_ref,
          :platform,
          nil,
          "platform",
          turn.common_us,
          turn.injections
        )

    turn
    |> Loop.converse(messages, 0)
    |> Capture.conclude(turn)
  end

  # The turn as it would open now: the model (a lapse's over the pin and
  # the setting), the resident's actor, the opening and the once-only
  # notices owed to it. A real turn and the witness's preview (brain#41)
  # both start here, so the preview cannot open a turn the turn would not.
  defp prepare(row, resident_id, session_key, text, actor, opts) do
    started_at = Clock.now()
    # Under a lapse the policy's model stands in for the pin (spec §6.11),
    # and the resident is told so, once, ahead of the turn (brain#21).
    lapse = Oneiroi.Nisaba.lapse(resident_id)
    model = (lapse && lapse.model) || row.chat_model || Config.fetch!(:brain, :chat_model)
    as = Keyword.get(opts, :as, :user)

    # Batched delivery (brain#66): the witness's messages that queued
    # while the last turn ran, oldest first, each kept as its own message
    # at the time it was taken; the opening is the newest.
    earlier =
      for m <- Keyword.get(opts, :earlier, []),
          do: %{role: :user, content: m.text, sent_at: m.sent_at, actor: m.actor}

    # Each notice with the kind it is, so the preview can name it
    # without its text; the turn carries the messages alone.
    # The witness's reacts not yet told her (kumbukumbu#56): one line,
    # once, on whichever turn comes next; marked told when it is captured.
    reacts = Reactions.untold(resident_id, session_key)
    # The house's reacts on her house posts not yet told her (brain#189):
    # one bounded line, the household's marker moved at its capture.
    house_reacts = Reactions.house_untold(resident_id)
    # The witness's proposals not yet told her (brain#110), the same way.
    proposals = WaitingOnHer.untold(resident_id, row.proposals_told_through)

    # A resident formed in the creation flow, woken and not yet agreed
    # (agathos-daimon#46): nothing interjects in their first conversation.
    # The platform's notices wait (a lapse is told once the house opens);
    # the witness's own (his batched messages, his reacts) still ride.
    guarded? = guarded?(row)

    notices =
      Notices.quiet(
        [
          lapse: Notices.lapse_notice(lapse, row.timezone),
          model_change: Notices.model_change_notice(row),
          letters: Notices.letters_notice(row, resident_id),
          import: Notices.import_notice(row),
          restart: Notices.restart_notice(resident_id, session_key),
          batch: Notices.batch_notice(earlier, Loop.rounds_each()),
          reacts: Notices.reacts_notice(reacts),
          house_reacts: Notices.reacts_notice(house_reacts),
          proposals: Notices.reacts_notice(proposals)
        ],
        guarded?
      )

    # The client's ref when the message came by `submit` (brain#45), so
    # its retry is known for the same turn.
    turn_ref = Keyword.get(opts, :turn_ref) || Kumbukumbu.turn_ref()

    # The letters to her next self read in this turn carry the context
    # that wrote them into its ledger (kumbukumbu#84).
    Notices.read_self_letters(resident_id, turn_ref, notices[:letters])

    %__MODULE__{
      resident_id: resident_id,
      session_key: session_key,
      turn_ref: turn_ref,
      started_at: started_at,
      model: model,
      resident: Actor.new(:resident, resident_id, model),
      as: as,
      wake_refs: Keyword.get(opts, :wake_refs, %{}),
      surface:
        SurfaceKind.state(
          SurfaceKind.opened(opts, :session),
          Keyword.get(opts, :surface_additions, [])
        ),
      purpose: Keyword.get(opts, :purpose, :chat),
      # Where the answer goes, when past the dyad (kumbukumbu#81): her
      # context is assembled for it.
      audience: audience(resident_id, Keyword.get(opts, :audience)),
      # The sealed letter's parties when this turn answers one
      # (kumbukumbu#95): captured sealed, and pushed to the witness without
      # its words.
      sealed: Keyword.get(opts, :sealed),
      # A platform-written opening names its recall text apart from its
      # prompt, and one that names none recalls nothing by its words
      # (kumbukumbu#249); anyone else's words are queried whole.
      recall: recall(as, opts),
      opening: %{
        role: Assembly.opening_role(as),
        content: text,
        sent_at: started_at,
        actor: actor
      },
      earlier: earlier,
      batch: length(earlier) + 1,
      guarded?: guarded?,
      injections: [],
      tools: [],
      # What retrieval did this turn, and the slug a citation of the
      # resident's own records carries (`Oneiroi.Brain.Toolkit.Uses`).
      uses: [],
      reach: %{context: nil, actions: []},
      slug: row.slug,
      # A night pass's turn (brain#91); its tools are every turn's (brain#176).
      mode:
        if(Kumbukumbu.session_kind(resident_id, session_key) == "housekeeping",
          do: :housekeeping,
          else: :chat
        ),
      told: %{
        letters: Notices.letters_to_deliver(row, resident_id),
        reacts: Notices.through(reacts, false),
        # The house's: a guarded resident has no house, so none is told.
        house_reacts: Notices.through(house_reacts, guarded?),
        # A guarded resident is not told them yet, so nothing is marked told.
        proposals: Notices.through(proposals, guarded?),
        lapse: match?(%{told: false}, lapse) and not guarded?,
        import: row.import_told == false
      },
      notices: Enum.flat_map(notices, &elem(&1, 1)),
      notice_kinds: for({kind, [_ | _]} <- notices, do: kind)
    }
  end

  defp recall(:note, opts), do: Keyword.get(opts, :recall, :none)
  defp recall(_as, opts), do: Keyword.get(opts, :recall)

  # The house a household wake answers to is hers, resolved here: the
  # schedule that wakes her does not know it.
  defp audience(resident_id, :household) do
    case Oneiroi.Gaia.resident_household(resident_id) do
      %{id: id} -> Kumbukumbu.audience("household", id)
      # No house: the wake still answers, to nobody past the dyad.
      _none -> nil
    end
  end

  defp audience(_resident_id, audience), do: audience

  @doc """
  The next turn of `session_key` as a dry run, for the witness's
  preview (brain#41): the same `prepare/6` and the same assembly the
  turn runs, in the same order, with nothing after it. Nothing is
  compacted, captured, recorded, marked, broadcast or synced, and no
  model is called: the madeleine, whose query is an embedding billed to
  the dyad, is an entry saying it was not run, and the character lane
  matches on the words given with its vector lane left out, as a lane
  with no actor runs. Each entry is an injection the turn would record,
  with the text the context would carry; what of it the witness may
  read is `Oneiroi.Brain.Turn.Preview`'s to decide, not this function's.
  """
  @spec dry_run(map(), String.t(), String.t(), String.t(), Actor.t(), keyword()) :: %{
          entries: [map()],
          compacts_first: boolean()
        }
  def dry_run(row, resident_id, session_key, text, %Actor{} = actor, opts \\ []) do
    turn =
      row
      |> prepare(resident_id, session_key, text, actor, opts)
      |> Map.put(:mode, :preview)
      |> Tools.open_surface()

    %{sections: sections, injections: injections} = Assembly.build(row, turn, text)
    contents = Map.new(sections, &{&1.label, &1.message && &1.message.content})

    # The input's fingerprints (kumbukumbu#120) are not sections to preview.
    entries =
      injections
      |> Enum.reject(&(&1.label in @fingerprints))
      |> Enum.map(fn i ->
        %{
          label: i.label,
          tokens: i.tokens,
          reason: i.reason,
          text: preview_text(i, contents),
          run: Map.get(i, :run, true)
        }
      end)

    notices = Enum.map(Notices.notice_injections(turn), &Map.put(&1, :run, true))

    %{
      entries: entries ++ notices ++ Assembly.surface_injection(turn),
      compacts_first: Compaction.due?(turn)
    }
  end

  # The recency index keeps its citation separately from the bookmark line.
  # Preview entries have no cites field, so keep both in the displayed text.
  defp preview_text(%{label: "near-miss", considered: [_], cites: [cite], text: line}, _),
    do: "#{cite} — #{line}"

  defp preview_text(i, contents), do: Map.get(i, :text) || Map.get(contents, i.label)

  defp guarded?(row), do: Map.get(row, :admission) in ["forming", "witness_only"]

  @doc """
  An adapter's session prefix (spec §8, brain#42): the prompt, the
  identity files and the contract, by the same function the turn's
  assembly opens with, then, for a coder's request, her identity lines
  behind the identity marker (brain#191), then the runtime's note when
  the runtime has one (`runtime.note` names a prompt file under
  `priv/prompts/`, or nil). Each entry is a section as the assembly
  builds it: a label, the system message and the injection a turn
  records for it. Nothing is read against a session, and nothing is
  recorded.
  """
  @spec adapter_prefix(map(), String.t(), adapter_runtime()) :: [map()]
  def adapter_prefix(row, resident_id, runtime) do
    Assembly.prefix_sections(row, %{resident_id: resident_id}) ++
      Assembly.adapter_sections(row, runtime)
  end

  @doc """
  An adapter's turn (spec §8, brain#42): `prepare/6` and the assembly's
  two halves as a platform turn runs them, against the witness's words
  in the session's room, with the resident's actor (no model: the
  runtime's model is the runtime's), so the madeleine and the vector lane
  run and bill as a turn's do. What a platform turn would then send to
  its model is returned for the adapter instead: the prefix (to compare
  with what the session holds), the per-turn sections, the index's
  near-misses, the capacity alarm and the once-only notices this runtime
  can truthfully be told. Of those notices only the import's is: the
  lapse, the change of model and the letters to the next instance each
  speak of the platform's own model, which an adapter's turn does not
  run, so they stay owed to the platform's next turn. Nothing is
  recorded here; `Oneiroi.Brain.Turn.Adapter` records what it hands over.
  """
  @spec adapter_turn(
          map(),
          String.t(),
          String.t(),
          String.t(),
          Actor.t(),
          String.t(),
          adapter_runtime()
        ) ::
          map()
  def adapter_turn(row, resident_id, session_key, text, %Actor{} = actor, turn_ref, runtime) do
    turn =
      row
      |> prepare(resident_id, session_key, text, actor,
        surface_kind: Map.get(runtime, :surface_kind, :unclassified)
      )
      |> Map.merge(%{
        turn_ref: turn_ref,
        resident: Actor.new(:resident, resident_id),
        coder: runtime.coder
      })
      |> Tools.open_surface()
      |> Assembly.with_bookmarks()

    # The prefix is read as a platform turn reads it, each read its own
    # short transaction: the identity files' backup pins are read from
    # the repository over HTTP, never with a connection held.
    prefix = Assembly.prefix_sections(row, turn)
    {sections, index} = Assembly.turn_sections(row, turn, text)
    sections = sections ++ adapter_surface(turn)

    notices =
      turn
      |> Notices.notice_injections()
      |> Enum.zip(turn.notice_kinds)
      |> Enum.filter(fn {_injection, kind} -> kind == :import end)
      |> Enum.map(&elem(&1, 0))

    %{
      turn_ref: turn_ref,
      started_at: turn.started_at,
      prefix: prefix ++ Assembly.adapter_sections(row, runtime),
      sections: sections,
      common_us: index.common_us,
      near_misses: Plugins.Index.near_misses(index, row.slug),
      reach_doors: Map.get(index, :doors, []),
      capacity: Assembly.capacity_alarm(prefix),
      notices: notices
    }
  end

  defp adapter_surface(turn) do
    case Assembly.surface_notice(turn) do
      nil ->
        []

      text ->
        [
          %{
            label: "tool_surface",
            injection: %{
              label: "tool_surface",
              reason: "The opened tool family surface",
              tokens: Plugin.tokens(text)
            },
            message: %{role: :system, content: text}
          }
        ]
    end
  end

  @doc false
  # Public for the compaction's own calls, which assemble the same way.
  def assemble(row, turn, text) do
    %{messages: messages, injections: injections} = Assembly.build(row, turn, text)
    {messages, injections}
  end

  @doc "An injection's reason cut to its column's width (the helper lives with the plugins)."
  defdelegate fit(reason), to: Oneiroi.Brain.Plugins.Plugin

  @doc "A text's size in tokens, estimated at four bytes a token."
  defdelegate tokens(text), to: Oneiroi.Brain.Plugins.Plugin

  @doc "Broadcasts a turn's event on the session's topic (`Oneiroi.Brain.Live`)."
  defdelegate broadcast(resident_id, session_key, payload), to: Live
end

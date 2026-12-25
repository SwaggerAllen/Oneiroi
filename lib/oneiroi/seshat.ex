defmodule Oneiroi.Seshat do
  @moduledoc """
  The library (spec §6.5): document kinds, the vector index over every
  folder of the resident's repository, citations both ways, writing's
  review and publish, and the adoption of files made outside the flow.
  Path is kind and the registry says what a kind may do; only
  resident-authored kinds mint citation edges; a reference is resolved
  when it is read, never when it is indexed; a file is re-embedded only
  when its hash or the model changes.

  The files are the resident's repository on disk (sima-qian), where the
  backup commits them; the rows here are derived from them and from the
  library's own stream, `library-<resident_id>`.
  """
  use Oneiroi.System, slug: :seshat

  # The records system's library port (sima-qian#15): an import adopts
  # the repository's files through it, because the library depends on
  # records for the repository's path and the import is records'.
  @behaviour Oneiroi.SimaQian.Library
  # Memory's records port (kumbukumbu#127): whether a row a tag targets
  # exists, for the kinds memory does not own.
  @behaviour Oneiroi.Kumbukumbu.Memory.Records

  use Boundary,
    top_level?: true,
    deps: [
      Oneiroi,
      Oneiroi.AgathosDaimon,
      Oneiroi.Ethos,
      Oneiroi.Eunomia,
      # The household's membership, its contract, ballots and watch
      # (gaia#27 to #32), for the household's shelf (seshat#58).
      Oneiroi.Gaia,
      Oneiroi.Kumbukumbu,
      Oneiroi.Nisaba,
      Oneiroi.SimaQian,
      Oneiroi.Sunna,
      Commanded,
      Commanded.Commands.Router,
      Commanded.Event.Handler,
      Commanded.Middleware,
      Commanded.Projections.Ecto,
      Commanded.Serialization.JsonDecoder,
      Ecto,
      Ecto.Changeset,
      Ecto.Multi,
      Ecto.Query,
      Ecto.Schema,
      Jason,
      Oban,
      Pgvector
    ],
    exports: [
      Error,
      SuccessionPort,
      Citations.Correspondence,
      Kinds,
      Library,
      Library.Documents,
      Citations,
      Library.Index,
      Citations.Figures,
      Citations.Code,
      Router,
      IndexWorker,
      Household,
      Household.HouseholdBallotWorker,
      HouseholdSheet,
      HouseholdBeatWorker,
      HouseholdTurnWorker,
      Library.PieceReviews,
      Library.PiecesRouter,
      Library.KindsRouter,
      Library.Theme,
      Library.Palette,
      Library.ThemeRouter,
      Store,
      Library.Versions,
      Library.Leases,
      Journal,
      Journal.Journals,
      Journal.JournalRouter,
      Journal.Scene,
      Journal.Scenes,
      Journal.SceneRouter,
      Library.Nouns,
      Library.NounBook,
      Library.NounView,
      MemoryReports.MemoryReportsRouter,
      {Events, []},
      {Commands, []},
      {Store, []},
      Citations.AtWrite,
      Citations.Binding,
      DayDomains,
      Effect,
      Citations.HouseIdentity,
      Citations.IdentityRebuild,
      {JournalCommands, []},
      Citations.Lineages,
      MemoryAnnotations,
      MemoryNotices,
      {MemoryReportCommands, []},
      Citations.Occurrences,
      Citations.PathHistory,
      Provenance,
      Citations.Reasons,
      Citations.RebuildMark,
      Citations.RecordCiters,
      Citations.RecordTargets,
      Citations.Resolution,
      {SceneCommands, []},
      Sources,
      Turns,
      MemoryReports,
      Workspace
    ]

  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Seshat.Citations
  alias Oneiroi.Seshat.Citations.AtWrite
  alias Oneiroi.Seshat.Citations.Canonical
  alias Oneiroi.Seshat.Citations.CitationIdentity
  alias Oneiroi.Seshat.Citations.CitationMigration
  alias Oneiroi.Seshat.Citations.CopySource
  alias Oneiroi.Seshat.Citations.IdentityRebuild
  alias Oneiroi.Seshat.Citations.Lineage
  alias Oneiroi.Seshat.Citations.Reasons
  alias Oneiroi.Seshat.Citations.RebuildMark
  alias Oneiroi.Seshat.Citations.RecordCiters
  alias Oneiroi.Seshat.Citations.RecordTargets
  alias Oneiroi.Seshat.Citations.RewriteMaps
  alias Oneiroi.Seshat.HouseCheckins
  alias Oneiroi.Seshat.Household
  alias Oneiroi.Seshat.Household.Contributions
  alias Oneiroi.Seshat.Household.Edits
  alias Oneiroi.Seshat.Household.HouseIndexWorker
  alias Oneiroi.Seshat.Household.RetiredWitnessReads
  alias Oneiroi.Seshat.Household.Retrieval
  alias Oneiroi.Seshat.Household.TaskThreads
  alias Oneiroi.Seshat.Household.Threads
  alias Oneiroi.Seshat.Household.Units
  alias Oneiroi.Seshat.HouseholdSheet
  alias Oneiroi.Seshat.IndexWorker
  alias Oneiroi.Seshat.Journal.Journals
  alias Oneiroi.Seshat.Journal.Scenes
  alias Oneiroi.Seshat.Journal.Scenes.Ranges, as: SceneRanges
  alias Oneiroi.Seshat.Kinds
  alias Oneiroi.Seshat.Library.Documents
  alias Oneiroi.Seshat.Library.Index
  alias Oneiroi.Seshat.Library.Leases
  alias Oneiroi.Seshat.Library.Pastes
  alias Oneiroi.Seshat.Library.PieceReviews
  alias Oneiroi.Seshat.Library.PluginFiles
  alias Oneiroi.Seshat.Library.Published
  alias Oneiroi.Seshat.Library.Theme
  alias Oneiroi.Seshat.Library.UserKinds
  alias Oneiroi.Seshat.Library.Versions
  alias Oneiroi.Seshat.MemoryAnnotations
  alias Oneiroi.Seshat.MemoryReports
  alias Oneiroi.Seshat.MemoryReports.ReportMatches
  alias Oneiroi.Seshat.Provenance
  alias Oneiroi.Seshat.Search
  alias Oneiroi.Seshat.Sources.Books
  alias Oneiroi.Seshat.Sources.Digests
  alias Oneiroi.Seshat.Sources.Externals
  alias Oneiroi.Seshat.Sources.Oracles
  alias Oneiroi.Seshat.Sources.Researches
  alias Oneiroi.Seshat.Store.Book
  alias Oneiroi.Seshat.Turns.HouseholdRounds
  alias Oneiroi.Seshat.Workspace
  alias Oneiroi.Seshat.Workspace.StepThreads
  alias Oneiroi.SimaQian.Repos

  @impl Oneiroi.Component
  def licensing, do: [distribution: :service, license: "AGPL-3.0-or-later"]

  @impl Oneiroi.Component
  def config do
    [
      {:succession_port, "SESHAT_SUCCESSION_PORT",
       cast: &__MODULE__.cast_succession_port/1,
       default: "janus",
       usage:
         "which succession port answers the house's rounds on a succession workspace's threads (seshat#123): janus, the only one; named as an atom because Janus depends on this system for the workspace's repository"},
      {:embedding_model, "SESHAT_EMBEDDING_MODEL",
       default: "openai/text-embedding-3-small",
       usage:
         "the embedding model, pinned platform-wide (spec §6.5): a change re-embeds every file on its next index run; the default is the model the spec's width was taken from, not measured here"},
      {:embedding_width, "SESHAT_EMBEDDING_WIDTH",
       cast: :integer,
       default: "1536",
       tag: :bound,
       usage:
         "the width of the index's vectors, spec §6.5's 1,536; the column is declared at this width, so a model answering another width fails the run rather than the table"},
      {:chunk_chars, "SESHAT_CHUNK_CHARS",
       cast: :integer,
       default: "2000",
       tag: :bound,
       usage:
         "one paragraph per chunk, cut at this many characters; a guess at what a search wants back, not measured"},
      # One request held every chunk of a library until Lily's import was
      # sized: about 549,000 tokens in one call, where OpenAI documents an
      # embeddings request at most 2,048 inputs and 300,000 tokens. Both
      # bounds are guesses set well under those documented limits, not
      # measured against OpenRouter.
      {:embed_batch_inputs, "SESHAT_EMBED_BATCH_INPUTS",
       cast: :integer,
       default: "256",
       tag: :bound,
       usage:
         "the most chunks one embedding request carries; an index run sends as many requests as its chunks need, under OpenAI's documented 2,048 inputs; a bound, not measured"},
      {:embed_batch_chars, "SESHAT_EMBED_BATCH_CHARS",
       cast: :integer,
       default: "400000",
       tag: :bound,
       usage:
         "the most characters one embedding request carries, about 100,000 tokens at four bytes a token, under OpenAI's documented 300,000 tokens a request; a bound, not measured"},
      {:house_index_parts, "SESHAT_HOUSE_INDEX_PARTS",
       cast: :integer,
       default: "400",
       tag: :bound,
       usage:
         "how many passages one house index pass embeds (seshat#199): a house's eligible units without vectors are taken while their passages fit, the first always, so a bulk classification is worked through over several passes off the turn rather than one long one; a guess, matching the record-chunk passes' bound"},
      {:path_history_reads, "SESHAT_PATH_HISTORY_READS",
       cast: :integer,
       default: "4",
       tag: :bound,
       usage:
         "the most path histories read from the repository at once when a batch of pinned documents is placed (seshat#197): each is a round trip to Gitea and its blobs, read one after another for a household's mirrors was a turn's whole budget; a bound, not measured"},
      {:document_bytes, "SESHAT_DOCUMENT_BYTES",
       cast: :integer,
       default: "262144",
       tag: :bound,
       usage:
         "the most a file written through the flow may hold, spec §6.6's 256 KiB per note carried here; a bound"},
      {:search_limit, "SESHAT_SEARCH_LIMIT",
       cast: :integer,
       default: "8",
       tag: :bound,
       usage: "how many chunks a search returns at most; a bound"},
      {:search_timeout_ms, "SESHAT_SEARCH_TIMEOUT_MS",
       cast: :integer,
       default: "10000",
       tag: :bound,
       usage:
         "the statement timeout of the library's search by meaning and the one search's library half in milliseconds, as the transcript search's KUMBUKUMBU_SEARCH_TIMEOUT_MS; past it the search answers from the chunk index's approximate read, said as such, under the same bound (seshat#198)"},
      {:versions_limit, "SESHAT_VERSIONS_LIMIT",
       cast: :integer,
       default: "100",
       tag: :bound,
       usage:
         "how many of the repository's commits of one path a document's versions read (seshat#54), newest first; each costs a git read of its blob; a bound, not measured"},
      {:lease_idle_seconds, "SESHAT_LEASE_IDLE_SECONDS",
       cast: :integer,
       default: "300",
       tag: :bound,
       usage:
         "how long the witness's edit lease goes without a renewal before it is takeable (seshat#55): never revoked, taken only by the resident's write waiting on that file, his draft kept; five minutes, a guess at an editor left open, not measured"},
      # The cap on a member's house reacts (seshat#160): the build's
      # values, guesses at a member who reacts on everything in a busy
      # house, not measured; only recorded reacts count.
      {:house_react_cap, "SESHAT_HOUSE_REACT_CAP",
       cast: :integer,
       default: "120",
       tag: :bound,
       usage:
         "how many reacts one member records on the house's threads in any SESHAT_HOUSE_REACT_WINDOW_HOURS (seshat#160); repeats, refusals and a trial's calls never count; past it a react is refused naming when the cap lifts; a guess, not measured"},
      {:house_react_window_hours, "SESHAT_HOUSE_REACT_WINDOW_HOURS",
       cast: :integer,
       default: "24",
       tag: :bound,
       usage:
         "the window SESHAT_HOUSE_REACT_CAP counts over, in hours, rolling (seshat#160); a guess, not measured"},
      # The house's files as events (seshat#162): one file an event, so
      # this bounds every event of a house's stream. The transfer's
      # proposal, 256 KiB, as SESHAT_DOCUMENT_BYTES; not measured.
      {:house_file_bytes, "SESHAT_HOUSE_FILE_BYTES",
       cast: :integer,
       default: "262144",
       tag: :bound,
       usage:
         "the most bytes one file written to a house's or a succession workspace's repository may hold (seshat#162), refused before the commit naming its path: each file is an event every subscription decodes; members' words are capped far under it, so only a platform render reaches it; a bound, not measured"},
      {:figures, "SESHAT_FIGURES",
       cast: &__MODULE__.cast_figures/1,
       default: "huginn_muninn",
       usage:
         "which figures port implementation resolves a `figure/<key>` citation (`Oneiroi.Seshat.Citations.Figures`): huginn_muninn, the audits, in every build so far"},
      {:correspondence, "SESHAT_CORRESPONDENCE",
       cast: &__MODULE__.cast_correspondence/1,
       default: "xenia",
       usage:
         "which correspondence port reads a cited outside message or drafted reply (`Oneiroi.Seshat.Citations.Correspondence`, xenia#25, seshat#171): xenia, the only one; named as an atom because Xenia depends on this system"},
      {:code, "SESHAT_CODE",
       cast: &__MODULE__.cast_code/1,
       default: "brain",
       usage:
         "which code port implementation reads a code citation's file (`Oneiroi.Seshat.Citations.Code`, seshat#147): brain, the pull requests' port (brain#71), the only repository access the house has"}
    ]
  end

  # The module as an atom rather than an alias, as the schedule names
  # its wake (sunna#12): the audits read this system for the citation
  # drift audit, so an alias here is the cycle the port exists to avoid.
  @doc false
  def cast_figures("huginn_muninn"), do: {:ok, :"Elixir.Oneiroi.HuginnMuninn"}

  # oneiroi:allow error_site: Oneiroi.Config's cast contract, a bare {:error, text} report line
  def cast_figures(other), do: {:error, "is #{inspect(other)}, expected \"huginn_muninn\""}

  # Xenia reads this system, so its module is named as an atom here, as
  # the code port's is.
  @doc false
  def cast_correspondence("xenia"), do: {:ok, :"Elixir.Oneiroi.Xenia"}

  # oneiroi:allow error_site: Oneiroi.Config's cast contract, a bare {:error, text} report line
  def cast_correspondence(other), do: {:error, "is #{inspect(other)}, expected \"xenia\""}

  # The brain reads this system, so its module is named as an atom here
  # too, as the figures port's is.
  @doc false
  def cast_code("brain"), do: {:ok, :"Elixir.Oneiroi.Brain"}

  # oneiroi:allow error_site: Oneiroi.Config's cast contract, a bare {:error, text} report line
  def cast_code(other), do: {:error, "is #{inspect(other)}, expected \"brain\""}

  @impl Oneiroi.Component
  def oban_queues do
    [
      {:seshat_nightly,
       cron: [
         {"15 3 * * *", Oneiroi.Seshat.IndexWorker},
         {"@reboot", Oneiroi.Seshat.MemoryReports.AnnotationRefreshWorker}
       ]},
      # A household ballot closes at the instant its term ends (seshat#63).
      {:seshat_household, []},
      # The household beats' minute and the turns it fires (seshat#70).
      {:seshat_household_beats, cron: [{"* * * * *", Oneiroi.Seshat.HouseholdBeatWorker}]},
      {:seshat_household_turns, []},
      # The memory door's recovery: a filing's report the platform did
      # not send before it stopped (seshat#134).
      {:seshat_memory_reports,
       cron: [{"*/5 * * * *", Oneiroi.Seshat.MemoryReports.MemoryReportSweepWorker}]},
      # A book's history file and the index run it starts, after the
      # reading's reply (seshat#142).
      {:seshat_books, []},
      # The house's read model's one-time imports (seshat#163), one space
      # at a time; the sweep queues each space with none, off the boot
      # path, a new one included.
      {:seshat_house_model,
       concurrency: 1, cron: [{"*/5 * * * *", Oneiroi.Seshat.Workspace.ModelImportWorker}]},
      # The house's passage vectors (seshat#199), one house's bounded pass
      # at a time, off the turn.
      {:seshat_house_index,
       concurrency: 1, cron: [{"*/10 * * * *", Oneiroi.Seshat.Household.HouseIndexWorker}]}
    ]
  end

  @impl Oneiroi.Component
  defdelegate errors, to: Oneiroi.Seshat.Errors, as: :all

  @impl Oneiroi.Component
  def processes, do: [{:seshat_house_working, :local}]

  @impl Oneiroi.Component
  def children,
    do: [
      # Who in the house is working now (seshat#90).
      Oneiroi.Seshat.Turns.HouseWorking,
      # The house queue's task index documents (sunna#80).
      Oneiroi.Seshat.Household.Handlers.QueueIndex,
      Oneiroi.Seshat.Projectors.Library,
      Oneiroi.Seshat.Projectors.Versions,
      Oneiroi.Seshat.Projectors.Journal,
      Oneiroi.Seshat.Projectors.Scenes,
      Oneiroi.Seshat.Projectors.Pieces,
      Oneiroi.Seshat.Projectors.Kinds,
      Oneiroi.Seshat.Projectors.Theme,
      # The household's reacts ledger (seshat#160).
      Oneiroi.Seshat.Projectors.HouseReacts,
      # A removed succession workspace's read model rows (seshat#162).
      Oneiroi.Seshat.Workspace.Handlers.HouseSpaceRemoval,
      # The house's root renders, CONTRACT.md and WORKSPACE.md, after
      # their inputs change (seshat#165): eventual, from the log's
      # current end, never on a read.
      Oneiroi.Seshat.Workspace.Handlers.HouseRenders,
      # The house's read model (seshat#162): eventual, from the log's
      # current end; each space's files before it come by its import.
      Oneiroi.Seshat.Projectors.HouseModel,
      # The memory door's filings, proposals and notices
      # (seshat#134 to #141): eventual, from the log's current end.
      Oneiroi.Seshat.Projectors.MemoryReports,
      # The retired witness-reads setting's check (seshat#170): once at
      # start, after the event store is up; a task that ends, never
      # restarted.
      Supervisor.child_spec({Task, &RetiredWitnessReads.boot/0},
        id: RetiredWitnessReads,
        restart: :temporary
      )
    ]

  # ---- the registry ----

  @doc "The document kinds registry: what each kind may do (spec §6.5)."
  @spec kinds() :: [map()]
  defexport(kinds(), do: Kinds.shelf())

  @doc "The kinds a resident has, in shelf order (seshat#51): the system's, gated as hers, then her own."
  @spec kinds(String.t()) :: [map()]
  defexport(kinds(resident_id), do: Kinds.shelf(resident_id))

  @doc "Her kinds as both parties read them, with the gate proposals (seshat#51)."
  @spec user_kinds(String.t()) :: map()
  defexport(user_kinds(resident_id), do: UserKinds.list(resident_id))

  @doc "Defines or rewrites a kind of hers (seshat#51), either party; checked against the safe subset; its descriptor written into its folder."
  @spec define_kind(String.t(), map(), String.t() | nil, Oneiroi.Actor.t()) ::
          {:ok, String.t()} | {:error, term()}
  defexport(define_kind(resident_id, attrs, note, actor),
    do: UserKinds.define(resident_id, attrs, note, actor)
  )

  @doc "Moves a system kind's gate (seshat#51): on at once by either party; off as a proposal the other answers."
  @spec kind_gate(String.t(), String.t(), boolean(), String.t() | nil, Oneiroi.Actor.t()) ::
          {:ok, :moved | :proposed | :already} | {:error, term()}
  defexport(kind_gate(resident_id, kind, approvable, note, actor),
    do: UserKinds.gate(resident_id, kind, approvable, note, actor)
  )

  @doc "The other party answers a kind gate proposal (seshat#51)."
  @spec answer_kind_gate(
          String.t(),
          pos_integer(),
          boolean(),
          String.t() | nil,
          Oneiroi.Actor.t()
        ) ::
          :ok | {:error, term()}
  defexport(answer_kind_gate(resident_id, number, agree, note, actor),
    do: UserKinds.answer(resident_id, number, agree, note, actor)
  )

  # ---- the theme (seshat#56) ----

  # ---- the household's shelf (seshat#58 to #64) ----

  @doc "The participating member's household id, or the membership or read refusal (seshat#172)."
  @spec household_participation(Oneiroi.Actor.t()) :: {:ok, String.t()} | {:error, term()}
  defexport(household_participation(actor), do: Household.member_household(actor))

  @doc "The shelf paged (seshat#61), or just the contract and a notice when witness reads are closed (seshat#172)."
  @spec household_shelf(Oneiroi.Actor.t(), non_neg_integer()) :: {:ok, map()} | {:error, term()}
  defexport(household_shelf(actor, from, opts \\ []), do: Household.shelf(actor, from, opts))

  @doc "The household's repository as Records lists it (seshat#76): every file a member may read, in the library's shape."
  @spec household_files(Oneiroi.Actor.t(), keyword()) :: {:ok, map()} | {:error, term()}
  defexport(household_files(actor, opts \\ []), do: Household.files(actor, opts))

  @doc "Whose succession a member means, as the `space:` the household functions take (seshat#114)."
  @spec succession_space(Oneiroi.Actor.t(), String.t() | nil) ::
          {:ok, {:succession, String.t()}} | {:error, term()}
  defexport(succession_space(actor, resident \\ nil),
    do: Household.succession_space(actor, resident)
  )

  @doc """
  One thread with every reply, a document, or the contract, whole
  (seshat#61); `at:` a commit reads it as it stood then, `since:`
  (`{:reply, n}` or `{:commit, sha}`) adds a thread's replies after that
  point as `new` (seshat#112).
  """
  @spec household_read(Oneiroi.Actor.t(), String.t(), keyword()) ::
          {:ok, map()} | {:error, term()}
  defexport(household_read(actor, path, opts \\ []), do: Household.read(actor, path, opts))

  @doc "The house searched (seshat#80): threads, records and the charter, every term of q; only what the member may read."
  @spec household_search(Oneiroi.Actor.t(), String.t(), String.t(), keyword()) ::
          {:ok, map()} | {:error, term()}
  defexport(household_search(actor, q, scope, opts \\ []),
    do: Household.search(actor, q, scope, opts)
  )

  @doc "A witness names the house for citations (gaia#44), once; answers the shelf."
  @spec household_name(Oneiroi.Actor.t(), String.t()) :: {:ok, map()} | {:error, term()}
  defexport(household_name(actor, slug), do: Household.name(actor, slug))

  @doc "A house citation's parts (gaia#44, sima-qian#61), or :error for anything else."
  @spec house_citation(String.t()) :: {:ok, map()} | :error
  defexport(house_citation(text), do: Citations.house(text))

  @doc "A succession workspace's citation's parts, `succession/<slug>-<n>:thread|doc/<ref>[@sha]` (seshat#116), or :error."
  @spec succession_citation(String.t()) :: {:ok, map()} | :error
  defexport(succession_citation(text), do: Citations.succession(text))

  @doc "The workspace a house queue's key names (sunna#135): a succession's by its registry id, else the house's by its household's id; plain data (`kind`, `id`, `slug`, `cite_prefix`, `members`)."
  @spec queue_workspace(String.t()) :: map()
  defexport(queue_workspace(key), do: Workspace.keyed(key))

  @doc "A record of hers promoted into her succession's workspace as her act, for C0 (seshat#117, janus#103): the file at `path` in her repository copied to `shared/<her slug>/<path>`, answered with its pinned citation."
  @spec succession_promote(Oneiroi.Actor.t(), String.t(), String.t(), String.t() | nil) ::
          {:ok, map()} | {:error, term()}
  defexport(succession_promote(actor, workspace_id, path, words \\ nil),
    do: Household.promote_record(actor, {:succession, workspace_id}, path, words)
  )

  @doc "One entry of a succession's step thread in its workspace (seshat#119, janus#104): the platform's line for a step's event, or a remark, pass or turn by name; written once by its place in the stream. Pool, questions and C0 alone, never the room."
  @spec succession_step_write(String.t(), String.t(), map()) :: :ok | {:error, term()}
  defexport(succession_step_write(workspace_id, step, entry),
    do: StepThreads.write(workspace_id, step, entry)
  )

  @doc "Opens a step's thread in an open succession's workspace, its trunk the platform's (seshat#125); `:ok` when it is there."
  @spec succession_step_open(String.t(), String.t()) :: :ok | {:error, term()}
  defexport(succession_step_open(workspace_id, step), do: StepThreads.open(workspace_id, step))

  @doc "A succession's step thread's entries, oldest first, read from the thread itself (seshat#119, #125), each by its reply's number."
  @spec succession_step_entries(String.t(), String.t()) :: [map()]
  defexport(succession_step_entries(workspace_id, step),
    do: StepThreads.entries(workspace_id, step)
  )

  @doc "C0 as her freeze rendered it, written to `shared/<her slug>/records/c0.md` in her succession's workspace (seshat#117, janus#103)."
  @spec succession_write_c0(Oneiroi.Actor.t(), String.t(), String.t(), String.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(succession_write_c0(actor, workspace_id, bundle, digest),
    do: Household.write_c0(actor, {:succession, workspace_id}, bundle, digest)
  )

  @doc "What a house citation names, as it stood at its commit, for a member of that house."
  @spec household_read_cited(Oneiroi.Actor.t(), map(), keyword()) ::
          {:ok, map()} | {:error, term()}
  defexport(household_read_cited(actor, cite, opts \\ []),
    do: Household.read_cited(actor, cite, opts)
  )

  @doc "A household document's one thread (seshat#109), or nil."
  @spec household_doc_thread(Oneiroi.Actor.t(), String.t()) ::
          {:ok, map() | nil} | {:error, term()}
  defexport(household_doc_thread(actor, path), do: Household.doc_thread(actor, path))

  @doc "A resident's own threads, the last active first (seshat#106): hers and her witness's alone."
  @spec threads(Oneiroi.Actor.t(), String.t()) :: {:ok, map()} | {:error, term()}
  defexport(threads(actor, resident_id), do: Threads.list(actor, resident_id))

  @doc "One of a resident's own threads whole (seshat#106)."
  @spec thread_read(Oneiroi.Actor.t(), String.t(), String.t(), keyword()) ::
          {:ok, map()} | {:error, term()}
  defexport(thread_read(actor, resident_id, path, opts \\ []),
    do: Threads.read(actor, resident_id, path, opts)
  )

  @doc "The one thread on a document of hers in her own threads, or nil (seshat#107)."
  @spec thread_for_document(Oneiroi.Actor.t(), String.t(), String.t()) ::
          {:ok, map() | nil} | {:error, term()}
  defexport(thread_for_document(actor, resident_id, path),
    do: Threads.for_document(actor, resident_id, path)
  )

  @doc "Posts in a resident's own threads (seshat#106): a thread, or a document's one thread (seshat#107)."
  @spec thread_post(Oneiroi.Actor.t(), String.t(), map()) :: {:ok, map()} | {:error, term()}
  defexport(thread_post(actor, resident_id, attrs),
    do: Threads.post(actor, resident_id, attrs)
  )

  @doc "Replies in a resident's own thread (seshat#106); her witness's reply wakes her chat (seshat#108)."
  @spec thread_reply(Oneiroi.Actor.t(), String.t(), String.t(), map()) ::
          {:ok, map()} | {:error, term()}
  defexport(thread_reply(actor, resident_id, path, attrs),
    do: Threads.reply(actor, resident_id, path, attrs)
  )

  @doc "A resident posts a thread, a ballot's thread, or a document of a household kind (seshat#59, #63)."
  @spec household_post(Oneiroi.Actor.t(), map(), keyword()) :: {:ok, map()} | {:error, term()}
  defexport(household_post(actor, attrs, opts \\ []),
    do:
      with(
        {:ok, attrs, rewrites} <-
          AtWrite.check_fields(actor, stringed(attrs), ["content", "title"]),
        {:ok, attrs} <- copied(actor, attrs),
        {:ok, answer} <-
          Contributions.write(actor, attrs, opts, fn -> Household.post(actor, attrs, opts) end),
        do: {:ok, with_rewrites(answer, rewrites)}
      )
  )

  @doc "A member edits a household document: its owner in owner mode, anyone in open mode (seshat#82)."
  @spec household_edit(Oneiroi.Actor.t(), String.t(), map(), keyword()) ::
          {:ok, map()} | {:error, term()}
  defexport(household_edit(actor, path, attrs, opts \\ []),
    do:
      with(
        {:ok, attrs} <- copied(actor, stringed(attrs)),
        do:
          Contributions.write(actor, attrs, opts, fn ->
            Household.edit(actor, path, attrs, Keyword.put(opts, :cite, &AtWrite.check/3))
          end)
      )
  )

  @doc "A resident promotes a file of hers to the house (seshat#99): published at a commit, mirrored read-only at shared/<slug>/<path>, with its audience and terms."
  @spec household_promote(Oneiroi.Actor.t(), String.t(), map(), keyword()) ::
          {:ok, map()} | {:error, term()}
  defexport(household_promote(actor, from, attrs, opts \\ []),
    do:
      Contributions.write(actor, attrs, opts, fn ->
        Household.promote(actor, from, attrs, opts)
      end)
  )

  @doc "Renders a house queue task's index document into the household repository (sunna#80): `{:ok, commit | :nothing}`."
  @spec household_queue_index(String.t(), pos_integer()) :: {:ok, term()} | {:error, term()}
  defexport(household_queue_index(household_id, task),
    do: Oneiroi.Seshat.Household.QueueIndex.render(household_id, task)
  )

  @doc "A resident unpromotes a copy (seshat#99): no longer current; its words and provenance stay."
  @spec household_unpromote(Oneiroi.Actor.t(), String.t()) :: {:ok, map()} | {:error, term()}
  defexport(household_unpromote(actor, name), do: Household.unpromote(actor, name))

  @doc "Publishes a draft of a file to the household, at one commit (seshat#85): the resident her own, a witness his name-folder's."
  @spec publish(String.t(), String.t(), String.t() | nil, String.t() | nil, Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(publish(resident_id, path, commit, note, actor),
    do: Published.publish(resident_id, path, commit, note, actor)
  )

  @doc "A housemate's published draft, read by its citation `<slug>:<path>[@commit]` (seshat#85)."
  @spec household_read_published(Oneiroi.Actor.t(), String.t()) :: {:ok, map()} | {:error, term()}
  defexport(household_read_published(actor, cite), do: Household.read_published(actor, cite))

  @doc "The housemates' published drafts at a path, as citations (seshat#85)."
  @spec household_published_by_housemates(Oneiroi.Actor.t(), String.t()) :: [String.t()]
  defexport(household_published_by_housemates(actor, path),
    do: Household.published_by_housemates(actor, path)
  )

  @doc "Whether a path reads as a housemate's citation (seshat#85)."
  @spec housemate_cite?(term()) :: boolean()
  defexport(housemate_cite?(cite), do: Household.housemate_cite?(cite))

  @doc "A member mutes or hears their mentions in the house, one thread or all of it (seshat#86)."
  @spec household_mute(Oneiroi.Actor.t(), String.t() | nil, boolean()) ::
          {:ok, map()} | {:error, term()}
  defexport(household_mute(actor, thread, muted), do: Household.mute(actor, thread, muted))

  @doc "A resident skips her round-robin turn in a thread, or opts out of its rounds or in (seshat#89)."
  @spec household_rounds(Oneiroi.Actor.t(), String.t(), :skip | :out | :in, keyword()) ::
          {:ok, map()} | {:error, term()}
  defexport(household_rounds(actor, thread, what, opts \\ []),
    do: Household.rounds(actor, thread, what, opts)
  )

  @doc "Whom a message in a thread may be sent to alone (seshat#124): `%{id, name, role}`; [] where the space runs no single turns."
  @spec household_recipients(Oneiroi.Actor.t(), String.t(), keyword()) :: [map()]
  defexport(household_recipients(actor, thread, opts \\ []),
    do: Household.recipients(actor, thread, opts)
  )

  @doc "A resident posts the answer kept on a turn the window closed under it (brain#149), as a reply of hers; refused by name."
  @spec household_post_kept(Oneiroi.Actor.t(), String.t(), String.t() | integer(), map()) ::
          {:ok, map()} | {:error, term()}
  defexport(household_post_kept(actor, thread, turn_id, attrs \\ %{}),
    do: Household.post_kept(actor, thread, turn_id, attrs)
  )

  @doc "The house's activity, envelopes only, newest first (seshat#92): wakes, banked mentions, tokens, letters; one resident or all."
  @spec household_activity(Oneiroi.Actor.t(), String.t() | nil) ::
          {:ok, [map()]} | {:error, term()}
  defexport(household_activity(actor, resident_id \\ nil),
    do: Household.activity(actor, resident_id)
  )

  @doc "A witness's pushes from the house (seshat#95): the end of a round, and rounds running out."
  @spec household_pushes(Oneiroi.Actor.t()) :: {:ok, map()} | {:error, term()}
  defexport(household_pushes(actor), do: Household.pushes(actor))

  @doc "A witness sets a push from the house on or off (seshat#95)."
  @spec set_household_push(Oneiroi.Actor.t(), String.t(), boolean()) ::
          {:ok, map()} | {:error, term()}
  defexport(set_household_push(actor, kind, on), do: Household.set_push(actor, kind, on))

  @doc "Her witness clears a resident's suspension from the house's rounds (gaia#78, seshat#167); answers who is suspended after."
  @spec household_clear_suspension(Oneiroi.Actor.t(), String.t()) ::
          {:ok, [map()]} | {:error, term()}
  defexport(household_clear_suspension(actor, resident_id),
    do: Household.clear_suspension(actor, resident_id)
  )

  @doc "A completed wake of hers, on any channel, ends her failed round turns' count and any suspension in every space (gaia#78)."
  @spec rounds_wake_completed(String.t()) :: :ok
  defexport(rounds_wake_completed(resident_id), do: HouseholdRounds.completed(resident_id))

  @doc "A witness's unread in the house, in all and by thread (seshat#96)."
  @spec household_unread(Oneiroi.Actor.t()) :: {:ok, map()} | {:error, term()}
  defexport(household_unread(actor), do: Household.unread(actor))

  @doc "The witness has read a house thread up to an instant (seshat#96), or with no thread the whole house; `of: :work` Work's threads (seshat#128)."
  @spec household_mark_seen(Oneiroi.Actor.t(), String.t() | nil, DateTime.t(), :house | :work) ::
          :ok | {:error, term()}
  defexport(household_mark_seen(actor, thread, at, of \\ :house),
    do: Household.mark_seen(actor, thread, at, of)
  )

  @doc "A witness's unread under Work (seshat#128): task threads and work document threads, by thread."
  @spec household_work_unread(Oneiroi.Actor.t()) :: {:ok, map()} | {:error, term()}
  defexport(household_work_unread(actor), do: Household.work_unread(actor))

  @doc "A witness's unread in the house and under Work together (seshat#96, #128), from one read of the house."
  @spec household_unreads(Oneiroi.Actor.t()) :: {:ok, map()} | {:error, term()}
  defexport(household_unreads(actor), do: Household.unreads(actor))

  @doc "Work's threads (seshat#128, #129): each task with its thread and its work document threads; `filter` by task, project, who, unread."
  @spec household_work_threads(Oneiroi.Actor.t(), map()) :: {:ok, map()} | {:error, term()}
  defexport(household_work_threads(actor, filter \\ %{}),
    do: Household.work_threads(actor, filter)
  )

  @doc "Every thread on a household document with its kind and task (seshat#129)."
  @spec household_doc_threads(Oneiroi.Actor.t(), String.t()) ::
          {:ok, [map()]} | {:error, term()}
  defexport(household_doc_threads(actor, path), do: Household.doc_threads(actor, path))

  @doc "A house queue task's one thread's path (seshat#128)."
  @spec task_thread_path(pos_integer()) :: String.t()
  defexport(task_thread_path(n), do: TaskThreads.path(n))

  @doc "Who in the house is working now, and in which thread (seshat#90)."
  @spec household_working(Oneiroi.Actor.t()) :: {:ok, [map()]} | {:error, term()}
  defexport(household_working(actor), do: Household.working(actor))

  @doc "A member's mention settings in the house (seshat#86)."
  @spec household_mutes(Oneiroi.Actor.t()) :: {:ok, map()} | {:error, term()}
  defexport(household_mutes(actor), do: Household.mutes(actor))

  @doc "A house thread's replies and its last reply's number, read touching nothing, as a session's record compares it (seshat#194); nil when the house has no such thread."
  @spec household_thread_tally(String.t(), String.t()) ::
          %{replies: non_neg_integer(), last: non_neg_integer()} | nil
  defexport(household_thread_tally(household_id, thread),
    do: Household.thread_tally(household_id, thread)
  )

  @doc "Every draft published in the resident's repository, oldest first (seshat#85)."
  @spec published(String.t()) :: [map()]
  defexport(published(resident_id), do: Published.all(resident_id))

  @doc "The commit of a file published last, or nil (seshat#85)."
  @spec published_latest(String.t(), String.t()) :: String.t() | nil
  defexport(published_latest(resident_id, path),
    do: Published.latest(resident_id, path)
  )

  @doc "Current promoted mirrors for a resident participating in this household."
  @spec recall_mirrors(Oneiroi.Actor.t(), String.t()) :: list()
  defexport(recall_mirrors(actor, house),
    do: Edits.recall_mirrors(actor, house)
  )

  @doc "The household documents shared from a file of the resident's own, with the posts on each (seshat#84)."
  @spec household_shared_from(Oneiroi.Actor.t(), String.t()) :: [map()]
  defexport(household_shared_from(actor, path), do: Household.shared_from(actor, path))

  @doc "A member appends words or a vote to a thread (seshat#63, #172)."
  @spec household_reply(Oneiroi.Actor.t(), String.t(), map(), keyword()) ::
          {:ok, map()} | {:error, term()}
  defexport(household_reply(actor, thread, attrs, opts \\ []),
    do:
      with(
        {:ok, attrs, rewrites} <- AtWrite.check_fields(actor, stringed(attrs), ["content"]),
        {:ok, answer} <-
          Contributions.write(actor, attrs, opts, fn ->
            Household.reply(actor, thread, attrs, opts)
          end),
        do: {:ok, with_rewrites(answer, rewrites)}
      )
  )

  @doc "A member reacts on a house thread's trunk or reply (seshat#160): `{:ok, %{number, already, thread, post, glyph}}`, free to give, one step under the house's lock."
  @spec household_react(
          Oneiroi.Actor.t(),
          String.t(),
          String.t() | integer(),
          String.t(),
          keyword()
        ) ::
          {:ok, map()} | {:error, term()}
  defexport(household_react(actor, thread, post, glyph, opts \\ []),
    do: Household.react(actor, thread, post, glyph, opts)
  )

  @doc "The member's own recent distinct glyphs in the house, newest first (seshat#160)."
  @spec household_react_recent(Oneiroi.Actor.t()) :: {:ok, [String.t()]} | {:error, term()}
  defexport(household_react_recent(actor), do: Household.react_recent(actor))

  @doc "The house's reacts ledger's highest number, 0 before the first: a trial's answer numbers after it (brain#190)."
  @spec household_react_highest(Oneiroi.Actor.t()) :: {:ok, non_neg_integer()} | {:error, term()}
  defexport(household_react_highest(actor), do: Household.react_highest(actor))

  @doc "The house's reacts on her posts not yet told her (brain#189): `%{household_id, through, threads}` or nil."
  @spec house_reacts_untold(String.t()) :: map() | nil
  defexport(house_reacts_untold(resident_id), do: Household.reacts_untold(resident_id))

  @doc "The house's reacts on her posts through `through` were told on a turn of `session_key` (brain#189): the household's marker for her."
  @spec tell_house_reacts(String.t(), String.t(), pos_integer(), String.t()) ::
          :ok | {:error, term()}
  defexport(tell_house_reacts(household_id, author_id, through, session_key),
    do: Household.tell_reacts(household_id, author_id, through, session_key)
  )

  # A house write's citations are checked here, at the library's front
  # (seshat#148): the household's own modules never call back into the
  # resolution that reads them.
  defp stringed(attrs), do: Map.new(attrs, fn {k, v} -> {to_string(k), v} end)

  # A household write's `from` goes through the one resolver here, at
  # the boundary (seshat#84 is its caller, seshat#177), unless the tool
  # call resolved it already and hands the copy on.
  defp copied(actor, %{"from" => from} = attrs) when is_binary(from) do
    if Map.has_key?(attrs, "copied") do
      {:ok, attrs}
    else
      with {:ok, copy} <- CopySource.resolve(actor, from),
           do: {:ok, Map.put(attrs, "copied", copy)}
    end
  end

  defp copied(_actor, attrs), do: {:ok, attrs}

  defp with_rewrites(answer, rewrites) when is_map(answer),
    do: Map.put(answer, :rewrites, rewrites)

  defp with_rewrites(answer, _rewrites), do: answer

  @doc "A resident watches a household thread for the hours it states (seshat#62)."
  @spec household_watch(Oneiroi.Actor.t(), String.t(), integer()) ::
          {:ok, map()} | {:error, term()}
  defexport(household_watch(actor, thread, hours), do: Household.watch(actor, thread, hours))

  @doc "The household contract as its members read it (gaia#27 to #31)."
  @spec household_contract(Oneiroi.Actor.t()) :: {:ok, map()} | {:error, term()}
  defexport(household_contract(actor), do: Household.contract(actor))

  @doc "The founding witness proposes the household contract's version 1; CONTRACT.md is rendered (gaia#27)."
  @spec household_propose_contract(Oneiroi.Actor.t(), String.t(), String.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(household_propose_contract(actor, prose, note),
    do: Household.propose_contract(actor, prose, note)
  )

  @doc "The founding witness proposes version 1 with its own rules and settings (gaia#50)."
  @spec household_propose_contract(Oneiroi.Actor.t(), String.t(), String.t(), list() | nil) ::
          {:ok, map()} | {:error, term()}
  defexport(household_propose_contract(actor, prose, note, bundle),
    do: Household.propose_contract(actor, prose, note, bundle)
  )

  @doc "A member signs the household contract's version in force (gaia#28)."
  @spec household_sign_contract(Oneiroi.Actor.t()) :: {:ok, map()} | {:error, term()}
  defexport(household_sign_contract(actor), do: Household.sign_contract(actor))

  @doc "A resident signs up on the house's sheet, naming nothing (gaia#70, brain#187): her place, or already queued."
  @spec household_register(Oneiroi.Actor.t()) :: {:ok, map()} | {:error, term()}
  defexport(household_register(actor), do: HouseholdSheet.sign_up(actor))

  @doc "A resident closes her live sheet turn (gaia#71), `again` signing her up for her next."
  @spec household_turn_end(Oneiroi.Actor.t(), boolean()) :: {:ok, map()} | {:error, term()}
  defexport(household_turn_end(actor, again), do: HouseholdSheet.close(actor, again))

  @doc "How the house talks as a member reads it (gaia#76): the sheet, the rounds, the profiles, and her own part, her kept writes hers alone."
  @spec household_turns(Oneiroi.Actor.t()) :: {:ok, map()} | {:error, term()}
  defexport(household_turns(actor), do: HouseholdSheet.state(actor))

  @doc "A member sets her own wake profile, on_turn or self, with a note (gaia#37, #74)."
  @spec household_profile(Oneiroi.Actor.t(), String.t(), String.t() | nil) ::
          {:ok, map()} | {:error, term()}
  defexport(household_profile(actor, profile, note),
    do: HouseholdSheet.set_profile(actor, profile, note)
  )

  @doc "A resident opts out of her digest, or back in (seshat#157)."
  @spec household_digest(Oneiroi.Actor.t(), boolean()) :: {:ok, map()} | {:error, term()}
  defexport(household_digest(actor, out), do: HouseholdSheet.digest(actor, out))

  @doc "Her household read asked for the changes (seshat#154): a change set's page from a cursor, restricted to a thread or document, within a budget."
  @spec household_changes(
          Oneiroi.Actor.t(),
          String.t(),
          non_neg_integer() | nil,
          String.t() | nil,
          pos_integer() | nil
        ) :: {:ok, map()} | {:error, term()}
  defexport(household_changes(actor, set_id, cursor, filter, budget, audience \\ nil),
    do: Household.changes(actor, set_id, cursor, filter, budget, audience)
  )

  @doc "Her kept item posted in her live turn as its one write to its target (seshat#158); `write` makes the write with the kept words."
  @spec household_post_kept_write(
          Oneiroi.Actor.t(),
          String.t(),
          String.t(),
          String.t() | nil,
          (map() -> {:ok, map()} | {:error, term()})
        ) :: {:ok, map()} | {:error, term()}
  defexport(household_post_kept_write(actor, turn_id, kind, target, write),
    do: HouseholdSheet.post_kept(actor, turn_id, kind, target, write)
  )

  @doc "Whether the resident's or witness's house talks on the sign-up sheet (gaia#69)."
  @spec household_actor_on_sheet?(Oneiroi.Actor.t()) :: boolean()
  defexport(household_actor_on_sheet?(actor), do: HouseholdSheet.actor_on?(actor))

  @doc "Whether the house talks on the sign-up sheet (gaia#69)."
  @spec household_on_sheet?(String.t()) :: boolean()
  defexport(household_on_sheet?(household_id), do: HouseholdSheet.on?(household_id))

  @doc "The caller's household's clock and house check-ins (seshat#75)."
  @spec house_checkins(Oneiroi.Actor.t()) :: {:ok, map()} | {:error, term()}
  defexport(house_checkins(actor), do: HouseCheckins.list(actor))

  @doc "The witness sets the shared workspace's own clock (seshat#75)."
  @spec set_house_clock(Oneiroi.Actor.t(), String.t()) :: {:ok, map()} | {:error, term()}
  defexport(set_house_clock(actor, zone), do: HouseCheckins.set_clock(actor, zone))

  @doc "The witness sets a house check-in (seshat#75)."
  @spec set_house_checkin(Oneiroi.Actor.t(), String.t(), String.t(), String.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(set_house_checkin(actor, key, label, time),
    do: HouseCheckins.set(actor, key, label, time)
  )

  @doc "The witness removes a house check-in, with a note (seshat#75)."
  @spec remove_house_checkin(Oneiroi.Actor.t(), String.t(), String.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(remove_house_checkin(actor, key, note), do: HouseCheckins.remove(actor, key, note))

  @doc "The house check-ins' minute for one household (seshat#75)."
  @spec tick_house_checkins(String.t()) :: :ok
  defexport(tick_house_checkins(household_id), do: HouseCheckins.tick(household_id))

  @doc "The sign-up sheet's minute for one house (gaia#72, #74, seshat#157): the suite's and the minute's."
  @spec tick_household_sheet(String.t()) :: :ok
  defexport(tick_household_sheet(household_id), do: HouseholdSheet.tick(household_id))

  @doc "Closes a household ballot whose term has run (seshat#63); the job's unit."
  @spec close_household_ballot(String.t(), integer(), Oneiroi.Actor.t()) ::
          {:ok, map() | :closed} | {:error, term()}
  defexport(close_household_ballot(household_id, ballot, actor),
    do: Household.close_ballot(household_id, ballot, actor)
  )

  @doc false
  def cast_succession_port("janus"), do: {:ok, :"Elixir.Oneiroi.Janus.Workspace.ThreadPort"}

  def cast_succession_port(other) do
    # oneiroi:allow error_site: Oneiroi.Config's cast contract, a report line at boot
    {:error, "is #{inspect(other)}, expected janus"}
  end

  @doc "The theme: the three seeds from THEME.md or the default, their checks, and her proposals."
  @spec theme(String.t()) :: map()
  defexport(theme(resident_id), do: Theme.read(resident_id))

  @doc "The witness sets the theme's seeds, checked for readability, written as THEME.md with his note."
  @spec set_theme(String.t(), map(), String.t() | nil, Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(set_theme(resident_id, seeds, note, actor),
    do: Theme.set(resident_id, seeds, note, actor)
  )

  @doc "She proposes the theme's seeds; checked first and refused with the report when unreadable. `{:ok, number, derived}`."
  @spec propose_theme(String.t(), map(), String.t() | nil, Oneiroi.Actor.t()) ::
          {:ok, pos_integer(), map()} | {:error, term()}
  defexport(propose_theme(resident_id, seeds, note, actor),
    do: Theme.propose(resident_id, seeds, note, actor)
  )

  @doc "The witness accepts or declines her theme proposal, with a note; she is told."
  @spec answer_theme(String.t(), pos_integer(), boolean(), String.t() | nil, Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(answer_theme(resident_id, number, agree, note, actor),
    do: Theme.answer(resident_id, number, agree, note, actor)
  )

  @doc "Her theme proposals, newest first (seshat#56)."
  @spec theme_proposals(String.t()) :: [map()]
  defexport(theme_proposals(resident_id), do: Theme.proposals(resident_id))

  @doc "Loads every folder's descriptor back from the repository (seshat#51), refusing what claims too much."
  @spec load_kinds(String.t(), Oneiroi.Actor.t()) :: {:ok, map()} | {:error, term()}
  defexport(load_kinds(resident_id, actor), do: UserKinds.load(resident_id, actor))

  # ---- the memory door (seshat#134 to #141, gaia#67, #68) ----

  @doc """
  Files a correction or a not-found through the memory door, or answers
  its preview (gaia#67): unconfirmed, the report exactly as it will be
  sent and its code, nothing filed; confirmed, the filing; for the
  witness's correction of what is hers, a proposal (seshat#137). `turn`
  is the filing turn for her read check (brain#177), nil for his route.
  """
  @spec memory_report(String.t(), map(), Oneiroi.Actor.t(), map() | nil) ::
          {:ok, map()} | {:error, term()}
  defexport(memory_report(resident_id, attrs, actor, turn),
    do: MemoryReports.file(resident_id, attrs, actor, turn)
  )

  @impl Oneiroi.Kumbukumbu.Memory.Records
  @spec bookmark_faces(String.t(), map() | nil, list(), float(), atom(), list() | nil) :: [map()]
  defexport(bookmark_faces(id, current, vector, floor, mode \\ nil, numbers \\ nil),
    do: ReportMatches.bookmarks(id, current, vector, floor, mode, numbers)
  )

  @impl Oneiroi.Kumbukumbu.Memory.Records
  @spec bookmark_faces_many(String.t(), map() | nil, list(), float(), atom(), list() | nil) ::
          [[map()]]
  defexport(bookmark_faces_many(id, current, vectors, floor, mode, numbers),
    do: ReportMatches.bookmarks_many(id, current, vectors, floor, mode, numbers)
  )

  @spec annotation_room(map()) :: list() | :outside
  defexport(annotation_room(turn), do: ReportMatches.room(turn))

  @spec transcript_corrections(map()) :: [map()]
  defexport(transcript_corrections(turn), do: ReportMatches.transcripts(turn))

  @spec day_index_passage(String.t(), String.t(), String.t()) :: String.t()
  defexport(day_index_passage(id, path, text), do: MemoryAnnotations.strip(id, path, text))

  @spec day_passage(map(), String.t(), String.t()) :: String.t()
  defexport(day_passage(turn, path, text),
    do:
      MemoryAnnotations.day(
        turn.resident_id,
        path,
        text,
        ReportMatches.room(turn),
        &ReportMatches.visible?/2
      )
  )

  @spec memory_annotations(String.t(), String.t(), map()) :: [String.t()]
  defexport(memory_annotations(id, subject, turn),
    do:
      MemoryAnnotations.for_room(id, subject, ReportMatches.room(turn), &ReportMatches.visible?/2)
  )

  @spec memory_move(String.t(), map(), Oneiroi.Actor.t(), map()) ::
          {:ok, map()} | {:error, term()}
  defexport(memory_move(id, attrs, actor, turn), do: MemoryReports.move(id, attrs, actor, turn))

  @doc "Her answer to his correction proposal (seshat#137): accepted, it lands; declined, with her note, nothing."
  @spec memory_answer(String.t(), integer(), boolean(), String.t() | nil, Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(memory_answer(resident_id, number, accept, note, actor, turn \\ nil),
    do: MemoryReports.answer(resident_id, number, accept, note, actor, turn)
  )

  @doc "Opens a memory notice (seshat#139), its recipient's act alone."
  @spec memory_open_notice(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(memory_open_notice(resident_id, notice, actor),
    do: MemoryReports.open_notice(resident_id, notice, actor)
  )

  @doc "The memory notices for `witness` or `resident`, newest first; listing reads none (seshat#139)."
  @spec memory_notices(String.t(), String.t()) :: [map()]
  defexport(memory_notices(resident_id, to), do: MemoryReports.notices(resident_id, to))

  @doc "Her filings, newest first (seshat#141)."
  @spec memory_filings(String.t()) :: [map()]
  defexport(memory_filings(resident_id), do: MemoryReports.list(resident_id))

  @doc "His correction proposals, newest first (seshat#137)."
  @spec memory_proposals(String.t()) :: [map()]
  defexport(memory_proposals(resident_id), do: MemoryReports.proposals(resident_id))

  @doc "One filing whole (seshat#141); its notice's recipient reading it opens the notice (seshat#139)."
  @spec memory_filing(String.t(), integer(), Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(memory_filing(resident_id, number, actor, turn \\ nil),
    do: MemoryReports.get(resident_id, number, actor, turn)
  )

  @doc "A filing as the readback shows it: the row, the report as sent with its status, and its notice."
  @spec memory_readback(String.t(), map()) :: map()
  defexport(memory_readback(resident_id, filing, turn \\ nil),
    do: MemoryReports.readback(resident_id, filing, turn)
  )

  @doc "The corrections beside a record (seshat#136, #141), oldest first, each as a line."
  @spec memory_annotations(String.t(), String.t()) :: [String.t()]
  defexport(memory_annotations(resident_id, subject),
    do: MemoryAnnotations.lines(resident_id, subject)
  )

  @doc "The version a correction of `subject` binds to now (seshat#135), or the refusal it would meet."
  @spec memory_subject_version(String.t(), String.t()) :: {:ok, String.t()} | {:error, term()}
  defexport(memory_subject_version(resident_id, subject),
    do: MemoryReports.subject_version(resident_id, subject)
  )

  @doc "The closed reasons of each kind (seshat#138)."
  @spec memory_reasons() :: %{String.t() => [String.t()]}
  defexport(memory_reasons(), do: MemoryReports.reasons())

  # ---- documents ----

  @doc "Writes a file through the flow: the path says the kind, the file lands in the repository, the index runs. A resident's write on a path the witness holds a lease on waits, or takes the lease once idle (seshat#55): `written: false` with `waiting`, or `took`."
  @spec write(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(write(resident_id, path, content, actor),
    do: Leases.write(resident_id, path, content, actor)
  )

  @doc "`write/4` with `note:`, what the writer says of this version (seshat#54), and `provenance:`, the writing turn and its ledger (seshat#100)."
  @spec write(String.t(), String.t(), String.t(), Oneiroi.Actor.t(), keyword()) ::
          {:ok, map()} | {:error, term()}
  defexport(write(resident_id, path, content, actor, opts),
    do:
      Leases.write(
        resident_id,
        path,
        content,
        actor,
        Keyword.take(opts, [:note, :provenance, :source])
      )
  )

  @doc """
  A `from` resolved for a write (seshat#177, #178): `{:ok, copy}`, the
  words copied whole as the caller's own read opens them with their
  version and birth labels, or the read's refusal, nothing written.
  """
  @spec copy_resolve(Oneiroi.Actor.t(), String.t()) :: {:ok, map()} | {:error, term()}
  defexport(copy_resolve(actor, from), do: CopySource.resolve(actor, from))

  @doc "Whether every member's own read of a copy's source resolves (kumbukumbu#214): `:ok` or `:refused`."
  @spec copy_readable_by(map(), [Oneiroi.Actor.t()]) :: :ok | :refused
  defexport(copy_readable_by(copy, members), do: CopySource.readable_by(copy, members))

  @doc "Writes a resolved copy into her library at `path` (seshat#177): its provenance as front matter, its source on the event, its birth labels as its ledger."
  @spec copy_write(String.t(), String.t(), map(), Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(copy_write(resident_id, path, copy, actor),
    do:
      Leases.write(resident_id, path, CopySource.file(copy), actor,
        source: CopySource.event(copy),
        provenance: %{ledger: CopySource.ledger(copy)}
      )
  )

  @doc "The answer's line for a copy: what was copied, never its words."
  @spec copy_answer(map()) :: String.t()
  defexport(copy_answer(copy), do: CopySource.answer(copy))

  @doc "Record and code sources on the file's lineage (kumbukumbu#215)."
  @spec copy_sources(String.t(), String.t(), String.t() | nil) :: [map()] | :unplaced
  defexport(copy_sources(resident_id, path, commit),
    do: CopySource.sources(resident_id, path, commit)
  )

  @doc "A copy source's labels as they stand now (kumbukumbu#214's mapping)."
  @spec copy_labels_now(String.t(), map()) :: [map()]
  defexport(copy_labels_now(resident_id, source), do: CopySource.labels_now(resident_id, source))

  @doc "Kept labels in words, for a refusal naming them."
  @spec copy_label_words([map()]) :: String.t()
  defexport(copy_label_words(labels), do: CopySource.label_words(labels))

  @doc "Check (3) of a widening (kumbukumbu#215): the source read again as every member, a record's digest compared."
  @spec copy_recheck(String.t(), map(), [Oneiroi.Actor.t()]) ::
          :ok | {:refused, :unreadable | :changed}
  defexport(copy_recheck(resident_id, source, members),
    do: CopySource.recheck(resident_id, source, members)
  )

  @doc "A file's words at a commit (nil: the head) and the turn that wrote them (seshat#100): what a delivery of the file is decided against."
  @spec file_provenance(String.t(), String.t(), String.t() | nil) ::
          {:ok, map()} | {:error, term()}
  defexport(file_provenance(resident_id, path, commit),
    do: Provenance.of(resident_id, path, commit)
  )

  @doc "The originating turn of a version matching the authorized reader's document bytes."
  @spec writing_turn(String.t(), String.t(), String.t()) :: String.t() | nil
  defexport(writing_turn(resident_id, path, words),
    do: Provenance.writing_turn(resident_id, path, words)
  )

  @doc "The kept ledger of the version of `path` holding `content` (seshat#100), or nil when none was kept."
  @spec written_ledger(String.t(), String.t(), String.t()) :: [map()] | nil
  defexport(written_ledger(resident_id, path, content),
    do: Provenance.ledger_of(resident_id, path, content)
  )

  @doc "The witness pastes a conversation of his with another person into her human-correspondence/ (seshat#65): a new document, or appended to one there under a dated heading (seshat#66); written as him with a note, and indexed."
  @spec paste_correspondence(String.t(), map(), Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(paste_correspondence(resident_id, attrs, actor),
    do: Pastes.paste(resident_id, attrs, actor)
  )

  # ---- versions (seshat#54) ----

  @doc "A document's versions, newest first, each with its act, actor, instant, note and whether it can be restored; and the hash of the file now."
  @spec versions(String.t(), String.t()) :: {:ok, map()} | {:error, term()}
  defexport(versions(resident_id, path), do: Versions.list(resident_id, path))

  @doc "The words of one version of a path, by its hash."
  @spec version(String.t(), String.t(), String.t()) :: {:ok, binary()} | {:error, term()}
  defexport(version(resident_id, path, hash), do: Versions.content(resident_id, path, hash))

  @doc "The line diff between two versions of a path (`to` nil: the file now)."
  @spec version_diff(String.t(), String.t(), String.t(), String.t() | nil) ::
          {:ok, map()} | {:error, term()}
  defexport(version_diff(resident_id, path, from, to),
    do: Versions.diff(resident_id, path, from, to)
  )

  @doc "Restores a version through the normal write: a direct write, or the proposal an identity file after first contact takes."
  @spec restore(String.t(), String.t(), String.t(), String.t() | nil, Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(restore(resident_id, path, hash, note, actor),
    do: Versions.restore(resident_id, path, hash, note, actor)
  )

  # ---- edit leases (seshat#55) ----

  @doc "Acquires the witness's edit lease on a path, or renews his own."
  @spec acquire_lease(String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(acquire_lease(resident_id, path, actor),
    do: Leases.acquire(resident_id, path, actor)
  )

  @doc "Renews the holder's lease, keeping his unsaved draft when given."
  @spec renew_lease(String.t(), String.t(), String.t() | nil, Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(renew_lease(resident_id, path, draft, actor),
    do: Leases.renew(resident_id, path, draft, actor)
  )

  @doc "Releases the holder's lease."
  @spec release_lease(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(release_lease(resident_id, path, actor),
    do: Leases.release(resident_id, path, actor)
  )

  @doc "The lease on a path as both parties see it, or nil."
  @spec lease(String.t(), String.t()) :: map() | nil
  defexport(lease(resident_id, path), do: Leases.lease(resident_id, path))

  @doc "Every lease on the resident's library."
  @spec leases(String.t()) :: [map()]
  defexport(leases(resident_id), do: Leases.list(resident_id))

  # ---- reacts on documents (kumbukumbu#61) ----

  @doc "A party reacts on a document: the path resolved here and the hash of the words it holds now, recorded on the reacts ledger."
  @spec react_document(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, pos_integer()} | {:error, term()}
  defexport(react_document(resident_id, path, emoji, actor),
    do:
      with(
        {:ok, %{document: row, content: words}} <- Documents.fetch(resident_id, path),
        do:
          Oneiroi.Kumbukumbu.react(
            resident_id,
            %{"kind" => "document", "path" => row.path, "hash" => Documents.hash(words)},
            emoji,
            actor
          )
      )
  )

  # ---- the oracle (brain#49, seshat#34) ----

  @doc "Dispatches named questions to the oracle, each `%{question, sources}`, from the conversation `session_key`; their numbers."
  @spec dispatch_oracle(String.t(), String.t() | nil, [map()], Oneiroi.Actor.t()) ::
          {:ok, [pos_integer()]} | {:error, term()}
  defexport(dispatch_oracle(resident_id, session_key, questions, actor),
    do: Oracles.dispatch(resident_id, session_key, questions, actor)
  )

  @doc "Writes the oracle's answer to question `number` under oracle/, attributed to `actor`, and records it answered; the path."
  @spec answer_oracle(String.t(), pos_integer(), String.t(), map(), Oneiroi.Actor.t()) ::
          {:ok, String.t()} | {:error, term()}
  defexport(answer_oracle(resident_id, number, content, measured, actor),
    do: Oracles.answer(resident_id, number, content, measured, actor)
  )

  @doc "`answer_oracle/5` with `provenance:` (kumbukumbu#84): what its answer inherits, kept on the file's version."
  defexport(answer_oracle(resident_id, number, content, measured, actor, opts),
    do: Oracles.answer(resident_id, number, content, measured, actor, opts)
  )

  @doc "Records oracle question `number` as failed, with the reason in words."
  @spec fail_oracle(String.t(), pos_integer(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(fail_oracle(resident_id, number, reason, actor),
    do: Oracles.fail(resident_id, number, reason, actor)
  )

  @doc "The oracle's questions, newest first, found deliberately: `source:` (named), `read:`, `used:`, `status:`, `asked_by:`, `q:`, `limit:`."
  @spec oracles(String.t(), keyword()) :: [Oneiroi.Seshat.Store.Oracle.t()]
  defexport(oracles(resident_id, opts), do: Oracles.oracles(resident_id, opts))

  @doc "One oracle question by number, or nil."
  @spec oracle(String.t(), pos_integer()) :: Oneiroi.Seshat.Store.Oracle.t() | nil
  defexport(oracle(resident_id, number), do: Oracles.oracle(resident_id, number))

  @doc "Asks the reader for a digest of the resident's streams since the last one (seshat#40), from the conversation `session_key`; `{:ok, number, :asked}`, or `:open` naming the one already open."
  @spec ask_digest(String.t(), String.t() | nil, Oneiroi.Actor.t()) ::
          {:ok, pos_integer(), :asked | :open} | {:error, term()}
  defexport(ask_digest(resident_id, session_key, actor),
    do: Digests.ask(resident_id, session_key, actor)
  )

  @doc "Writes the reader's digest `number` under feeds/digests/, records it compiled and tells the asking conversation; the path."
  @spec answer_digest(String.t(), pos_integer(), map(), Oneiroi.Actor.t()) ::
          {:ok, String.t()} | {:error, term()}
  defexport(answer_digest(resident_id, number, found, actor),
    do: Digests.answer(resident_id, number, found, actor)
  )

  @doc "Records digest `number` as failed, with the reason, and tells the asking conversation."
  @spec fail_digest(String.t(), pos_integer(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(fail_digest(resident_id, number, reason, actor),
    do: Digests.fail(resident_id, number, reason, actor)
  )

  @doc "The digests, newest first; `status:` narrows to open, answered or failed."
  @spec digests(String.t(), keyword()) :: [Oneiroi.Seshat.Store.Digest.t()]
  defexport(digests(resident_id, opts), do: Digests.digests(resident_id, opts))

  @doc "Asks the reader's research pass a named question from the conversation `session_key`, with the pages to start from (seshat#38); its number."
  @spec ask_research(String.t(), String.t() | nil, String.t(), [String.t()], Oneiroi.Actor.t()) ::
          {:ok, pos_integer()} | {:error, term()}
  defexport(ask_research(resident_id, session_key, question, urls, actor),
    do: Researches.ask(resident_id, session_key, question, urls, actor)
  )

  @doc "`ask_research/5` with the asking turn's ledger (kumbukumbu#84), which its answers inherit."
  defexport(ask_research(resident_id, session_key, question, urls, actor, ledger),
    do: Researches.ask(resident_id, session_key, question, urls, actor, ledger)
  )

  @doc "Writes the reader's notes for research `number` under research/, records it answered and tells the asking conversation; the folder."
  @spec answer_research(String.t(), pos_integer(), map(), Oneiroi.Actor.t()) ::
          {:ok, String.t()} | {:error, term()}
  defexport(answer_research(resident_id, number, found, actor),
    do: Researches.answer(resident_id, number, found, actor)
  )

  @doc "Records research `number` as failed, with the reason in words, and tells the asking conversation."
  @spec fail_research(String.t(), pos_integer(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(fail_research(resident_id, number, reason, actor),
    do: Researches.fail(resident_id, number, reason, actor)
  )

  @doc "Writes an installable plugin's files and lockfile under plugins/<key>/ (seshat#47); the digest."
  @spec install_plugin_files(String.t(), String.t(), map(), map(), Oneiroi.Actor.t()) ::
          {:ok, String.t()} | {:error, term()}
  defexport(install_plugin_files(resident_id, key, files, meta, actor),
    do: PluginFiles.install(resident_id, key, files, meta, actor)
  )

  @doc "Removes an installable plugin's files and lockfile (seshat#47), when both parties agreed."
  @spec remove_plugin_files(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(remove_plugin_files(resident_id, key, actor),
    do: PluginFiles.remove(resident_id, key, actor)
  )

  @doc "An installable plugin's files as they stand, with the lockfile's digest and the digest found."
  @spec plugin_files(String.t(), String.t()) :: map()
  defexport(plugin_files(resident_id, key), do: PluginFiles.read(resident_id, key))

  @doc "The digest of a plugin's files: SHA-256 over each path and its words, in path order."
  @spec plugin_digest(map()) :: String.t()
  defexport(plugin_digest(files), do: PluginFiles.digest(files))

  @doc "Commissions the external source a URL names (a web page, or a GitHub file) and asks the reader for its first copy (seshat#46): `{:ok, number, :new | :known}`."
  @spec commission_external(String.t(), String.t() | nil, String.t(), Oneiroi.Actor.t()) ::
          {:ok, pos_integer(), :new | :known} | {:error, term()}
  defexport(commission_external(resident_id, session_key, url, actor),
    do: Externals.commission(resident_id, session_key, url, actor)
  )

  @doc "Asks the reader for a fresh copy of external source `number` (seshat#46): `{:ok, :asked | :waiting}`."
  @spec fetch_external(String.t(), String.t() | nil, pos_integer(), Oneiroi.Actor.t()) ::
          {:ok, :asked | :waiting} | {:error, term()}
  defexport(fetch_external(resident_id, session_key, number, actor),
    do: Externals.ask_fetch(resident_id, session_key, number, actor)
  )

  @doc "Keeps the copy the reader brought of external source `number` (`%{text, title, commit}`) and tells the conversation that asked; the path."
  @spec external_fetched(String.t(), pos_integer(), map(), Oneiroi.Actor.t()) ::
          {:ok, String.t() | :not_asked} | {:error, term()}
  defexport(external_fetched(resident_id, number, copy, actor),
    do: Externals.fetched(resident_id, number, copy, actor)
  )

  @doc "Records that the reader could not fetch external source `number`, with the reason."
  @spec external_failed(String.t(), pos_integer(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(external_failed(resident_id, number, reason, actor),
    do: Externals.fail(resident_id, number, reason, actor)
  )

  @doc "The external sources, newest first; `status:` narrows to asked, fetched or failed."
  @spec externals(String.t(), keyword()) :: [Oneiroi.Seshat.Store.External.t()]
  defexport(externals(resident_id, opts), do: Externals.externals(resident_id, opts))

  @doc "One external source by number, or nil."
  @spec external(String.t(), pos_integer()) :: Oneiroi.Seshat.Store.External.t() | nil
  defexport(external(resident_id, number), do: Externals.external(resident_id, number))

  @doc "A cited source's copy, whole or the section its anchor names: `{:ok, %{external, text, found}}`."
  @spec read_external(String.t(), String.t(), String.t()) :: {:ok, map()} | {:error, term()}
  defexport(read_external(resident_id, kind, ref), do: Externals.read(resident_id, kind, ref))

  @doc "A source's citation for a resident's slug."
  @spec external_citation(String.t(), map()) :: String.t()
  defexport(external_citation(slug, external), do: Externals.citation(slug, external))

  @doc "The research questions, newest first; `status:` narrows to open, answered or failed."
  @spec researches(String.t(), keyword()) :: [Oneiroi.Seshat.Store.Research.t()]
  defexport(researches(resident_id, opts), do: Researches.researches(resident_id, opts))

  @doc "One research question by number, or nil."
  @spec research(String.t(), pos_integer()) :: Oneiroi.Seshat.Store.Research.t() | nil
  defexport(research(resident_id, number), do: Researches.research(resident_id, number))

  @doc "Removes a scratch or human document (seshat#33): recorded with its actor, the file and its chunks gone; human/ only by the witness."
  @spec remove(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(remove(resident_id, path, actor), do: Documents.remove(resident_id, path, actor))

  @doc "Moves a document from one path, and so one kind, to another, its bytes unchanged (seshat#39); the old path's citations follow it."
  @spec move(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, %{from: String.t(), to: String.t(), kind: String.t()}} | {:error, term()}
  defexport(move(resident_id, from, to, actor), do: Documents.move(resident_id, from, to, actor))

  @doc "Its author classifies a document (seshat#102): `person` and `domain`, or the common room (`domain` nil), with her note."
  @spec classify(
          String.t(),
          String.t(),
          String.t() | nil,
          String.t() | nil,
          String.t() | nil,
          Oneiroi.Actor.t()
        ) ::
          {:ok, map()} | {:error, term()}
  defexport(classify(resident_id, path, person, domain, note, actor),
    do:
      with(
        :ok <- CopySource.not_past_source(resident_id, path, person, domain),
        do: Documents.classify(resident_id, path, person, domain, note, actor)
      )
  )

  @doc "The witness proposes a document's classification (seshat#103): a declared domain, or none for the common room."
  defexport(propose_classification(resident_id, path, person, domain, note, actor),
    do: Documents.propose_classification(resident_id, path, person, domain, note, actor)
  )

  @doc "Her answer to his proposal (seshat#103): accepted, it is her classification."
  defexport(answer_classification(resident_id, path, accept, note, actor),
    do:
      with(
        :ok <-
          CopySource.accepted_within(
            resident_id,
            path,
            accept,
            Documents.classification_proposals(resident_id)
          ),
        do: Documents.answer_classification(resident_id, path, accept, note, actor)
      )
  )

  @doc "The documents with a classification proposal waiting on her (seshat#103), oldest first."
  defexport(classification_proposals(resident_id),
    do: Documents.classification_proposals(resident_id)
  )

  @doc "Adopts a file made outside the flow, registering it; the index runs."
  @spec adopt(String.t(), String.t(), Oneiroi.Actor.t()) :: {:ok, map()} | {:error, term()}
  defexport(adopt(resident_id, path, actor), do: Documents.adopt(resident_id, path, actor))

  @doc "Her citations' identity as her export carries it (sima-qian#88)."
  @impl Oneiroi.SimaQian.Library
  @spec citation_identity(String.t()) :: map()
  defexport(citation_identity(resident_id), do: CitationIdentity.export(resident_id))

  @doc "The carried lineage ids a scope here already holds (sima-qian#88)."
  @impl Oneiroi.SimaQian.Library
  @spec lineages_taken([String.t()]) :: [String.t()]
  defexport(lineages_taken(ids), do: CitationIdentity.taken(ids))

  @doc "An import's bindings from her carried history, then her rename (sima-qian#88)."
  @impl Oneiroi.SimaQian.Library
  @spec citation_identity_imported(String.t(), map()) :: {:ok, map()} | {:error, term()}
  defexport(citation_identity_imported(resident_id, carried),
    do: CitationIdentity.imported(resident_id, carried)
  )

  @doc "Adopts every unadopted file under the kinds' folders and runs the index once; the records system's library port, so an import lands its files here (sima-qian#15)."
  @impl Oneiroi.SimaQian.Library
  @spec adopt_all(String.t(), Oneiroi.Actor.t()) :: {:ok, map()} | {:error, term()}
  defexport(adopt_all(resident_id, actor), do: Documents.adopt_all(resident_id, actor))

  @doc "The kinds' folders an import holds: what it treats as transferred (sima-qian#15). A kind that takes only originals (memory) is not one: an import leaves it, named, for the originals import (seshat#28). A decided kind's folder is one, but its files are held on disk and offered rather than adopted (`decided?/1`); the keepsake has no folder (seshat#29, #31)."
  @impl Oneiroi.SimaQian.Library
  @spec folders() :: [String.t()]
  defexport(folders(),
    do: for(k <- Kinds.all(), k.adoption != :originals and is_binary(k.folder), do: k.folder)
  )

  @doc "Why the library cannot hold a path, or nil when it can; the reason an import gives for a file it leaves behind (sima-qian#22)."
  @impl Oneiroi.SimaQian.Library
  @spec refusal(String.t()) :: String.t() | nil
  defexport(refusal(path), do: Kinds.refusal(path))

  @doc "A book imported from an EPUB's bytes by her witness (seshat#98): `rights` required, `caveat` and `source` optional."
  @spec book_import(String.t(), binary(), map(), Oneiroi.Actor.t()) ::
          {:ok, Book.t()} | {:error, term()}
  defexport(book_import(resident_id, bytes, attrs, actor),
    do: Books.import(resident_id, bytes, attrs, actor)
  )

  @doc "Her books, by title (seshat#98)."
  @spec books(String.t()) :: [Book.t()]
  defexport(books(resident_id), do: Books.list(resident_id))

  @doc "A book's chapters with their states, her place and the next unread (seshat#98); records nothing."
  @spec book_contents(String.t(), String.t()) :: {:ok, map()} | {:error, term()}
  defexport(book_contents(resident_id, slug),
    do: Books.contents(resident_id, slug)
  )

  @doc "book_read (seshat#98, seshat#127): a chapter, its page built by `page:` before the read is stamped, and stamped only on its last page unless `stamp: false`."
  @spec book_read(
          String.t(),
          String.t(),
          String.t() | nil,
          boolean() | nil,
          Oneiroi.Actor.t(),
          keyword()
        ) ::
          {:ok, map()} | {:error, term()}
  defexport(book_read(resident_id, slug, unit, advance, actor, opts \\ []),
    do: Books.read(resident_id, slug, unit, advance, actor, opts)
  )

  @doc "A chapter she read marked unread again (seshat#127): recorded, her place unmoved, the chapter dark until read."
  @spec book_unread(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(book_unread(resident_id, slug, unit, actor),
    do: Books.unread(resident_id, slug, unit, actor)
  )

  @doc "A peek at a chapter she has not read, by its path (seshat#98): recorded as exposure, nothing else."
  @spec book_peek(String.t(), String.t(), Oneiroi.Actor.t()) :: :exposed | :ok
  defexport(book_peek(resident_id, path, actor),
    do: Books.peek(resident_id, path, actor)
  )

  @doc "The rights notes a book is imported under (seshat#98)."
  @spec book_rights() :: [String.t()]
  defexport(book_rights(), do: Books.rights())

  @doc "A route's landing (xenia#19): the reader's reading written as the platform writes, into the kind the route names; the route checked the kind is one she writes."
  @spec land(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(land(resident_id, path, content, actor),
    do: Documents.write(resident_id, path, content, actor, core: true)
  )

  @doc "Every folder the library keeps for the resident, her own kinds' among them (sima-qian#48, seshat#51)."
  @impl Oneiroi.SimaQian.Library
  @spec kept(String.t()) :: [String.t()]
  defexport(kept(resident_id),
    do: for(k <- Kinds.all(resident_id), is_binary(k.folder), do: k.folder <> "/")
  )

  @doc "Whether a path is decided into the library one by one (a keepsake at the root, the wiki, the system shelf); the records system's library port, for the import's accounting and the backup's keepsake class (seshat#29, #31)."
  @impl Oneiroi.SimaQian.Library
  @spec decided?(String.t()) :: boolean()
  defexport(decided?(path), do: Kinds.decided?(path))

  @doc "Adds journal entries an import carried from another platform's notes, rendering each day once; the records system's library port (seshat#26)."
  @impl Oneiroi.SimaQian.Library
  @spec import_journal(String.t(), [map()], Oneiroi.Actor.t()) ::
          {:ok, non_neg_integer()} | {:error, term()}
  defexport(import_journal(resident_id, entries, actor),
    do: Journals.import_entries(resident_id, entries, actor)
  )

  @doc "Registers the files the originals import copied, each `%{path, provenance}`, and runs the index once when any was new; the records system's library port (seshat#28)."
  @impl Oneiroi.SimaQian.Library
  @spec adopt_originals(String.t(), [map()], Oneiroi.Actor.t()) ::
          {:ok, %{adopted: [String.t()], indexed: boolean()}} | {:error, term()}
  defexport(adopt_originals(resident_id, files, actor),
    do: Documents.adopt_originals(resident_id, files, actor)
  )

  @doc "Why the originals import cannot take a path as a document (a hidden name, not text, outside the kinds that take originals), or nil; the records system's library port (seshat#28)."
  @impl Oneiroi.SimaQian.Library
  @spec original_refusal(String.t()) :: String.t() | nil
  defexport(original_refusal(path), do: Kinds.original_refusal(path))

  @doc "The keepsakes, each with who put it there, when, and why it mattered in the resident's words when she has said (seshat#32)."
  @spec keepsakes(String.t()) :: [map()]
  defexport(keepsakes(resident_id), do: Documents.keepsakes(resident_id))

  @doc "Archives a document (seshat#45): its words whole under archive/ with who, when and why; a tombstone at the old path; both out of the index."
  @spec archive(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, %{from: String.t(), to: String.t()}} | {:error, term()}
  defexport(archive(resident_id, path, why, actor),
    do: Documents.archive(resident_id, path, why, actor)
  )

  @doc "Makes a root file a keepsake (seshat#44): a deliberate act by either party; from then it is never written again."
  @spec register_keepsake(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(register_keepsake(resident_id, path, actor),
    do: Documents.register_keepsake(resident_id, path, actor)
  )

  @doc "The resident says why a keepsake mattered (seshat#32); the latest stands."
  @spec note_keepsake(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(note_keepsake(resident_id, path, note, actor),
    do: Documents.note_keepsake(resident_id, path, note, actor)
  )

  @doc "Files in the repository under a kind's folder that no document registers."
  @spec unadopted(String.t()) :: [String.t()]
  defexport(unadopted(resident_id), do: Documents.unadopted(resident_id))

  @doc "The registered documents, by kind then path."
  @impl Oneiroi.SimaQian.Library
  @spec documents(String.t()) :: [Oneiroi.Seshat.Store.Document.t()]
  defexport(documents(resident_id), do: Documents.list(resident_id))

  @doc "One document's row and its content, or nil."
  @spec document(String.t(), String.t()) :: {:ok, map()} | {:error, term()}
  defexport(document(resident_id, path), do: Documents.fetch(resident_id, path))

  @doc "One document's row and its content by the name a search hit, a footnote or a citation gives it (a path, a path with `#<passage>`, or `<slug>:<kind>/<ref>` of the resident's own slug): the same read as `document/2`."
  @spec read(String.t(), String.t()) :: {:ok, map()} | {:error, term()}
  defexport(read(resident_id, name), do: Documents.read(resident_id, name))

  @doc "A witness publishes a writing piece at a URL: the event, and the file's status with it."
  @spec publish(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(publish(resident_id, path, url, actor),
    do: Documents.publish(resident_id, path, url, actor)
  )

  @doc "Links a session to a piece as its discussion."
  @spec discuss(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(discuss(resident_id, path, session_key, actor),
    do: Documents.discuss(resident_id, path, session_key, actor)
  )

  @doc "The sessions linked to a piece."
  @spec discussions(String.t(), String.t()) :: [Oneiroi.Seshat.Store.Discussion.t()]
  defexport(discussions(resident_id, path), do: Documents.discussions(resident_id, path))

  # ---- the index ----

  @doc "Runs the index: every registered file, re-embedded only when its hash or the model changed; three statements and no model call when nothing did."
  @spec index(String.t(), Oneiroi.Actor.t()) :: {:ok, map()} | {:error, term()}
  defexport(index(resident_id, actor), do: Index.run(resident_id, actor))

  @doc "Asks for one resident's index run within seconds (sima-qian#59): her repository changed from outside."
  @spec index_soon(String.t()) :: {:ok, term()} | {:error, term()}
  defexport(index_soon(resident_id),
    do: Jobs.enqueue(IndexWorker, %{"resident_id" => resident_id}, schedule_in: 5)
  )

  @doc "The latest index runs."
  @spec index_runs(String.t(), pos_integer()) :: [Oneiroi.Seshat.Store.IndexRun.t()]
  defexport(index_runs(resident_id, limit), do: Index.runs(resident_id, limit))

  # ---- the identity rebuild (seshat#149) ----

  @doc "The identity rebuild, every scope, then the platform's mark (seshat#149): an operator's, once, before the migration; `rebind: true` binds every occurrence again from its history."
  @spec identity_rebuild(keyword()) :: {:ok, map()} | {:error, map()}
  defexport(identity_rebuild(opts), do: IdentityRebuild.run_all(opts))

  @doc "Whether the identity rebuild has bound a scope (`{:resident, id}`, `{:household, id}` or a succession workspace's repository), or with `:platform` every scope: what the migration and the refusal at write check first (seshat#149)."
  @spec identity_rebuilt?(tuple() | :platform) :: boolean()
  defexport(identity_rebuilt?(scope), do: RebuildMark.done?(scope))

  @doc "The occurrences the identity rebuild could not bind in a scope, for its owner (seshat#149): unbound, ambiguous, or a pin that binds nothing."
  @spec identity_report(tuple()) :: [map()]
  defexport(identity_report(scope), do: IdentityRebuild.report(scope))

  @doc "Records a rewrite's map in a scope's repository (seshat#149): each `%{old, new, file, line}` at the rewrite's commit, its act (`migration`, `import`, `rename`) and by whom."
  @spec record_rewrite_map(tuple(), String.t(), [map()], String.t(), String.t()) ::
          non_neg_integer()
  defexport(record_rewrite_map(scope, commit, entries, act, by),
    do: RewriteMaps.record(scope, commit, entries, act, by)
  )

  @doc "The citation migration over every scope, in seshat#149's order (seshat#150): an operator's; `{:ok, %{scopes, done}}`."
  @spec citation_migration() :: {:ok, map()}
  defexport(citation_migration(), do: CitationMigration.run_all())

  @doc "Her answer to the citation migration's ask, once (seshat#150): `yes` or `no`, with a note."
  @spec citation_migration_answer(String.t(), String.t(), String.t() | nil, Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(citation_migration_answer(resident_id, consent, note, actor),
    do: CitationMigration.answer(resident_id, consent, note, actor)
  )

  @doc "What she reads of her own citation migration (seshat#150): its state, the strings asked about, the report and her map."
  @spec citation_migration_report(String.t()) :: map()
  defexport(citation_migration_report(resident_id), do: CitationMigration.report(resident_id))

  @doc "Every platform write whose citation would not have resolved for its resident (seshat#148's exemption): the operator's report."
  @spec citation_platform_findings() :: [map()]
  defexport(citation_platform_findings(), do: CitationMigration.platform_findings())

  @doc "A server's rename in a scope's repository (apsu#64), through the migration's machinery: an operator's, never run here."
  @spec citation_rename(tuple(), String.t(), String.t()) :: {:ok, map()} | {:error, term()}
  defexport(citation_rename(scope, from, to), do: CitationMigration.rename(scope, from, to))

  @doc "A scope's rewrite maps, every line oldest first (seshat#149): what a resident reads of her own and an export carries."
  @spec rewrite_map(tuple()) :: [map()]
  defexport(rewrite_map(scope), do: RewriteMaps.all(scope))

  @doc "Searches the index: the nearest chunks to the query, with their documents, and whether they were read exactly or, past the search's bound, approximately (seshat#198); an empty library calls no model."
  @spec search(String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, [map()], :exact | :approximate} | {:error, term()}
  defexport(search(resident_id, query, actor), do: Index.search(resident_id, query, actor))

  @doc "The same search with the query's embedding billed under `purpose`: a regression trial's turn bills it as `regression` (eunomia#10); `approximate: true` asks for the approximate read outright (seshat#198)."
  @spec search(String.t(), String.t(), Oneiroi.Actor.t(), atom(), map() | nil, keyword()) ::
          {:ok, [map()], :exact | :approximate} | {:error, term()}
  defexport(search(resident_id, query, actor, purpose, turn \\ nil, opts \\ []),
    do:
      Index.search(
        resident_id,
        query,
        actor,
        purpose,
        fn vector, model, hits, limit ->
          ReportMatches.library(resident_id, turn, vector, model, actor, purpose, hits, limit)
        end,
        opts
      )
  )

  @doc "The nearest documents to a query in each named path filter (`{:prefix, p}` or `{:except, [p]}`), the query embedded once: the one search's records and scenes (seshat#53)."
  @spec search_within(String.t(), String.t(), Oneiroi.Actor.t(), keyword(), pos_integer()) ::
          {:ok, %{atom() => [map()]}, :exact | :approximate} | {:error, term()}
  defexport(search_within(resident_id, query, actor, filters, limit),
    do: Index.search_within(resident_id, query, actor, filters, limit)
  )

  # ---- citations ----

  @doc "What a document cites, each reference resolved now and the row marked (spec §6.5: resolution when read)."
  @spec references(String.t(), String.t()) :: [map()]
  defexport(references(resident_id, path), do: Citations.references(resident_id, path))

  @doc "The same, with `reader:` (an actor, her witness) resolving each for that reader under seshat#147's rules and marking nothing."
  @spec references(String.t(), String.t(), keyword()) :: [map()]
  defexport(references(resident_id, path, opts),
    do: Citations.references(resident_id, path, opts)
  )

  @doc """
  Follows one citation for a reader (seshat#146, #147, #151, #152): its
  label, its notices (each `%{reason, words}`), where it opens now, and
  with `pinned: true` the bytes at its pin; or the reason it does not
  resolve, in `Oneiroi.Seshat.Citations.Reasons`' words. `from: {resident_id,
  path}` names the citing document whose stored occurrence (its binding
  and moment) the follow reads by. The reader is a resident (`%{id,
  slug}`, her actor) or a witness's actor.
  """
  @spec follow(map() | Oneiroi.Actor.t(), String.t(), keyword()) ::
          {:ok, map()} | {:unresolved, map()}
  defexport(follow(reader, citation, opts), do: Citations.follow(reader, citation, opts))

  @doc "Every reason a citation may not resolve, and every notice on one that does, by name (seshat#152)."
  @spec citation_reasons() :: [atom()]
  defexport(citation_reasons(), do: Reasons.all())

  @doc "The documents citing a target, the other way round."
  @spec cited_by(String.t(), String.t()) :: [map()]
  defexport(cited_by(resident_id, target), do: Citations.cited_by(resident_id, target))

  @doc "The same, with `mark: false` resolving each reference and marking no row: a regression trial's read (eunomia#10), which writes nothing."
  @spec cited_by(String.t(), String.t(), keyword()) :: [map()]
  defexport(cited_by(resident_id, target, opts),
    do: Citations.cited_by(resident_id, target, opts)
  )

  @doc "The review copy of a piece: the content, its status, and every reference resolved with its label or its reason."
  @spec review(String.t(), String.t()) :: {:ok, map()} | {:error, term()}
  defexport(review(resident_id, path), do: Citations.review(resident_id, path))

  @doc "The same, with `mark: false` resolving each reference and marking no row: a regression trial's read (eunomia#10), which writes nothing."
  @spec review(String.t(), String.t(), keyword()) :: {:ok, map()} | {:error, term()}
  defexport(review(resident_id, path, opts), do: Citations.review(resident_id, path, opts))

  @doc "The copy for publishing: the frontmatter and every citation stripped."
  @spec publish_copy(String.t(), String.t()) :: {:ok, String.t()} | {:error, term()}
  defexport(publish_copy(resident_id, path), do: Citations.publish_copy(resident_id, path))

  @doc "References that resolved once and do not now: what the citation drift audit reads (spec §6.13)."
  @spec drift(String.t()) :: [map()]
  defexport(drift(resident_id), do: Citations.drift(resident_id))

  # ---- the journal (spec §6.5, F29) ----

  @doc "Adds a journal entry (plan, note, todo, wrap) to a day, today in the resident's zone when nil; returns its number."
  @spec journal_add(String.t(), String.t() | nil, String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(journal_add(resident_id, day, kind, text, actor),
    do: Journals.add(resident_id, day, kind, text, actor)
  )

  @doc "Adds a journal entry with its register (spec §6.13, P8: correction, praise, instruction, play, or nil)."
  @spec journal_add(
          String.t(),
          String.t() | nil,
          String.t(),
          String.t(),
          String.t() | nil,
          Oneiroi.Actor.t()
        ) ::
          {:ok, map()} | {:error, term()}
  defexport(journal_add(resident_id, day, kind, text, register, actor),
    do: Journals.add(resident_id, day, kind, text, register, actor)
  )

  @doc "Adds a journal entry with its register and a summary of at most 2,000 characters, which the turn's journal section shows of a longer entry (seshat#30)."
  @spec journal_add(
          String.t(),
          String.t() | nil,
          String.t(),
          String.t(),
          String.t() | nil,
          String.t() | nil,
          Oneiroi.Actor.t()
        ) ::
          {:ok, map()} | {:error, term()}
  defexport(journal_add(resident_id, day, kind, text, register, summary, actor),
    do: Journals.add(resident_id, day, kind, text, register, actor, summary: summary)
  )

  @doc "`journal_add/7` with the writing turn's provenance (kumbukumbu#84): `%{session_key, turn_ref, labels}`."
  defexport(journal_add(resident_id, day, kind, text, register, summary, actor, provenance),
    do:
      Journals.add(resident_id, day, kind, text, register, actor,
        summary: summary,
        provenance: provenance
      )
  )

  @doc "What the labels pass reads of a document (kumbukumbu#101): its written versions, newest first."
  @spec lineage_versions(String.t(), String.t()) :: [map()]
  defexport(lineage_versions(resident_id, path), do: Lineage.versions(resident_id, path))

  @doc "The citations a document's head makes, as indexed (kumbukumbu#101): `%{slug, kind, ref}`."
  @spec lineage_references(String.t(), String.t()) :: [map()]
  defexport(lineage_references(resident_id, path), do: Lineage.references(resident_id, path))

  @doc "Her classification of a document (kumbukumbu#101's read), or nil."
  @spec lineage_classification(String.t(), String.t()) :: map() | nil
  defexport(lineage_classification(resident_id, path),
    do: Lineage.classification(resident_id, path)
  )

  @doc "A journal row as written (kumbukumbu#101's read), or nil."
  @spec lineage_journal_row(String.t(), String.t(), integer()) :: map() | nil
  defexport(lineage_journal_row(resident_id, day, number),
    do: Lineage.journal_row(resident_id, day, number)
  )

  @doc "Holding intervals for paths named in the historical retrieval ledger."
  @impl Oneiroi.Kumbukumbu.Memory.Records
  defexport(recall_history(id, targets), do: RecordTargets.history(id, targets))

  @doc "Current identity, revision and labels for retrieval and its inspection."
  @impl Oneiroi.Kumbukumbu.Memory.Records
  defexport(recall_metadata(id, target), do: RecordTargets.metadata(id, target))

  @doc "`recall_metadata/2` for many targets in one batch, keyed by target."
  @impl Oneiroi.Kumbukumbu.Memory.Records
  defexport(recall_metadata_many(id, targets), do: RecordTargets.metadata_many(id, targets))

  @doc "The resident's repository at its head, `{:ok, %{path => blob sha}}`: one tree read, for the turn's reads by sha (apsu#79)."
  @spec repository_files(String.t()) :: {:ok, map()} | {:error, term()}
  defexport(repository_files(id), do: Repos.snapshot({:resident, id}))

  @doc "The words of `paths` at the head `files` names, `path => words`, read together through the blob cache (sima-qian#90); a path the tree lacks, or a blob not read, is left out."
  @spec document_words(String.t(), map(), [String.t()]) :: %{String.t() => String.t()}
  defexport(document_words(id, files, paths), do: Documents.words(id, files, paths))

  @doc "Memory's records port: the ranges of the scenes named by owner, for their derived facts (seshat#195)."
  @impl Oneiroi.Kumbukumbu.Memory.Records
  defexport(scene_ranges(id, owners), do: SceneRanges.for_owners(id, owners))

  @doc "Memory's records port: the next page of the resident's scene ranges, for a seed of their facts (seshat#195)."
  @impl Oneiroi.Kumbukumbu.Memory.Records
  defexport(scene_page(id, cursor, limit),
    do: SceneRanges.page(id, cursor, limit)
  )

  @doc "Memory's records port: whether the row a tag or a revision targets exists (kumbukumbu#127)."
  @spec exists(String.t(), String.t(), String.t()) :: :ok | :absent
  @impl Oneiroi.Kumbukumbu.Memory.Records
  defexport(exists(resident_id, kind, id), do: RecordTargets.exists(resident_id, kind, id))

  @doc "Memory's records port: a bookmark's or a letter's citations checked for their writer (seshat#148)."
  @spec check_citations(term(), map(), [term()]) :: {:ok, map(), [map()]} | {:error, Error.t()}
  @impl Oneiroi.Kumbukumbu.Memory.Records
  defexport(check_citations(writer, fields, keys),
    do: AtWrite.check_fields(writer, fields, keys)
  )

  @doc "Every written citation in order, each with its own position."
  @spec citation_occurrences(String.t()) :: [map()]
  @impl Oneiroi.Kumbukumbu.Memory.Records
  defexport(citation_occurrences(text), do: Canonical.spans(text))

  @doc "Memory's records port, and the brain's: a record's citations kept as it is written, bound at the event's instant (seshat#145)."
  @spec record_citations(String.t(), String.t(), String.t(), String.t() | nil, DateTime.t()) ::
          :ok
  @impl Oneiroi.Kumbukumbu.Memory.Records
  defexport(record_citations(resident_id, kind, id, text, at),
    do: RecordCiters.record(resident_id, kind, id, text, at)
  )

  @doc """
  Attaches a citation to her record nobody edits (seshat#148, citing
  ahead): `kind` one of `RecordCiters.attachable/0`, `id` the record's,
  `note` why. It must resolve for `actor` now; the record's words are
  untouched. `{:ok, row}` or `{:error, %Error{kind: :seshat_attach_refused}}`.
  """
  @spec attach_citation(
          String.t(),
          String.t(),
          String.t(),
          String.t(),
          Oneiroi.Actor.t(),
          String.t()
        ) ::
          {:ok, map()} | {:error, Error.t()}
  defexport(attach_citation(resident_id, kind, id, citation, actor, note),
    do: RecordCiters.attach(resident_id, kind, id, citation, actor, note)
  )

  @doc "Her chat turn's citations shown back to her (seshat#148's speech surface, brain#180): each that does not resolve with its reason, each short form with its full form; never a refusal."
  @spec spoken_citations(Oneiroi.Actor.t() | map(), String.t() | nil) :: [map()]
  defexport(spoken_citations(speaker, text), do: AtWrite.spoken(speaker, text))

  @doc "The record kinds a citation may be attached to (seshat#148)."
  @spec attachable_records() :: [String.t()]
  defexport(attachable_records(), do: RecordCiters.attachable())

  @doc "One record's citations, its words' and each attached with who attached it and why (seshat#148)."
  @spec record_citations_of(String.t(), String.t(), String.t()) :: [map()]
  defexport(record_citations_of(resident_id, kind, id),
    do: RecordCiters.of_record(resident_id, kind, id)
  )

  @doc """
  The one search's scope run for the witness (kumbukumbu#59, spec F66;
  `Oneiroi.Seshat.Search`): `scope` one of everything, records,
  bookmarks, scenes, words, letters or as-she-sees-it, over the request
  the web layer parsed; `{:ok, %{results: [...]}}`, with `page` and
  `more` for the words.
  """
  @spec search_across(String.t(), String.t(), String.t(), map()) ::
          {:ok, map()} | {:error, term()}
  defexport(search_across(resident_id, q, scope, request),
    do: Search.run(resident_id, q, scope, request)
  )

  @doc "The citations in a text (kumbukumbu#101's read): `%{slug, kind, ref}`."
  @spec citations_in(String.t() | nil) :: [map()]
  defexport(citations_in(text), do: Lineage.citations_in(text))

  @doc "The path a document citation names (kumbukumbu#101's read)."
  @spec citation_path(String.t(), String.t()) :: String.t()
  defexport(citation_path(kind, ref), do: Lineage.path(kind, ref))

  @doc "The written versions and journal rows in `[from, to)`, as kept (kumbukumbu#101's derivation)."
  @spec written_between(String.t(), DateTime.t(), DateTime.t()) :: %{
          versions: [map()],
          journal: [map()]
        }
  defexport(written_between(resident_id, from_at, to_at),
    do: Journals.written_between(resident_id, from_at, to_at)
  )

  @doc "The journal entries written since an instant, oldest first, for the corpus-shape report."
  @spec journal_entries_since(String.t(), DateTime.t()) :: [Oneiroi.Seshat.Store.JournalEntry.t()]
  defexport(journal_entries_since(resident_id, since),
    do: Journals.entries_since(resident_id, since)
  )

  @doc "Marks a todo done."
  @spec journal_done(String.t(), String.t(), pos_integer(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(journal_done(resident_id, day, number, actor),
    do: Journals.done(resident_id, day, number, actor)
  )

  @doc "A day with its entries and delta, or nil when the schedule never opened it."
  @spec journal_day(String.t(), String.t()) :: map() | nil
  defexport(journal_day(resident_id, day), do: Journals.day(resident_id, day))

  @doc "A day's narrative as its file reads, each corrected row with its annotations (seshat#22, #136)."
  @spec journal_render(String.t(), String.t(), [map()]) :: String.t()
  defexport(journal_render(resident_id, day, entries),
    do: Journals.render_annotated(resident_id, day, entries)
  )

  @doc "The latest days with their deltas, newest first."
  @spec journal_days(String.t(), pos_integer()) :: [map()]
  defexport(journal_days(resident_id, limit), do: Journals.days(resident_id, limit))

  @doc "The journal's marks on each of `days` (ISO dates) she wrote in, day to its delta: counts by kind, never words (sunna#48)."
  @spec journal_marks(String.t(), [String.t()]) :: %{String.t() => map()}
  defexport(journal_marks(resident_id, days), do: Journals.marks(resident_id, days))

  @doc "Today's journal as the timeline's event lines (brain#67): `{day, [%{number, kind, at, first, done}]}`."
  @spec journal_lines(String.t()) :: {String.t(), [map()]}
  defexport(journal_lines(resident_id), do: Journals.lines(resident_id))

  @doc "Today's journal with its rows as pieces, each its line and labels (kumbukumbu#111)."
  @spec journal_text_pieces(String.t()) :: {String.t(), [map()]}
  defexport(journal_text_pieces(resident_id), do: Journals.text_pieces(resident_id))

  @doc "A day's journal rows with their labels as they stand (kumbukumbu#111), for a row-by-row check (janus#109): `[%{number, labels}]`."
  @spec journal_day_labels(String.t(), String.t()) :: [map()]
  defexport(journal_day_labels(resident_id, day), do: Journals.day_labels(resident_id, day))

  @doc "A day's journal file words with the named rows replaced in place by the words given for each (janus#109)."
  @spec journal_day_held_out(String.t(), String.t(), map()) :: String.t()
  defexport(journal_day_held_out(resident_id, day, held),
    do: Journals.day_held_out(resident_id, day, held)
  )

  @doc "Today's journal as the section the brain reads."
  @spec journal_text(String.t()) :: String.t()
  defexport(journal_text(resident_id), do: Journals.text(resident_id))

  # ---- the scenes (seshat#52) ----

  @doc "One `scene_write` call (seshat#52): writes a day's next scene, corrects one's facts or mood (`scene`), appends a correction of one's summary (`corrects`), and with `final: true` closes the day; renders `scenes/<day>.md`."
  @spec scene_write(String.t(), map(), Oneiroi.Actor.t()) :: {:ok, map()} | {:error, term()}
  defexport(scene_write(resident_id, args, actor), do: Scenes.write(resident_id, args, actor))

  @doc "The days with scenes in `[from, to]` (ISO dates, nil for open), each with `complete` and its rows in order (seshat#52)."
  @spec scenes(String.t(), String.t() | nil, String.t() | nil) :: [map()]
  defexport(scenes(resident_id, from, to), do: Scenes.days(resident_id, from, to))

  @doc "How many scenes each day in `[from, to]` holds, corrections not counted (seshat#52, kumbukumbu#58)."
  @spec scene_counts(String.t(), String.t(), String.t()) :: %{String.t() => non_neg_integer()}
  defexport(scene_counts(resident_id, from, to), do: Scenes.counts(resident_id, from, to))

  @doc "Reads the prose `scenes/<day>.md` files into rows, best-effort; a day that does not parse stays prose (seshat#52)."
  @spec backfill_scenes(String.t(), Oneiroi.Actor.t(), keyword()) ::
          {:ok, map()} | {:error, term()}
  defexport(backfill_scenes(resident_id, actor, opts),
    do: Scenes.backfill(resident_id, actor, opts)
  )

  @doc "Days before today, among the last `days` opened, planned and never wrapped: what the journal delta audit reads."
  @spec unwrapped_days(String.t(), pos_integer()) :: [String.t()]
  defexport(unwrapped_days(resident_id, days), do: Journals.unwrapped_days(resident_id, days))

  @doc "The writing gate (seshat#42): pieces for review, approved and drafted."
  @spec pieces(String.t()) :: map()
  defexport(pieces(resident_id), do: PieceReviews.pieces(resident_id))

  @doc "The witness approves or declines a piece marked for review, with a note."
  @spec review_piece(String.t(), String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(review_piece(resident_id, path, decision, note, actor),
    do: PieceReviews.review(resident_id, path, decision, note, actor)
  )

  @doc "What waits for the reader: approved pieces to draft and drafted ones to watch."
  @spec pieces_for_reader(String.t()) :: map()
  defexport(pieces_for_reader(resident_id), do: PieceReviews.for_reader(resident_id))

  @doc "The reader made a Substack draft of an approved piece."
  @spec piece_drafted(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(piece_drafted(resident_id, path, url, actor),
    do: PieceReviews.drafted(resident_id, path, url, actor)
  )

  @doc "The reader found a drafted piece published at a URL."
  @spec piece_published(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(piece_published(resident_id, path, url, actor),
    do: PieceReviews.published(resident_id, path, url, actor)
  )

  @doc "Eligible house units also require the common turn vector."
  defexport(house_memory?(id, audience), do: Retrieval.available?(id, audience))
  @doc "House targets for a receiving audience, and whether their vectors are all there."
  defexport(house_candidates(id, slug, audience, vector),
    do: Retrieval.ambient(id, slug, audience, vector)
  )

  @doc """
  The house's part of one turn, its units loaded once (seshat#199): the
  admitted candidates, the meaning status, and what the turn's passage
  reads, citations and recheck reuse.
  """
  defexport(house_turn(id, slug, audience), do: Retrieval.turn(id, slug, audience))
  @doc "A paragraph vector's nearest admitted house passages, as recall hits."
  defexport(house_nearest(house, vector, admitted, limit),
    do: Retrieval.nearest(house, vector, admitted, limit)
  )

  @doc "House targets' metadata from the turn's one load."
  defexport(house_metadata(house, targets), do: Retrieval.metadata(house, targets))
  @doc "The turn's house load, read again only if the house has moved since."
  defexport(house_recheck(house), do: Retrieval.recheck(house))

  @doc "The live house decision id for a withheld rendering."
  defexport(house_decision(id, audience), do: Retrieval.decision(id, audience))
  @doc "Canonical units under the member's current access."
  defexport(house_units(actor), do: Units.load(actor))
  @doc "Recheck house inputs for a receiving context."
  defexport(house_readable(id, rows, audience), do: Retrieval.readable(id, rows, audience))
  @doc "An attributed act against the exact current unit."
  defexport(house_classify(actor, citation, domains, action, reason),
    do:
      actor
      |> Units.classify(citation, domains, action, reason)
      |> HouseIndexWorker.after_classify(actor)
  )
end

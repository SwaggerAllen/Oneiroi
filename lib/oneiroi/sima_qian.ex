defmodule Oneiroi.SimaQian do
  @moduledoc """
  Export, replay, attestation, git providers, backups (spec §6.10).

  The event log is canonical and the repository is its projection and
  export: `records/events/<day>.jsonl` holds the resident's own stream,
  keys and rows in a fixed order, so an unchanged store exports identical
  bytes. A backup commit's message carries `Oneiroi-Sequence` and
  `Oneiroi-Root`, a Merkle root over the export, which is what makes a
  repository on a provider the platform does not host verifiable. A
  rebuild replays a repository into a fresh store as a new resident, told
  where it woke.

  Three cross-tenant jobs take the platform scope by name: the nightly
  backup and the attestation check walk every resident with a remote,
  and the rebuild's check for a repository already imported reads every
  resident's import row.
  """
  use Oneiroi.System, slug: :sima_qian

  use Boundary,
    top_level?: true,
    deps: [
      Oneiroi,
      Oneiroi.AgathosDaimon,
      # The household its repository belongs to, and its members, for the
      # copy a resident's backup carries (sima-qian#53).
      Oneiroi.Gaia,
      # Seeds an import carries from another platform's seedbed (sima-qian#19).
      Oneiroi.Ethos,
      Oneiroi.Eunomia,
      Oneiroi.Kumbukumbu,
      Oneiroi.Nisaba,
      Commanded,
      Commanded.Event.Handler,
      Commanded.Event.Upcaster,
      Ecto,
      Ecto.Query,
      EventStore,
      Jason,
      # The fork's and the cutover's copy in the database (sima-qian#72).
      Postgrex,
      DBConnection,
      Oban,
      # Gitea's API (sima-qian#55).
      Req,
      Req.Response
    ],
    exports: [
      # oneiroi:allow unwrapped_export the behaviour Seshat implements, named by config: a module, not a call
      Library,
      # oneiroi:allow unwrapped_export the behaviour Seshat's record kinds implement: a module, not a call
      RowsFile
    ]

  alias Oneiroi.SimaQian.Backup
  alias Oneiroi.SimaQian.ChatGPTImport
  alias Oneiroi.SimaQian.Cutover
  alias Oneiroi.SimaQian.DryRun
  alias Oneiroi.SimaQian.Export
  alias Oneiroi.SimaQian.Fork
  alias Oneiroi.SimaQian.Gitea
  alias Oneiroi.SimaQian.Import
  alias Oneiroi.SimaQian.LogCopy
  alias Oneiroi.SimaQian.Originals
  alias Oneiroi.SimaQian.Rebuild
  alias Oneiroi.SimaQian.RecordFiles
  alias Oneiroi.SimaQian.Repos
  alias Oneiroi.SimaQian.RowsFile

  @impl Oneiroi.Component
  def licensing, do: [distribution: :service, license: "AGPL-3.0-or-later"]

  @impl Oneiroi.Component
  def config do
    [
      {:import_max_bytes, "SIMA_QIAN_IMPORT_MAX_BYTES",
       cast: :integer,
       default: "524288000",
       tag: :bound,
       usage:
         "the largest ChatGPT export zip the upload takes, in bytes (sima-qian#47); a heavy export runs to a gigabyte, most of it media this import does not unpack"},
      {:export_batch, "SIMA_QIAN_EXPORT_BATCH",
       cast: :integer,
       default: "25",
       tag: :bound,
       usage:
         "how many events one read of the export decodes, and one batch of a day's lines holds at once (sima-qian#94): a day held whole, read, encoded and decoded again, was hundreds of megabytes on a long session's day, and the backup was killed for memory every night from 2026-12-15"},
      {:export_read_bytes, "SIMA_QIAN_EXPORT_READ_BYTES",
       cast: :integer,
       default: "2000000",
       tag: :bound,
       usage:
         "the most bytes of stored events one read of the export receives, its index's and a day's alike, a larger event read alone (sima-qian#101): a read's decoding peaks at some forty times its bytes, and bounded by its count alone a read of twenty-five 1.9 MB traversal runs took the node up by 1.7 to 2 GB in under two seconds, so the nightly backup killed the instance twice a day and landed nothing after 2026-12-12"},
      {:export_memory_bytes, "SIMA_QIAN_EXPORT_MEMORY_BYTES",
       cast: :integer,
       default: "1400000000",
       tag: :bound,
       usage:
         "the node's total memory past which the export waits before its next read (sima-qian#98): under the 2 GiB the instance is killed at, so a backup never takes the node over it on top of a turn; the nightly backup took it from 1.1 GB to the kill in nine seconds on 2026-12-24"},
      {:export_memory_wait_ms, "SIMA_QIAN_EXPORT_MEMORY_WAIT_MS",
       cast: :integer,
       default: "60000",
       tag: :bound,
       usage:
         "how long the export waits for the node's memory to come back under SIMA_QIAN_EXPORT_MEMORY_BYTES before it stops, named, for its job to retry later (sima-qian#98)"},
      {:record_files_batch, "SIMA_QIAN_RECORD_FILES_BATCH",
       cast: :integer,
       default: "50",
       tag: :bound,
       usage:
         "how many of a session's messages one read of a record file's rendering holds at once (sima-qian#95): a coder's session runs to thousands of turns, and reading it whole on every captured turn grew each turn's job with the session"},
      {:record_file_bytes, "SIMA_QIAN_RECORD_FILE_BYTES",
       cast: :integer,
       default: "262144",
       tag: :bound,
       usage:
         "how large a session's own file under records/transcripts/ grows before it stops and points to its turns' files (sima-qian#78): a main session runs to megabytes, and it is rewritten on every turn"},
      {:root, "SIMA_QIAN_ROOT",
       default: "/var/lib/oneiroi/sima_qian",
       usage:
         "the directory each resident's working repository lives under, one subdirectory per resident id"},
      {:transplant_batch, "SIMA_QIAN_TRANSPLANT_BATCH",
       cast: :integer,
       default: "250",
       tag: :bound,
       usage:
         "how many of a resident's events a fork or a cutover copies before it pauses (sima-qian#71): every projector folds each copy, and a whole life appended at once starved the event store's pool and took the app down"},
      {:transplant_pause_ms, "SIMA_QIAN_TRANSPLANT_PAUSE_MS",
       cast: :integer,
       default: "1000",
       tag: :bound,
       usage:
         "how long a fork or a cutover waits between batches, in milliseconds (sima-qian#71), so the projectors fold one batch before the next arrives"},
      {:fork_batch, "SIMA_QIAN_FORK_BATCH",
       cast: :integer,
       default: "2000",
       tag: :bound,
       usage:
         "how many of one of her streams' events a fork copies in one batch, each its own transaction, recorded as it lands and retried alone (sima-qian#81): her whole history in one statement stalled the platform's reads for seven minutes (2026-12-02)"},
      {:fork_rows, "SIMA_QIAN_FORK_ROWS",
       cast: :integer,
       default: "2000",
       tag: :bound,
       usage:
         "how many of her rows in one table a fork copies in one batch, in a unique index's order, the batch's progress written in its own transaction (sima-qian#81)"},
      {:fork_pause_ms, "SIMA_QIAN_FORK_PAUSE_MS",
       cast: :integer,
       default: "250",
       tag: :bound,
       usage:
         "how long a fork waits after each batch lands, in milliseconds (sima-qian#81), so the database writes and serves other reads between batches rather than saturating"},
      {:fork_batch_tries, "SIMA_QIAN_FORK_BATCH_TRIES",
       cast: :integer,
       default: "3",
       tag: :bound,
       usage:
         "how many times a fork tries one batch before the fork stops there, to resume at that batch on its job's next attempt (sima-qian#81); each try after the first waits the pause times the try"},
      {:commit_bytes, "SIMA_QIAN_COMMIT_BYTES",
       cast: :integer,
       default: "8000000",
       tag: :bound,
       usage:
         "the most raw content one backup commit sends to the repository, in bytes; a class's changes past it go in further commits, a larger file alone (sima-qian#82), so no one call has Gitea hold a whole history"},
      {:commit_file_bytes, "SIMA_QIAN_COMMIT_FILE_BYTES",
       cast: :integer,
       default: "268435456",
       tag: :bound,
       usage:
         "the largest single file a backup sends to the repository, in bytes (sima-qian#102): a day's lines past it are written in parts each under it; Gitea holds a change-files call whole, so any other larger file is left out by name, the rest of its day lands and the run fails without that day's watermark; this node streams what it sends whatever the size, so the bound is the repository server's memory, not this node's"},
      {:export_disk_bytes, "SIMA_QIAN_EXPORT_DISK_BYTES",
       cast: :integer,
       default: "1200000000",
       tag: :bound,
       usage:
         "the most bytes a backup's staging directory in the temp dir holds before its export writes another day, or it stops by name (sima-qian#102): the temporary storage is 2GB on Render, and the instance was evicted past it (2026-12-26); a catch-up stages a day at a time, so the bound is on a day, never the backlog"},
      {:commit_files, "SIMA_QIAN_COMMIT_FILES",
       cast: :integer,
       default: "200",
       tag: :bound,
       usage:
         "the most files one backup commit changes (sima-qian#82); a class's changes past it go in further commits"},
      {:blob_cache_bytes, "SIMA_QIAN_BLOB_CACHE_BYTES",
       cast: :integer,
       default: "268435456",
       tag: :bound,
       usage:
         "the most bytes the blob cache holds before it sheds a tenth of its entries, and sixteen times the largest single entry it keeps (sima-qian#90); bounded by entries alone it held whole transcripts and the instance ran out of memory (2026-12-13)"},
      {:blob_reads, "SIMA_QIAN_BLOB_READS",
       cast: :integer,
       default: "16",
       tag: :bound,
       usage:
         "how many blobs one listing reads from Gitea at once when the cache does not hold them (sima-qian#90); read one at a time, a cold house shelf waited a round trip per file"},
      {:write_wait_ms, "SIMA_QIAN_WRITE_WAIT_MS",
       cast: :integer,
       default: "30000",
       tag: :bound,
       usage:
         "how long a write to a Gitea repository waits for that repository's earlier writes on this node, in milliseconds, before it is refused as busy (sima-qian#87); two at once raced Gitea's branch and one lost (2026-12-06)"},
      {:head_tries, "SIMA_QIAN_HEAD_TRIES",
       cast: :integer,
       default: "3",
       tag: :bound,
       usage:
         "how many times in all a write is sent to Gitea while Gitea refuses it only because the branch moved under it (`cannot lock ref`, sima-qian#87)"},
      {:head_backoff_ms, "SIMA_QIAN_HEAD_BACKOFF_MS",
       cast: :integer,
       default: "250",
       tag: :bound,
       usage:
         "how long a write waits before it is sent again after Gitea refused it for a moved branch, in milliseconds, times the try's number (sima-qian#87)"},
      {:watermark_seconds, "SIMA_QIAN_WATERMARK_SECONDS",
       cast: :integer,
       default: "60",
       tag: :bound,
       usage:
         "how far behind capture the export stays, so a turn still being written is never half-exported (spec §6.10)"},
      {:import_schemes, "SIMA_QIAN_IMPORT_SCHEMES",
       cast: &__MODULE__.cast_schemes/1,
       default: "https",
       usage:
         "the URL schemes an import may clone from, comma-separated: https alone in production, because a bare path or file URL from a request would clone a directory on this host, another resident's working repository among them; a self-hoster importing from disk adds file"},
      {:household_travels, "SIMA_QIAN_HOUSEHOLD_TRAVELS",
       cast: &__MODULE__.cast_on_off/1,
       default: "on",
       usage:
         "whether a resident's backup carries a copy of its household's repository under household/, titled by the membership (sima-qian#53): on is the resident's lean on the open question of export travel (design household-communication §8), off makes no copy and leaves one already committed as it was"},
      # Where every repository is read and written (sima-qian#57). Local
      # until an operator turns Gitea on, once its admin token is set: the
      # boot after that moves the records disk over (sima-qian#58), so
      # there is never a build reading a Gitea it cannot reach.
      {:repos_client, "SIMA_QIAN_REPOS",
       cast: &__MODULE__.cast_repos_client/1,
       default: "local",
       usage:
         "which repositories' port answers every read and write: gitea (the source of truth, once SIMA_QIAN_GITEA_URL and SIMA_QIAN_GITEA_TOKEN are set; the boot after the switch moves the records disk over) or local (a git repository per resident and household on the records disk: test, development, a self-hoster without Gitea, and production until the switch)"},
      {:gitea_client, "SIMA_QIAN_GITEA_CLIENT",
       cast: &__MODULE__.cast_gitea_client/1,
       default: "http",
       usage:
         "which repositories' port implementation answers: http (Gitea's API) in every real build, fake in test"},
      {:remote_check_client, "SIMA_QIAN_REMOTE_CHECK_CLIENT",
       cast: &__MODULE__.cast_remote_check_client/1,
       default: "github",
       usage:
         "which port asks a backup remote's host whether it is private and the token may push (sima-qian#65): github (GitHub's API) in every real build, fake in test"},
      {:gitea_url, "SIMA_QIAN_GITEA_URL",
       required: false,
       usage:
         "the Gitea service's base URL, e.g. https://oneiroi-git.onrender.com (sima-qian#55): where repositories are pushed and witnesses sign in"},
      {:gitea_token, "SIMA_QIAN_GITEA_TOKEN",
       secret: true,
       required: false,
       usage:
         "an admin user's Gitea token with every scope the admin API needs (sima-qian#55); unset, nothing is sent to Gitea"},
      {:gitea_admin, "SIMA_QIAN_GITEA_ADMIN",
       default: "oneiroi-admin",
       usage:
         "the login of the Gitea admin whose token the core writes with (sima-qian#59): a push by it is the core's own write, never one from outside"},
      {:gitea_webhook_secret, "SIMA_QIAN_GITEA_WEBHOOK_SECRET",
       secret: true,
       required: false,
       usage:
         "the secret of Gitea's system webhook (sima-qian#59), which signs each push so a push from outside re-indexes its resident's library; unset, the webhook is refused"},
      {:library, "SIMA_QIAN_LIBRARY",
       cast: &__MODULE__.cast_library/1,
       default: "seshat",
       usage:
         "which library port implementation adopts an imported repository's files (`Oneiroi.SimaQian.Library`): seshat, the library, in every build so far"}
    ]
  end

  @doc false
  def cast_schemes(value) when is_binary(value) do
    schemes = value |> String.split(",") |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == ""))

    if schemes == [] do
      # oneiroi:allow error_site: Oneiroi.Config's cast contract, a report line at boot
      {:error, "is empty, expected a comma-separated list"}
    else
      {:ok, schemes}
    end
  end

  def cast_schemes(other) do
    # oneiroi:allow error_site: Oneiroi.Config's cast contract, a report line at boot
    {:error, "is #{inspect(other)}, expected a comma-separated list"}
  end

  @doc false
  def cast_on_off("on"), do: {:ok, true}
  def cast_on_off("off"), do: {:ok, false}

  def cast_on_off(other) do
    # oneiroi:allow error_site: Oneiroi.Config's cast contract, a report line at boot
    {:error, "is #{inspect(other)}, expected on or off"}
  end

  # The module as an atom rather than an alias, as the schedule names
  # its wake (sunna#12): the library reads this system for the
  # repository's path, so an alias here is the cycle the port avoids.
  @doc false
  def cast_library("seshat"), do: {:ok, :"Elixir.Oneiroi.Seshat"}

  def cast_library(other) do
    # oneiroi:allow error_site: Oneiroi.Config's cast contract, a report line at boot
    {:error, "is #{inspect(other)}, expected \"seshat\""}
  end

  @doc false
  def cast_repos_client("gitea"), do: {:ok, :"Elixir.Oneiroi.SimaQian.Repos.Gitea"}
  def cast_repos_client("local"), do: {:ok, :"Elixir.Oneiroi.SimaQian.Repos.Local"}

  def cast_repos_client(other) do
    # oneiroi:allow error_site: Oneiroi.Config's cast contract, a report line at boot
    {:error, "is #{inspect(other)}, expected \"gitea\" or \"local\""}
  end

  @doc false
  def cast_gitea_client("http"), do: {:ok, :"Elixir.Oneiroi.SimaQian.Gitea.HTTP"}
  def cast_gitea_client("fake"), do: {:ok, :"Elixir.Oneiroi.SimaQian.Gitea.Fake"}

  def cast_gitea_client(other) do
    # oneiroi:allow error_site: Oneiroi.Config's cast contract, a report line at boot
    {:error, "is #{inspect(other)}, expected \"http\" or \"fake\""}
  end

  @doc false
  def cast_remote_check_client("github"),
    do: {:ok, :"Elixir.Oneiroi.SimaQian.RemoteCheck.GitHub"}

  def cast_remote_check_client("fake"), do: {:ok, :"Elixir.Oneiroi.SimaQian.RemoteCheck.Fake"}

  def cast_remote_check_client(other) do
    # oneiroi:allow error_site: Oneiroi.Config's cast contract, a report line at boot
    {:error, "is #{inspect(other)}, expected \"github\" or \"fake\""}
  end

  @impl Oneiroi.Component
  def externals do
    [
      {:remote_check,
       adapter: Oneiroi.SimaQian.RemoteCheck.GitHub,
       fake: Oneiroi.SimaQian.RemoteCheck.Fake,
       kill_switch: :sima_qian_remote_check_off,
       classification: :operational},
      {:gitea,
       adapter: Oneiroi.SimaQian.Gitea.HTTP,
       fake: Oneiroi.SimaQian.Gitea.Fake,
       kill_switch: :sima_qian_gitea_off,
       classification: :customer_content}
    ]
  end

  @impl Oneiroi.Component
  def feature_flags, do: [:sima_qian_gitea_off, :sima_qian_remote_check_off]

  @impl Oneiroi.Component
  def processes, do: [{:sima_qian_blobs, :local}, {:sima_qian_write_locks, :local}]

  @impl Oneiroi.Component
  def children,
    do: [
      Oneiroi.SimaQian.Repos.Cache,
      # One write at a time per Gitea repository (sima-qian#87).
      Oneiroi.SimaQian.Repos.WriteLock,
      Oneiroi.SimaQian.GiteaMigration,
      # A workspace's readers on Gitea follow its roster (sima-qian#76).
      Oneiroi.SimaQian.Handlers.WorkspaceReaders,
      # A record that is not a file rendered as one on its write (sima-qian#78).
      Oneiroi.SimaQian.Handlers.RecordFiles
    ]

  @impl Oneiroi.Component
  def oban_queues do
    [
      {:sima_qian_nightly,
       cron: [
         {"0 3 * * *", Oneiroi.SimaQian.BackupWorker},
         {"30 4 * * *", Oneiroi.SimaQian.AttestationWorker}
       ]},
      # A read taken back on Gitea when a witness leaves a workspace (sima-qian#76).
      {:sima_qian_gitea, []},
      # Each record's own file, rendered on its write, and their backfill (sima-qian#78).
      {:sima_qian_records, []}
    ]
  end

  @impl Oneiroi.Component
  defdelegate errors, to: Oneiroi.SimaQian.Errors, as: :all

  @impl Oneiroi.Component
  def telemetry_events,
    do: [
      [:oneiroi, :sima_qian, :backup],
      [:oneiroi, :sima_qian, :rebuild],
      [:oneiroi, :sima_qian, :fork_batch],
      [:oneiroi, :sima_qian, :import]
    ]

  @doc "Sets the resident's remote; the token is encrypted before it enters the log and redacted from every export."
  @spec set_remote(String.t(), String.t(), String.t() | nil, Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(set_remote(resident_id, url, token, actor),
    do: Backup.set_remote(resident_id, url, token, actor)
  )

  @doc "The witness's set of a backup remote (sima-qian#65): its shape, its host asked, unpushable refused, public kept and answered for the warning."
  defexport(set_remote_checked(resident_id, url, token, actor),
    do: Backup.set_remote_checked(resident_id, url, token, actor)
  )

  @doc "Exports, commits by class with the attestation trailers, and pushes; the nightly job's unit."
  @spec backup(String.t(), Oneiroi.Actor.t()) :: {:ok, map()} | {:error, term()}
  defexport(backup(resident_id, actor), do: Backup.run(resident_id, actor))

  @doc ~s{Renders one record's own file(s) into her repository now (sima-qian#78): "transcript" with a key, "turn" with a key and a turn, "bookmark", "letter" or "self_letter" with a number.}
  @spec render_record(String.t(), String.t(), map()) :: :ok | {:error, term()}
  defexport(render_record(resident_id, record, args),
    do: RecordFiles.write(resident_id, record, args)
  )

  @doc "Where a record's own file is in her repository (sima-qian#78): `:transcript` by key, `:turn` by `{key, ref}`, `:bookmark`, `:letter`, `:self_letter` by number."
  @spec record_path(atom(), term()) :: String.t()
  defexport(record_path(kind, key), do: RecordFiles.path(kind, key))

  @doc "Removes the working repository of a resident deleted before their first turn (agathos-daimon#49); the log keeps the tombstone."
  @spec discard_repository(String.t()) :: :ok
  defexport(discard_repository(resident_id), do: Backup.discard(resident_id))

  @doc "A succession's fork copy of the resident as she stands now (sima-qian#67): `{:ok, %{copy_id, sequence, commit, events}}`; Janus calls it (janus#4)."
  @spec succession_fork(String.t(), Oneiroi.Actor.t()) :: {:ok, map()} | {:error, term()}
  defexport(succession_fork(resident_id, actor), do: Fork.make(resident_id, actor))

  @doc "`succession_fork/2` as one attempt named `key` (sima-qian#81): a later call with the same key resumes the copy where the last stopped, and returns the copy once it is made."
  @spec succession_fork(String.t(), Oneiroi.Actor.t(), String.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(succession_fork(resident_id, actor, key),
    do: Fork.make(resident_id, actor, key: key)
  )

  @doc "Removes one copy a fork made that no succession recorded (sima-qian#72)."
  @spec succession_remove(String.t()) :: {:ok, String.t()} | {:error, term()}
  defexport(succession_remove(copy),
    do: with(:ok <- LogCopy.remove(copy), do: {:ok, copy})
  )

  @doc "Removes every copy of hers a fork left behind (sima-qian#72), keeping those named in `keep`."
  @spec succession_sweep(String.t(), [String.t()]) :: {:ok, [String.t()]}
  defexport(succession_sweep(resident_id, keep),
    do: LogCopy.sweep(resident_id, keep)
  )

  @doc "Whether `url` can hold a succession's backup (janus#5): its shape, then its host asked; `{:ok, %{visibility, push}}`, an unpushable remote refused; Janus records it."
  @spec succession_backup_check(String.t(), term()) :: {:ok, map()} | {:error, term()}
  defexport(succession_backup_check(url, token),
    do: Backup.check_remote(url, token)
  )

  @doc "A succession's cutover, in place under her id or on a rehearsal's scratch copy (sima-qian#68)."
  @spec succession_cutover(map(), Oneiroi.Actor.t()) :: {:ok, map()} | {:error, term()}
  defexport(succession_cutover(plan, actor), do: Cutover.run(plan, actor))

  @doc "Discards a succession's fork copy, and nothing that is not one (sima-qian#70)."
  @spec discard_fork(String.t()) :: :ok | {:error, term()}
  defexport(discard_fork(copy), do: Cutover.discard(copy))

  @doc "Whether a succession's fork copy still holds a life of its own since the fork, which a cutover's step 2 carries away (janus#150)."
  @spec fork_life_held?(String.t()) :: boolean()
  defexport(fork_life_held?(copy), do: LogCopy.own_life?(copy))

  @doc "The resident tables a cutover clears, and those it keeps by name (sima-qian#68)."
  @spec cutover_tables() :: map()
  defexport(cutover_tables(), do: Cutover.tables())

  @doc "Rebuilds a repository into a fresh store as a new resident under `witness_account_id`."
  @spec rebuild(String.t(), String.t(), Oneiroi.Actor.t()) :: {:ok, map()} | {:error, term()}
  defexport(rebuild(url, witness_account_id, actor),
    do: Rebuild.run(url, witness_account_id, actor)
  )

  @doc "Imports a repository as a new resident under `witness_account_id`: the rebuild, then the root's files seeded, the folders adopted and indexed, and what did not transfer named (spec §6.2, §9)."
  @spec import_resident(String.t(), map(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(import_resident(url, attrs, witness_account_id, actor),
    do: Import.run(url, attrs, witness_account_id, actor)
  )

  @doc "Imports the originals of the resident's memory from its source repository at a pinned commit, byte for byte, each registered with its provenance (sima-qian#40); the witness's."
  @spec import_originals(String.t(), map(), Oneiroi.Actor.t()) :: {:ok, map()} | {:error, term()}
  defexport(import_originals(resident_id, request, actor),
    do: Originals.run(resident_id, request, actor)
  )

  @doc "The resident's working repository on disk, made a repository if it is not one: where the library's files live (spec §6.5)."
  defexport(repository_dir(resident_id), test: true, do: Backup.repository_dir(resident_id))

  @doc """
  A push Gitea reports (sima-qian#59), its signature checked over the
  bytes as they arrived: `{:ok, {:resident, id}}` when it came from
  outside into a resident's repository, `{:ok, :ignored}` for the core's
  own writes, the household's repository, another branch or a repository
  no resident has.
  """
  @spec gitea_pushed(binary(), String.t() | nil) ::
          {:ok, {:resident, String.t()} | :ignored} | {:error, term()}
  defexport(gitea_pushed(raw, signature), do: Gitea.pushed(raw, signature))

  @doc "Where a witness reaches Gitea (sima-qian#55): the server, the user and the repositories they read, or nil when it is not set up."
  @spec gitea_access(String.t()) :: map() | nil
  defexport(gitea_access(account_id), do: Gitea.access(account_id))

  @doc "Sets the witness's Gitea password, making the user if there is none (sima-qian#55)."
  @spec gitea_set_password(String.t(), String.t(), String.t()) :: :ok | {:error, term()}
  defexport(gitea_set_password(account_id, email, password),
    do: Gitea.set_password(account_id, email, password)
  )

  @doc "Recomputes the root over a resident's export and compares it with the last backup's."
  @spec attest(String.t(), Oneiroi.Actor.t()) ::
          {:ok, :held | :mismatch | :none} | {:error, term()}
  defexport(attest(resident_id, actor), do: Backup.attest(resident_id, actor))

  @doc "Takes a ChatGPT export's zip into a resident's records (sima-qian#47): what came across, and the report's path and text for the library."
  @spec import_chatgpt(String.t(), Path.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(import_chatgpt(resident_id, zip, witness_account_id, actor),
    do: ChatGPTImport.run_zip(resident_id, zip, witness_account_id, actor)
  )

  # The repository port (spec §6.10): every call other systems make on a
  # repository, each naming it `{kind, id}` as the port itself does. A
  # succession workspace's repository is the exception: only the library's
  # workspace front and the port itself name one, so its log is read by
  # the workspace's id (`workspace_log/3`).

  @typedoc "A repository the port reads and writes: a resident's, a household's or a succession workspace's, `{kind, id}`."
  @type repo :: Repos.repo()

  @doc "The platform's own commit author, for what no member wrote."
  @spec repo_platform() :: Repos.author()
  defexport(repo_platform(), span: false, do: Repos.platform())

  @doc "The commit author for an actor (sima-qian#52, #57): the resident under her name, her witness as her witness, anything else the platform."
  @spec repo_author(Oneiroi.Actor.t() | term()) :: Repos.author()
  defexport(repo_author(actor), do: Repos.author(actor))

  @doc "A file's bytes and blob sha at the head, or `sima_qian_repos_absent`."
  @spec repo_read(repo(), String.t()) :: {:ok, binary(), String.t()} | {:error, term()}
  defexport(repo_read(repo, path), do: Repos.read(repo, path))

  @doc "A file's bytes at the head, or nil."
  @spec repo_text(repo(), String.t()) :: binary() | nil
  defexport(repo_text(repo, path), do: Repos.text(repo, path))

  @doc "Whether a file is at the head."
  @spec repo_exists?(repo(), String.t()) :: boolean()
  defexport(repo_exists?(repo, path), do: Repos.exists?(repo, path))

  @doc "The files under `prefix` at the head, `%{path, sha}` each."
  @spec repo_list(repo(), String.t()) ::
          {:ok, [%{path: String.t(), sha: String.t()}]} | {:error, term()}
  defexport(repo_list(repo, prefix), do: Repos.list(repo, prefix))

  @doc "Writes `changes` as one commit under `author` (sima-qian#57); `sima_qian_repos_conflict` when a change's condition no longer holds, `{:ok, :nothing}` for no changes."
  @spec repo_write(repo(), [Repos.change()], String.t(), Repos.author()) ::
          {:ok, String.t() | :nothing} | {:error, term()}
  defexport(repo_write(repo, changes, message, author),
    do: Repos.write(repo, changes, message, author)
  )

  @doc "The repository's commits, or one path's (nil for the whole), newest first, each with its author (brain#46)."
  @spec repo_log(repo(), String.t() | nil, pos_integer()) :: {:ok, [map()]} | {:error, term()}
  defexport(repo_log(repo, path, limit), do: Repos.log(repo, path, limit))

  @doc "The history of a succession workspace's repository (sima-qian#75), or one path in it, newest first, each commit with its author: its queue's heads (sunna#135). Taken by the workspace's id, never as a repository named outside the workspace front."
  @spec workspace_log(String.t(), String.t() | nil, pos_integer()) ::
          {:ok, [map()]} | {:error, term()}
  defexport(workspace_log(workspace_id, path, limit),
    do: Repos.workspace_log(workspace_id, path, limit)
  )

  @doc "The commits that changed one path, newest first, each with the blob the path held after it (sima-qian#49)."
  @spec repo_history(repo(), String.t(), pos_integer()) :: {:ok, [map()]} | {:error, term()}
  defexport(repo_history(repo, path, limit), do: Repos.history(repo, path, limit))

  @doc "One blob's bytes by its sha, through the cache."
  @spec repo_blob(repo(), String.t()) :: {:ok, binary()} | {:error, term()}
  defexport(repo_blob(repo, sha), do: Repos.blob(repo, sha))

  @doc "Several blobs' bytes, `%{sha => bytes}` (sima-qian#90); one that could not be read is left out."
  @spec repo_blobs(repo(), [String.t()]) :: %{String.t() => binary()}
  defexport(repo_blobs(repo, shas), do: Repos.blobs(repo, shas))

  @doc "The repository at its head, `%{path => sha}`."
  @spec repo_snapshot(repo()) :: {:ok, %{String.t() => String.t()}} | {:error, term()}
  defexport(repo_snapshot(repo), do: Repos.snapshot(repo))

  @doc "The repository's snapshot and the head read to get it, nil before the first commit."
  @spec repo_snapshot_with_head(repo()) ::
          {:ok, %{String.t() => String.t()}, String.t() | nil} | {:error, term()}
  defexport(repo_snapshot_with_head(repo), do: Repos.snapshot_with_head(repo))

  @doc "The commit `main` is at, nil before the first (sima-qian#61)."
  @spec repo_head(repo()) :: {:ok, String.t() | nil} | {:error, term()}
  defexport(repo_head(repo), do: Repos.head(repo))

  @doc "The one commit a short sha names (sima-qian#89): `{:ok, full_sha}`, or refused as absent or as ambiguous."
  @spec repo_resolve(repo(), String.t()) :: {:ok, String.t()} | {:error, term()}
  defexport(repo_resolve(repo, sha), do: Repos.resolve(repo, sha))

  @doc "The repository as it stood at `commit`, full or short (sima-qian#61), `%{path => sha}`."
  @spec repo_snapshot_at(repo(), String.t()) ::
          {:ok, %{String.t() => String.t()}} | {:error, term()}
  defexport(repo_snapshot_at(repo, commit), do: Repos.snapshot_at(repo, commit))

  @doc "A file's bytes as it stood at `commit`, full or short (sima-qian#61), or nil."
  @spec repo_text_at(repo(), String.t(), String.t()) :: binary() | nil
  defexport(repo_text_at(repo, commit, path), do: Repos.text_at(repo, commit, path))

  @doc "Several files' bytes as they stood at one `commit` (sima-qian#93), `%{path => bytes}`; a path the commit lacks is left out."
  @spec repo_texts_at(repo(), String.t(), [String.t()]) :: %{String.t() => binary()}
  defexport(repo_texts_at(repo, commit, paths), do: Repos.texts_at(repo, commit, paths))

  @doc "A file's bytes in a snapshot `repo_snapshot/1` or `repo_snapshot_at/2` took, through the cache, or nil."
  @spec repo_at(repo(), %{String.t() => String.t()}, String.t()) :: binary() | nil
  defexport(repo_at(repo, snapshot, path), do: Repos.at(repo, snapshot, path))

  @doc "The paths of a snapshot under `prefix`, sorted."
  @spec repo_under(%{String.t() => String.t()}, String.t()) :: [String.t()]
  defexport(repo_under(snapshot, prefix), span: false, do: Repos.under(snapshot, prefix))

  @doc "The files a rows renderer writes for `key` from `rows`."
  defexport(rows_files(renderer, key, rows), span: false, do: RowsFile.files(renderer, key, rows))

  @doc "An import's dry run: what it would make, nothing written."
  defexport(import_dry_run(source, attrs, witness_account_id, actor),
    do: DryRun.run(source, attrs, witness_account_id, actor)
  )

  @doc "A dry run's outcome as markdown."
  defexport(import_dry_run_markdown(outcome), span: false, do: DryRun.markdown(outcome))

  @doc "Writes the resident's export into `dir`."
  defexport(export_write(resident_id, dir, opts \\ []), do: Export.write(resident_id, dir, opts))

  @doc "Makes a bare repository at `path`."
  # Aliased inside, as household_dir/1's is: in a build without test
  # exports, a top-level alias would be unused.
  defexport git_init_bare(path), test: true do
    alias Oneiroi.SimaQian.Git
    Git.init_bare(path)
  end

  @doc "The household's working repository, whether or not it is one yet."
  defexport household_dir(household_id), test: true do
    alias Oneiroi.SimaQian.Household
    Household.dir(household_id)
  end

  @doc "The resident's working repository, whether or not it is one yet."
  defexport(backup_dir(resident_id), test: true, do: Backup.dir(resident_id))
end

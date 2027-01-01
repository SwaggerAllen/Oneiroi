defmodule Oneiroi.Apsu do
  @moduledoc """
  The platform system (spec §6.16): fleet pins, the configuration module,
  deploy, observability, the status page. It owns the persistence spine
  (plan P0.2): the one Repo and the migrator, the event store and the
  Commanded application, Oban with the queues every system declares, the
  vault, the injected clock, and the audit checks that are Oneiroi's own
  (`gates`, `skips`, `tables`, `free_text`,
  `error_site`, `projector_scope`, `tenant_predicate`, `vector_index`, `subscriptions`, `docs`,
  `spec_features`).
  """
  use Oneiroi.System, slug: :apsu

  require Logger

  alias Oneiroi.Component.Composer

  alias Ecto.Adapters.SQL
  alias Oneiroi.Apsu.Error
  alias Oneiroi.Apsu.Health
  alias Oneiroi.Apsu.Notices
  alias Oneiroi.Apsu.OpsActions
  alias Oneiroi.Apsu.Origins
  alias Oneiroi.Apsu.Queue
  alias Oneiroi.Apsu.ServerKey
  alias Oneiroi.Apsu.SpanReads
  alias Oneiroi.Apsu.Spans
  alias Oneiroi.Apsu.Storage
  alias Oneiroi.Apsu.SubscriptionLag
  alias Oneiroi.Apsu.Vault
  alias Oneiroi.Ref.Grammar

  @impl Oneiroi.Component
  def licensing, do: [distribution: :service, license: "AGPL-3.0-or-later"]

  @impl Oneiroi.Component
  def config do
    [
      # The memory watch (apsu#67).
      {:memory_watch_ms, "APSU_MEMORY_WATCH_MS",
       cast: :integer,
       default: "2000",
       tag: :bound,
       usage:
         "how often the memory watch reads the node's total memory, in milliseconds (apsu#67); a spike on 2026-12-13 went from 0.7 GB to the 2 GiB kill in fourteen seconds"},
      {:memory_watch_bytes, "APSU_MEMORY_WATCH_BYTES",
       cast: :integer,
       default: "1200000000",
       tag: :bound,
       usage:
         "the total memory past which the memory watch logs what holds it (apsu#67); under the 2 GiB the instance is killed at, with room to log before it"},
      {:memory_watch_quiet_ms, "APSU_MEMORY_WATCH_QUIET_MS",
       cast: :integer,
       default: "10000",
       tag: :bound,
       usage:
         "the least time between two memory watch reports, in milliseconds (apsu#67), so a spike is named and never floods the log"},
      # Derived state (apsu#79): the memory layer's bounds and the seed's
      # and the verifier's sizes; guesses, not measured.
      {:derived_cache_bytes, "APSU_DERIVED_CACHE_BYTES",
       cast: :integer,
       default: "67108864",
       tag: :bound,
       usage:
         "the bytes the derived state's memory layer may hold across every model (apsu#79); past it the least recently read entries go; 0 turns the layer off and every read goes to the derived rows"},
      {:derived_entry_bytes_max, "APSU_DERIVED_ENTRY_BYTES_MAX",
       cast: :integer,
       default: "4194304",
       tag: :bound,
       usage:
         "the largest single entry the derived state's memory layer holds (apsu#79); a larger one is read from the derived rows every time"},
      {:derived_cache_ttl_ms, "APSU_DERIVED_CACHE_TTL_MS",
       cast: :integer,
       default: "3600000",
       tag: :bound,
       usage:
         "how long an entry of the derived state's memory layer is held, in milliseconds (apsu#79): a safety net, never the means of correctness"},
      {:derived_sweep_ms, "APSU_DERIVED_SWEEP_MS",
       cast: :integer,
       default: "5000",
       tag: :bound,
       usage:
         "how often the derived state's memory layer drops what is past its TTL and, past its byte bound, the least recently read, in milliseconds (apsu#79)"},
      {:derived_seed_batch, "APSU_DERIVED_SEED_BATCH",
       cast: :integer,
       default: "50",
       tag: :bound,
       usage:
         "how many keys one seed or verifier batch of a derived model reads, each batch its own transaction (apsu#79)"},
      {:derived_verify_sample, "APSU_DERIVED_VERIFY_SAMPLE",
       cast: :integer,
       default: "20",
       tag: :bound,
       usage:
         "how many seeded residents' derived values the nightly verifier recomputes and compares with their rows (apsu#79)"},
      {:content_cache_bytes, "APSU_CONTENT_CACHE_BYTES",
       cast: :integer,
       default: "67108864",
       tag: :bound,
       usage:
         "the bytes the content-addressed cache (repository blobs by sha, a parse by its blob's sha) may hold (apsu#79); a value past a sixteenth of it is never held; 0 turns it off"},
      # Metrics (apsu#25): the scrape's credential, and Grafana for the
      # dashboards PromEx uploads; all three unset in a build that ships
      # no metrics, and /metrics then answers 404.
      {:metrics_token, "APSU_METRICS_TOKEN",
       secret: true,
       required: false,
       usage:
         "the bearer token a scrape of /metrics must send (apsu#25); unset, /metrics answers 404"},
      {:grafana_url, "APSU_GRAFANA_URL",
       required: false,
       usage:
         "the hosted Grafana PromEx uploads its dashboards to on boot (apsu#25), e.g. https://<stack>.grafana.net; unset, no upload"},
      {:grafana_datasource, "APSU_GRAFANA_DATASOURCE",
       default: "grafanacloud-prom",
       usage:
         "the uid (not the display name) of the Prometheus datasource the uploaded dashboards query (apsu#33); grafanacloud-prom is every Grafana Cloud stack's"},
      {:grafana_interval, "APSU_GRAFANA_INTERVAL",
       default: "4m",
       usage:
         "the dashboards' shortest rate interval (apsu#33): at least twice the scrape's period, so a rate window holds two samples; the hosted scrape runs every 2m"},
      {:grafana_token, "APSU_GRAFANA_TOKEN",
       secret: true,
       required: false,
       usage:
         "a Grafana service-account token with dashboard write, for the upload (apsu#25); unset, no upload"},
      # The span collector (apsu#26); what it keeps is the operator's
      # setting, a row with history (`Spans.policy/0`), not an env var.
      # The background indexes' build (apsu#82).
      {:index_build_memory_mb, "APSU_INDEX_BUILD_MEMORY_MB",
       cast: :integer,
       default: "256",
       tag: :bound,
       usage:
         "the maintenance memory a background index build takes, in megabytes (apsu#82); a quarter of the 1 GB database render.yaml declares, so the build leaves the rest to the queries beside it; past it an HNSW build goes on, slower"},
      # The nearest reads over the embedding tables (apsu#83).
      {:nearest_timeout_ms, "APSU_NEAREST_TIMEOUT_MS",
       cast: :integer,
       default: "4000",
       tag: :bound,
       usage:
         "the statement timeout of a nearest read on a turn's path (the record and document chunks, the ranked index's and the madeleine's bookmarks, the trigger lane) in milliseconds; past it the turn goes on without what it would have found (apsu#83), as the transcript read's KUMBUKUMBU_PASSAGE_TIMEOUT_MS"},
      {:nearest_checkout_ms, "APSU_NEAREST_CHECKOUT_MS",
       cast: :integer,
       default: "8000",
       tag: :bound,
       usage:
         "how long after its checkout began a bounded read may still run, in milliseconds (apsu#97): every bounded read of one transaction ends by then, so the reads of a turn's checkout together never hold its connection to the pool's fifteen-second limit; a read starting later runs under a millisecond's timeout and answers nothing"},
      {:nearest_exact_set, "APSU_NEAREST_EXACT_SET",
       cast: :integer,
       default: "500",
       tag: :bound,
       usage:
         "the most keys of an admitted set a nearest read computes exactly rather than through its background index (apsu#83): the rows of so few are found by the tenant's key index and computing their distances is cheaper than scanning the graph past every other row; a guess"},
      # The database's upkeep (apsu#86).
      {:upkeep_table_timeout_ms, "APSU_UPKEEP_TABLE_TIMEOUT_MS",
       cast: :integer,
       default: "900000",
       tag: :bound,
       usage:
         "the statement timeout of the daily vacuum of one table, in milliseconds (apsu#86); a table past it is passed over until the next day, autovacuum still covering it"},
      {:upkeep_analyze_timeout_ms, "APSU_UPKEEP_ANALYZE_TIMEOUT_MS",
       cast: :integer,
       default: "3600000",
       tag: :bound,
       usage:
         "the statement timeout of the weekly analyze of every table, in milliseconds (apsu#86); past it the tables it reached keep their new statistics"},
      {:span_retention_days, "APSU_SPAN_RETENTION_DAYS",
       cast: :integer,
       default: "14",
       tag: :bound,
       usage: "how long span rows are kept before the nightly prune (apsu#26)"},
      {:span_statements_kept, "APSU_SPAN_STATEMENTS_KEPT",
       cast: :integer,
       default: "8",
       tag: :bound,
       usage:
         "how many statements a span row keeps of each list: its slowest, its failed, and its costliest call sites by total time (apsu#81)"},
      {:failure_ring, "APSU_FAILURE_RING",
       cast: :integer,
       default: "200",
       tag: :bound,
       usage:
         "how many warnings and errors the in-process failure ring keeps for the ops read surface (apsu#23), newest kept"},
      {:http_port, "APSU_HTTP_PORT",
       cast: :integer,
       default: "8080",
       tag: :bound,
       usage: "the port the endpoint binds; the health probe reaches it directly"},
      # The origin the endpoint answers as, under the name Render gives
      # it: set on every web service, previews included, to the
      # service's own `https://…` URL, so a preview answers as itself and
      # never as production. A self-hosted instance sets the same name.
      #
      # Until this was declared nothing set the endpoint's `url:`, so
      # `OneiroiWeb.Endpoint.url/0` was `config.exs`'s localhost plus
      # the listener's port, and `OneiroiWeb.Plugs.Origin` held every
      # browser mutation to it. Measured on production, 2026-10-29: a
      # login carrying `Origin: https://oneiroi.onrender.com` was
      # refused 403, and one carrying `Origin: http://localhost:8080`
      # was answered 201. No browser can send the second, so no browser
      # could log in. The suite had not seen it because the contract
      # test read the expected origin from the same endpoint config the
      # plug did, and the two agreed with each other about a value
      # neither had been given (`config/test.exs` now sets one that is
      # not localhost for exactly that reason).
      {:public_url, "RENDER_EXTERNAL_URL",
       cast: &__MODULE__.cast_public_url/1,
       external: true,
       usage:
         "the origin the endpoint answers as (its url: at boot), which every browser mutation's Origin is checked against, while APSU_PUBLIC_URL is unset (apsu#72)"},
      # The endpoint's primary and the origins it accepts beside it
      # (apsu#72, `Oneiroi.Apsu.Origins`): both unset is the one origin
      # above, exactly as before they existed.
      {:primary_url, "APSU_PUBLIC_URL",
       cast: &Origins.cast_primary/1,
       required: false,
       usage:
         "the endpoint's primary origin (apsu#72), set before RENDER_EXTERNAL_URL: what it answers as and hands out (its url:, the setup script's address, the payment provider's fallback return); an exact https origin of at most 256 characters, refused at boot otherwise; it is accepted, and so trusted with every browser mutation and the socket; unset or empty, RENDER_EXTERNAL_URL is the primary"},
      {:also_accept_origins, "APSU_ALSO_ACCEPT_ORIGINS",
       cast: &Origins.cast_also/1,
       required: false,
       usage:
         "origins the endpoint accepts beside its primary (apsu#72), comma-separated, at most 8 of at most 256 characters each, each an exact https origin; every entry is trusted exactly as the primary is, with every browser mutation and the socket; a malformed, blank or duplicate entry, or the primary repeated, is refused at boot; unset or empty, the primary alone"},
      # The server's name in a citation (apsu#64): how a scope's server is
      # spelled, `<scope>@<name>:…`. No value is decided here, and there is
      # no default: unset, a citation's canonical form cannot be written
      # (Oneiroi.Ref.Grammar.canonical/2 names the absence) and a citation
      # naming any server is never followed.
      {:server_name, "APSU_SERVER_NAME",
       cast: &__MODULE__.cast_server_name/1,
       required: false,
       usage:
         "this server's name in a citation (apsu#64): a domain its operator controls, with at least one dot, such as oneiroi.example.com: lowercase letters, digits and -, no scheme, port, path or spaces; unset, no canonical citation is written and a server-qualified citation resolves as unreachable server"},
      {:secret_key_base, "APSU_SECRET_KEY_BASE",
       cast: &__MODULE__.cast_secret_key_base/1,
       secret: true,
       usage: "signs the session cookie and every token the endpoint issues"},
      # A name imposed from outside, like RENDER_EXTERNAL_URL above: the
      # platform supplies the connection string under DATABASE_URL
      # (render.yaml binds it from the database) and every Postgres
      # client expects this key. The credential is the migrator's; the
      # application takes its own role on connect (Oneiroi.Repo).
      {:database_url, "DATABASE_URL",
       cast: &__MODULE__.cast_database_url/1,
       secret: true,
       external: true,
       usage: "the Repo's, the migrator's and the event store's connection; the owner credential"},
      {:pool_size, "APSU_POOL_SIZE",
       cast: :integer,
       default: "2",
       tag: :bound,
       usage: "the Repo's connection pool; a bound until the first instance is measured"},
      {:event_store_pool_size, "APSU_EVENT_STORE_POOL_SIZE",
       cast: :integer,
       default: "2",
       tag: :bound,
       usage: "the event store's own connection pool, beside the Repo's"},
      # How many events a stream read forward decodes at once (apsu#68):
      # an aggregate's load holds one batch, so its memory is this times
      # the largest event, never the stream's length. Commanded asks a
      # thousand; a long conversation's thousand were half a gigabyte.
      {:event_read_batch, "APSU_EVENT_READ_BATCH",
       cast: :integer,
       default: "25",
       tag: :bound,
       usage:
         "the most events one forward read of a stream, or one batch of a missed-notices replay (apsu#24), decodes at once"},
      {:queue_concurrency, "APSU_QUEUE_CONCURRENCY",
       cast: :integer,
       default: "2",
       tag: :bound,
       usage: "Oban's concurrency per declared queue; a bound until a queue is measured"},
      # Lifeline moves a job still `executing` after this long back to
      # `available`, or to `discarded` if it has no attempt left: the
      # rescue for a job orphaned when the node stopped mid-run, which on
      # Render is every deploy. It is time alone, so it must exceed the
      # longest job that is still legitimately running, or Lifeline
      # rescues a live job and it runs twice. The longest is a regression
      # run: EUNOMIA_RUN_MODELS_MAX x EUNOMIA_RUN_TESTS_MAX calls (8 x 32)
      # at up to NISABA_REQUEST_TIMEOUT_MS (120 s) each, 512 minutes;
      # Req does not retry a POST. 540 is that with a margin, and a test
      # holds it above the product of the three settings.
      {:lifeline_rescue_after_minutes, "APSU_LIFELINE_RESCUE_AFTER_MINUTES",
       cast: :integer,
       default: "540",
       tag: :bound,
       usage:
         "how long a job may stay executing before Oban's Lifeline takes it for orphaned and rescues it; a guess derived from the longest regression run the bounds allow at the request timeout, not a measured run, and it must stay above that product"},
      # A job Lifeline has rescued this many times is discarded when it
      # next starts, before it runs (apsu#75). A rescue means its node
      # stopped mid-run, a deploy or a kill; a job that is itself what
      # kills the node (the nightly backup, 2026-12-15 to 12-18) would
      # otherwise run again after every rescue until max_attempts, taking
      # the service down each time. Two lets a job survive a deploy and
      # one more stop; a bound, not measured.
      {:lifeline_rescues_max, "APSU_LIFELINE_RESCUES_MAX",
       cast: :integer,
       default: "2",
       tag: :bound,
       usage:
         "how many times Oban's Lifeline may rescue a job orphaned by its node before the job is discarded at its next start rather than run again (apsu#75)"},
      # Oban's finished jobs (completed, cancelled, discarded) are moved
      # to the job archive after this long (apsu#103): the archive keeps
      # each one's worker, queue, state, attempts, instants and last
      # error, never its args or meta. Without it the job table only grew,
      # and every unique insert's check and the metrics poll's scan grew
      # with it. Thirty days is the witness's choice; a bound, not
      # measured.
      {:job_retention_days, "APSU_JOB_RETENTION_DAYS",
       cast: :integer,
       default: "30",
       tag: :bound,
       usage:
         "how long Oban keeps a finished job (completed, cancelled or discarded) before the archive pass moves it to the job archive, which keeps no arguments (apsu#103)"},
      # How much longer the archive keeps a job's row once Oban's table
      # has let it go (apsu#103), counted on from the retention above:
      # a row is deleted once its job finished longer ago than the two
      # together. Sixty days is the witness's choice; a bound, not
      # measured.
      {:job_archive_days, "APSU_JOB_ARCHIVE_DAYS",
       cast: :integer,
       default: "60",
       tag: :bound,
       usage:
         "how long the job archive keeps a job's row after APSU_JOB_RETENTION_DAYS; the archive pass deletes a row once its job finished longer ago than the two together (apsu#103)"},
      {:vault_key, "APSU_VAULT_KEY",
       cast: &Vault.cast_key/1,
       secret: true,
       usage: "the deployment key secrets at rest are encrypted under (Oneiroi.Apsu.Vault)"},
      {:clock, "APSU_CLOCK",
       cast: &__MODULE__.cast_clock/1,
       default: "system",
       usage: "the injected clock: system in every real build, fake in test (conventions §9)"}
    ]
  end

  @doc """
  Casts the endpoint secret, holding Plug.Session.Cookie's 64-byte floor.

  Two forms are accepted. A value of 64 bytes or more is used as given
  (`mix phx.gen.secret 64`). A base64 value decoding to 32 bytes or more
  is what Render's `generateValue` produces (render.yaml): 256 bits of
  key, in 44 characters, so short of the floor in length and not in
  entropy. It is expanded to 64 bytes with HMAC-SHA512 under a fixed
  label, deterministically, so every instance of a deployment derives
  the same secret from the same value.
  """
  @spec cast_secret_key_base(String.t()) :: {:ok, String.t()} | {:error, String.t()}
  def cast_secret_key_base(raw) when byte_size(raw) >= 64, do: {:ok, raw}

  def cast_secret_key_base(raw) do
    case Base.decode64(raw) do
      {:ok, key} when byte_size(key) >= 32 ->
        {:ok, Base.encode64(:crypto.mac(:hmac, :sha512, key, "oneiroi:apsu:secret_key_base"))}

      _ ->
        {:error,
         "must be at least 64 bytes (Plug.Session.Cookie's minimum), or base64 of at least 32, " <>
           "is #{byte_size(raw)} bytes"}
    end
  end

  @doc "A server's name (apsu#64): the grammar's domain shape, or refused."
  @spec cast_server_name(String.t()) :: {:ok, String.t()} | {:error, String.t()}
  def cast_server_name(raw) do
    if Grammar.server?(raw) do
      {:ok, raw}
    else
      # oneiroi:allow error_site: Oneiroi.Config's cast contract, a bare {:error, text} report line
      {:error,
       "is not a server's name: it must be a domain with at least one dot, such as oneiroi.example.com (lowercase letters, digits and -, no scheme, port, path or spaces)"}
    end
  end

  @doc """
  Casts the public URL into the endpoint's `url:` options: the scheme,
  host and port `Phoenix.Endpoint.url/0` is built from, which is the
  string `OneiroiWeb.Plugs.Origin` compares a browser's `Origin` against.
  A path, query, fragment or userinfo is refused rather than dropped: an
  origin has none, so a value carrying one was not the origin and dropping
  the rest would accept a mistake silently. Userinfo (`user:pw@`, `user@`,
  or a bare `@`, which `URI.parse/1` reads as no userinfo at all) is
  refused by its own check, because that part carries a secret. The reason
  names no part of the value: the report is one line per problem, the
  value is in the environment already, and a userinfo's part is a password.
  """
  @spec cast_public_url(String.t()) :: {:ok, keyword()} | {:error, String.t()}
  def cast_public_url(raw) do
    uri = URI.parse(raw)

    if credentials?(uri) do
      # oneiroi:allow error_site: Oneiroi.Config's cast contract, a bare {:error, text} report line
      {:error,
       "is not an origin: it carries credentials (userinfo before an @), which an origin never has"}
    else
      cast_origin(uri)
    end
  end

  # Userinfo, or an `@` in the authority that URI.parse/1 reads as none.
  defp credentials?(%URI{userinfo: userinfo}) when is_binary(userinfo), do: true

  defp credentials?(%URI{authority: authority}) when is_binary(authority),
    do: String.contains?(authority, "@")

  defp credentials?(_uri), do: false

  defp cast_origin(uri) do
    case uri do
      %URI{scheme: scheme, host: host, port: port, path: path, query: nil, fragment: nil}
      when scheme in ["http", "https"] and is_binary(host) and host != "" and
             path in [nil, "", "/"] ->
        {:ok, [scheme: scheme, host: host, port: port]}

      _ ->
        # oneiroi:allow error_site: Oneiroi.Config's cast contract, a bare {:error, text} report line
        {:error, "is not an origin (expected https://host, or http://host:port, with no path)"}
    end
  end

  @doc """
  Casts a database URL into the options the Repo and the store merge. A
  managed platform may append `?sslmode=require`, which Ecto's parser
  refuses, so the query string is stripped and TLS set explicitly. The
  reason names no part of the value: this one carries a password.
  """
  @spec cast_database_url(String.t()) :: {:ok, keyword()} | {:error, String.t()}
  def cast_database_url(raw) do
    [base | _query] = String.split(raw, "?", parts: 2)

    case URI.new(base) do
      {:ok, %URI{scheme: scheme, host: host}}
      when is_binary(scheme) and is_binary(host) and host != "" ->
        {:ok, [url: base, ssl: ssl_option(raw)]}

      _other ->
        # oneiroi:allow error_site: Oneiroi.Config's cast contract, a bare {:error, text} report line
        {:error, "is not a database URL (expected scheme://user:password@host/database)"}
    end
  end

  defp ssl_option(raw) do
    if String.contains?(raw, "sslmode=require"), do: [verify: :verify_none], else: false
  end

  @doc "Casts the configured clock name to its module."
  @spec cast_clock(String.t()) :: {:ok, module()} | {:error, String.t()}
  def cast_clock("system"), do: {:ok, Oneiroi.Clock.System}
  def cast_clock("fake"), do: {:ok, Oneiroi.Apsu.Clock.Fake}

  # oneiroi:allow error_site: Oneiroi.Config's cast contract, a bare {:error, text} report line
  def cast_clock(other), do: {:error, "is #{inspect(other)}, expected \"system\" or \"fake\""}

  @impl Oneiroi.Component
  defdelegate errors, to: Oneiroi.Apsu.Errors, as: :all

  @impl Oneiroi.Component
  def processes do
    [
      {:apsu_pubsub, :local},
      {:apsu_ops, :local},
      {:apsu_spans, :local},
      {:apsu_health, :local},
      {:apsu_memory_watch, :local},
      {:apsu_derived_cache, :local},
      {:apsu_content_cache, :local}
    ]
  end

  # Change notices (apsu#24): `{resident_id, notice}` after a projection
  # commits, filtered by the subscriber as the brain's session topic is.
  # An eventual subscription's `{name, stream, version}` once it has
  # handled an event, heard by a dispatch awaiting it by name (apsu#41).
  @impl Oneiroi.Component
  def pubsub_topics, do: [:notices, :handled]

  # The span rows' nightly prune (apsu#26), and the archive pass over
  # Oban's finished jobs (apsu#103), one at a time: Oban's Cron inserts it
  # on the leader alone, and two at once would only skip each other's rows.
  @impl Oneiroi.Component
  def oban_queues,
    do: [
      {:apsu_spans, cron: [{"23 4 * * *", Oneiroi.Apsu.SpanPruneWorker}]},
      {:apsu_jobs, concurrency: 1, cron: [{"*/10 * * * *", Oneiroi.Apsu.JobArchiveWorker}]},
      # Derived state's seeds and its nightly verifier (apsu#79).
      {:apsu_derived, cron: [{"41 3 * * *", Oneiroi.Apsu.DerivedVerifyWorker}]},
      # The background indexes (apsu#82): one build at a time, queued
      # once a node boots and daily after, never by a migration.
      {:apsu_indexes,
       concurrency: 1,
       cron: [
         {"@reboot", Oneiroi.Apsu.IndexBuildWorker},
         {"17 10 * * *", Oneiroi.Apsu.IndexBuildWorker}
       ]},
      # The database's upkeep (apsu#86): a vacuum of the declared tables
      # daily, an analyze of everything weekly, one pass at a time.
      {:apsu_upkeep,
       concurrency: 1,
       cron: [
         {"37 11 * * *", Oneiroi.Apsu.VacuumWorker},
         {"7 12 * * 0", Oneiroi.Apsu.AnalyzeWorker}
       ]}
    ]

  @impl Oneiroi.Component
  def telemetry_events do
    [
      [:oneiroi, :apsu, :repo, :query],
      # Every boundary export's duration, one event (apsu#25).
      [:oneiroi, :apsu, :export],
      # A request, job or turn finished, with its totals (apsu#26).
      [:oneiroi, :apsu, :span],
      # A dispatch's events, by name, told to the span collector (apsu#27).
      [:oneiroi, :apsu, :dispatch]
    ]
  end

  @impl Oneiroi.Component
  def policies do
    [
      {Oneiroi.Apsu.Policies.Gates, "pipeline.config.json",
       policy: "conventions §2: the gate set is identical in CLAUDE.md, ci.yml and qualityGates"},
      {Oneiroi.Apsu.Policies.Skips, "test/**/*.exs",
       policy: "conventions §9: a skipped test names the ticket that owns it"},
      {Oneiroi.Apsu.Policies.Tables, "priv/repo/migrations/*.exs",
       policy: "conventions §12: every table has one owner, a scope column and a row-level policy"},
      {Oneiroi.Apsu.Policies.FreeText, "priv/repo/migrations/*.exs",
       policy:
         "conventions §12: free text is :text, never Ecto's varchar(255); :string is for identifiers"},
      {Oneiroi.Apsu.Policies.ErrorSite, "lib/**/*.ex",
       policy:
         "conventions §8: every error built or caught names a site, prefixed and written at one line"},
      {Oneiroi.Apsu.Policies.ProjectorScope, "lib/oneiroi/*/projectors/*.ex",
       policy:
         "conventions §12: a projector's query names its tenant, because it runs under the platform scope"},
      {Oneiroi.Apsu.Policies.TenantPredicate, "lib/**/*.ex",
       policy:
         "conventions §12: a query on a tenant's table names its tenant, since the row policy is never an index condition (apsu#80)"},
      {Oneiroi.Apsu.Policies.VectorIndex, "lib/**/*.ex",
       policy:
         "apsu#83: every embedding column has a background vector index, and a nearest search orders by it on the embedding table alone before any join"},
      {Oneiroi.Apsu.Policies.Subscriptions, "lib/**/*.ex",
       policy:
         "conventions §16: a subscription new to the log is not strong from its origin; priv/subscriptions.lock names the ones caught up (apsu#39)"},
      {Oneiroi.Apsu.Policies.Exports, "lib/**/*.ex",
       policy:
         "apsu#94: a boundary exports its facade; an unwrapped module export says why, and priv/unwrapped_exports.lock only shrinks"},
      {Oneiroi.Apsu.Policies.Subsystems, "lib/oneiroi/*/**/*.ex",
       policy:
         "apsu#95: every nested boundary under a system's directory adopts Oneiroi.Subsystem, or says why it is none"},
      {Oneiroi.Apsu.Policies.Docs, "systems/*.md",
       policy:
         "CLAUDE.md, docs move with the code: file maps, decision ids, citations, settings, tables and Boundary deps agree with the tree (apsu#37)"},
      {Oneiroi.Apsu.Policies.SpecFeatures, "design/features.yaml",
       policy:
         "the spec's feature table is the one design/features.yaml renders, and its rows are well formed (apsu#38)"}
    ]
  end

  @impl Oneiroi.Component
  def children do
    [
      {Phoenix.PubSub, name: :apsu_pubsub},
      # The ops read surface's ring and beats (apsu#23).
      {Oneiroi.Apsu.Ops, component: __MODULE__},
      # Every export's span re-emitted as one event, and the span
      # collector (apsu#25, #26).
      Oneiroi.Apsu.Spans,
      # The public hour's buckets (apsu#29).
      Oneiroi.Apsu.Health,
      # What holds the memory, logged past its bound (apsu#67).
      Oneiroi.Apsu.MemoryWatch,
      # Derived state's memory layer and the content-addressed cache (apsu#79).
      Oneiroi.Derived.Cache,
      Oneiroi.ContentCache,
      Oneiroi.Repo,
      Oneiroi.Commanded,
      {Oban, oban_config()}
    ]
  end

  @impl Oneiroi.Component
  def ready? do
    match?({:ok, _}, SQL.query(Oneiroi.Repo, "SELECT 1", []))
  rescue
    # The probe answers a boolean; what it caught is named in the log
    # rather than swallowed, by its class alone.
    exception ->
      e = Error.caught(:apsu_not_ready, :apsu_ready_query_raised, exception)
      Logger.warning("apsu: the readiness probe's query raised", Oneiroi.Error.metadata(e))
      false
  end

  @doc """
  Oban's configuration, composed from every system's `oban_queues/0`:
  the queues at the declared concurrency (a queue's own `concurrency:`,
  else `APSU_QUEUE_CONCURRENCY`) and the crontab from the
  queues' `cron:` entries (the archive pass over finished jobs among
  them, apsu#103), and Lifeline's rescue of orphaned jobs. A
  root artifact composed from declarations, never edited (conventions
  §4). In test Oban runs in manual mode and starts no queue and no
  plugin.
  """
  @spec oban_config() :: keyword()
  def oban_config do
    inventory = Composer.inventory(Oneiroi.Boot.components())
    concurrency = Oneiroi.Config.fetch!(:apsu, :queue_concurrency)
    # A queue may declare its own (`concurrency:`), as one whose jobs must
    # run one at a time does.
    queues =
      for entry <- inventory.oban_queues,
          do: {entry.queue, Keyword.get(entry.opts, :concurrency, concurrency)}

    crontab =
      for entry <- inventory.oban_queues,
          {schedule, worker} <- Keyword.get(entry.opts, :cron, []),
          do: {schedule, worker}

    base = [repo: Oneiroi.Repo, queues: queues, plugins: plugins(crontab)]
    Keyword.merge(base, Application.get_env(:oneiroi, Oban, []))
  end

  # Lifeline is always on (eunomia#30): without it a job orphaned by a
  # deploy stays `executing` forever, and so does whatever it was doing.
  # It rescues every queue's orphans, not only the one that asked for
  # it; a rescued job with attempts left runs again, which every worker
  # must survive (conventions §7), and one that must not run twice
  # declares a single attempt and is discarded instead. A job rescued
  # `APSU_LIFELINE_RESCUES_MAX` times is discarded at its next start
  # (`Oneiroi.Apsu.Jobs.orphaned/1`, apsu#75).
  defp plugins(crontab) do
    lifeline =
      {Oban.Lifeline,
       rescue_after: {Oneiroi.Config.fetch!(:apsu, :lifeline_rescue_after_minutes), :minutes}}

    case crontab do
      [] -> [lifeline]
      entries -> [{Oban.Plugins.Cron, crontab: entries}, lifeline]
    end
  end

  @doc "The endpoint's primary origin (apsu#72): what it answers as and hands out."
  @spec primary_origin() :: String.t()
  defexport(primary_origin(), do: Origins.primary())

  @doc "The origins the endpoint accepts (apsu#72): the primary first, then the list."
  @spec accepted_origins() :: [String.t()]
  defexport(accepted_origins(), do: Origins.accepted())

  @doc "The accepted origin in canonical form, or nil for a foreign Origin (apsu#72)."
  @spec accepted_origin(String.t()) :: String.t() | nil
  defexport(accepted_origin(origin), do: Origins.match(origin))

  @doc "Whether an origin is exactly one the endpoint accepts (apsu#72): an `Origin` header as it arrived, or the URI the socket parsed it into; the socket's `check_origin`."
  @spec accepted_origin?(String.t() | URI.t() | nil) :: boolean()
  defexport(accepted_origin?(origin), do: not is_nil(Origins.match(origin)))

  @doc "The endpoint's `url:` from the primary, after the boot check of the list against it (apsu#72)."
  @spec endpoint_url() :: keyword()
  defexport(endpoint_url(), do: Origins.endpoint_url())

  @doc "Every stream name a change notice can carry (apsu#46), for the client's table held to it."
  @spec notice_streams() :: [String.t()]
  defexport(notice_streams(), do: Notices.streams())

  @doc "Append a content-free common delivery measurement to the active span."
  @spec common_delivery(String.t(), atom(), String.t() | nil, String.t() | nil, integer(), list()) ::
          :ok
  defexport(common_delivery(ref, route, adapter, runtime, us, injections),
    do: Spans.common_delivery(ref, route, adapter, runtime, us, injections)
  )

  @doc "The slowest span rows in a window (apsu#28): `hours`, `name`, `kind`, `subject`, `trace_id`, `min_ms`, `limit`."
  @spec spans(map()) :: [map()]
  defexport(spans(filters), do: SpanReads.spans(filters))

  @doc "How far each subscription is behind the log (apsu#40): the head, and each one's position and lag, the furthest behind first."
  @spec subscription_lag() :: {:ok, map()} | {:error, Error.t()}
  defexport(subscription_lag(), do: SubscriptionLag.report())

  @doc "Where the database's disk goes (apsu#85): every table's sizes and tuple counts, the database, WAL, slots, vacuums, open transactions and autovacuum settings; never a row's content."
  @spec storage() :: map()
  defexport(storage(), do: Storage.report())

  @doc "The span rows summarised by unit of work in a window (apsu#28): count, p50, p95, longest, mean query time, pool wait and queries."
  @spec span_summary(map()) :: [map()]
  defexport(span_summary(filters), do: SpanReads.summary(filters))

  @doc "The last hour, public (apsu#29): units of work by kind and name with counts, failures, p50, p95, mean query time and pool wait; the twelve buckets' trend; pressure and failures by kind; counts under five as \"few\"."
  @spec hour() :: map()
  defexport(hour(), do: Health.hour())

  @doc "What the span collector keeps (apsu#26): the newest policy, or every unit when none is set."
  @spec span_policy() :: map()
  defexport(span_policy(), do: Spans.policy())

  @doc "The span policies set, newest first, with who and why."
  @spec span_policies() :: [map()]
  defexport(span_policies(), do: Spans.policies())

  @doc "Sets what the span collector keeps (apsu#26): mode all or sample, the slow floor, the sample percent, a note, who."
  @spec set_span_policy(String.t(), integer(), integer(), String.t(), String.t() | nil) ::
          :ok | {:error, term()}
  defexport(set_span_policy(mode, slow_ms, percent, note, set_by),
    do: Spans.set_policy(mode, slow_ms, percent, note, set_by)
  )

  @doc "Raises an operator item (apsu#31): what, why, links, an optional key that keeps it single while open; `{:ok, number}`."
  @spec raise_operator_item(map(), String.t()) :: {:ok, pos_integer()} | {:error, term()}
  defexport(raise_operator_item(attrs, raised_by), do: Queue.add(attrs, raised_by))

  @doc "Closes an open operator item done or dropped, with a note (apsu#31)."
  @spec close_operator_item(pos_integer(), String.t(), String.t(), String.t()) ::
          :ok | {:error, term()}
  defexport(close_operator_item(number, status, note, closed_by),
    do: Queue.close(number, status, note, closed_by)
  )

  @doc "The operator's queue (apsu#31): the open items oldest first, and the last twenty closed."
  @spec operator_queue() :: map()
  defexport(operator_queue(), do: Queue.list())

  @doc "Records one of the operator's acts on the platform's machinery (apsu#52): action, subject, facts and never content, by whom."
  @spec record_ops_action(String.t(), String.t(), map(), String.t()) :: :ok
  defexport(record_ops_action(action, subject, facts, by),
    do: OpsActions.record(action, subject, facts, by)
  )

  @doc "The server's identifier (apsu#64): its key's fingerprint, or nil while it has no key."
  @spec server_fingerprint() :: String.t() | nil
  defexport(server_fingerprint(), do: ServerKey.fingerprint())

  @doc "The server's key, generated now if it has none (apsu#64, at the identity rebuild, seshat#149): `{:ok, fingerprint}`."
  @spec ensure_server_key() :: {:ok, String.t()}
  defexport(ensure_server_key(), do: ServerKey.ensure())

  @doc "The last acts recorded on `subject`, newest first (apsu#52)."
  @spec ops_actions(String.t()) :: [map()]
  defexport(ops_actions(subject), do: OpsActions.for_subject(subject))
end

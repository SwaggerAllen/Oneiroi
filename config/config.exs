import Config

# The time zone database for `DateTime.shift_zone/3` (systems/sunna.md #10).
config :elixir, :time_zone_database, Tz.TimeZoneDatabase

# The system roster the composer validates and composes (conventions §4).
# Grows one entry per system as they land; `Oneiroi.Boot` reads it.
config :oneiroi, :components, [
  Oneiroi.Apsu,
  Oneiroi.Gaia,
  Oneiroi.AgathosDaimon,
  Oneiroi.SimaQian,
  Oneiroi.Nisaba,
  Oneiroi.Kumbukumbu,
  Oneiroi.Brain,
  Oneiroi.Eunomia,
  Oneiroi.Janus,
  Oneiroi.Sunna,
  Oneiroi.Truss,
  Oneiroi.Proteus,
  Oneiroi.HuginnMuninn,
  Oneiroi.Seshat,
  Oneiroi.Glitnir,
  Oneiroi.Ethos,
  Oneiroi.Xenia,
  Oneiroi.Kvasir
]

# Events are written under a frozen type string and read back to the
# module it names today (apsu#89, priv/event_types.lock), so an event
# module can be renamed without orphaning the log.
config :commanded, type_provider: Oneiroi.Event.Types

# One event log, Postgres in every environment (plan P0.2); named here
# rather than in `use Commanded.Application` so the application module
# has no compile-time dependency on the store (`Oneiroi.Commanded`).
config :oneiroi, Oneiroi.Commanded,
  event_store: [
    # Commanded's own adapter with its forward reads capped (apsu#68).
    adapter: Oneiroi.EventStore.Adapter,
    event_store: Oneiroi.EventStore
  ],
  # Aggregates that load from a snapshot and the events after it rather
  # than from their first event (sunna#123): the house queue's household,
  # whose stream holds every task's events from before the split
  # (sunna#124), and each task; and a resident's ledger, which grows by
  # every model call she makes (nisaba#28); and the resident aggregate,
  # whose one stream holds every file write, id minted and record of her
  # life, and whose fork's copy timed out folding it whole (agathos-daimon#68);
  # a house's files (seshat#162), whose every event carries a file's
  # whole text, so a load reads a hundred events at most, never the house's
  # history; and a conversation, whose stream carries every turn's context
  # and messages, and the traversal log, every run's record (kumbukumbu#172).
  # `snapshot_version` is the state's shape: a change to it is a bump,
  # and a snapshot of another shape is ignored and the stream read whole.
  # The cadence is a guess, not measured.
  snapshotting: %{
    Oneiroi.Sunna.Queue.Household => [snapshot_every: 50, snapshot_version: 11],
    Oneiroi.Sunna.Queue.Task => [snapshot_every: 50, snapshot_version: 8],
    Oneiroi.Nisaba.Ledger => [snapshot_every: 200, snapshot_version: 1],
    Oneiroi.AgathosDaimon.Resident => [snapshot_every: 100, snapshot_version: 1],
    Oneiroi.Seshat.HouseFiles => [snapshot_every: 100, snapshot_version: 2],
    Oneiroi.Kumbukumbu.Conversation => [snapshot_every: 50, snapshot_version: 2],
    Oneiroi.Kumbukumbu.TraversalLog => [snapshot_every: 50, snapshot_version: 1]
  }

# The migrator is what `mix ecto.*` acts on; the application's Repo
# connects as the application role and never migrates (conventions §12).
config :oneiroi, ecto_repos: [Oneiroi.Repo.Migrator]

# The Repo's query events on the slug spine (`[:oneiroi, :apsu, …]`, the
# audit's telemetry rule). Here and not in `Oneiroi.Repo.init/2`: PromEx's
# Ecto plugin reads the prefix from the application's config, and set at
# runtime alone it listened on `[:oneiroi, :repo]`, which never fires, so
# no `oneiroi_prom_ex_ecto_*` metric reached Grafana (apsu#32).
#
# `stacktrace: true` puts the caller's stack on each query's telemetry, so
# the span collector names the call site of a slow or failed statement
# (apsu#81). Ecto takes it at the Repo's entry, at the VM's backtrace depth.
config :oneiroi, Oneiroi.Repo,
  telemetry_prefix: [:oneiroi, :apsu, :repo],
  stacktrace: true

# Build-shape endpoint config: the port, the secret and the public URL
# are instance shape and come from Apsu's `config/0` at boot instead
# (`Oneiroi.Application`), so this file names no value a deployment
# differs on. No `url:` here at all, and that is load-bearing: Phoenix
# lays this application config over the options the child spec passes,
# deep for keyword lists (`Phoenix.Endpoint.Supervisor.init/1`), so a
# `url: [host: "localhost"]` on this line kept its host under the boot
# value's scheme and the endpoint answered as `https://localhost`.
config :oneiroi, OneiroiWeb.Endpoint,
  adapter: Bandit.PhoenixAdapter,
  render_errors: [formats: [json: OneiroiWeb.ErrorJSON], layout: false],
  pubsub_server: :apsu_pubsub

# The export macro's Logger metadata floor (`Oneiroi.Component.API`):
# `component:` at every boundary entry and `trace_id:` at the root of a
# trace. Declared here because Logger drops metadata keys the formatter
# was never told about. Prod swaps the formatter for JSON (config/prod.exs).
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [
    :component,
    :trace_id,
    :request_id,
    :error_kind,
    :error_site,
    :error_cause,
    :error_class,
    :error_stack,
    :turn_ref,
    :session_key,
    :statement_error,
    :statement_site,
    :statement_source,
    :statement_ms,
    :statement_path
  ]

# Every line the handler writes passes `Oneiroi.Apsu.LogRedacting`, the
# credential backstop, around the real formatter. `Logger.Formatter` is
# Elixir's own, so building it here is safe in every mix command; prod's
# JSON formatter is a dependency and keeps the tuple form.
config :logger, :default_handler,
  formatter:
    {Oneiroi.Apsu.LogRedacting,
     Logger.Formatter.new(
       format: "$time $metadata[$level] $message\n",
       metadata: [
         :component,
         :trace_id,
         :request_id,
         :error_kind,
         :error_site,
         :error_cause,
         :error_class,
         :error_stack,
         :turn_ref,
         :session_key,
         :statement_error,
         :statement_site,
         :statement_source,
         :statement_ms,
         :statement_path
       ]
     )}

config :phoenix, :json_library, Jason

# An `{:error, _}` leaving an export without a site is a warning
# (`Oneiroi.Component.API.returned/3`); the suite raises instead
# (config/test.exs). The substrate's own default is off.
config :oneiroi_daedalus, unsited_errors: :log

# Whether this build binds a socket at all; the port is a declared
# setting. Dev and prod serve, test does not.
config :oneiroi, serve: false

import_config "#{config_env()}.exs"

defmodule Oneiroi do
  @moduledoc """
  The core's top-level boundary. One coarse boundary today; the systems
  of spec §6 carve out of it as they land, each adopting
  `use Oneiroi.System`, and the boundary compiler is in the gate set from
  the first commit so the carving is enforced the moment it starts.

  ## The `deps:` list is the external surface, and it is checked

  External-dependency checking is armed in `mix.exs` for every application
  a :prod build can reach and Boundary can restrain, so a call into one of
  them from anywhere in this boundary is named here or the build fails.
  The substrate (`Oneiroi.Component`, `Oneiroi.Config` and the rest) is a
  path dependency, which Boundary cannot restrain without the cache defect
  `mix.exs` records, so it is reachable without an entry.

  ## The application root is its own boundary

  `Oneiroi.Application` starts the endpoint, and the web layer reaches
  back here for the roster and the health plug; one boundary holding
  both would be a dependency cycle, which Boundary refuses. So the
  application module is a top-level boundary of its own that depends on
  both and that nothing depends on: the composition point, outside the
  two things it composes.

  ## What it does not cover

  Boundary documents that calls to `:elixir`, `:boundary` and pure Erlang
  applications cannot be restrained. A module reaching a model provider
  through `:httpc` compiles clean here; conventions §11's one-port rule is
  the audit's `model_port` check when it lands with the port in P1, and
  naming which half is which is the difference between a gate and a
  belief about one.
  """
  use Boundary,
    deps: [
      # An implicit boundary covers a module namespace within one
      # application, so Ecto and Commanded are several entries each.
      Commanded,
      Commanded.Commands.Router,
      Commanded.Event.Handler,
      # The store's adapter, wrapped to cap its forward reads (apsu#68).
      Commanded.EventStore.Adapters.EventStore,
      Commanded.Middleware,
      Commanded.Middleware.Pipeline,
      Commanded.Projections.Ecto,
      Commanded.Serialization.JsonDecoder,
      Commanded.Serialization.JsonSerializer,
      Ecto,
      Ecto.Adapters.Postgres,
      Ecto.Adapters.SQL,
      Ecto.Adapters.SQL.Sandbox,
      Ecto.Changeset,
      Ecto.Migration,
      Ecto.Migrator,
      Ecto.Multi,
      Ecto.Query,
      Ecto.Schema,
      Ecto.Type,
      EventStore,
      Jason,
      Oban,
      Pgvector,
      Phoenix.PubSub,
      Plug,
      Postgrex
    ],
    exports: [
      Actor,
      Boot,
      Register,
      Commanded.Middleware.Actor,
      System,
      Subsystem,
      Subsystem.Registry,
      Command,
      Commanded,
      Event,
      Event.Codec,
      Event.Types,
      EventStore,
      Apsu,
      Apsu.Clock,
      Apsu.Clock.Fake,
      # The feature table's converter, for `mix oneiroi.spec` (apsu#38).
      Apsu.Docs.Features,
      # The decision graph's reader, for `mix oneiroi.decision` (apsu#56).
      Apsu.Docs.Graph,
      # A split system's docs (apsu#91): the subsystem list, for `mix
      # oneiroi.spec` and a decision citation's follow, and the split.
      Apsu.Docs.Split,
      Apsu.Docs.Subsystems,
      # The one section reader, for a section citation (apsu#71, seshat#171).
      Apsu.Docs.Tree,
      Apsu.HealthPlug,
      Apsu.Jobs,
      Apsu.Nearest,
      Apsu.Nearest.Order,
      Apsu.Notices,
      Apsu.Ops,
      Apsu.PubSub,
      Apsu.Vault,
      Apsu.Vault.Encrypted,
      Projection,
      # Derived state and the content-addressed cache (apsu#79).
      Derived,
      ContentCache,
      Handler,
      Repo,
      Router,
      # Read by the code `Router`, `Handler` and `Projection` generate (apsu#41).
      Awaited,
      # SPIKE (refactor A4): read by the same generated code under the suite.
      SandboxCallers,
      # The reference grammar every system parses and builds citations by.
      Ref,
      Ref.Kinds,
      Scope,
      Worker
    ]
end

defmodule Oneiroi.Repo do
  @moduledoc """
  The one Repo (conventions §6), owned by Apsu. Stores own
  schemas and queries, never connections.

  Two things happen on every connection and every query, and both are
  tenancy (conventions §12). On connect, `SET ROLE oneiroi_app`: the
  application role owns nothing, cannot bypass row-level security and
  cannot run DDL, so the credential the deployment supplies is the
  migrator's and the application never acts as it. On every query,
  `prepare_query/3` refuses a read from a process with no
  `Oneiroi.Scope` set, so an unscoped read fails here with a named
  error rather than at the database with an empty result.

  Connection settings are assembled from the platform's declared
  settings in `init/2`, never re-declared in config.
  """
  use Ecto.Repo, otp_app: :oneiroi, adapter: Ecto.Adapters.Postgres

  alias Oneiroi.Config
  alias Oneiroi.Config.Secret

  defmodule UnscopedError do
    @moduledoc "Raised by a query from a process that holds no scope."
    defexception [:message]
  end

  @impl Ecto.Repo
  def init(_context, config) do
    Oneiroi.Boot.load!()

    case Keyword.pop(config, :kvasir_role) do
      {nil, config} -> {:ok, app(config)}
      # A custody component's own pool (kvasir#17): the one credential,
      # then its NOLOGIN role on connect, as the application takes its own.
      {role, config} -> {:ok, component(config, role)}
    end
  end

  @kvasir_roles ~w(kvasir_custody kvasir_gate kvasir_mailbox kvasir_mint kvasir_registry)

  defp component(config, role) when role in @kvasir_roles do
    config
    |> app()
    |> Keyword.put(:pool_size, 1)
    |> Keyword.put(:after_connect, {__MODULE__, :set_component_role, [role]})
  end

  @doc "Takes a custody component's role on a fresh connection of its pool (kvasir#17)."
  @spec set_component_role(pid(), String.t()) :: :ok
  def set_component_role(conn, role) when role in @kvasir_roles do
    Postgrex.query!(conn, "SET ROLE #{role}", [])
    :ok
  end

  defp app(config) do
    config
    |> Keyword.merge(Secret.unwrap(Config.fetch!(:apsu, :database_url)))
    |> Keyword.put(:pool_size, Config.fetch!(:apsu, :pool_size))
    |> Keyword.put(:after_connect, {__MODULE__, :set_role, []})
    |> Keyword.put(:types, Oneiroi.PostgrexTypes)
  end

  @doc "Takes the application role on a fresh connection (conventions §12)."
  @spec set_role(pid()) :: :ok
  def set_role(conn) do
    Postgrex.query!(conn, "SET ROLE #{app_role()}", [])
    :ok
  end

  @doc "The application role's name, one literal in one place."
  @spec app_role() :: String.t()
  def app_role, do: "oneiroi_app"

  # The process key `Oneiroi.Scope` writes, read here by name rather than
  # through `Oneiroi.Scope.current/0`: the scope runs its transactions on
  # this repo, so the repo naming the scope back is a cycle. The spine
  # test asserts the two agree (a scoped query passes, an unscoped one
  # raises), which is what holds the literal in both places together.
  @scope_key :oneiroi_scope

  # Oban's own queries (its peer election, stager, pruner and the job
  # table's bookkeeping) run from Oban's processes, which hold no scope
  # and never will: its tables carry no tenant column and no policy, and
  # a job's tenancy is the worker's, set inside `perform/1`. Oban marks
  # every query it issues with `oban: true` (`Oban.Repo`), which is the
  # one thing here that lets a query through unscoped besides the
  # explicit `oneiroi_unscoped`. The first deploy found this: the peer
  # process crashed on its first `DELETE FROM oban_peers` until the
  # supervisor gave up, and the test suite never saw it because Oban
  # runs in manual mode there and starts no peer.
  @impl Ecto.Repo
  def prepare_query(_operation, query, opts) do
    unscoped? =
      Keyword.get(opts, :oneiroi_unscoped, false) or Keyword.get(opts, :oban, false)

    if Process.get(@scope_key) == nil and not unscoped? do
      raise UnscopedError,
        message:
          "a query ran with no Oneiroi.Scope set (wrap it in Oneiroi.Scope.resident/2, " <>
            "account/2 or platform/1; conventions §12)"
    end

    {query, opts}
  end
end

defmodule Oneiroi.TrussDaemon.Supervisor do
  @moduledoc """
  The daemon's processes, found by each other through a registry of
  their own: the core first, then the link to the platform and the
  local socket, both of which hand everything to the core, and the update
  check (truss#3) last. `rest_for_one`,
  so a core restart restarts what holds its address.
  """

  use Supervisor

  alias Oneiroi.TrussDaemon.{Config, Core, Link, LocalSocket, Paths, Update, Wake}

  @registry Oneiroi.TrussDaemon.Registry

  @doc "Starts the daemon for `config`; `env` is the application's environment."
  @spec start_link(Config.t(), keyword()) :: Supervisor.on_start()
  def start_link(%Config{} = config, env), do: Supervisor.start_link(__MODULE__, {config, env})

  @impl true
  def init({config, env}) do
    core = via(:core)
    link = via(:link)

    wake_env = %Wake.Env{
      base: config.base,
      launcher_dir:
        Keyword.get(env, :launcher_dir) || Path.join([System.user_home!(), ".local", "bin"])
    }

    children = [
      {Registry, keys: :unique, name: @registry},
      {Core,
       name: core,
       config: config,
       transport: {Link, link},
       wake_env: wake_env,
       expiry_ms: Keyword.get(env, :permission_expiry_ms, 595_000)},
      {Link, name: link, url: config.url, token: config.token, owner: core},
      {LocalSocket, path: Paths.socket_file(config.base), core: core},
      {Update,
       url: config.url,
       version: to_string(Application.spec(:oneiroi_truss, :vsn) || ""),
       install_dir: Keyword.get(env, :install_dir),
       busy?: fn -> Core.waiting?(core) end}
    ]

    Supervisor.init(children, strategy: :rest_for_one)
  end

  defp via(key), do: {:via, Registry, {@registry, key}}
end

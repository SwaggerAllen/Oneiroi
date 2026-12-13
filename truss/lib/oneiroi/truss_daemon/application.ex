defmodule Oneiroi.TrussDaemon.Application do
  @moduledoc """
  The daemon's OTP application. Under `mix test` (and whenever
  `:oneiroi_truss, :start` is false) it starts nothing, so a test starts
  only the pieces it means to. Otherwise it reads the config under the
  base directory and refuses to run, exiting non-zero with the reason on
  standard error, when the config or its permissions are wrong.
  """

  use Application

  require Logger

  alias Oneiroi.TrussDaemon.{Config, Supervisor}

  @impl true
  def start(_type, _args) do
    if Application.get_env(:oneiroi_truss, :start, false) do
      base = Application.get_env(:oneiroi_truss, :base_dir) || Config.default_base()

      case Config.load(base) do
        {:ok, config} ->
          Supervisor.start_link(config, Application.get_all_env(:oneiroi_truss))

        {:error, reason} ->
          Logger.error("truss: #{reason}")
          IO.puts(:stderr, "oneiroi-truss: #{reason}")
          {:error, {:refused, reason}}
      end
    else
      Elixir.Supervisor.start_link([], strategy: :one_for_one)
    end
  end
end

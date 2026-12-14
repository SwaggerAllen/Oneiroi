defmodule Oneiroi.TrussDaemon.Application do
  @moduledoc """
  The daemon's OTP application. Under `mix test` (and whenever
  `:oneiroi_truss, :start` is false) it starts nothing, so a test starts
  only the pieces it means to. Otherwise it reads the config under the
  base directory and refuses to run, exiting non-zero with the reason on
  standard error, when the config or its permissions are wrong.

  The release is one binary per target (truss#3), which runs the daemon
  in the foreground when given no argument. Its job (launchd, a systemd
  user unit) or the coder's launcher keeps it running. `status` asks
  whether a daemon already answers on this machine's local socket and
  exits 0 when one does, 1 when none does, starting nothing.
  """

  use Application

  require Logger

  alias Oneiroi.TrussDaemon.{Config, Paths, Supervisor}

  @impl true
  def start(_type, _args) do
    if Application.get_env(:oneiroi_truss, :start, false) do
      base = Application.get_env(:oneiroi_truss, :base_dir) || Config.default_base()

      case command(:init.get_plain_arguments()) do
        :run -> run(base)
        :status -> System.halt(status(base))
        {:unknown, arg} -> refuse("#{inspect(arg)} is no command; give none to run, or status")
      end
    else
      Elixir.Supervisor.start_link([], strategy: :one_for_one)
    end
  end

  @doc "The command the binary's arguments name: none runs the daemon."
  @spec command([charlist() | String.t()]) :: :run | :status | {:unknown, String.t()}
  def command(argv) do
    case Enum.map(argv, &to_string/1) do
      [] -> :run
      ["status"] -> :status
      [arg | _rest] -> {:unknown, arg}
    end
  end

  @doc "0 when a daemon answers on `base`'s local socket, else 1."
  @spec status(Path.t()) :: 0 | 1
  def status(base) do
    path = Paths.socket_file(base)

    with {:ok, socket} <- :socket.open(:local, :stream, :default),
         result = :socket.connect(socket, %{family: :local, path: path}),
         :ok <- :socket.close(socket),
         :ok <- result do
      IO.puts("oneiroi-truss: running (#{path} answers)")
      0
    else
      _none ->
        IO.puts("oneiroi-truss: not running (#{path} does not answer)")
        1
    end
  end

  defp run(base) do
    case Config.load(base) do
      {:ok, config} ->
        with {:ok, pid} <- Supervisor.start_link(config, Application.get_all_env(:oneiroi_truss)) do
          hold(pid)
          {:ok, pid}
        end

      {:error, reason} ->
        refuse(reason)
    end
  end

  defp refuse(reason) do
    Logger.error("truss: #{reason}")
    IO.puts(:stderr, "oneiroi-truss: #{reason}")
    {:error, {:refused, reason}}
  end

  # Elixir's command line halts the VM once it has run its arguments, and
  # the binary gives it none, so the daemon holds it: an exit hook that
  # returns only when the daemon's supervisor ends (a revoke, an update,
  # a crash past its restarts), after which the VM halts and the job
  # starts it again.
  defp hold(pid) do
    System.at_exit(fn _status ->
      ref = Process.monitor(pid)

      receive do
        {:DOWN, ^ref, :process, ^pid, _reason} -> :ok
      end
    end)
  end
end

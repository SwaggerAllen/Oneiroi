defmodule Oneiroi.TrussDaemon.Test.FakeTransport do
  @moduledoc "A platform socket that hands every frame the core sends to a test process."
  @behaviour Oneiroi.TrussDaemon.Transport

  @impl true
  def send_frame(owner, frame) do
    send(owner, {:sent, frame})
    :ok
  end

  @impl true
  def close(owner) do
    send(owner, :transport_closed)
    :ok
  end
end

defmodule Oneiroi.TrussDaemon.Test.FakeTmux do
  @moduledoc """
  A tmux that tells the test every command it was given and answers from
  a script: `opts` is `%{owner: pid, script: (args -> {output, status})}`.
  """
  @behaviour Oneiroi.TrussDaemon.Tmux

  @impl true
  def run(%{owner: owner, script: script}, args, stdin) do
    send(owner, {:tmux, args, stdin})
    script.(args)
  end
end

defmodule Oneiroi.TrussDaemon.Test.FakeProc do
  @moduledoc """
  A process tree where a pid descends from `ancestor` when it is
  `ancestor` or up to 99 above it, and every pid is alive.
  """
  @behaviour Oneiroi.TrussDaemon.ProcTree

  @impl true
  def descends?(pid, ancestor), do: pid >= ancestor and pid - ancestor < 100

  @impl true
  def alive?(_pid), do: true
end

defmodule Oneiroi.TrussDaemon.Test.FakeLauncher do
  @moduledoc """
  A launcher that starts nothing but writes the new session file the
  kit's SessionStart hook would, treating `dir` as the base directory.
  """
  @behaviour Oneiroi.TrussDaemon.Launcher

  alias Oneiroi.TrussDaemon.Paths

  @impl true
  def launch(dir, slug, runtime) do
    path = Paths.session_file(dir, slug, runtime)
    File.mkdir_p!(Path.dirname(path))

    File.write!(
      path,
      ~s({"session_id":"sess-new","session_key":null,"source":"startup","at":"x"})
    )

    :ok
  end
end

defmodule Oneiroi.TrussDaemon.Test.SilentLauncher do
  @moduledoc "A launcher that succeeds but whose conversation never writes a session file."
  @behaviour Oneiroi.TrussDaemon.Launcher

  @impl true
  def launch(_dir, _slug, _runtime), do: :ok
end

defmodule Oneiroi.TrussDaemon.Test.Fixture do
  @moduledoc "A base directory laid out as the kit lays it out (contract §2.4)."

  alias Oneiroi.TrussDaemon.{Config, Paths}

  @daemon_id "6f1c3a52-1d2e-4b8a-9c3d-0e1f2a3b4c5d"

  @doc "The daemon id every fixture config carries."
  def daemon_id, do: @daemon_id

  @doc "A fresh base with a valid config, token and coders; short, for the socket path's bound."
  def base(coders \\ [%{"slug" => "lily", "resident" => "r1", "runtime" => "codex"}]) do
    base =
      Path.join(
        System.tmp_dir!(),
        "tr-" <> Integer.to_string(System.unique_integer([:positive]), 36)
      )

    truss = Paths.truss_dir(base)
    File.mkdir_p!(truss)
    ExUnit.Callbacks.on_exit(fn -> File.rm_rf(base) end)
    File.chmod!(truss, 0o700)
    File.write!(Paths.token_file(base), "secret-token\n")
    File.chmod!(Paths.token_file(base), 0o600)

    File.write!(
      Paths.config_file(base),
      JSON.encode!(%{
        "url" => "https://oneiroi.example",
        "daemon_id" => @daemon_id,
        "machine" => "andre-pc",
        "coders" => coders
      })
    )

    base
  end

  @doc "The loaded config of `base`."
  def config(base) do
    {:ok, config} = Config.load(base)
    config
  end

  @doc "Writes the running session file."
  def session(base, slug, runtime, session_id, session_key) do
    path = Paths.session_file(base, slug, runtime)
    File.mkdir_p!(Path.dirname(path))

    File.write!(
      path,
      JSON.encode!(%{
        "session_id" => session_id,
        "session_key" => session_key,
        "source" => "startup",
        "at" => "2026-12-13T00:00:00Z"
      })
    )
  end

  @doc "Writes the launcher's pid file."
  def launcher_pid(base, slug, runtime, pid) do
    path = Paths.pid_file(base, slug, runtime)
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, "#{pid}\n")
  end

  @doc "Opens a turn (the marker UserPromptSubmit writes)."
  def open_turn(base, slug, runtime, session_id) do
    dir = Paths.open_dir(base, slug, runtime)
    File.mkdir_p!(dir)
    File.write!(Path.join(dir, session_id), "")
  end

  @doc "Closes every turn (a non-continuing Stop)."
  def close_turns(base, slug, runtime), do: File.rm_rf!(Paths.open_dir(base, slug, runtime))
end

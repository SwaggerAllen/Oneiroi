defmodule Oneiroi.TrussDaemon.UpdateTest do
  @moduledoc """
  The daemon keeps itself at the release its platform serves (truss#3):
  a manifest naming another version and pinning this target's hash is
  downloaded, checked, installed beside the running binary with
  `current` moved to it, and the daemon stops for its job to start the
  new one; a wrong hash, a malformed manifest or a waiting prompt moves
  nothing. No network: the fetch is the test's.
  """
  use ExUnit.Case, async: true
  @moduletag :capture_log

  alias Oneiroi.TrussDaemon.{Application, Paths, Update}

  @bytes "the new binary"
  @sha :crypto.hash(:sha256, @bytes) |> Base.encode16(case: :lower)
  @version "0.2.0+0123456789ab"

  setup do
    dir = Path.join(System.tmp_dir!(), "truss-update-#{System.unique_integer([:positive])}")
    File.mkdir_p!(Path.join(dir, "0.1.0"))
    File.write!(Path.join([dir, "0.1.0", "oneiroi-truss"]), "the old binary")
    File.ln_s!("0.1.0", Path.join(dir, "current"))
    on_exit(fn -> File.rm_rf!(dir) end)
    {:ok, dir: dir}
  end

  defp manifest(version \\ @version, targets \\ %{"linux-x86_64" => @sha}),
    do: JSON.encode!(%{version: version, targets: targets})

  test "the target is read off the OS and the architecture" do
    assert Update.target({:unix, :darwin}, "aarch64-apple-darwin24.0.0") == "darwin-arm64"
    assert Update.target({:unix, :darwin}, "x86_64-apple-darwin23.0.0") == "darwin-x86_64"
    assert Update.target({:unix, :linux}, "x86_64-pc-linux-gnu") == "linux-x86_64"
    assert Update.target({:unix, :linux}, "aarch64-unknown-linux-musl") == "linux-arm64"
    assert Update.target({:win32, :nt}, "win32") == nil
  end

  test "a manifest naming its own version, or pinning nothing for the target, is current" do
    assert :current = Update.decide(manifest("0.1.0"), "0.1.0", "linux-x86_64")
    assert :current = Update.decide(manifest(), "0.1.0", "darwin-arm64")

    assert :current =
             Update.decide(manifest(@version, %{"linux-x86_64" => nil}), "0.1.0", "linux-x86_64")

    assert :current = Update.decide(manifest(), "0.1.0", nil)

    assert {:update, @version, @sha} = Update.decide(manifest(), "0.1.0", "linux-x86_64")
  end

  test "a malformed manifest, version or hash is refused" do
    assert {:error, _} = Update.decide("not json", "0.1.0", "linux-x86_64")
    assert {:error, _} = Update.decide(JSON.encode!(%{v: 1}), "0.1.0", "linux-x86_64")
    assert {:error, _} = Update.decide(manifest("../../x"), "0.1.0", "linux-x86_64")

    assert {:error, _} =
             Update.decide(
               manifest(@version, %{"linux-x86_64" => "ABC"}),
               "0.1.0",
               "linux-x86_64"
             )
  end

  test "install writes the binary beside the old one and moves current; a wrong hash moves nothing",
       %{dir: dir} do
    assert {:error, "the download's SHA-256 is not the manifest's"} =
             Update.install(dir, @version, "tampered", @sha)

    refute File.exists?(Path.join(dir, @version))
    assert {:ok, "0.1.0"} = File.read_link(Path.join(dir, "current"))

    assert :ok = Update.install(dir, @version, @bytes, @sha)
    assert {:ok, @version} = File.read_link(Path.join(dir, "current"))
    assert File.read!(Path.join([dir, "current", "oneiroi-truss"])) == @bytes

    assert Bitwise.band(File.stat!(Path.join([dir, @version, "oneiroi-truss"])).mode, 0o777) ==
             0o755

    assert File.read!(Path.join([dir, "0.1.0", "oneiroi-truss"])) == "the old binary"
  end

  defp start(dir, fetch, opts \\ []) do
    test = self()

    start_supervised!(
      {Update,
       Keyword.merge(
         [
           url: URI.parse("https://oneiroi.example/"),
           version: "0.1.0",
           install_dir: dir,
           fetch: fn url ->
             send(test, {:fetched, url})
             fetch.(url)
           end,
           target: "linux-x86_64",
           managed?: true,
           on_installed: fn -> send(test, :installed) end,
           first_ms: 0,
           every_ms: 50
         ],
         opts
       )}
    )
  end

  test "a check downloads the manifest's binary from the platform alone and installs it", %{
    dir: dir
  } do
    start(dir, fn
      "https://oneiroi.example/setup/truss/releases.json" -> {:ok, manifest()}
      "https://oneiroi.example/setup/truss/0.2.0+0123456789ab/linux-x86_64" -> {:ok, @bytes}
    end)

    assert_receive :installed, 1_000
    assert {:ok, @version} = File.read_link(Path.join(dir, "current"))
  end

  test "a download whose hash is not the manifest's installs nothing, and the next check tries again",
       %{dir: dir} do
    start(dir, fn
      "https://oneiroi.example/setup/truss/releases.json" -> {:ok, manifest()}
      _binary -> {:ok, "tampered"}
    end)

    assert_receive {:fetched, "https://oneiroi.example/setup/truss/releases.json"}, 1_000
    assert_receive {:fetched, "https://oneiroi.example/setup/truss/releases.json"}, 1_000
    refute_received :installed
    assert {:ok, "0.1.0"} = File.read_link(Path.join(dir, "current"))
  end

  test "while a prompt waits nothing is downloaded", %{dir: dir} do
    start(dir, fn _url -> {:ok, manifest()} end, busy?: fn -> true end)

    assert_receive {:fetched, "https://oneiroi.example/setup/truss/releases.json"}, 1_000
    assert_receive {:fetched, "https://oneiroi.example/setup/truss/releases.json"}, 1_000
    refute_received {:fetched, "https://oneiroi.example/setup/truss/0.2.0" <> _}
    refute_received :installed
  end

  test "a daemon not installed the way setup installs it never checks", %{dir: dir} do
    start(dir, fn url -> flunk("fetched #{url}") end, managed?: false)
    refute_receive {:fetched, _}, 100
  end

  test "the binary's command line: none runs, status asks, anything else is refused" do
    assert Application.command([]) == :run
    assert Application.command([~c"status"]) == :status
    assert Application.command(["start"]) == {:unknown, "start"}
  end

  test "status answers 1 when no daemon listens on the local socket, 0 when one does", %{
    dir: dir
  } do
    ExUnit.CaptureIO.capture_io(fn -> assert Application.status(dir) == 1 end)

    path = Paths.socket_file(dir)
    File.mkdir_p!(Path.dirname(path))
    {:ok, listener} = :socket.open(:local, :stream, :default)
    :ok = :socket.bind(listener, %{family: :local, path: path})
    :ok = :socket.listen(listener)
    on_exit(fn -> :socket.close(listener) end)

    ExUnit.CaptureIO.capture_io(fn -> assert Application.status(dir) == 0 end)
  end
end

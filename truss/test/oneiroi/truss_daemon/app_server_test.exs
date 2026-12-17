defmodule Oneiroi.TrussDaemon.AppServerTest do
  @moduledoc """
  The real app-server client against a websocket on a Unix socket
  (Bandit), standing in for Codex's control socket.
  """
  use ExUnit.Case, async: true

  alias Oneiroi.TrussContract.Message
  alias Oneiroi.TrussDaemon.AppServer.Socket
  alias Oneiroi.TrussDaemon.{Paths, Wake}
  alias Oneiroi.TrussDaemon.Test.AppServerSocket.Endpoint
  alias Oneiroi.TrussDaemon.Test.Fixture

  # Serves `script` on the control socket under `home`'s Codex home for
  # lily, the socket itself elsewhere and the control path a symlink to
  # it, as Codex lays it out.
  defp serve(script) do
    home = Fixture.base()
    real = Path.join(home, "s.sock")
    control = Paths.app_server_socket(Paths.codex_home(home, "lily"))
    File.mkdir_p!(Path.dirname(control))
    File.ln_s!(real, control)

    start_supervised!(
      {Bandit,
       plug: {Endpoint, {self(), script}}, ip: {:local, real}, port: 0, startup_log: false}
    )

    {home, control}
  end

  defp codex(method, params) do
    case method do
      "initialize" ->
        {:result, %{"userAgent" => "codex/0.177.4"}}

      "thread/loaded/list" ->
        {:result, %{"data" => ["thr-1"], "nextCursor" => nil}}

      "thread/read" ->
        {:result, %{"thread" => %{"id" => "thr-1", "status" => %{"type" => "idle"}}}}

      "thread/resume" ->
        {:result, %{"thread" => %{"id" => params["threadId"]}}}

      "turn/start" ->
        {:result, %{"turn" => %{"id" => "turn-1", "status" => "inProgress"}}}

      _ ->
        {:error, %{"code" => -32_600, "message" => "unknown"}}
    end
  end

  test "requests are answered by id; notifications and the server's requests between are skipped" do
    {_home, control} = serve(&codex/2)

    assert {:ok, client} = Socket.connect([], control)
    assert {:ok, %{"userAgent" => _}, client} = Socket.request(client, "initialize", %{})
    assert {:ok, client} = Socket.notify(client, "initialized", %{})

    assert {:ok, %{"data" => ["thr-1"]}, client} =
             Socket.request(client, "thread/loaded/list", %{"cursor" => nil})

    assert :ok = Socket.close(client)

    assert_received {:app_server_got, %{"id" => 1, "method" => "initialize"}}
    assert_received {:app_server_got, %{"method" => "initialized"} = note}
    refute Map.has_key?(note, "id")
    assert_received {:app_server_got, %{"id" => 2, "method" => "thread/loaded/list"}}
  end

  test "an error answer is an error, the client kept" do
    {_home, control} = serve(&codex/2)
    {:ok, client} = Socket.connect([], control)

    assert {:error, {:rpc, %{"code" => -32_600}}, client} = Socket.request(client, "no/such", %{})
    assert {:ok, _, _client} = Socket.request(client, "initialize", %{})
  end

  test "nothing answering in time is a timeout, never a wait" do
    {_home, control} = serve(fn _method, _params -> :silent end)
    {:ok, client} = Socket.connect([timeout_ms: 200], control)

    assert {:error, :timeout, _client} = Socket.request(client, "initialize", %{})
  end

  test "no socket: an error" do
    assert {:error, _reason} = Socket.connect([timeout_ms: 200], "/nonexistent/control.sock")
  end

  test "a keyed Codex wake through the real client: typed, the line the turn's only input" do
    {home, _control} = serve(&codex/2)
    base = Fixture.base()
    Fixture.session(base, "lily", "codex", "thr-1", "key-1")

    wake = %Message.Wake{
      msg_id: "6f1c3a52-1d2e-4b8a-9c3d-0e1f2a3b4c5d",
      wake_id: "0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d",
      coder: "coder:0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d",
      slug: "lily",
      runtime: "codex",
      session_key: "key-1",
      letter: 7,
      nonce: "0123456789abcdef0123456789abcdef"
    }

    assert Wake.run(wake, %Wake.Env{base: base, home: home}) == "typed"
    assert File.exists?(Path.join(Paths.wake_dir(base, "lily", "codex"), "thr-1"))

    assert_received {:app_server_got, %{"method" => "turn/start", "params" => params}}

    assert params == %{
             "threadId" => "thr-1",
             "input" => [
               %{"type" => "text", "text" => "Oneiroi: letter #7 waits for this conversation."}
             ]
           }
  end
end

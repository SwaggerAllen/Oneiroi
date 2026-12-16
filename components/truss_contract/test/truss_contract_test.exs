defmodule Oneiroi.TrussContractTest do
  use ExUnit.Case, async: true

  alias Oneiroi.TrussContract
  alias Oneiroi.TrussContract.Message

  @u1 "6f1c3a52-1d2e-4b8a-9c3d-0e1f2a3b4c5d"
  @u2 "0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d"
  @nonce "0123456789abcdef0123456789abcdef"
  @coder "coder:" <> @u2

  defp frames do
    [
      {:to_daemon,
       %{
         "type" => "wake",
         "msg_id" => @u1,
         "wake_id" => @u2,
         "coder" => @coder,
         "slug" => "lily",
         "runtime" => "codex",
         "session_key" => nil,
         "letter" => 7,
         "nonce" => @nonce
       }},
      {:to_daemon, %{"type" => "revoke", "msg_id" => @u1}},
      {:to_daemon, %{"type" => "ack", "msg_id" => @u1, "status" => "ok", "reason" => nil}},
      {:to_platform,
       %{
         "type" => "hello",
         "msg_id" => @u1,
         "daemon_id" => @u2,
         "machine" => "andre-pc",
         "version" => "0.1.0",
         "coders" => [
           %{"slug" => "lily", "runtime" => "codex", "session_key" => "s_1", "idle" => true}
         ],
         "delegations" => [%{"delegation_id" => @u2, "waiting" => [@u1]}]
       }},
      {:to_platform,
       %{
         "type" => "state",
         "msg_id" => @u1,
         "slug" => "lily",
         "runtime" => "claude-code",
         "session_key" => "abc-DEF_1",
         "idle" => false
       }},
      {:to_platform,
       %{"type" => "wake_result", "msg_id" => @u1, "wake_id" => @u2, "outcome" => "typed"}},
      {:to_platform,
       %{"type" => "ack", "msg_id" => @u1, "status" => "malformed", "reason" => "x"}},
      {:to_daemon_local,
       %{
         "type" => "delegation_open",
         "delegation_id" => @u1,
         "slug" => "lily",
         "runtime" => "codex",
         "worktree" => "/home/a/Oneiroi/lily-code/wt",
         "pid" => 4242
       }},
      {:to_daemon_local,
       %{"type" => "delegation_close", "delegation_id" => @u1, "outcome" => "limited"}},
      {:to_hook, %{"type" => "ok"}},
      {:to_hook, %{"type" => "malformed", "reason" => "no type"}}
    ]
  end

  test "every kind decodes in its direction and encodes back to the same object" do
    for {direction, map} <- frames() do
      assert {:ok, message} = TrussContract.decode(JSON.encode!(map), direction), inspect(map)
      assert JSON.decode!(TrussContract.encode(message)) == map
    end
  end

  test "each direction carries only its own kinds" do
    for {direction, map} <- frames(),
        other <- TrussContract.Messages.directions(),
        other != direction,
        not (map["type"] == "ack" and other in [:to_daemon, :to_platform]) do
      assert {:malformed, _, reason} = TrussContract.decode(JSON.encode!(map), other)
      assert reason =~ "is not one #{other} carries"
    end
  end

  # truss#4's closed lists, with the two additions by which the daemon
  # learns Claude Code's own dialog answered before the phone (truss#6):
  # the local `tool_done` and the result `answered_at_machine`.
  test "the closed lists are truss#4's, retired relay messages fail closed" do
    types = fn direction ->
      direction |> TrussContract.Messages.for_direction() |> Enum.map(& &1.type()) |> Enum.sort()
    end

    assert types.(:to_daemon) == ~w(ack revoke wake)

    assert types.(:to_platform) ==
             ~w(ack hello state wake_result)

    assert types.(:to_daemon_local) == ~w(delegation_close delegation_open)
    assert types.(:to_hook) == ~w(malformed ok)

    assert {:malformed, nil, _} = TrussContract.decode(~s({"type":"ask"}), :to_daemon_local)
  end

  test "an unknown field, a missing field and a wrong type are malformed, naming the msg_id" do
    {_, wake} = hd(frames())

    assert {:malformed, @u1, "unknown field \"extra\""} =
             TrussContract.decode(JSON.encode!(Map.put(wake, "extra", 1)), :to_daemon)

    assert {:malformed, @u1, "missing field \"nonce\""} =
             TrussContract.decode(JSON.encode!(Map.delete(wake, "nonce")), :to_daemon)

    assert {:malformed, @u1, "letter " <> _} =
             TrussContract.decode(JSON.encode!(%{wake | "letter" => "7"}), :to_daemon)

    assert {:malformed, @u1, "letter " <> _} =
             TrussContract.decode(JSON.encode!(%{wake | "letter" => 0}), :to_daemon)

    assert {:malformed, @u1, "nonce " <> _} =
             TrussContract.decode(JSON.encode!(%{wake | "nonce" => "ABC"}), :to_daemon)

    assert {:malformed, nil, _} =
             TrussContract.decode(JSON.encode!(%{wake | "msg_id" => "nope"}), :to_daemon)
  end

  test "a nullable field may be absent and reads as nil" do
    {_, wake} = hd(frames())

    assert {:ok, %Message.Wake{session_key: nil}} =
             TrussContract.decode(JSON.encode!(Map.delete(wake, "session_key")), :to_daemon)
  end

  test "bounds: slug, runtime, coder, summary, list lengths" do
    {_, wake} = hd(frames())

    for {key, bad} <- [
          {"slug", "Lily"},
          {"slug", "l"},
          {"runtime", "codex runtime"},
          {"coder", "claude-code:" <> @u2},
          {"session_key", String.duplicate("a", 129)},
          {"session_key", "has space"}
        ] do
      assert {:malformed, @u1, _} =
               TrussContract.decode(JSON.encode!(Map.put(wake, key, bad)), :to_daemon)
    end

    {_, hello} = hd(Enum.filter(frames(), fn {_, m} -> m["type"] == "hello" end))
    coder = hd(hello["coders"])

    assert {:malformed, @u1, "coders has more than 32 entries"} =
             TrussContract.decode(
               JSON.encode!(%{hello | "coders" => List.duplicate(coder, 33)}),
               :to_platform
             )

    assert {:malformed, @u1, "coders [0] unknown field \"x\""} =
             TrussContract.decode(
               JSON.encode!(%{hello | "coders" => [Map.put(coder, "x", 1)]}),
               :to_platform
             )
  end

  test "frames that are not objects, too large, or without a type are malformed" do
    assert {:malformed, nil, "frame is not JSON"} = TrussContract.decode("{", :to_daemon)

    assert {:malformed, nil, "frame is not a JSON object"} =
             TrussContract.decode("[1]", :to_daemon)

    assert {:malformed, @u1, "frame has no type"} =
             TrussContract.decode(JSON.encode!(%{"msg_id" => @u1}), :to_daemon)

    big =
      JSON.encode!(%{"type" => "revoke", "msg_id" => @u1, "pad" => String.duplicate("x", 65_536)})

    assert {:malformed, nil, "frame is larger than 65536 bytes"} =
             TrussContract.decode(big, :to_daemon)
  end

  test "a malformed wake's wake_id can still be read" do
    {_, wake} = hd(frames())
    frame = JSON.encode!(%{wake | "letter" => -1})
    assert {:malformed, @u1, _} = TrussContract.decode(frame, :to_daemon)
    assert TrussContract.malformed_wake_id(frame) == @u2
    assert TrussContract.malformed_wake_id(JSON.encode!(%{"type" => "revoke"})) == nil
    assert TrussContract.malformed_wake_id("nope") == nil
  end

  test "the wake line is fixed and takes only an integer" do
    assert TrussContract.wake_line(7) == "Oneiroi: letter #7 waits for this conversation."
    assert_raise FunctionClauseError, fn -> TrussContract.wake_line("7; rm -rf ~") end
    assert_raise FunctionClauseError, fn -> TrussContract.wake_line(0) end
  end

  test "constants both ends share" do
    assert TrussContract.replay_ttl_seconds() == 86_400
    assert TrussContract.max_frame_bytes() == 65_536
  end
end

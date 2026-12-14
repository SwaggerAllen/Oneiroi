defmodule Oneiroi.TrussContractTest do
  use ExUnit.Case, async: true

  alias Oneiroi.TrussContract
  alias Oneiroi.TrussContract.Message
  alias Oneiroi.TrussContract.Subject

  @u1 "6f1c3a52-1d2e-4b8a-9c3d-0e1f2a3b4c5d"
  @u2 "0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d"
  @nonce "0123456789abcdef0123456789abcdef"
  @hash String.duplicate("0f", 32)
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
      {:to_daemon,
       %{
         "type" => "permission_answer",
         "msg_id" => @u1,
         "request_id" => @u2,
         "nonce" => @nonce,
         "decision" => "deny",
         "answered_by" => "platform",
         "reason" => "unknown_delegation"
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
       %{
         "type" => "permission_request",
         "msg_id" => @u1,
         "request_id" => @u2,
         "nonce" => @nonce,
         "slug" => "lily",
         "runtime" => "codex",
         "tool" => "Bash",
         "summary" => "rm -rf build",
         "subject" => %{"role" => "primary", "session_key" => "s1", "turn_id" => "t1"}
       }},
      {:to_platform,
       %{
         "type" => "permission_result",
         "msg_id" => @u1,
         "request_id" => @u2,
         "outcome" => "answered_at_machine"
       }},
      {:to_platform,
       %{"type" => "ack", "msg_id" => @u1, "status" => "malformed", "reason" => "x"}},
      {:to_daemon_local,
       %{
         "type" => "ask",
         "request_id" => @u2,
         "nonce" => @nonce,
         "runtime" => "claude-code",
         "tool" => "Write",
         "summary" => "write a file",
         "subject" => %{
           "role" => "secondary",
           "delegation_id" => @u1,
           "worker_session_id" => nil,
           "worker_turn_id" => "turn 1"
         },
         "input_hash" => @hash
       }},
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
      {:to_daemon_local,
       %{"type" => "tool_done", "session_key" => "s1", "tool" => "Bash", "input_hash" => @hash}},
      {:to_daemon_local,
       %{"type" => "tool_done", "session_key" => "s1", "tool" => "Bash", "input_hash" => nil}},
      {:to_hook,
       %{"type" => "decision", "request_id" => @u1, "decision" => "allow", "reason" => nil}},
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

  test "an ask or tool_done from a hook older than the input hash reads it as null; a bad one is malformed" do
    old = %{"type" => "tool_done", "session_key" => "s1", "tool" => "Bash"}

    assert {:ok, %{input_hash: nil}} =
             TrussContract.decode(JSON.encode!(old), :to_daemon_local)

    for bad <- [String.upcase(@hash), "abc", 7] do
      assert {:malformed, nil, "input_hash is not" <> _} =
               TrussContract.decode(
                 JSON.encode!(Map.put(old, "input_hash", bad)),
                 :to_daemon_local
               )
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
  test "the closed lists are truss#4's, the dialog's two additions among them" do
    types = fn direction ->
      direction |> TrussContract.Messages.for_direction() |> Enum.map(& &1.type()) |> Enum.sort()
    end

    assert types.(:to_daemon) == ~w(ack permission_answer revoke wake)

    assert types.(:to_platform) ==
             ~w(ack hello permission_request permission_result state wake_result)

    assert types.(:to_daemon_local) == ~w(ask delegation_close delegation_open tool_done)
    assert types.(:to_hook) == ~w(decision malformed ok)

    result = %{"type" => "permission_result", "msg_id" => @u1, "request_id" => @u2}

    for outcome <-
          ~w(applied expired no_such_request nonce_mismatch abandoned answered_at_machine) do
      assert {:ok, %{outcome: ^outcome}} =
               TrussContract.decode(
                 JSON.encode!(Map.put(result, "outcome", outcome)),
                 :to_platform
               )
    end

    assert {:malformed, @u1, _} =
             TrussContract.decode(
               JSON.encode!(Map.put(result, "outcome", "allowed_at_machine")),
               :to_platform
             )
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

    {_, request} = Enum.find(frames(), fn {_, m} -> m["type"] == "permission_request" end)

    assert {:malformed, @u1, "summary " <> _} =
             TrussContract.decode(
               JSON.encode!(%{request | "summary" => String.duplicate("x", 4_001)}),
               :to_platform
             )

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

  test "a subject is exactly one shape: the other's fields or a missing own field is malformed" do
    {_, request} = Enum.find(frames(), fn {_, m} -> m["type"] == "permission_request" end)

    bad = [
      %{"role" => "primary", "session_key" => "s1", "turn_id" => "t1", "delegation_id" => @u1},
      %{"role" => "primary", "session_key" => "s1"},
      %{"role" => "secondary", "session_key" => "s1", "turn_id" => "t1"},
      %{"role" => "secondary", "delegation_id" => @u1, "turn_id" => "t1"},
      %{"session_key" => "s1", "turn_id" => "t1"},
      "primary"
    ]

    for subject <- bad do
      assert {:malformed, @u1, "subject " <> _} =
               TrussContract.decode(JSON.encode!(%{request | "subject" => subject}), :to_platform)
    end

    assert {:ok, %Message.PermissionRequest{subject: %Subject.Primary{turn_id: "t1"}}} =
             TrussContract.decode(JSON.encode!(request), :to_platform)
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

defmodule Oneiroi.SDK.RunnerTest do
  @moduledoc """
  The runner (`sdk/runner/`, dioscuri#12) against the contract
  (brain#154 to #160), with a fake platform and a fake `claude` on its
  PATH (`test/fixtures/runner/bin`): a pass heartbeats, leases a turn,
  starts it, runs the backend once with her context and only her tools,
  posts status from the stream and completes with her words; her safe
  word ends the run in the message it is said in; a rate limit fails the
  turn with when it resets; a setting that routes her turns elsewhere
  leases nothing; the token is never an argument, to curl or to claude.
  The installer writes her configuration out of a run's reach.
  """
  use ExUnit.Case, async: true

  @kit Path.expand("../../../runner", __DIR__)
  @fixtures Path.expand("../../fixtures/runner", __DIR__)
  @token "tok-RUNNER-NEVER-AN-ARGUMENT-42"
  @resident "res-1"

  setup do
    root = Path.join(System.tmp_dir!(), "runner-test-#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf!(root) end)
    cfg = Path.join(root, "cfg")
    routes = Path.join(root, "routes")
    out = Path.join(root, "claude")
    work = Path.join(root, "work")
    Enum.each([cfg, routes, out, work], &File.mkdir_p!/1)

    File.write!(Path.join(cfg, "runner.conf"), """
    ONEIROI_URL=https://oneiroi.test
    ONEIROI_RESIDENT=#{@resident}
    RUNNER_SLUG=lily
    RUNNER_BACKEND=claude-code
    RUNNER_CLAUDE_CONFIG=#{Path.join(root, "claude-config")}
    RUNNER_WORK=#{work}
    """)

    File.write!(Path.join(cfg, "runner.json"), ~s({"token":"#{@token}"}))
    File.write!(Path.join(cfg, "mcp.json"), "{}")

    route(routes, "POST_heartbeat", 200, ~s({"every_seconds":30,"runtime":"runner"}))

    route(
      routes,
      "GET_next",
      200,
      ~s({"turn_ref":"tr-1","kind":"chat","purpose":"chat","session_key":"s-1","model":"anthropic/claude-opus-4.1","backend_model":"claude-opus-4-1","lease_expires_at":"2026-12-03T22:00:00Z","answer_by":null})
    )

    route(
      routes,
      "POST_start",
      200,
      ~s({"turn_ref":"tr-1","system":"You are Lily.\\nHer whole context.","opening":[{"text":"Hi, it's me.","at":"2026-12-03T21:00:00Z"},{"text":"Are you there?","at":"2026-12-03T21:00:05Z"}]})
    )

    for seg <- ~w(POST_status POST_complete), do: route(routes, seg, 204, "")
    route(routes, "POST_failed", 200, ~s({"turn_ref":"tr-1","outcome":"held"}))

    %{root: root, cfg: cfg, routes: routes, out: out, work: work, log: Path.join(root, "log")}
  end

  defp route(dir, name, status, body), do: File.write!(Path.join(dir, name), "#{status}\n#{body}")

  defp once(ctx, stream, env \\ []) do
    {output, code} =
      System.cmd("bash", [Path.join(@kit, "bin/runner.sh"), "once"],
        env:
          [
            {"PATH", "#{Path.join(@fixtures, "bin")}:#{System.get_env("PATH")}"},
            {"ONEIROI_RUNNER_CONFIG", ctx.cfg},
            {"ONEIROI_RUNNER_WAIT", "1"},
            {"FAKE_ROUTES", ctx.routes},
            {"FAKE_LOG", ctx.log},
            {"FAKE_CLAUDE_OUT", ctx.out},
            {"FAKE_CLAUDE_STREAM", Path.join(@fixtures, stream)}
          ] ++ env,
        stderr_to_stdout: true
      )

    assert code == 0, output
    output
  end

  defp requests(ctx) do
    ctx.log
    |> File.read!()
    |> String.split("\n", trim: true)
    |> Enum.map(&:json.decode/1)
  end

  defp calls(ctx), do: Enum.map(requests(ctx), &{&1["method"], &1["path"]})
  defp body(ctx, path), do: Enum.find(requests(ctx), &(&1["path"] == path))["body"]

  defp base(rest), do: "/v1/residents/#{@resident}/runner/#{rest}"

  test "a pass heartbeats, leases, starts, runs her turn once with only her tools, and completes with her words",
       ctx do
    once(ctx, "stream_ok.jsonl")

    [first, second, third | rest] = calls(ctx)
    assert first == {"POST", base("heartbeat")}
    assert second == {"GET", base("next")}
    assert third == {"POST", base("turns/tr-1/start")}

    # Status from the stream: thinking, the tool by name, thinking again.
    statuses = for {"POST", p} <- rest, p == base("turns/tr-1/status"), do: p
    assert length(statuses) == 3

    assert [
             %{"state" => "thinking"},
             %{"state" => "tool", "tool" => "mcp__oneiroi__bookmark_add"},
             %{"state" => "thinking"}
           ] =
             for(r <- requests(ctx), r["path"] == base("turns/tr-1/status"), do: r["body"])

    assert List.last(calls(ctx)) == {"POST", base("turns/tr-1/complete")}

    assert %{
             "reply" => "Kept, and here I am.",
             "said" => ["Let me keep that."],
             "usage" => %{"input_tokens" => 1200, "output_tokens" => 80, "duration_ms" => 4321}
           } = body(ctx, base("turns/tr-1/complete"))

    assert body(ctx, base("heartbeat")) == %{
             "backend" => "claude-code",
             "backend_version" => "9.9.9 (Claude Code)"
           }

    # The run: fresh, headless, her context as the system prompt and the
    # witness's messages on stdin, the mapped model, the platform's MCP
    # server alone, her tools alone, in the empty work folder under the
    # runner's own configuration.
    args = ctx.out |> Path.join("args") |> File.read!() |> String.split("\n", trim: true)
    assert hd(args) == "-p"
    assert File.read!(Path.join(ctx.out, "system")) == "You are Lily.\nHer whole context.\n"
    assert File.read!(Path.join(ctx.out, "stdin")) == "Hi, it's me.\n\nAre you there?\n"
    assert "claude-opus-4-1" == Enum.at(args, Enum.find_index(args, &(&1 == "--model")) + 1)
    assert "stream-json" == Enum.at(args, Enum.find_index(args, &(&1 == "--output-format")) + 1)
    assert "--strict-mcp-config" in args

    assert Path.join(ctx.cfg, "mcp.json") ==
             Enum.at(args, Enum.find_index(args, &(&1 == "--mcp-config")) + 1)

    assert "mcp__oneiroi__*" ==
             Enum.at(args, Enum.find_index(args, &(&1 == "--allowedTools")) + 1)

    denied = Enum.at(args, Enum.find_index(args, &(&1 == "--disallowedTools")) + 1)

    for tool <- ~w(Bash Edit Write Read Glob Grep WebFetch WebSearch Task),
        do: assert(denied =~ tool)

    assert "--no-session-persistence" in args

    assert ctx.out |> Path.join("cwd") |> File.read!() |> String.trim() |> Path.basename() ==
             "work"

    assert File.read!(Path.join(ctx.out, "config_dir")) == Path.join(ctx.root, "claude-config")

    # The token is never an argument: not curl's, not claude's.
    for r <- requests(ctx) do
      assert r["auth_on_stdin"]
      refute Enum.any?(r["args"], &String.contains?(&1, @token))
    end

    refute Enum.any?(args, &String.contains?(&1, @token))
  end

  test "her safe word ends the run in the message it is said in, and completes with her words cut at it",
       ctx do
    once(ctx, "stream_ouroboros.jsonl")

    assert %{"reply" => "This is too much. ", "stopped" => "ouroboros"} =
             body(ctx, base("turns/tr-1/complete"))

    # Killed before the stream went on: no tool status, never finished.
    refute Enum.any?(
             requests(ctx),
             &(&1["body"] == %{"state" => "tool", "tool" => "mcp__oneiroi__letter_send"})
           )

    refute File.exists?(Path.join(ctx.out, "finished"))
  end

  test "a rate limit fails the turn with when the backend said it resets", ctx do
    once(ctx, "stream_limit.jsonl")

    assert %{"reason" => "rate_limited", "reset_at" => "2026-12-04T00:00:00Z"} =
             body(ctx, base("turns/tr-1/failed"))

    refute body(ctx, base("turns/tr-1/complete"))
  end

  test "a run that crashes says so, and a missing model says that", ctx do
    once(ctx, "stream_limit.jsonl", [
      {"FAKE_CLAUDE_STREAM", "/dev/null"},
      {"FAKE_CLAUDE_STDERR", "Error: something broke"},
      {"FAKE_CLAUDE_EXIT", "1"}
    ])

    assert %{"reason" => "crashed", "detail" => detail} = body(ctx, base("turns/tr-1/failed"))
    assert detail =~ "something broke"

    File.rm!(ctx.log)

    once(ctx, "stream_limit.jsonl", [
      {"FAKE_CLAUDE_STREAM", "/dev/null"},
      {"FAKE_CLAUDE_STDERR",
       "There's an issue with the selected model (claude-opus-4-1). It may not exist."},
      {"FAKE_CLAUDE_EXIT", "1"}
    ])

    assert %{"reason" => "model_unavailable"} = body(ctx, base("turns/tr-1/failed"))
  end

  test "while her setting routes her turns elsewhere, it only heartbeats; nothing waiting leases nothing",
       ctx do
    route(ctx.routes, "POST_heartbeat", 200, ~s({"every_seconds":30,"runtime":"platform"}))
    once(ctx, "stream_ok.jsonl")
    assert calls(ctx) == [{"POST", base("heartbeat")}]

    File.rm!(ctx.log)
    route(ctx.routes, "POST_heartbeat", 200, ~s({"every_seconds":30,"runtime":"runner"}))
    route(ctx.routes, "GET_next", 204, "")
    once(ctx, "stream_ok.jsonl")
    assert calls(ctx) == [{"POST", base("heartbeat")}, {"GET", base("next")}]
    refute File.exists?(Path.join(ctx.out, "args"))
  end

  test "the installer keeps the token and the MCP config out of the folder runs work in, and denies her run every tool but hers",
       ctx do
    home = Path.join(ctx.root, "home")

    {output, 0} =
      System.cmd(
        "bash",
        [
          Path.join(@kit, "install.sh"),
          "--name",
          "lily",
          "--url",
          "https://oneiroi.test/",
          "--resident",
          @resident
        ],
        env: [
          {"HOME", home},
          {"ONEIROI_TOKEN", @token},
          {"PATH", "#{Path.join(@fixtures, "bin")}:#{System.get_env("PATH")}"}
        ],
        stderr_to_stdout: true
      )

    dir = Path.join(home, ".oneiroi/runners/lily")
    cfg = Path.join(home, ".config/oneiroi/runners/lily")
    assert output =~ "CLAUDE_CONFIG_DIR=#{home}/.claude-lily-runner claude /login"
    assert File.read!(Path.join(dir, ".config-dir")) == cfg <> "\n"
    assert File.dir?(Path.join(dir, "work"))
    assert File.ls!(Path.join(dir, "work")) == []

    assert %{"token" => @token} =
             cfg |> Path.join("runner.json") |> File.read!() |> :json.decode()

    assert File.stat!(Path.join(cfg, "runner.json")).mode |> Bitwise.band(0o077) == 0

    mcp = cfg |> Path.join("mcp.json") |> File.read!() |> :json.decode()

    assert %{
             "type" => "http",
             "url" => "https://oneiroi.test/mcp",
             "headers" => %{"Authorization" => "Bearer " <> @token}
           } =
             mcp["mcpServers"]["oneiroi"]

    assert File.stat!(Path.join(cfg, "mcp.json")).mode |> Bitwise.band(0o077) == 0

    conf = File.read!(Path.join(cfg, "runner.conf"))
    assert conf =~ "RUNNER_WORK=#{dir}/work"
    assert conf =~ "RUNNER_CLAUDE_CONFIG=#{home}/.claude-lily-runner"

    settings =
      home |> Path.join(".claude-lily-runner/settings.json") |> File.read!() |> :json.decode()

    assert settings["enabledPlugins"] == %{"oneiroi@oneiroi" => false}
    assert settings["disableAllHooks"] == true
    assert "Read" in settings["permissions"]["deny"]

    plist = File.read!(Path.join(home, "Library/LaunchAgents/io.oneiroi.runner.lily.plist"))
    assert plist =~ "<key>KeepAlive</key><true/>"
    assert plist =~ "#{dir}/bin/runner.sh"
    refute plist =~ @token
  end
end

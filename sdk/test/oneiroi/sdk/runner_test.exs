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
  Up to the slots the heartbeat names (brain#171), turns run at once,
  each with an MCP config of its own naming its turn (brain#172); one at
  a time when none is named. The installer writes her configuration out
  of a run's reach.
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

    File.write!(
      Path.join(cfg, "mcp.json"),
      ~s({"mcpServers":{"oneiroi":{"type":"http","url":"https://oneiroi.test/mcp","headers":{"Authorization":"Bearer #{@token}"}}}})
    )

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

    # The run's own MCP config: the platform's server, pinned to its turn
    # (brain#172), in its turn's folder rather than the shared one.
    given = Enum.at(args, Enum.find_index(args, &(&1 == "--mcp-config")) + 1)
    refute given == Path.join(ctx.cfg, "mcp.json")

    assert %{
             "mcpServers" => %{
               "oneiroi" => %{
                 "url" => "https://oneiroi.test/mcp",
                 "headers" => %{
                   "Authorization" => "Bearer " <> @token,
                   "X-Oneiroi-Turn" => "tr-1"
                 }
               }
             }
           } = ctx.out |> Path.join("mcp.json") |> File.read!() |> :json.decode()

    refute File.exists?(given), "the turn's folder outlived its turn"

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

  @word String.upcase("ouroboros")

  # brain#227: the kit keeps each platform call's raw input as the stream
  # assembled it, with its tool-use id, and sends them with the turn's
  # end; Claude Code's own tools never reach the platform and are left out.
  test "example 8 the complete carries each platform call as emitted, with its id, and no other tool",
       ctx do
    path = Path.join(ctx.root, "calls.jsonl")

    block = fn index, id, name, chunks ->
      [
        %{
          type: "content_block_start",
          index: index,
          content_block: %{type: "tool_use", id: id, name: name}
        }
      ] ++
        Enum.map(
          chunks,
          &%{
            type: "content_block_delta",
            index: index,
            delta: %{type: "input_json_delta", partial_json: &1}
          }
        ) ++
        [%{type: "content_block_stop", index: index}]
    end

    events =
      [%{type: "content_block_delta", index: 0, delta: %{type: "text_delta", text: "Here."}}] ++
        block.(1, "toolu_a", "ToolSearch", [~s({"query":"x"})]) ++
        block.(2, "toolu_b", "mcp__oneiroi__household", [
          ~s({"action":"re),
          ~s(ad","turn":"tr-1"})
        ]) ++
        block.(3, "toolu_c", "mcp__oneiroi__bookmark", ["{}"])

    lines = Enum.map(events, &[:json.encode(%{type: "stream_event", event: &1}), "\n"])
    File.write!(path, [lines, ~s({"type":"result","subtype":"success","result":"Done."}\n)])

    once(ctx, "stream_ok.jsonl", [{"FAKE_CLAUDE_STREAM", path}])

    assert %{
             "calls" => [
               %{
                 "id" => "toolu_b",
                 "name" => "mcp__oneiroi__household",
                 "input" => ~s({"action":"read","turn":"tr-1"})
               },
               %{"id" => "toolu_c", "name" => "mcp__oneiroi__bookmark", "input" => "{}"}
             ]
           } = body(ctx, base("turns/tr-1/complete"))
  end

  defp stream_input(ctx, chunks, expected) do
    File.rm(ctx.log)
    finished = Path.join(ctx.out, "finished")
    File.rm(finished)
    path = Path.join(ctx.root, "input.jsonl")

    events =
      [
        %{type: "content_block_delta", index: 0, delta: %{type: "text_delta", text: "Here."}},
        %{
          type: "content_block_start",
          index: 1,
          content_block: %{type: "tool_use", name: "document"}
        }
      ] ++
        Enum.map(chunks, fn chunk ->
          %{
            type: "content_block_delta",
            index: 1,
            delta: %{type: "input_json_delta", partial_json: chunk}
          }
        end) ++ [%{type: "content_block_stop", index: 1}]

    lines =
      Enum.map(events, fn event -> [:json.encode(%{type: "stream_event", event: event}), "\n"] end)

    File.write!(path, [
      lines,
      if(expected, do: "#sleep 3\n", else: ""),
      ~s({"type":"result","subtype":"success","result":"Done."}\n)
    ])

    once(ctx, "stream_ok.jsonl", [{"FAKE_CLAUDE_STREAM", path}])
    done = body(ctx, base("turns/tr-1/complete"))

    if expected do
      assert %{
               "reply" => "Here.",
               "stopped" => "ouroboros",
               "dropped" => %{"name" => "document", "input" => ^expected}
             } = done

      refute File.exists?(finished)
    else
      assert done
      refute done["stopped"]
      assert File.exists?(finished)
    end
  end

  @prefix ~S({"body":")
  @candidate @prefix <> @word

  test "E8 split input kills the run and returns the cut and call", ctx do
    {a, b} = String.split_at(@candidate, -4)
    stream_input(ctx, [a, b <> ~S("}), "later"], @candidate <> ~S("}))
  end

  test "E9 a longer token continues", ctx do
    stream_input(ctx, [@prefix <> "a" <> @word <> "b" <> ~S("})], nil)
    stream_input(ctx, [@prefix <> "ouroboros" <> ~S("})], nil)
  end

  test "only the top-level transport ref is excluded", ctx do
    stream_input(ctx, [~S({"tu), ~S(rn":") <> @word <> ~S(","body":"ok"})], nil)
    raw = ~S({"body":{"turn":") <> @word <> ~S("}})
    stream_input(ctx, [raw], raw)
  end

  test "E18 a letter in the next delta cancels the candidate", ctx do
    stream_input(ctx, [@candidate, ~S(a"})], nil)
  end

  test "E19 a quote in the next delta settles the catch", ctx do
    stream_input(ctx, [@candidate, ~S("}), "later"], @candidate <> ~S("}))
  end

  test "E20 the block end settles the catch", ctx do
    stream_input(ctx, [@candidate], @candidate)
  end

  test "E21 a newline escape separates the word", ctx do
    raw = @prefix <> "line one\\n" <> @word <> ~S("})
    stream_input(ctx, [raw], raw)
    stream_input(ctx, [String.replace(raw, "\\n", "")], nil)
  end

  test "E24 an escaped letter continues the token", ctx do
    stream_input(ctx, [@candidate <> ~S(\u0041"})], nil)
  end

  test "E25 a split escaped letter continues the token", ctx do
    for n <- [0, 1, 4] do
      {a, b} = String.split_at(~S(\u0041"}), n)
      stream_input(ctx, [@candidate <> a, b], nil)
    end
  end

  test "E26 only the completed delimiter settles the catch", ctx do
    for escape <- [~S(\u0020), ~S(\n)] do
      stream_input(ctx, [@candidate <> escape, "later"], @candidate <> escape)
    end

    for escape <- [~S(\u0020), ~S(\n), ~S(\uD800), ~S(\")],
        n <- [0, 1, 4],
        n < byte_size(escape) do
      {a, b} = String.split_at(escape, n)
      stream_input(ctx, [@candidate <> a, b, "later"], @candidate <> escape)
    end
  end

  test "E27 a letter of the word can itself be escaped", ctx do
    raw = @prefix <> ~S(\u004F) <> String.slice(@word, 1..-1//1) <> ~S("})
    stream_input(ctx, [raw], raw)
    stream_input(ctx, Tuple.to_list(String.split_at(raw, byte_size(@prefix) + 3)), raw)
  end

  test "E28 the block end leaves an incomplete escape raw", ctx do
    raw = @candidate <> ~S(\u00)
    stream_input(ctx, [raw], raw)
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

  # Two turns leased: tr-1 and tr-2 answered in order, then none.
  defp two_waiting(ctx, n \\ 2) do
    queue = Path.join(ctx.routes, "GET_next.d")
    File.mkdir_p!(queue)

    for i <- 1..n do
      route(
        queue,
        "#{i}",
        200,
        ~s({"turn_ref":"tr-#{i}","kind":"chat","purpose":"chat","session_key":"s-#{i}","model":"anthropic/claude-opus-4.1","backend_model":"claude-opus-4-1","lease_expires_at":"2026-12-03T22:00:00Z","answer_by":null})
      )

      route(
        ctx.routes,
        "POST_tr-#{i}_start",
        200,
        ~s({"turn_ref":"tr-#{i}","system":"You are Lily.","opening":[{"text":"Turn #{i}.","at":"2026-12-03T21:00:00Z"}]})
      )
    end

    route(ctx.routes, "GET_next", 204, "")
    meet = Path.join(ctx.root, "meet")
    File.mkdir_p!(meet)

    [
      {"FAKE_CLAUDE_PER_TURN", "1"},
      {"FAKE_CLAUDE_MEET", meet},
      {"FAKE_CLAUDE_MEET_COUNT", "2"}
    ]
  end

  defp nexts(ctx), do: Enum.count(calls(ctx), &(&1 == {"GET", base("next")}))

  test "with two slots named, two turns are leased and run at once, each pinned to its own turn",
       ctx do
    route(
      ctx.routes,
      "POST_heartbeat",
      200,
      ~s({"every_seconds":30,"runtime":"runner","slots":2})
    )

    once(ctx, "stream_ok.jsonl", two_waiting(ctx))

    # Two asks, both answered; no third with both slots busy.
    assert nexts(ctx) == 2

    givens =
      for ref <- ~w(tr-1 tr-2) do
        out = Path.join(ctx.out, ref)
        # Each run waited for the other to start: they ran at once.
        assert File.read!(Path.join(out, "meet")) == "met\n", ref

        args = out |> Path.join("args") |> File.read!() |> String.split("\n", trim: true)
        given = Enum.at(args, Enum.find_index(args, &(&1 == "--mcp-config")) + 1)

        assert %{"mcpServers" => %{"oneiroi" => %{"headers" => %{"X-Oneiroi-Turn" => ^ref}}}} =
                 out |> Path.join("mcp.json") |> File.read!() |> :json.decode()

        assert File.read!(Path.join(out, "stdin")) == "Turn #{String.last(ref)}.\n"
        assert %{"reply" => "Kept, and here I am."} = body(ctx, base("turns/#{ref}/complete"))
        given
      end

    assert length(Enum.uniq(givens)) == 2, "two runs shared one MCP config"

    # Each turn's status went to its own turn.
    for ref <- ~w(tr-1 tr-2) do
      assert [_ | _] =
               for(r <- requests(ctx), r["path"] == base("turns/#{ref}/status"), do: r["body"])
    end
  end

  test "the slots named bound the asks; none named, it runs one at a time", ctx do
    route(
      ctx.routes,
      "POST_heartbeat",
      200,
      ~s({"every_seconds":30,"runtime":"runner","slots":2})
    )

    env = two_waiting(ctx, 3)
    once(ctx, "stream_ok.jsonl", env ++ [{"FAKE_CLAUDE_MEET_COUNT", "1"}])
    assert nexts(ctx) == 2
    refute body(ctx, base("turns/tr-3/start"))

    # A platform from before slots: one turn, and one ask.
    File.rm!(ctx.log)
    File.rm_rf!(Path.join(ctx.routes, "GET_next.d"))
    File.rm_rf!(ctx.out)
    File.mkdir_p!(ctx.out)
    route(ctx.routes, "POST_heartbeat", 200, ~s({"every_seconds":30,"runtime":"runner"}))
    env = two_waiting(ctx)
    once(ctx, "stream_ok.jsonl", env ++ [{"FAKE_CLAUDE_MEET_COUNT", "1"}])
    assert nexts(ctx) == 1
    assert body(ctx, base("turns/tr-1/complete"))
    refute body(ctx, base("turns/tr-2/start"))
  end

  # The installer as the witness's machine runs it (dioscuri#12, #14), the
  # shape named by ONEIROI_PLATFORM: `systemctl` and `launchctl` are shims
  # that record any call, so a job started by the installer shows.
  defp install!(ctx, env) do
    home = Path.join(ctx.root, "home")
    shims = Path.join(ctx.root, "shims")
    File.mkdir_p!(shims)

    for name <- ~w(systemctl launchctl) do
      File.write!(
        Path.join(shims, name),
        "#!/bin/sh\necho \"#{name} $*\" >> \"#{ctx.root}/started\"\n"
      )

      File.chmod!(Path.join(shims, name), 0o755)
    end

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
        env:
          [
            {"HOME", home},
            {"ONEIROI_TOKEN", @token},
            {"ONEIROI_JOB_DIR", nil},
            {"ONEIROI_LAUNCH_AGENTS", nil},
            {"PATH", "#{shims}:#{Path.join(@fixtures, "bin")}:#{System.get_env("PATH")}"}
          ] ++ env,
        stderr_to_stdout: true
      )

    refute File.exists?(Path.join(ctx.root, "started")), "the installer started a job"
    {home, output}
  end

  test "the installer keeps the token and the MCP config out of the folder runs work in, and denies her run every tool but hers",
       ctx do
    {home, output} = install!(ctx, [{"ONEIROI_PLATFORM", "mac"}])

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
    assert settings["env"] == %{"ENABLE_TOOL_SEARCH" => "false"}
    assert "Read" in settings["permissions"]["deny"]
  end

  # A2: on a Mac the plist is the one written before WSL2 was a shape,
  # byte for byte, and so are the lines that follow it.
  test "on a Mac the job is the launch agent it always was, kept alive, loaded by nobody but the witness",
       ctx do
    {home, output} = install!(ctx, [{"ONEIROI_PLATFORM", "mac"}])
    dir = Path.join(home, ".oneiroi/runners/lily")
    cfg = Path.join(home, ".config/oneiroi/runners/lily")
    agents = Path.join(home, "Library/LaunchAgents")
    plist = File.read!(Path.join(agents, "io.oneiroi.runner.lily.plist"))

    [paths] =
      Regex.run(~r{<key>PATH</key><string>([^<]*)</string>}, plist, capture: :all_but_first)

    assert plist == """
           <?xml version="1.0" encoding="UTF-8"?>
           <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
           <plist version="1.0">
           <dict>
             <key>Label</key><string>io.oneiroi.runner.lily</string>
             <key>ProgramArguments</key>
             <array><string>/bin/bash</string><string>#{dir}/bin/runner.sh</string><string>run</string></array>
             <key>EnvironmentVariables</key>
             <dict><key>PATH</key><string>#{paths}</string><key>HOME</key><string>#{home}</string><key>ONEIROI_RUNNER_CONFIG</key><string>#{cfg}</string></dict>
             <key>RunAtLoad</key><true/>
             <key>KeepAlive</key><true/>
             <key>ThrottleInterval</key><integer>30</integer>
             <key>StandardOutPath</key><string>#{dir}/log/runner.log</string>
             <key>StandardErrorPath</key><string>#{dir}/log/runner.log</string>
           </dict>
           </plist>
           """

    assert String.ends_with?(
             paths,
             ":/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
           )

    refute plist =~ @token
    assert File.ls!(agents) == ["io.oneiroi.runner.lily.plist"]
    refute File.exists?(Path.join(home, ".config/systemd"))

    assert output
           |> String.split("\n", trim: true)
           |> Enum.take(-5) == [
             "Next: sign in once with the subscription her turns will use:",
             "  CLAUDE_CONFIG_DIR=#{home}/.claude-lily-runner claude /login",
             "Then load the job:",
             "  launchctl load -w #{agents}/io.oneiroi.runner.lily.plist",
             "Her runtime is set to the runner on her settings page; until then the runner only heartbeats."
           ]
  end

  test "under WSL2 the job is a systemd user service, always restarted 30 seconds after it stops, started by nobody but the witness",
       ctx do
    {home, output} = install!(ctx, [{"ONEIROI_PLATFORM", "wsl"}])
    dir = Path.join(home, ".oneiroi/runners/lily")
    cfg = Path.join(home, ".config/oneiroi/runners/lily")
    units = Path.join(home, ".config/systemd/user")
    assert File.ls!(units) == ["oneiroi-runner-lily.service"]
    refute File.exists?(Path.join(home, "Library"))
    unit = File.read!(Path.join(units, "oneiroi-runner-lily.service"))

    assert unit =~ ~s(ExecStart=/bin/bash "#{dir}/bin/runner.sh" run\n)
    assert unit =~ "\nRestart=always\n"
    assert unit =~ "\nRestartSec=30\n"
    assert unit =~ "\n[Install]\nWantedBy=default.target\n"
    assert unit =~ ~s("HOME=#{home}" "ONEIROI_RUNNER_CONFIG=#{cfg}")
    assert unit =~ "\nStandardOutput=append:#{dir}/log/runner.log\n"
    assert unit =~ "\nStandardError=append:#{dir}/log/runner.log\n"
    refute unit =~ @token

    # The same configuration as on a Mac: only the job differs.
    assert %{"token" => @token} =
             cfg |> Path.join("runner.json") |> File.read!() |> :json.decode()

    assert File.read!(Path.join(cfg, "runner.conf")) =~ "RUNNER_WORK=#{dir}/work"

    assert output =~ "CLAUDE_CONFIG_DIR=#{home}/.claude-lily-runner claude /login"
    assert output =~ "  systemctl --user daemon-reload\n"
    assert output =~ "  systemctl --user enable --now oneiroi-runner-lily.service\n"
    assert output =~ "loginctl enable-linger"
    refute output =~ "launchctl"
  end

  test "the job's folder is ONEIROI_JOB_DIR's, else ONEIROI_LAUNCH_AGENTS', on either machine",
       ctx do
    named = Path.join(ctx.root, "jobs")
    legacy = Path.join(ctx.root, "agents")

    {_home, out} =
      install!(ctx, [
        {"ONEIROI_PLATFORM", "mac"},
        {"ONEIROI_JOB_DIR", named},
        {"ONEIROI_LAUNCH_AGENTS", legacy}
      ])

    assert File.ls!(named) == ["io.oneiroi.runner.lily.plist"]
    refute File.exists?(legacy)
    assert out =~ "launchctl load -w #{named}/io.oneiroi.runner.lily.plist"

    {_home, _out} =
      install!(ctx, [{"ONEIROI_PLATFORM", "mac"}, {"ONEIROI_LAUNCH_AGENTS", legacy}])

    assert File.ls!(legacy) == ["io.oneiroi.runner.lily.plist"]

    {_home, out} = install!(ctx, [{"ONEIROI_PLATFORM", "wsl"}, {"ONEIROI_JOB_DIR", named}])
    assert "oneiroi-runner-lily.service" in File.ls!(named)
    # Outside systemd's search path, the enable line names the file.
    assert out =~ "systemctl --user enable --now #{named}/oneiroi-runner-lily.service"
  end
end

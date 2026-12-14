defmodule Oneiroi.SDK.CoderTest do
  @moduledoc """
  Her coder per runtime (`sdk/coder/`, dioscuri#16 to dioscuri#18) against
  the contract, with a fake platform (the runner's fake `curl`), a fake
  `codex` and `claude` (`test/fixtures/coder/bin`) and, for the permission
  relay, a socket served here as the truss daemon would.

  `oneiroi-delegate`: its local refusals before anything is registered,
  the platform's refusals named back, a run under the allowlist alone in
  the worktree with the worker home, settled done, failed or limited by
  the run's own attempt lines, its end recorded (and kept and sent again
  when the platform did not take it), and the refusals that need the
  runtime (an untrusted Codex hook, a credential in the allowlist, Claude
  Code's sandbox off). The relay's ask and its answer; the Codex hooks'
  turn (its id, model, wake nonce, continuation, attempts, interruption,
  end); the launcher's environment. The token is never an argument.
  """
  use ExUnit.Case, async: true

  @sdk Path.expand("../../..", __DIR__)
  @delegate Path.join(@sdk, "coder/bin/oneiroi-delegate")
  @launcher Path.join(@sdk, "coder/bin/oneiroi-coder")
  @scripts Path.join(@sdk, "claude-code/scripts")
  @fixtures Path.expand("../../fixtures", __DIR__)
  @token "tok-CODER-NEVER-AN-ARGUMENT-77"
  @lease String.duplicate("ab", 16)
  @did "0f0e0d0c-0b0a-4908-8706-050403020100"
  @nonce String.duplicate("c3", 16)

  setup do
    root = Path.join(System.tmp_dir!(), "coder-#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf!(root) end)
    home = Path.join(root, "home")
    folder = Path.join(home, "Oneiroi/lily-code")
    repo = Path.join(folder, "repo")
    coders = Path.join(home, ".config/oneiroi/coders/lily")
    routes = Path.join(root, "routes")
    bin = Path.join(root, "bin")
    Enum.each([repo, coders, routes, bin], &File.mkdir_p!/1)
    {_, 0} = System.cmd("git", ["init", "-q", repo])

    for runtime <- ~w(codex claude-code) do
      File.write!(Path.join(coders, "#{runtime}.token"), @token <> "\n")
      File.chmod!(Path.join(coders, "#{runtime}.token"), 0o600)
    end

    File.write!(
      Path.join(coders, "coder.json"),
      JSON.encode!(%{
        url: "https://oneiroi.test",
        resident: "res-1",
        slug: "lily",
        folder: folder
      })
    )

    # The worker homes as setup writes them, the hook trust Codex reports.
    codex_worker = Path.join(home, ".codex-lily-worker")
    claude_worker = Path.join(home, ".claude-lily-worker")
    File.mkdir_p!(codex_worker)
    File.mkdir_p!(claude_worker)
    hooks = Path.join(codex_worker, "hooks.json")

    File.write!(
      hooks,
      JSON.encode!(%{
        hooks: %{
          PostModelRequest: [
            %{hooks: [%{type: "command", command: ~s("#{@scripts}/attempt.sh" --kit abc)}]}
          ],
          PermissionRequest: [
            %{hooks: [%{type: "command", command: ~s("#{@scripts}/permission.sh" --kit abc)}]}
          ]
        }
      })
    )

    trust(codex_worker, "trusted")
    File.write!(Path.join(claude_worker, "settings.json"), "{}")

    File.ln_s!(Path.join(@fixtures, "runner/bin/curl"), Path.join(bin, "curl"))

    for {name, target} <- [codex: "codex", claude: "claude", socat: "noop", bwrap: "noop"],
        do: File.ln_s!(Path.join(@fixtures, "coder/bin/#{target}"), Path.join(bin, "#{name}"))

    brief = Path.join(root, "brief.md")
    File.write!(brief, "Build step 123.8: the kit.\n")
    {real, 0} = System.cmd("bash", ["-c", ~s(cd "#{repo}" && pwd -P)])

    %{
      root: root,
      home: home,
      folder: folder,
      repo: repo,
      real_repo: String.trim(real),
      coders: coders,
      routes: routes,
      bin: bin,
      brief: brief,
      log: Path.join(root, "log"),
      codex_worker: codex_worker,
      claude_worker: claude_worker
    }
  end

  defp trust(worker, status) do
    hooks = Path.join(worker, "hooks.json")

    File.write!(
      Path.join(worker, "hooks-list.json"),
      JSON.encode!(
        for event <- ~w(postModelRequest permissionRequest),
            do: %{sourcePath: hooks, eventName: event, trustStatus: status}
      )
    )
  end

  defp route(ctx, name, status, body),
    do: File.write!(Path.join(ctx.routes, name), "#{status}\n#{body}")

  defp registered(ctx, runtime, extra \\ %{}) do
    body =
      Map.merge(
        %{
          delegation_id: @did,
          runtime: runtime,
          step: "123.8",
          turn_ref: "tr-1",
          session_key: "sk-1",
          cap: 2,
          running: 1,
          fallback: true
        },
        extra
      )

    route(ctx, "POST_delegations", 201, JSON.encode!(body))

    route(
      ctx,
      "POST_end",
      200,
      JSON.encode!(%{delegation_id: @did, outcome: "done", fallback: true, letter: nil})
    )
  end

  defp env(ctx, extra) do
    [
      {"HOME", ctx.home},
      {"PATH", ctx.bin <> ":" <> System.get_env("PATH")},
      {"ONEIROI_URL", "https://oneiroi.test"},
      {"ONEIROI_RESIDENT", "res-1"},
      {"ONEIROI_SLUG", "lily"},
      {"ONEIROI_RUNTIME", "claude-code"},
      {"ONEIROI_CODER_TOKEN", nil},
      {"ONEIROI_DELEGATION", nil},
      {"ONEIROI_CODERS_DIR", nil},
      {"ONEIROI_ROOMS_DIR", nil},
      {"ONEIROI_LIMITS_DIR", nil},
      {"ONEIROI_WORKER_HOME", nil},
      {"CODEX_HOME", nil},
      {"CLAUDE_CONFIG_DIR", nil},
      {"CLAUDE_PLUGIN_ROOT", nil},
      {"CLAUDE_PLUGIN_DATA", nil},
      {"OPENAI_API_KEY", nil},
      {"CODEX_API_KEY", nil},
      {"ANTHROPIC_API_KEY", nil},
      {"CLAUDE_CODE_OAUTH_TOKEN", nil},
      {"FAKE_ROUTES", ctx.routes},
      {"FAKE_LOG", ctx.log}
    ] ++ extra
  end

  defp delegate(ctx, extra_env \\ [], args \\ nil) do
    args =
      args ||
        ["--step", "123.8", "--worktree", ctx.repo, "--brief", ctx.brief, "--lease", @lease]

    System.cmd("bash", [@delegate | args], env: env(ctx, extra_env), stderr_to_stdout: true)
  end

  defp requests(ctx) do
    case File.read(ctx.log) do
      {:ok, text} -> text |> String.split("\n", trim: true) |> Enum.map(&JSON.decode!/1)
      {:error, :enoent} -> []
    end
  end

  defp request(ctx, suffix) do
    [r] = Enum.filter(requests(ctx), &String.ends_with?(&1["path"], suffix))
    assert r["auth_on_stdin"]
    refute Enum.any?(r["args"], &String.contains?(&1, @token))
    r
  end

  defp env_log(home) do
    home
    |> Path.join("env.log")
    |> File.read!()
    |> String.split("\n", trim: true)
    |> Map.new(fn line ->
      [k, v] = String.split(line, "=", parts: 2)
      {k, v}
    end)
  end

  defp fake(home, map), do: File.write!(Path.join(home, "fake.json"), JSON.encode!(map))

  describe "oneiroi-delegate" do
    test "a Codex run: registered, run in the worktree with the worker home under the allowlist alone, done, its end recorded",
         ctx do
      registered(ctx, "codex")

      fake(ctx.codex_worker, %{
        final: "Built it; the tests pass.",
        attempts: [%{status: "completed", error: nil}]
      })

      {out, 0} =
        delegate(ctx, [
          {"ONEIROI_CODER_TOKEN", @token},
          {"CLAUDE_PLUGIN_OPTION_TOKEN", @token},
          {"CLAUDE_PLUGIN_ROOT", Path.join(@sdk, "claude-code")},
          {"CLAUDE_CODE_SESSION_ID", "the-primary's"},
          {"SOMETHING_ELSE", "not for the run"},
          {"OPENAI_API_KEY", "sk-its-own-sign-in"},
          {"LC_TIME", "C"}
        ])

      assert out =~ "Built it; the tests pass.\n"
      assert String.ends_with?(out, "oneiroi-delegate: outcome=done delegation=#{@did}\n")

      run = env_log(ctx.codex_worker)
      assert run["CODEX_HOME"] == ctx.codex_worker
      assert run["ONEIROI_DELEGATION"] == @did
      assert run["OPENAI_API_KEY"] == "sk-its-own-sign-in"
      assert run["LC_TIME"] == "C"
      allowed = ~w(PATH LANG TERM TMPDIR USER LOGNAME SHELL HOME LC_TIME OPENAI_API_KEY
                   CODEX_HOME ONEIROI_DELEGATION PWD SHLVL _ OLDPWD)
      assert Map.keys(run) -- allowed == [], inspect(Map.keys(run) -- allowed)
      refute File.read!(Path.join(ctx.codex_worker, "env.log")) =~ @token

      assert File.read!(Path.join(ctx.codex_worker, "cwd.log")) == ctx.real_repo <> "\n"
      assert File.read!(Path.join(ctx.codex_worker, "brief.log")) == File.read!(ctx.brief)

      assert ["exec", "-C", ctx.real_repo, "--json", "-o"] ==
               ctx.codex_worker
               |> Path.join("argv.log")
               |> File.read!()
               |> String.split("\n")
               |> Enum.take(5)

      register = request(ctx, "/v1/residents/res-1/delegations")

      assert register["body"] == %{
               "step" => "123.8",
               "lease" => @lease,
               "worktree" => ctx.real_repo
             }

      ended = request(ctx, "/delegations/#{@did}/end")["body"]
      assert ended["outcome"] == "done"
      assert ended["reason"] == nil
      assert ended["model"] == "gpt-test"
      assert ended["worker_session_id"] == "thread-1"
      assert ended["worker_turn_id"] == "turn-1"
      assert ended["brief"] == File.read!(ctx.brief)
      assert ended["final_message"] == "Built it; the tests pass."
      refute File.exists?(Path.join(ctx.codex_worker, "oneiroi/#{@did}"))
    end

    test "refusals of its own come before anything is registered", ctx do
      elsewhere = Path.join(ctx.root, "elsewhere")
      File.mkdir_p!(elsewhere)
      plain = Path.join(ctx.folder, "plain")
      File.mkdir_p!(plain)
      sub = Path.join(ctx.repo, "lib")
      File.mkdir_p!(sub)
      base = ["--step", "123.8", "--brief", ctx.brief]

      cases = [
        {["--worktree", ctx.repo], "refused=unknown_lease No --lease was given"},
        {["--worktree", ctx.repo, "--lease", "ABC"],
         "refused=unknown_lease The lease is not one"},
        {["--worktree", elsewhere, "--lease", @lease], "refused=outside_folder"},
        {["--worktree", plain, "--lease", @lease], "refused=not_a_worktree"},
        {["--worktree", sub, "--lease", @lease], "refused=not_a_worktree"}
      ]

      for {args, words} <- cases do
        {out, 4} = delegate(ctx, [], base ++ args)
        assert out =~ "oneiroi-delegate: " <> words, out
      end

      # Her identity, marked, in any instructions file from the worktree up to $HOME.
      marked = Path.join(ctx.folder, "AGENTS.md")
      File.write!(marked, "Who she is. <!-- oneiroi:identity -->\n")
      {out, 4} = delegate(ctx)
      assert out =~ "refused=identity_in_folder #{Path.dirname(ctx.real_repo)}/AGENTS.md carries"

      assert requests(ctx) == []
      refute File.exists?(Path.join(ctx.codex_worker, "argv.log"))

      # A usage error is 2, and names what is missing.
      {out, 2} = delegate(ctx, [{"ONEIROI_SLUG", nil}])
      assert out =~ "ONEIROI_SLUG"
    end

    test "the platform's refusals are named back by their word; no answer is unregistered, which is no limit",
         ctx do
      cases = [
        {409,
         %{
           error: %{
             kind: "delegation_refused",
             meaning: "That worktree has a run in it.",
             details: %{refusal: "worktree_busy", holder: "d-2"}
           }
         }, 4, "refused=worktree_busy holder=d-2 That worktree has a run in it."},
        {409,
         %{
           error: %{
             meaning: "The secondary is limited.",
             details: %{refusal: "limited", reset: "2026-12-14T03:00:00Z"}
           }
         }, 4, "refused=limited reset=2026-12-14T03:00:00Z The secondary is limited."},
        {409, %{error: %{meaning: "Two run already.", details: %{refusal: "at_capacity"}}}, 4,
         "refused=at_capacity Two run already."},
        {503, %{}, 5, "refused=unregistered Oneiroi did not answer (status 503)"},
        {404, nil, 5, "refused=unregistered Oneiroi did not register the run (status 404)"}
      ]

      for {status, body, code, words} <- cases do
        if body,
          do: route(ctx, "POST_delegations", status, JSON.encode!(body)),
          else: File.rm(Path.join(ctx.routes, "POST_delegations"))

        {out, ^code} = delegate(ctx)
        assert out =~ "oneiroi-delegate: " <> words, out
      end

      refute File.exists?(Path.join(ctx.codex_worker, "argv.log"))
      refute Enum.any?(requests(ctx), &String.ends_with?(&1["path"], "/end"))
    end

    test "a Codex run whose last root attempt failed on its limit is limited, its reset read by the fixture; the fallback is the platform's",
         ctx do
      limits = Path.join(ctx.root, "limits")
      File.mkdir_p!(limits)

      File.write!(
        Path.join(limits, "codex.json"),
        JSON.encode!(%{
          runtime: "codex",
          recorded_at: "2026-12-13",
          source: "test",
          patterns: [
            %{regex: "usage limit.*try again at (?<reset>[0-9TZ:-]+)", reset_capture: "reset"}
          ],
          sequence: []
        })
      )

      limit = "You've hit your usage limit; try again at 2026-12-14T03:00:00Z."

      fake(ctx.codex_worker, %{
        attempts: [
          %{status: "completed", error: nil},
          %{status: "failed", error: "stream disconnected", agent_id: "sub-1"},
          %{status: "failed", error: limit}
        ],
        exit: 1
      })

      registered(ctx, "codex")
      {out, 3} = delegate(ctx, [{"ONEIROI_LIMITS_DIR", limits}])

      assert out =~
               "oneiroi-delegate: outcome=limited delegation=#{@did} reset=2026-12-14T03:00:00Z fallback=on\n"

      assert out =~ "do step 123.8 yourself, from this run's worktree (#{ctx.real_repo})"
      ended = request(ctx, "/delegations/#{@did}/end")["body"]
      assert ended["outcome"] == "limited"
      assert ended["reset"] == "2026-12-14T03:00:00Z"

      File.rm!(ctx.log)
      registered(ctx, "codex", %{fallback: false})
      {out, 3} = delegate(ctx, [{"ONEIROI_LIMITS_DIR", limits}])
      assert out =~ "fallback=off\n"
      assert out =~ "block step 123.8 with the limit as its reason"

      # The kit's own Codex fixture reads it by its provisional pattern
      # (kumbukumbu#171), which carries no reset from this text.
      File.rm!(ctx.log)
      registered(ctx, "codex")
      {out, 3} = delegate(ctx)
      assert out =~ "outcome=limited delegation=#{@did} reset=none fallback=on\n"

      # The same failure a fixture does not know is a failure, never a limit.
      none = Path.join(ctx.root, "limits-none")
      File.mkdir_p!(none)

      File.write!(
        Path.join(none, "codex.json"),
        JSON.encode!(%{
          runtime: "codex",
          recorded_at: nil,
          source: "test",
          patterns: [],
          sequence: []
        })
      )

      File.rm!(ctx.log)
      registered(ctx, "codex")
      {out, 1} = delegate(ctx, [{"ONEIROI_LIMITS_DIR", none}])
      assert out =~ "oneiroi-delegate: outcome=failed delegation=#{@did} reason=exit_1\n"

      # A subagent's failure after the root's success is no limit either.
      fake(ctx.codex_worker, %{
        final: "Done.",
        attempts: [
          %{status: "completed", error: nil},
          %{status: "failed", error: limit, agent_id: "sub-1"}
        ]
      })

      {out, 0} = delegate(ctx, [{"ONEIROI_LIMITS_DIR", limits}])
      assert out =~ "outcome=done"
    end

    test "after registration, an untrusted worker hook or a credential in the allowlist refuses and ends the run failed, running nothing",
         ctx do
      registered(ctx, "codex")
      trust(ctx.codex_worker, "untrusted")
      fake(ctx.codex_worker, %{final: "never"})
      {out, 4} = delegate(ctx)
      assert out =~ "refused=hooks_untrusted"
      assert out =~ "(postModelRequest permissionRequest)"
      assert File.read!(Path.join(ctx.codex_worker, "argv.log")) =~ "app-server"
      ended = request(ctx, "/delegations/#{@did}/end")["body"]
      assert {ended["outcome"], ended["reason"]} == {"failed", "hooks_untrusted"}

      File.rm!(ctx.log)
      File.rm!(Path.join(ctx.codex_worker, "argv.log"))
      trust(ctx.codex_worker, "trusted")
      {out, 4} = delegate(ctx, [{"LC_PAPER", "x" <> @token}])
      assert out =~ "refused=credential_in_env LC_PAPER would carry the primary's token"
      refute File.exists?(Path.join(ctx.codex_worker, "argv.log"))
      ended = request(ctx, "/delegations/#{@did}/end")["body"]
      assert {ended["outcome"], ended["reason"]} == {"failed", "credential_in_env"}
    end

    test "an end the platform did not take is kept and sent first by the next run", ctx do
      registered(ctx, "codex")
      File.rm!(Path.join(ctx.routes, "POST_end"))
      fake(ctx.codex_worker, %{final: "Done.", attempts: [%{status: "completed"}]})
      {out, 0} = delegate(ctx)
      assert out =~ "it is kept and sent by the next oneiroi-delegate"
      kept = Path.join(ctx.coders, "pending-ends/#{@did}.json")
      assert JSON.decode!(File.read!(kept))["outcome"] == "done"

      File.rm!(ctx.log)
      registered(ctx, "codex")
      {_, 0} = delegate(ctx)
      [first | _] = requests(ctx)
      assert first["path"] == "/v1/residents/res-1/delegations/#{@did}/end"
      refute File.exists?(kept)
    end

    test "a Claude Code run: print mode, manual permissions, the worker home's settings alone, no MCP server",
         ctx do
      registered(ctx, "claude-code")

      fake(ctx.claude_worker, %{
        out: %{
          result: "Done here.",
          session_id: "cs-1",
          is_error: false,
          modelUsage: %{"claude-test" => %{}}
        }
      })

      {out, 0} = delegate(ctx, [{"ONEIROI_RUNTIME", "codex"}])
      assert out =~ "Done here.\noneiroi-delegate: outcome=done delegation=#{@did}\n"
      run = env_log(ctx.claude_worker)
      assert run["CLAUDE_CONFIG_DIR"] == ctx.claude_worker
      assert run["ONEIROI_DELEGATION"] == @did
      argv = File.read!(Path.join(ctx.claude_worker, "argv.log"))
      assert argv =~ "-p\n--output-format\njson\n--permission-mode\nmanual\n"
      assert argv =~ "--settings\n#{ctx.claude_worker}/settings.json\n--strict-mcp-config\n"
      ended = request(ctx, "/delegations/#{@did}/end")["body"]
      assert {ended["worker_session_id"], ended["model"]} == {"cs-1", "claude-test"}
    end

    test "a Claude Code run whose sandbox reports itself off is stopped and failed", ctx do
      registered(ctx, "claude-code")

      fake(ctx.claude_worker, %{
        stderr: "Sandbox disabled: socat not installed\n",
        sleep: 30,
        out: %{result: "read what it should not", is_error: false}
      })

      {micros, {out, 1}} = :timer.tc(fn -> delegate(ctx) end)
      assert out =~ "outcome=failed delegation=#{@did} reason=sandbox_disabled\n"
      refute out =~ "read what it should not"
      assert micros < 15_000_000
    end

    if match?({:unix, :linux}, :os.type()) do
      test "under Linux a Claude Code secondary without socat or bubblewrap is refused before it runs",
           ctx do
        registered(ctx, "claude-code")
        narrow = Path.join(ctx.root, "narrow")
        File.mkdir_p!(narrow)

        for tool <- ~w(bash env tr grep date mktemp rm jq git dirname basename cp mkdir chmod
                       cat sleep uname sed head tail ls sort mv rmdir),
            do: File.ln_s!(System.find_executable(tool), Path.join(narrow, tool))

        for tool <- ~w(curl claude bwrap),
            do: File.ln_s!(Path.join(ctx.bin, tool), Path.join(narrow, tool))

        {out, 4} = delegate(ctx, [{"PATH", narrow}])
        assert out =~ "refused=sandbox_disabled socat is not installed"
        refute File.exists?(Path.join(ctx.claude_worker, "argv.log"))
        ended = request(ctx, "/delegations/#{@did}/end")["body"]
        assert {ended["outcome"], ended["reason"]} == {"failed", "sandbox_disabled"}
      end
    end
  end

  # The truss daemon's local socket, served for one connection: what the
  # hook asked, and the reply the test gives (none: hold it open).
  defp daemon(ctx, reply) do
    dir = Path.join(ctx.home, ".config/oneiroi/truss")
    File.mkdir_p!(dir)
    sock = Path.join(dir, "sock")
    File.rm(sock)

    {:ok, listen} =
      :gen_tcp.listen(0, [
        :binary,
        ifaddr: {:local, String.to_charlist(sock)},
        packet: :line,
        active: false
      ])

    test = self()

    Task.start(fn ->
      {:ok, conn} = :gen_tcp.accept(listen, 10_000)
      {:ok, line} = :gen_tcp.recv(conn, 0, 10_000)
      ask = JSON.decode!(line)
      send(test, {:asked, ask})

      case reply do
        nil ->
          Process.sleep(10_000)

        fun ->
          :ok = :gen_tcp.send(conn, JSON.encode!(fun.(ask)) <> "\n")
          :gen_tcp.close(conn)
      end

      :gen_tcp.close(listen)
    end)
  end

  defp relay(ctx, payload, extra) do
    stdin = Path.join(ctx.root, "payload-#{System.unique_integer([:positive])}.json")
    File.write!(stdin, JSON.encode!(payload))

    {out, 0} =
      System.cmd(
        "bash",
        ["-c", ~s("#{@scripts}/permission.sh" --runtime codex --kit abc < "#{stdin}")],
        env:
          env(ctx, [
            {"ONEIROI_SLUG", nil},
            {"ONEIROI_RUNTIME", nil},
            {"PATH", System.get_env("PATH")}
          ]) ++
            extra
      )

    if out == "", do: nil, else: JSON.decode!(out)["hookSpecificOutput"]["decision"]
  end

  @ask %{
    "session_id" => "w-1",
    "turn_id" => "t-9",
    "hook_event_name" => "PermissionRequest",
    "tool_name" => "Bash",
    "tool_input" => %{"command" => "rm -rf build"}
  }

  describe "the permission relay" do
    test "a secondary's ask names its delegation and the run's own ids, and the witness's answer is the decision",
         ctx do
      daemon(
        ctx,
        &%{type: "decision", request_id: &1["request_id"], decision: "allow", reason: nil}
      )

      decision = relay(ctx, @ask, [{"ONEIROI_DELEGATION", @did}])
      assert decision == %{"behavior" => "allow"}
      assert_received {:asked, ask}
      assert ask["type"] == "ask"
      assert ask["runtime"] == "codex"
      assert {ask["tool"], ask["summary"]} == {"Bash", "rm -rf build"}
      assert ask["nonce"] =~ ~r/^[0-9a-f]{32}$/
      assert ask["request_id"] =~ ~r/^[0-9a-f-]{36}$/

      assert ask["subject"] == %{
               "role" => "secondary",
               "delegation_id" => @did,
               "worker_session_id" => "w-1",
               "worker_turn_id" => "t-9"
             }

      daemon(
        ctx,
        &%{type: "decision", request_id: &1["request_id"], decision: "deny", reason: "not today"}
      )

      assert relay(ctx, @ask, [{"ONEIROI_DELEGATION", @did}]) == %{
               "behavior" => "deny",
               "message" => "Denied by the witness through Oneiroi: not today."
             }

      # Another request's decision is none of this one's.
      daemon(ctx, fn _ -> %{type: "decision", request_id: "other", decision: "allow"} end)

      assert %{"behavior" => "deny", "message" => "Denied: the truss daemon gave no answer" <> _} =
               relay(ctx, @ask, [{"ONEIROI_DELEGATION", @did}])
    end

    test "no daemon, or no answer within the expiry, is a deny naming why; outside a coder it says nothing",
         ctx do
      assert %{"behavior" => "deny", "message" => "Denied: the truss daemon is not running" <> _} =
               relay(ctx, @ask, [{"ONEIROI_DELEGATION", @did}])

      daemon(ctx, nil)

      assert %{
               "message" =>
                 "Denied: no answer came from the witness within the expiry (2 seconds)."
             } =
               relay(ctx, @ask, [{"ONEIROI_DELEGATION", @did}, {"ONEIROI_PERMISSION_EXPIRY", "2"}])

      assert relay(ctx, @ask, []) == nil
    end

    test "the primary's ask names its platform session and turn; without a turn it is denied unasked",
         ctx do
      data = Path.join(ctx.root, "data")
      state = Path.join(data, "s-1")
      File.mkdir_p!(state)
      File.write!(Path.join(state, "key"), "sk-1")

      primary = [
        {"ONEIROI_SLUG", "lily"},
        {"ONEIROI_URL", "https://oneiroi.test"},
        {"ONEIROI_RESIDENT", "res-1"},
        {"ONEIROI_CODER_TOKEN", @token},
        {"CLAUDE_PLUGIN_DATA", data}
      ]

      payload = Map.put(@ask, "session_id", "s-1")

      assert %{"behavior" => "deny", "message" => "Denied: this turn has no Oneiroi turn" <> _} =
               relay(ctx, payload, primary)

      File.write!(Path.join(state, "turn"), "tr-7")
      daemon(ctx, &%{type: "decision", request_id: &1["request_id"], decision: "allow"})
      assert relay(ctx, payload, primary) == %{"behavior" => "allow"}
      assert_received {:asked, ask}

      assert ask["subject"] == %{
               "role" => "primary",
               "session_key" => "sk-1",
               "turn_id" => "tr-7"
             }

      # The tool input's hash: SHA-256 of it written compact with sorted keys.
      canonical = ~s({"command":"rm -rf build"})
      hash = :crypto.hash(:sha256, canonical) |> Base.encode16(case: :lower)
      assert ask["input_hash"] == hash
      assert File.ls!(Path.join(state, "permission.pending")) == []

      # The PostToolUse hook sends the same hash for the same input, its
      # keys in another order, when a request for that tool waits.
      input = ~s({"timeout":5,"command":"ls"})
      reordered = ~s({"command":"ls","timeout":5})
      File.mkdir_p!(Path.join(state, "permission.pending"))
      File.write!(Path.join(state, "permission.pending/1"), "Bash")
      daemon(ctx, fn _ -> %{type: "ok"} end)
      stdin = Path.join(ctx.root, "post-tool.json")

      File.write!(
        stdin,
        ~s({"session_id":"s-1","tool_name":"Bash","tool_input":#{input},"tool_response":{}})
      )

      {_, 0} =
        System.cmd("bash", ["-c", ~s("#{@scripts}/post-tool.sh" --kit abc < "#{stdin}")],
          env: env(ctx, primary ++ [{"PATH", System.get_env("PATH")}])
        )

      assert_receive {:asked, done}, 5_000

      assert done == %{
               "type" => "tool_done",
               "session_key" => "sk-1",
               "tool" => "Bash",
               "input_hash" => :crypto.hash(:sha256, reordered) |> Base.encode16(case: :lower)
             }
    end
  end

  # A Codex hook as the coder's primary home runs it: the launcher's
  # environment, the payload on stdin.
  defp codex_hook(ctx, script, payload), do: hook(ctx, "codex", script, payload)

  defp hook(ctx, runtime, script, payload) do
    stdin = Path.join(ctx.root, "payload-#{System.unique_integer([:positive])}.json")
    File.write!(stdin, JSON.encode!(payload))

    {out, 0} =
      System.cmd("bash", ["-c", ~s("#{@scripts}/#{script}" --kit abc < "#{stdin}")],
        env:
          env(ctx, [
            {"ONEIROI_RUNTIME", runtime},
            {"ONEIROI_CODER_TOKEN", @token},
            {"CLAUDE_PLUGIN_ROOT", Path.join(@sdk, "claude-code")},
            {"CLAUDE_PLUGIN_DATA", Path.join(ctx.root, "data")}
          ])
      )

    refute out =~ @token
    out
  end

  describe "the Codex hooks" do
    test "a woken turn: its id, model and nonce sent; a held letter continues it; attempts and the turn delivered at its stop; an interruption and the end",
         ctx do
      route(ctx, "POST_sessions", 201, ~s({"key":"sk-1"}))

      route(
        ctx,
        "POST_turn-start",
        201,
        ~s({"turn_ref":"tr-1","started_at":"2026-12-13T00:00:00Z","digest":"d1","text":"HER CONTEXT"})
      )

      for r <- ~w(POST_turns POST_attempts POST_end), do: route(ctx, r, 201, "{}")
      route(ctx, "GET_waiting", 200, ~s({"letters":[{"number":7}]}))

      route(
        ctx,
        "POST_continuations",
        201,
        ~s({"nonce":"#{@nonce}","line":"Oneiroi: letter #7 waits for this conversation."})
      )

      wake = Path.join(ctx.coders, "codex/wake/cx-1")
      File.mkdir_p!(Path.dirname(wake))
      File.write!(wake, JSON.encode!(%{wake_id: "w-1", letter: 5, nonce: @nonce}))
      line = "Oneiroi: letter #5 waits for this conversation."
      base = %{"session_id" => "cx-1", "cwd" => ctx.folder}

      out =
        codex_hook(
          ctx,
          "turn-start.sh",
          Map.merge(base, %{"turn_id" => "turn-1", "model" => "gpt-test", "prompt" => line})
        )

      assert out == "HER CONTEXT"
      start = request(ctx, "/turn-start")["body"]

      assert Map.take(start, ~w(runtime limit runtime_turn_id model wake_nonce)) == %{
               "runtime" => "codex",
               "limit" => 32_000,
               "runtime_turn_id" => "turn-1",
               "model" => "gpt-test",
               "wake_nonce" => @nonce
             }

      refute File.exists?(wake)
      assert File.exists?(Path.join(ctx.coders, "codex/open/cx-1"))

      assert %{"session_id" => "cx-1", "session_key" => "sk-1"} =
               JSON.decode!(File.read!(Path.join(ctx.coders, "codex.session")))

      attempt = Map.merge(base, %{"turn_id" => "turn-1", "status" => "completed", "error" => nil})
      assert codex_hook(ctx, "attempt.sh", attempt) == ""

      # The first stop: the held letter continues the turn, nothing captured yet.
      stop = Map.merge(base, %{"turn_id" => "turn-1", "stop_hook_active" => false})
      out = codex_hook(ctx, "capture.sh", Map.put(stop, "last_assistant_message", "Half done."))

      assert JSON.decode!(out) == %{
               "decision" => "block",
               "reason" => "Oneiroi: letter #7 waits for this conversation."
             }

      assert request(ctx, "/continuations")["body"] == %{"session_key" => "sk-1", "letter" => 7}
      refute Enum.any?(requests(ctx), &String.ends_with?(&1["path"], "/turns"))
      assert File.exists?(Path.join(ctx.coders, "codex/open/cx-1"))

      # The stop that ends it: the whole turn, then its attempts and terminal.
      out =
        codex_hook(
          ctx,
          "capture.sh",
          Map.merge(stop, %{"stop_hook_active" => true, "last_assistant_message" => "All done."})
        )

      assert out == ""
      turn = request(ctx, "/turns")["body"]

      assert Enum.map(turn["messages"], &{&1["role"], &1["content"]}) == [
               {"user", line},
               {"assistant", "Half done."},
               {"assistant", "All done."}
             ]

      assert Map.take(turn, ~w(turn_ref runtime_turn_id ending)) == %{
               "turn_ref" => "tr-1",
               "runtime_turn_id" => "turn-1",
               "ending" => "stop"
             }

      assert request(ctx, "/attempts")["body"] == %{
               "session_key" => "sk-1",
               "runtime_turn_id" => "turn-1",
               "lines" => [
                 %{"seq" => 1, "status" => "completed", "error" => nil, "agent_id" => nil}
               ],
               "terminal" => %{"kind" => "stop", "n" => 1}
             }

      refute File.exists?(Path.join(ctx.coders, "codex/open/cx-1"))

      # A second turn, interrupted; the next prompt delivers it as such,
      # and the session's end is recorded with its reason.
      File.rm!(ctx.log)

      codex_hook(
        ctx,
        "turn-start.sh",
        Map.merge(base, %{"turn_id" => "turn-2", "prompt" => "Next."})
      )

      assert codex_hook(ctx, "interrupt.sh", Map.put(base, "turn_id", "turn-2")) == ""
      refute File.exists?(Path.join(ctx.coders, "codex/open/cx-1"))
      codex_hook(ctx, "session-end.sh", Map.put(base, "reason", "exit"))

      turn = request(ctx, "/turns")["body"]
      assert {turn["runtime_turn_id"], turn["ending"]} == {"turn-2", "interrupted"}
      assert request(ctx, "/attempts")["body"]["terminal"] == %{"kind" => "interrupt", "n" => 0}
      assert request(ctx, "/sessions/sk-1/end")["body"] == %{"reason" => "exit"}
      refute File.exists?(Path.join(ctx.coders, "codex.session"))
    end

    test "a turn the session ended without a stop is captured as ended without one, its reply unavailable",
         ctx do
      route(ctx, "POST_sessions", 201, ~s({"key":"sk-1"}))

      route(
        ctx,
        "POST_turn-start",
        201,
        ~s({"turn_ref":"tr-1","started_at":"2026-12-13T00:00:00Z","digest":"d1","text":""})
      )

      for r <- ~w(POST_turns POST_attempts POST_end), do: route(ctx, r, 201, "{}")
      base = %{"session_id" => "cx-2", "cwd" => ctx.folder}

      codex_hook(
        ctx,
        "turn-start.sh",
        Map.merge(base, %{"turn_id" => "turn-1", "prompt" => "Go."})
      )

      codex_hook(ctx, "session-end.sh", Map.put(base, "reason", "other"))
      turn = request(ctx, "/turns")["body"]
      assert {turn["ending"], turn["reply_unavailable"]} == {"ended_without_stop", true}
      assert request(ctx, "/attempts")["body"]["terminal"]["kind"] == "session_end"
    end
  end

  describe "the Claude Code hooks" do
    # Its prompt hook reports no model and its Stop does (kumbukumbu#169):
    # the capture carries the Stop's, for the turn to take.
    test "the Stop's model rides the capture; a Stop with none sends none", ctx do
      route(ctx, "POST_sessions", 201, ~s({"key":"sk-1"}))

      route(
        ctx,
        "POST_turn-start",
        201,
        ~s({"turn_ref":"tr-1","started_at":"2026-12-13T00:00:00Z","digest":"d1","text":""})
      )

      route(ctx, "POST_turns", 201, "{}")
      base = %{"session_id" => "cc-1", "cwd" => ctx.folder}

      hook(ctx, "claude-code", "turn-start.sh", Map.put(base, "prompt", "Go."))

      stop =
        Map.merge(base, %{"stop_hook_active" => false, "last_assistant_message" => "Done."})

      assert hook(ctx, "claude-code", "capture.sh", Map.put(stop, "model", "claude-opus-5-5")) ==
               ""

      turn = request(ctx, "/turns")["body"]
      assert {turn["turn_ref"], turn["model"]} == {"tr-1", "claude-opus-5-5"}
      refute Map.has_key?(turn, "ending")

      File.rm!(ctx.log)
      hook(ctx, "claude-code", "turn-start.sh", Map.put(base, "prompt", "Again."))
      assert hook(ctx, "claude-code", "capture.sh", stop) == ""
      refute Map.has_key?(request(ctx, "/turns")["body"], "model")
    end
  end

  describe "the launcher" do
    test "inside its tmux session it gives the runtime her values, the token from its file, and pins Claude Code to manual",
         ctx do
      launch = fn runtime ->
        System.cmd("bash", [@launcher, "--exec", runtime, "lily"],
          env: env(ctx, [{"ONEIROI_SLUG", nil}, {"ONEIROI_RUNTIME", nil}, {"ONEIROI_URL", nil}]),
          stderr_to_stdout: true
        )
      end

      {_, 0} = launch.("codex")
      primary = Path.join(ctx.home, ".codex-lily-code")
      run = env_log(primary)
      assert run["ONEIROI_CODER_TOKEN"] == @token
      assert run["ONEIROI_URL"] == "https://oneiroi.test"
      assert {run["ONEIROI_SLUG"], run["ONEIROI_RUNTIME"]} == {"lily", "codex"}
      assert run["CLAUDE_PLUGIN_ROOT"] == Path.join(@sdk, "claude-code")
      assert File.read!(Path.join(primary, "cwd.log")) =~ "Oneiroi/lily-code"
      assert File.read!(Path.join(primary, "argv.log")) == "\n"
      assert File.read!(Path.join(ctx.coders, "codex.pid")) =~ ~r/^\d+\n$/

      {_, 0} = launch.("claude-code")
      claude = Path.join(ctx.home, ".claude-lily-code")
      assert File.read!(Path.join(claude, "argv.log")) == "--permission-mode\nmanual\n"
      assert env_log(claude)["CLAUDE_CONFIG_DIR"] == claude

      File.rm!(Path.join(ctx.coders, "coder.json"))
      {out, 2} = launch.("codex")
      assert out =~ "run setup.sh coder --runtime codex --slug lily"
    end
  end
end

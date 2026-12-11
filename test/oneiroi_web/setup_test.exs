defmodule OneiroiWeb.SetupTest do
  @moduledoc """
  Setting a resident up on a Mac or under WSL2 (dioscuri#8, dioscuri#13,
  dioscuri#14): the bootstrap served with this platform's address, the
  kit it downloads, and the whole of it run as a witness runs it, the
  same steps for any resident: a writing room and a reader, each under
  her own slug, the token asked for and never an argument; the platform
  found and said, or refused by name before anything is downloaded or
  written, and the jobs written in that platform's shape and started by
  nobody. `claude`, `uname` and `systemctl` are shims; nothing reaches
  the network.
  """
  use OneiroiWeb.ConnCase, async: true

  @token "tok-NEVER-AN-ARGUMENT-456"

  setup do
    root = Path.join(System.tmp_dir!(), "oneiroi-setup-#{System.unique_integer([:positive])}")
    File.mkdir_p!(root)
    on_exit(fn -> File.rm_rf!(root) end)
    {:ok, root: root}
  end

  test "the bootstrap carries this platform's address" do
    conn = get(build_conn(), "/setup.sh")
    body = response(conn, 200)
    assert body =~ ~s(URL="${ONEIROI_URL:-#{OneiroiWeb.Endpoint.url()}}")
    refute body =~ "__ONEIROI_URL__"
  end

  # apsu#61: what the platform hands out names its primary, whichever
  # accepted origin the script was fetched from.
  test "a bootstrap fetched from a listed origin carries the primary" do
    configure(%{{:apsu, :also_accept_origins} => ["https://oneiroi.ai"]})
    assert Oneiroi.Apsu.primary_origin() == OneiroiWeb.Endpoint.url()

    body =
      build_conn()
      |> put_req_header("origin", "https://oneiroi.ai")
      |> get("/setup.sh")
      |> response(200)

    assert body =~ ~s(URL="${ONEIROI_URL:-#{Oneiroi.Apsu.primary_origin()}}")
    refute body =~ "oneiroi.ai"
  end

  test "the kit holds the plugin, its marketplace, the reader and the bootstrap, executable where they run",
       ctx do
    names = kit!(ctx.root)

    for f <- ~w(sdk/claude-code/install.sh sdk/claude-code/writer.sh sdk/claude-code/coder.sh
               sdk/reader/install.sh
               sdk/reader/bin/reader.sh sdk/setup.sh .claude-plugin/marketplace.json
               sdk/claude-code/.claude-plugin/plugin.json),
        do: assert(f in names, f)

    refute Enum.any?(names, &String.contains?(&1, "__pycache__"))
    assert executable?(Path.join(ctx.root, "kit/sdk/claude-code/writer.sh"))
    assert executable?(Path.join(ctx.root, "kit/sdk/claude-code/coder.sh"))
    assert executable?(Path.join(ctx.root, "kit/sdk/reader/bin/reader.sh"))
  end

  # The runner (dioscuri#12, brain#155): its directory rides the kit, so
  # `setup.sh runner` finds it. Its install is the daemon's own and is run
  # by that side's tests; here, that the kit carries it.
  test "the kit carries the runner", ctx do
    names = kit!(ctx.root)
    assert Enum.any?(names, &String.starts_with?(&1, "sdk/runner/")), inspect(names)
  end

  test "a writing room and a reader for any resident, by the same command, each her own", ctx do
    served = Path.join(ctx.root, "served")
    File.mkdir_p!(Path.join(served, "setup"))

    File.write!(
      Path.join(served, "setup/kit.tar.gz"),
      response(get(build_conn(), "/setup/kit.tar.gz"), 200)
    )

    script = Path.join(ctx.root, "setup.sh")
    File.write!(script, response(get(build_conn(), "/setup.sh"), 200))

    home = Path.join(ctx.root, "home")
    jobs = Path.join(ctx.root, "jobs")
    bin = shims(ctx.root)

    env = [
      {"HOME", home},
      {"PATH", bin <> ":" <> System.get_env("PATH")},
      {"ONEIROI_URL", "file://" <> served},
      {"ONEIROI_TOKEN", @token},
      {"ONEIROI_PLATFORM", "mac"},
      {"ONEIROI_JOB_DIR", jobs}
    ]

    for slug <- ~w(wren finch) do
      {out, 0} =
        System.cmd("bash", [script, "writer", "--slug", slug, "--resident", "id-#{slug}"],
          env: env,
          stderr_to_stdout: true
        )

      refute out =~ @token
      room = Path.join([home, "Oneiroi", "#{slug}-writing"])
      assert File.exists?(Path.join(room, "CLAUDE.md"))
      assert out =~ ~s(CLAUDE_CONFIG_DIR="#{home}/.claude-#{slug}")

      {out, 0} =
        System.cmd("bash", [script, "reader", "--slug", slug, "--resident", "id-#{slug}"],
          env: env,
          stderr_to_stdout: true
        )

      refute out =~ @token
      cfg = Path.join([home, ".config/oneiroi/readers", slug])
      assert File.read!(Path.join(cfg, "reader.conf")) =~ "ONEIROI_RESIDENT=id-#{slug}"
      assert %{"token" => @token} = Jason.decode!(File.read!(Path.join(cfg, "reader.json")))

      assert out =~ "platform: mac (launchd), from ONEIROI_PLATFORM"
      assert File.exists?(Path.join(jobs, "io.oneiroi.reader.#{slug}.wait.plist"))
      refute File.read!(Path.join(jobs, "io.oneiroi.reader.#{slug}.wait.plist")) =~ @token
    end

    refute File.exists?(Path.join(home, "Library"))
    refute File.exists?(Path.join(ctx.root, "started"))

    # Each claude command ran under its own resident's configuration.
    configs =
      for "config " <> c <- String.split(File.read!(Path.join(ctx.root, "argv.log")), "\n"),
          uniq: true,
          do: c

    assert Enum.sort(configs) == Enum.sort(["#{home}/.claude-wren", "#{home}/.claude-finch"])
    refute File.read!(Path.join(ctx.root, "argv.log")) =~ @token

    # The legacy single install's places are never written.
    refute File.exists?(Path.join(home, ".config/oneiroi/reader.json"))
    refute File.exists?(Path.join(home, ".oneiroi/reader"))
  end

  # The served bootstrap and kit, a fake home, the shims, and the
  # environment a run starts from: no platform named, no WSL marker, an
  # empty binfmt folder, unless the test says.
  defp served!(ctx) do
    served = Path.join(ctx.root, "served")
    File.mkdir_p!(Path.join(served, "setup"))

    File.write!(
      Path.join(served, "setup/kit.tar.gz"),
      response(get(build_conn(), "/setup/kit.tar.gz"), 200)
    )

    script = Path.join(ctx.root, "setup.sh")
    File.write!(script, response(get(build_conn(), "/setup.sh"), 200))
    home = Path.join(ctx.root, "home")
    File.mkdir_p!(home)
    binfmt = Path.join(ctx.root, "binfmt")
    File.mkdir_p!(binfmt)

    env = [
      {"HOME", home},
      {"PATH", shims(ctx.root) <> ":" <> System.get_env("PATH")},
      {"ONEIROI_URL", "file://" <> served},
      {"ONEIROI_TOKEN", @token},
      {"ONEIROI_PLATFORM", nil},
      {"ONEIROI_JOB_DIR", nil},
      {"WSL_DISTRO_NAME", nil},
      {"ONEIROI_BINFMT_DIR", binfmt}
    ]

    %{script: script, home: home, env: env, binfmt: binfmt}
  end

  defp setup!(s, mode, env) do
    System.cmd("bash", [s.script, mode, "--slug", "wren", "--resident", "id-wren"],
      env: s.env ++ env,
      stderr_to_stdout: true
    )
  end

  defp started(ctx) do
    case File.read(Path.join(ctx.root, "started")) do
      {:ok, text} -> String.split(text, "\n", trim: true)
      {:error, :enoent} -> []
    end
  end

  @wsl2 "5.15.167.4-microsoft-standard-WSL2"
  @wsl [{"FAKE_UNAME_S", "Linux"}, {"FAKE_UNAME_R", @wsl2}, {"WSL_DISTRO_NAME", "Ubuntu"}]

  test "under WSL2 the reader and the runner are systemd user units, the token in none, started by nobody",
       ctx do
    s = served!(ctx)
    jobs = Path.join(ctx.root, "jobs")
    env = [{"ONEIROI_PLATFORM", "wsl"}, {"ONEIROI_JOB_DIR", jobs}]

    for mode <- ~w(reader runner) do
      {out, 0} = setup!(s, mode, env)
      assert out =~ "platform: wsl2 (systemd --user), from ONEIROI_PLATFORM"
      assert out =~ "session check skipped: ONEIROI_PLATFORM=wsl"
      assert out =~ "systemctl --user daemon-reload"
      refute out =~ @token
    end

    assert Enum.sort(File.ls!(jobs)) == [
             "oneiroi-reader-wren-scrape.service",
             "oneiroi-reader-wren-scrape.timer",
             "oneiroi-reader-wren-wait.service",
             "oneiroi-reader-wren-wait.timer",
             "oneiroi-runner-wren.service"
           ]

    for f <- File.ls!(jobs), do: refute(File.read!(Path.join(jobs, f)) =~ @token, f)

    dir = Path.join(s.home, ".oneiroi/readers/wren")
    wait = File.read!(Path.join(jobs, "oneiroi-reader-wren-wait.timer"))
    assert wait =~ "\nUnit=oneiroi-reader-wren-wait.service\nOnActiveSec=0\nOnUnitActiveSec=300\n"
    assert wait =~ "\n[Install]\nWantedBy=timers.target\n"

    scrape = File.read!(Path.join(jobs, "oneiroi-reader-wren-scrape.timer"))

    assert scrape =~
             "\nOnCalendar=*-*-* 13:30:00\nOnCalendar=*-*-* 21:30:00\nPersistent=true\n"

    for mode <- ~w(wait scrape) do
      service = File.read!(Path.join(jobs, "oneiroi-reader-wren-#{mode}.service"))
      assert service =~ "\nType=oneshot\n"
      assert service =~ ~s(ExecStart=/bin/bash "#{dir}/bin/reader.sh" #{mode}\n)
      assert service =~ "\nStandardOutput=append:#{dir}/log/#{mode}.log\n"
      assert service =~ ~s("ONEIROI_READER_CONFIG=#{s.home}/.config/oneiroi/readers/wren")
    end

    runner = File.read!(Path.join(jobs, "oneiroi-runner-wren.service"))
    assert runner =~ "\nRestart=always\nRestartSec=30\n"

    refute File.exists?(Path.join(s.home, "Library"))
    assert started(ctx) == []
  end

  test "WSL2 is found by its marker and its kernel, said, and its session checked before a reader installs",
       ctx do
    s = served!(ctx)
    {out, 0} = setup!(s, "reader", @wsl)
    assert out =~ "platform: wsl2 (systemd --user)\n"
    refute out =~ "session check skipped"
    assert started(ctx) == ["systemctl --user show-environment"]

    assert File.exists?(Path.join(s.home, ".config/systemd/user/oneiroi-reader-wren-wait.timer"))
  end

  test "the WSL interop entry is a marker as WSL_DISTRO_NAME is", ctx do
    s = served!(ctx)
    File.write!(Path.join(s.binfmt, "WSLInterop"), "enabled\n")

    {out, 0} =
      setup!(s, "runner", [{"FAKE_UNAME_S", "Linux"}, {"FAKE_UNAME_R", @wsl2}])

    assert out =~ "platform: wsl2 (systemd --user)\n"

    assert File.exists?(Path.join(s.home, ".config/systemd/user/oneiroi-runner-wren.service"))
  end

  # A4: no systemd user session under WSL2 refuses a reader and a runner,
  # before the kit is downloaded or a file is written.
  test "under WSL2 with no systemd user session, a reader and a runner are refused before anything is written",
       ctx do
    s = served!(ctx)

    for mode <- ~w(reader runner) do
      {out, 2} = setup!(s, mode, [{"FAKE_SYSTEMCTL_EXIT", "1"} | @wsl])
      assert out =~ "no systemd user session"
      assert out =~ "[boot] systemd=true in /etc/wsl.conf"
      assert File.ls!(s.home) == []
    end
  end

  # A11: the writer installs no job, so it needs no session.
  test "under WSL2 with no session the writer installs as on a Mac, checking no session and writing no job",
       ctx do
    s = served!(ctx)
    {out, 0} = setup!(s, "writer", [{"FAKE_SYSTEMCTL_EXIT", "1"} | @wsl])
    assert out =~ "platform: wsl2 (systemd --user)\n"
    assert out =~ ~s(CLAUDE_CONFIG_DIR="#{s.home}/.claude-wren")
    assert File.exists?(Path.join(s.home, "Oneiroi/wren-writing/CLAUDE.md"))
    assert started(ctx) == []
    refute File.exists?(Path.join(s.home, ".config/systemd"))
    refute File.exists?(Path.join(s.home, "Library"))
  end

  # dioscuri#15: the coding agent, the writing room's twin with the shell
  # and files, in a folder and a configuration of its own, so its token
  # never meets the writing room's; like the writer it installs no job.
  test "the coding agent gets its own folder and configuration, the shell and files not denied, and no job",
       ctx do
    s = served!(ctx)
    {_, 0} = setup!(s, "writer", [{"ONEIROI_PLATFORM", "mac"}])
    {out, 0} = setup!(s, "coder", [{"FAKE_SYSTEMCTL_EXIT", "1"} | @wsl])
    assert out =~ "platform: wsl2 (systemd --user)\n"
    refute out =~ "session check"
    refute out =~ @token
    assert out =~ ~s(CLAUDE_CONFIG_DIR="#{s.home}/.claude-wren-code")
    assert out =~ "git clone"

    room = Path.join(s.home, "Oneiroi/wren-code")
    assert File.read!(Path.join(room, "CLAUDE.md")) =~ "This folder is for code."

    assert %{"permissions" => %{"allow" => ["WebSearch", "WebFetch"], "deny" => []}} =
             Jason.decode!(File.read!(Path.join(room, ".claude/settings.json")))

    # The writing room beside it keeps its shell denied and its own configuration.
    writing =
      Jason.decode!(File.read!(Path.join(s.home, "Oneiroi/wren-writing/.claude/settings.json")))

    assert "Bash" in writing["permissions"]["deny"]

    configs =
      for "config " <> c <- String.split(File.read!(Path.join(ctx.root, "argv.log")), "\n"),
          uniq: true,
          do: c

    assert Enum.sort(configs) ==
             Enum.sort(["#{s.home}/.claude-wren", "#{s.home}/.claude-wren-code"])

    assert started(ctx) == []
    refute File.exists?(Path.join(s.home, ".config/systemd"))

    # A CLAUDE.md already in the folder is kept.
    File.write!(Path.join(room, "CLAUDE.md"), "mine\n")
    {_, 0} = setup!(s, "coder", [{"ONEIROI_PLATFORM", "mac"}])
    assert File.read!(Path.join(room, "CLAUDE.md")) == "mine\n"
  end

  test "a Darwin kernel is a Mac, said, with no session checked", ctx do
    s = served!(ctx)
    {out, 0} = setup!(s, "runner", [{"FAKE_UNAME_S", "Darwin"}, {"FAKE_UNAME_R", "25.6.0"}])
    assert out =~ "platform: mac (launchd)\n"
    assert started(ctx) == []
    assert File.exists?(Path.join(s.home, "Library/LaunchAgents/io.oneiroi.runner.wren.plist"))
  end

  test "WSL1, a kernel without WSL2, Linux outside WSL, native Windows and an unknown override are refused by name before anything is written",
       ctx do
    s = served!(ctx)

    cases = [
      {[
         {"FAKE_UNAME_S", "Linux"},
         {"FAKE_UNAME_R", "4.4.0-19041-Microsoft"},
         {"WSL_DISTRO_NAME", "Ubuntu"}
       ], "WSL1 found (kernel 4.4.0-19041-Microsoft); WSL2 is required"},
      {[
         {"FAKE_UNAME_S", "Linux"},
         {"FAKE_UNAME_R", "6.6.36-custom"},
         {"WSL_DISTRO_NAME", "Ubuntu"}
       ], "set ONEIROI_PLATFORM=wsl"},
      {[{"FAKE_UNAME_S", "Linux"}, {"FAKE_UNAME_R", "6.8.0-1017-azure"}],
       "Linux outside WSL found (kernel 6.8.0-1017-azure)"},
      {[{"FAKE_UNAME_S", "MINGW64_NT-10.0-19045"}],
       "native Windows found (MINGW64_NT-10.0-19045): run this in a WSL2 shell"},
      {[{"ONEIROI_PLATFORM", "windows"}], "ONEIROI_PLATFORM is mac or wsl, not windows"}
    ]

    for {env, words} <- cases, mode <- ~w(writer coder reader runner) do
      {out, 2} = setup!(s, mode, env)
      assert out =~ words, "#{mode} #{inspect(env)}: #{out}"
      refute out =~ "platform:"
      assert File.ls!(s.home) == []
    end

    assert started(ctx) == []
  end

  defp kit!(root) do
    tar = Path.join(root, "kit.tar.gz")
    File.write!(tar, response(get(build_conn(), "/setup/kit.tar.gz"), 200))
    dest = Path.join(root, "kit")
    File.mkdir_p!(dest)
    {_, 0} = System.cmd("tar", ["-xzf", tar, "-C", dest])
    {list, 0} = System.cmd("tar", ["-tzf", tar])
    String.split(list, "\n", trim: true)
  end

  defp executable?(path) do
    {:ok, %{mode: mode}} = File.stat(path)
    Bitwise.band(mode, 0o100) != 0
  end

  # `claude` and `npm` as the scripts find them: claude records its
  # arguments and the configuration it ran under; npm declines.
  defp shims(root) do
    bin = Path.join(root, "bin")
    File.mkdir_p!(bin)

    File.write!(Path.join(bin, "claude"), """
    #!/usr/bin/env bash
    printf 'claude %s\\n' "$*" >> "#{root}/argv.log"
    printf 'config %s\\n' "${CLAUDE_CONFIG_DIR:-}" >> "#{root}/argv.log"
    case "$*" in
      *--values-stdin*) cat > /dev/null ;;
      "plugin list --json") printf '[{"id":"oneiroi@oneiroi","enabled":true}]' ;;
    esac
    exit 0
    """)

    File.write!(Path.join(bin, "npm"), "#!/bin/sh\nexit 1\n")

    # The kernel as a test names it (FAKE_UNAME_S, FAKE_UNAME_R), else
    # this machine's; a session that answers unless FAKE_SYSTEMCTL_EXIT
    # says otherwise; every call to systemctl or launchctl recorded, so a
    # job started or a session checked shows.
    File.write!(Path.join(bin, "uname"), """
    #!/bin/sh
    case "$1" in
      -s) [ -n "${FAKE_UNAME_S:-}" ] && { echo "$FAKE_UNAME_S"; exit 0; } ;;
      -r) [ -n "${FAKE_UNAME_R:-}" ] && { echo "$FAKE_UNAME_R"; exit 0; } ;;
    esac
    PATH=/usr/bin:/bin exec uname "$@"
    """)

    for name <- ~w(systemctl launchctl) do
      File.write!(Path.join(bin, name), """
      #!/bin/sh
      echo "#{name} $*" >> "#{root}/started"
      exit "${FAKE_SYSTEMCTL_EXIT:-0}"
      """)
    end

    for name <- ~w(claude npm uname systemctl launchctl),
        do: File.chmod!(Path.join(bin, name), 0o755)

    bin
  end
end

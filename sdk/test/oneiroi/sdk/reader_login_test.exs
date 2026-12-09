defmodule Oneiroi.SDK.ReaderLoginTest do
  @moduledoc """
  The reader's one sign-in by hand (`reader.sh login`, xenia#15, xenia#21),
  under each platform override: on a Mac, Chrome opened by `open` and quit
  with Cmd-Q; under WSL2, Chrome for Linux in the distro, shown through
  WSLg, on the same profile folder, and the success line only once the
  Chrome it started held the profile and exited 0. `open` and
  `google-chrome` are shims recording how they were started; under WSL2
  the `google-chrome` shim is told by `CHROME_SHIM` to hold the profile
  (Chrome's own `SingletonLock`, naming its host and pid) and then exit
  with a chosen status, to hand off, to fail at startup, or to run
  without ever holding it. The shims check the script's logic, not Chrome
  or WSLg: the by-hand run on a WSL2 machine is the real check. The rest
  of the reader runs against the platform in the core's suite
  (`OneiroiWeb.ReaderKitTest`).
  """
  use ExUnit.Case, async: true

  @kit Path.expand("../../../reader", __DIR__)
  @success "the window is closed; the substack profile keeps whatever you signed in to"
  @already "a Chrome is already open on the substack profile, so no new window was opened: close that Chrome and run login again"

  setup do
    root = Path.join(System.tmp_dir!(), "reader-login-#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf!(root) end)
    bin = Path.join(root, "bin")
    reader = Path.join(root, "reader")
    File.mkdir_p!(bin)
    File.mkdir_p!(reader)

    File.write!(Path.join(bin, "open"), "#!/bin/sh\necho \"open $*\" >> \"#{root}/started\"\n")

    File.write!(Path.join(bin, "google-chrome"), """
    #!/bin/sh
    echo "google-chrome $*" >> "#{root}/started"
    for a in "$@"; do case "$a" in --user-data-dir=*) dir="${a#--user-data-dir=}" ;; esac; done
    case "$CHROME_SHIM" in
      hold:*)
        status="${CHROME_SHIM#hold:}"
        ln -s "$(uname -n)-$$" "$dir/SingletonLock"
        sleep 1
        [ "$status" = 0 ] && rm -f "$dir/SingletonLock"
        exit "$status" ;;
      handoff) echo "Opening in existing browser session."; exit 0 ;;
      fail) echo "Missing X server or \\$DISPLAY" >&2; exit 1 ;;
      linger) sleep 2; exit 0 ;;
    esac
    """)

    for name <- ~w(open google-chrome), do: File.chmod!(Path.join(bin, name), 0o755)

    %{root: root, bin: bin, reader: reader}
  end

  defp login(ctx, platform) do
    {out, 0} =
      System.cmd("bash", [Path.join(@kit, "bin/reader.sh"), "login"],
        env: [
          {"ONEIROI_PLATFORM", platform},
          {"ONEIROI_READER_DIR", ctx.reader},
          {"ONEIROI_READER_CONFIG", Path.join(ctx.root, "config")},
          {"PATH", "#{ctx.bin}:#{System.get_env("PATH")}"}
        ],
        stderr_to_stdout: true
      )

    {out, File.read!(Path.join(ctx.root, "started"))}
  end

  # Under WSL2, with the shim told how to behave: what it printed, its
  # exit, and how the shim was started ("" when it never was).
  defp login_wsl(ctx, shim, opts \\ []) do
    display = Keyword.get(opts, :display, [{"DISPLAY", ":0"}, {"WAYLAND_DISPLAY", nil}])

    {out, status} =
      System.cmd(
        "bash",
        [Path.join(@kit, "bin/reader.sh"), "login" | Keyword.get(opts, :args, [])],
        env:
          [
            {"ONEIROI_PLATFORM", "wsl"},
            {"ONEIROI_READER_DIR", ctx.reader},
            {"ONEIROI_READER_CONFIG", Path.join(ctx.root, "config")},
            {"ONEIROI_READER_LOGIN_HOLD_SECONDS", Keyword.get(opts, :bound, "30")},
            {"CHROME_SHIM", shim},
            {"PATH", "#{ctx.bin}:#{System.get_env("PATH")}"}
          ] ++ display,
        stderr_to_stdout: true
      )

    started =
      case File.read(Path.join(ctx.root, "started")) do
        {:ok, started} -> started
        {:error, :enoent} -> ""
      end

    {out, status, started}
  end

  defp host, do: String.trim(elem(System.cmd("uname", ["-n"]), 0))

  # A profile already held, as Chrome's own lock says it: this host and a
  # live process.
  defp hold(profile, pid) do
    File.mkdir_p!(profile)
    lock = Path.join(profile, "SingletonLock")
    File.ln_s!("#{host()}-#{pid}", lock)
    lock
  end

  # A live process other than the suite: what a headless run's Chrome
  # looks like from the lock.
  defp other_process do
    port = Port.open({:spawn_executable, System.find_executable("sleep")}, args: ["30"])
    {:os_pid, pid} = Port.info(port, :os_pid)
    on_exit(fn -> System.cmd("kill", ["#{pid}"]) end)
    pid
  end

  # A named profile on Oneiroi, through a `curl` shim: Connections'
  # `bluesky`, opening on its one origin in `profile-bluesky`.
  defp bluesky(ctx) do
    config = Path.join(ctx.root, "config")
    File.mkdir_p!(config)

    File.write!(
      Path.join(config, "reader.conf"),
      "ONEIROI_URL=http://oneiroi.test\nONEIROI_RESIDENT=r1\n"
    )

    File.write!(Path.join(config, "reader.json"), ~s({"token": "t"}))

    File.write!(
      Path.join(ctx.root, "routes.json"),
      ~s({"routes": [], "profiles": [{"key": "bluesky", "browser": "profile-bluesky", "origin": "https://bsky.app", "sites": ["https://bsky.app"]}]})
    )

    File.write!(Path.join(ctx.bin, "curl"), """
    #!/bin/sh
    while [ $# -gt 0 ]; do case "$1" in -o) out="$2"; shift ;; esac; shift; done
    cat "#{ctx.root}/routes.json" > "$out"
    printf 200
    """)

    File.chmod!(Path.join(ctx.bin, "curl"), 0o755)
    Path.join(ctx.reader, "profile-bluesky")
  end

  test "on a Mac it opens Chrome on her profile and says to quit it with Cmd-Q", ctx do
    {out, started} = login(ctx, "mac")
    profile = Path.join(ctx.reader, "browser-profile")

    assert out =~ "opening Chrome on the substack profile: sign in, then quit Chrome (Cmd-Q)"

    assert started ==
             "open -na Google Chrome --args --user-data-dir=#{profile} --no-first-run https://substack.com/sign-in\n"

    assert File.dir?(profile)
  end

  describe "under WSL2" do
    test "a clean sign-in: its own Chrome holds the profile and exits 0, so the window is closed",
         ctx do
      {out, status, started} = login_wsl(ctx, "hold:0")
      profile = Path.join(ctx.reader, "browser-profile")

      assert status == 0

      assert out =~
               "opening Chrome on the substack profile through WSLg: sign in, then close the window"

      refute out =~ "Cmd-Q"

      assert started ==
               "google-chrome --user-data-dir=#{profile} --no-first-run https://substack.com/sign-in\n"

      assert out =~ @success
    end

    test "a sign-in window left open holds the profile: nothing launched, nothing claimed", ctx do
      lock = hold(Path.join(ctx.reader, "browser-profile"), System.pid())
      {out, status, started} = login_wsl(ctx, "hold:0")

      assert status == 3
      assert out =~ @already
      refute out =~ "the window is closed"
      refute out =~ "opening Chrome"
      assert started == ""
      assert {:ok, _} = File.read_link(lock)
    end

    test "a headless run holds the profile: told alike, its lock left alone", ctx do
      pid = other_process()
      lock = hold(Path.join(ctx.reader, "browser-profile"), pid)
      {out, status, started} = login_wsl(ctx, "hold:0")

      assert status == 3
      assert out =~ @already
      refute out =~ "the window is closed"
      assert started == ""
      assert File.read_link!(lock) == "#{host()}-#{pid}"
    end

    test "a handoff seen only at launch is said as a Chrome already open", ctx do
      {out, status, started} = login_wsl(ctx, "handoff")

      assert status == 3
      assert started =~ "google-chrome --user-data-dir="
      assert out =~ @already
      refute out =~ "the window is closed"
    end

    test "with neither DISPLAY nor WAYLAND_DISPLAY it never starts Chrome and names what to check",
         ctx do
      {out, status, started} =
        login_wsl(ctx, "hold:0", display: [{"DISPLAY", nil}, {"WAYLAND_DISPLAY", nil}])

      assert status == 4
      assert out =~ "WSLg cannot show a window: neither DISPLAY nor WAYLAND_DISPLAY is set"
      assert out =~ ".wslconfig"
      assert out =~ "wsl --update"
      refute out =~ "the window is closed"
      assert started == ""
    end

    test "a Chrome failing at startup is said, with the last lines it wrote", ctx do
      {out, status, started} = login_wsl(ctx, "fail")

      assert status == 4
      assert started =~ "google-chrome --user-data-dir="
      assert out =~ "Chrome could not open a window (status 1)"
      assert out =~ "  Missing X server or $DISPLAY"
      refute out =~ "the window is closed"

      assert File.read!(Path.join([ctx.reader, "work", "login-substack.log"])) =~
               "Missing X server or $DISPLAY"
    end

    test "its own Chrome dying after the window opened says the status and claims nothing", ctx do
      {out, status, _started} = login_wsl(ctx, "hold:137")

      assert status == 5
      assert out =~ "Chrome ended with status 137"
      assert out =~ "login cannot tell whether the sign-in was saved: run login again to see"
      refute out =~ "the window is closed"
    end

    test "a named profile carries its key: the clean sign-in and the Chrome already open", ctx do
      profile = bluesky(ctx)

      {out, status, started} = login_wsl(ctx, "hold:0", args: ["bluesky"])
      assert status == 0

      assert started ==
               "google-chrome --user-data-dir=#{profile} --no-first-run https://bsky.app\n"

      assert out =~ "the window is closed; the bluesky profile keeps whatever you signed in to"

      hold(profile, System.pid())
      {out, status, _started} = login_wsl(ctx, "hold:0", args: ["bluesky"])
      assert status == 3

      assert out =~
               "a Chrome is already open on the bluesky profile, so no new window was opened"

      refute out =~ "the window is closed"
    end

    test "a Chrome never seen holding the profile within the bound claims nothing", ctx do
      {out, status, _started} = login_wsl(ctx, "linger", bound: "1")

      assert status == 6
      assert out =~ "Chrome has not taken hold of the substack profile after 1s"
      assert out =~ "login never saw it hold the substack profile"
      refute out =~ "the window is closed"
    end
  end
end

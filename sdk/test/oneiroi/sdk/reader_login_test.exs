defmodule Oneiroi.SDK.ReaderLoginTest do
  @moduledoc """
  The reader's one sign-in by hand (`reader.sh login`, xenia#15, xenia#21,
  xenia#22), under each platform override, in proof mode unless a case
  names witness mode. On both platforms login starts Chrome itself and
  waits on it: under WSL2 Chrome for Linux in the distro, shown through
  WSLg; on a Mac Chrome's own binary (`ONEIROI_READER_CHROME`, the same
  shim), never `open`. The success line is said only once the Chrome it
  started held the profile and exited 0, and the sign-in's mark ends
  only on proof that the window ended or on the witness's word.

  The shims, hooks and helpers are `Oneiroi.SDK.ReaderHarness`'s; a race
  is driven through hooks, never by timing. Task #47's acceptance
  examples on the sign-in's side are named by their numbers; the runs'
  side is `Oneiroi.SDK.ReaderRunsTest`. The shims check the script's
  logic, not Chrome or WSLg: the by-hand runs on the witness's machines
  are the real check.
  """
  use ExUnit.Case, async: true

  import Oneiroi.SDK.ReaderHarness

  @success "the window is closed; the substack profile keeps whatever you signed in to"
  @already "a Chrome is already open on the substack profile, so no new window was opened: close that Chrome and run login again"
  @waits "a sign-in is open on the substack profile; this run waits for next time"
  @interrupted "interrupted before Chrome was started: no window was opened, and login leaves no sign-in mark of its own"

  setup tags do
    ctx = new(tags[:platform] || "wsl", proof: Map.get(tags, :proof, true))
    on_exit(fn -> cleanup(ctx) end)
    ctx
  end

  defp login(ctx, opts \\ []) do
    run(ctx, ["login" | Keyword.get(opts, :args, [])],
      input: Keyword.get(opts, :input),
      env: [{"CHROME_SHIM", Keyword.get(opts, :shim, "hold:0")} | Keyword.get(opts, :env, [])]
    )
  end

  # A sign-in open on the profile: login in the background, its Chrome
  # seen holding the profile and named in its mark.
  defp open_signin(ctx, opts \\ []) do
    job = start(ctx, ["login"], opts)
    if Keyword.get(opts, :yes), do: answer(job, "yes")
    await_held(ctx, job)
    [mark] = marks(ctx)
    {job, mark}
  end

  # A headless Chrome a run left behind: a live process, on the profile's
  # lock and in the process table as asked.
  defp headless(ctx, opts) do
    pid = other_process()
    File.write!(Path.join(ctx.root, "pids"), "#{pid}\n", [:append])

    if opts[:lock], do: File.ln_s!("#{host()}-#{pid}", Path.join(ctx.profile, "SingletonLock"))

    if opts[:listed] do
      File.write!(
        Path.join(ctx.root, "procs.list"),
        "#{pid} chrome --headless --user-data-dir=#{ctx.profile} about:blank\n",
        [:append]
      )
    end

    pid
  end

  defp sign_in_line(ctx, origin \\ "https://substack.com/sign-in", profile \\ nil),
    do: "google-chrome --user-data-dir=#{profile || ctx.profile} --no-first-run #{origin}\n"

  describe "under WSL2 (xenia#21)" do
    test "a clean sign-in: its own Chrome holds the profile and exits 0, so the window is closed",
         ctx do
      {out, status} = login(ctx)

      assert status == 0

      assert out =~
               "opening Chrome on the substack profile through WSLg: sign in, then close the window"

      refute out =~ "Cmd-Q"
      assert started(ctx) == sign_in_line(ctx)
      assert out =~ @success
      assert marks(ctx) == []
    end

    test "a sign-in window left open holds the profile: nothing launched, nothing claimed", ctx do
      lock = Path.join(ctx.profile, "SingletonLock")
      File.ln_s!("#{host()}-#{System.pid()}", lock)
      {out, status} = login(ctx)

      assert status == 3
      assert out =~ @already
      refute out =~ "the window is closed"
      refute out =~ "opening Chrome"
      assert started(ctx) == ""
      assert {:ok, _} = File.read_link(lock)
      assert marks(ctx) == []
    end

    test "a headless run holds the profile: told alike, its lock left alone", ctx do
      pid = headless(ctx, lock: true)
      {out, status} = login(ctx)

      assert status == 3
      assert out =~ @already
      refute out =~ "the window is closed"
      assert started(ctx) == ""
      assert File.read_link!(Path.join(ctx.profile, "SingletonLock")) == "#{host()}-#{pid}"
    end

    test "a handoff seen only at launch is said as a Chrome already open", ctx do
      {out, status} = login(ctx, shim: "handoff")

      assert status == 3
      assert started(ctx) =~ "google-chrome --user-data-dir="
      assert out =~ @already
      refute out =~ "the window is closed"
      assert marks(ctx) == []
    end

    test "with neither DISPLAY nor WAYLAND_DISPLAY it never starts Chrome and names what to check",
         ctx do
      {out, status} = login(ctx, env: [{"DISPLAY", nil}, {"WAYLAND_DISPLAY", nil}])

      assert status == 4
      assert out =~ "WSLg cannot show a window: neither DISPLAY nor WAYLAND_DISPLAY is set"
      assert out =~ ".wslconfig"
      assert out =~ "wsl --update"
      refute out =~ "the window is closed"
      assert started(ctx) == ""
      assert marks(ctx) == []
    end

    test "a Chrome failing at startup is said, with the last lines it wrote", ctx do
      {out, status} = login(ctx, shim: "fail")

      assert status == 4
      assert started(ctx) =~ "google-chrome --user-data-dir="
      assert out =~ "Chrome could not open a window (status 1)"
      assert out =~ "  Missing X server or $DISPLAY"
      refute out =~ "the window is closed"

      assert File.read!(Path.join([ctx.reader, "work", "login-substack.log"])) =~
               "Missing X server or $DISPLAY"
    end

    test "its own Chrome dying after the window opened says the status and claims nothing", ctx do
      {out, status} = login(ctx, shim: "hold:137")

      assert status == 5
      assert out =~ "Chrome ended with status 137"
      assert out =~ "login cannot tell whether the sign-in was saved: run login again to see"
      refute out =~ "the window is closed"
      assert marks(ctx) == []
    end

    test "a named profile carries its key: the clean sign-in and the Chrome already open", ctx do
      profile = Path.join(ctx.reader, "profile-bluesky")

      {out, status} = login(ctx, args: ["bluesky"])
      assert status == 0
      assert started(ctx) == sign_in_line(ctx, "https://bsky.app", profile)
      assert out =~ "the window is closed; the bluesky profile keeps whatever you signed in to"
      assert marks(ctx, "signin", "bluesky") == []

      File.ln_s!("#{host()}-#{System.pid()}", Path.join(profile, "SingletonLock"))
      {out, status} = login(ctx, args: ["bluesky"])
      assert status == 3
      assert out =~ "a Chrome is already open on the bluesky profile, so no new window was opened"
      refute out =~ "the window is closed"
    end

    test "a Chrome never seen holding the profile within the bound claims nothing", ctx do
      # The shim lingers, never holding the profile, until the bound has
      # been said; only then is it told to exit.
      job =
        start(ctx, ["login"],
          env: [{"CHROME_SHIM", "lingergate"}, {"ONEIROI_READER_LOGIN_HOLD_SECONDS", "1"}]
        )

      await_text(job, "Chrome has not taken hold of the substack profile after 1s")
      signal(ctx, "close")
      {out, status} = finish(job)

      assert status == 6
      assert out =~ "Chrome has not taken hold of the substack profile after 1s"
      assert out =~ "login never saw it hold the substack profile"
      refute out =~ "the window is closed"
    end
  end

  describe "on a Mac (xenia#22)" do
    @describetag platform: "mac"

    test "it starts Chrome's binary on her profile, never open, and says to quit with Cmd-Q",
         ctx do
      {out, status} = login(ctx)

      assert status == 0
      assert out =~ "opening Chrome on the substack profile: sign in, then quit Chrome (Cmd-Q)"
      assert started(ctx) == sign_in_line(ctx)
      assert opened(ctx) == ""
      assert out =~ @success
      assert File.dir?(ctx.profile)
    end

    test "with no Chrome found it says to install it and exits 2, before any mark", ctx do
      {out, status} =
        login(ctx, env: [{"ONEIROI_READER_CHROME", Path.join(ctx.root, "no-chrome")}])

      assert status == 2
      assert out =~ "Google Chrome was not found"
      assert out =~ "install Google Chrome"
      assert started(ctx) == ""
      assert opened(ctx) == ""
      assert marks(ctx) == []
      refute read(Path.join(ctx.root, "hooks")) =~ "mark-writing"
    end

    test "example 11: the Mac's mark ends with the window", ctx do
      {job, _mark} = open_signin(ctx)
      assert started(ctx) == sign_in_line(ctx)
      assert opened(ctx) == ""

      {out, 0} = run(ctx, ["scrape"])
      assert out =~ @waits
      assert models(ctx) == ""

      signal(ctx, "close")
      {out, 0} = finish(job)
      assert out =~ @success
      assert marks(ctx) == []

      {_out, 0} = run(ctx, ["scrape"])
      assert models(ctx) == "model browser-profile\n"
    end
  end

  @tag platform: "wsl"
  test "example 10: the mark ends with the window under WSL2", ctx do
    {job, _mark} = open_signin(ctx)
    {out, 0} = run(ctx, ["scrape"])
    assert out =~ @waits

    signal(ctx, "close")
    {out, 0} = finish(job)
    assert out =~ @success
    assert marks(ctx) == []

    {_out, 0} = run(ctx, ["scrape"])
    assert models(ctx) == "model browser-profile\n"
  end

  for platform <- ~w(wsl mac) do
    describe "on #{platform}" do
      @describetag platform: platform

      test "example 6: a sign-in while a run holds the lock opens nothing and leaves no mark",
           ctx do
        File.mkdir_p!(Path.join(ctx.state, "lock"))
        {out, status} = login(ctx)

        assert status == 7

        assert out =~
                 "a reader run is in progress, so no window was opened: run login again once it ends"

        assert started(ctx) == ""
        assert opened(ctx) == ""
        assert marks(ctx) == []
      end

      test "example 7 (a): in proof mode, a run's Chrome left on the profile is refused as 3",
           ctx do
        reply_waiting(ctx)
        api(ctx, "waiting", %{replies: [%{number: 1}]})
        pause(ctx, "wait-gap")
        wait = start(ctx, ["wait"])
        await_paused(ctx, "wait-gap")
        # The send job's headless Chrome outlives its job, in the gap.
        headless(ctx, lock: true, listed: true)

        # In the gap `wait`'s run mark is live, which login reads first.
        {out, 7} = login(ctx)
        assert out =~ "a reader run is in progress on the substack profile"
        assert started(ctx) == ""
        assert marks(ctx) == []

        unpause(ctx, "wait-gap")
        assert {_, 0} = finish(wait)
        assert marks(ctx, "run") == []

        # With `wait` gone, the Chrome check refuses before Chrome starts.
        {out, 3} = login(ctx)
        assert out =~ @already
        assert started(ctx) == ""
        assert marks(ctx) == []

        # Seen in the process table alone, it is refused alike.
        File.rm!(Path.join(ctx.profile, "SingletonLock"))
        {out, 3} = login(ctx)
        assert out =~ @already
        assert started(ctx) == ""
      end

      @tag proof: false
      test "example 7 (b, c): in witness mode the run mark refuses, and with none login asks",
           ctx do
        reply_waiting(ctx)
        api(ctx, "waiting", %{replies: [%{number: 1}]})
        pause(ctx, "wait-gap")
        wait = start(ctx, ["wait"])
        await_paused(ctx, "wait-gap")
        # The run's Chrome is alive and seen by neither the lock nor the table.
        headless(ctx, [])

        {out, 7} = login(ctx)
        assert out =~ "a reader run is in progress on the substack profile"
        assert started(ctx) == ""
        assert opened(ctx) == ""
        assert marks(ctx) == []

        unpause(ctx, "wait-gap")
        assert {_, 0} = finish(wait)

        for input <- [nil, "no\n", "\n"] do
          {out, 7} = login(ctx, input: input)

          assert out =~
                   "login cannot prove that no reader browser is running on the substack profile"

          assert out =~ "run lock: none; run marks: none; Chrome lock: none"
          assert out =~ "Type yes if no reader browser is running on the substack profile"
          assert out =~ "no window was opened: the answer was not yes"
          assert started(ctx) == ""
          assert marks(ctx) == []
        end
      end

      test "example 14: a second sign-in refuses and leaves the first byte for byte", ctx do
        {job, first} = open_signin(ctx)
        before = mark_text(ctx, first)

        {out, 8} = login(ctx)

        assert out =~
                 "a sign-in is already open on the substack profile, so no new window was opened"

        assert marks(ctx) == [first]
        assert mark_text(ctx, first) == before
        assert started(ctx) == sign_in_line(ctx)

        signal(ctx, "close")
        assert {_, 0} = finish(job)
      end

      test "example 14: two sign-ins publishing at one instant both refuse", ctx do
        pause(ctx, "login-published", "signin-substack.")
        one = start(ctx, ["login"])
        two = start(ctx, ["login"])
        await_paused(ctx, "login-published", 2)
        assert length(marks(ctx)) == 2

        # Each has read the other's mark before either removes its own.
        pause(ctx, "login-refusing", "signin-substack.")
        go(ctx, "login-published")
        await_paused(ctx, "login-refusing", 2)
        go(ctx, "login-refusing")

        for job <- [one, two] do
          {out, 8} = finish(job)
          assert out =~ "a sign-in is already open on the substack profile"
        end

        assert marks(ctx) == []
        assert started(ctx) == ""
      end

      test "example 17: the mark is replaced whole, seen at every hook", ctx do
        {job, mark} = open_signin(ctx, env: [{"CHROME_SHIM", "pass"}])
        first = lock_pid(ctx.profile)
        own = ["#{job.pid}", first]
        assert mark_pids(ctx, mark) == own

        points = ~w(mark-reading mark-replace-written mark-replaced)
        for point <- points, do: pause(ctx, point, "signin-substack.")
        signal(ctx, "hand")

        for point <- points do
          await_paused(ctx, point)
          pids = mark_pids(ctx, mark)

          if point == "mark-replaced" do
            assert [^own, [second]] = [Enum.take(pids, 2), Enum.drop(pids, 2)]
            assert second == lock_pid(ctx.profile)
          else
            assert pids == own
          end

          {out, 0} = run(ctx, ["scrape"])
          assert out =~ @waits
          assert models(ctx) == ""
          unpause(ctx, point)
        end

        await_text(job, "the window passed to Chrome pid")
        signal(ctx, "close2")
        {out, 0} = finish(job)
        assert out =~ @success
        assert marks(ctx) == []
      end

      test "example 17: a failed read of its own mark leaves it as it was", ctx do
        {job, mark} = open_signin(ctx, env: [{"CHROME_SHIM", "pass"}])
        before = mark_text(ctx, mark)
        act(ctx, "mark-reading", ~s(chmod 000 "#{ctx.state}/$1"\n))
        signal(ctx, "hand")

        await_text(
          job,
          "the substack profile's sign-in mark at #{Path.join(ctx.state, mark)} can't be read, so login leaves it as it is"
        )

        await_text(job, "Press Enter once every sign-in window on the substack profile is closed")
        File.chmod!(Path.join(ctx.state, mark), 0o600)
        assert mark_text(ctx, mark) == before

        {out, 0} = run(ctx, ["scrape"])
        assert out =~ @waits
        assert models(ctx) == ""

        signal(ctx, "close2")
        answer(job, "")
        assert {_, 0} = finish(job)
        assert marks(ctx) == []
      end

      @tag proof: false
      test "example 20: in witness mode a sign-in opens on the witness's yes alone", ctx do
        job = start(ctx, ["login"])
        await_text(job, "Type yes if no reader browser is running on the substack profile")
        assert [_] = marks(ctx)

        {out, 0} = run(ctx, ["scrape"])
        assert out =~ @waits
        assert models(ctx) == ""
        assert started(ctx) == ""

        answer(job, "yes")
        await_held(ctx, job)
        {out, 0} = run(ctx, ["scrape"])
        assert out =~ @waits

        signal(ctx, "close")
        await_text(job, "login can't tell whether the window on the substack profile is closed")
        assert [_] = marks(ctx)
        answer(job, "")
        {out, 0} = finish(job)
        assert out =~ @success
        assert marks(ctx) == []

        File.rm!(Path.join(ctx.root, "started"))
        {out, 7} = login(ctx)
        assert out =~ "no window was opened: the answer was not yes"
        assert started(ctx) == ""
        assert marks(ctx) == []
      end

      for sig <- ~w(INT TERM HUP) do
        @tag proof: false
        test "example 20: login interrupted (#{sig}) at the prompt removes its own mark", ctx do
          job = start(ctx, ["login"])
          mark = "signin-substack.#{job.pid}"
          await_hook(ctx, "login-published", mark)
          await_text(job, "Type yes if no reader browser is running on the substack profile")
          assert marks(ctx) == [mark]

          System.cmd("kill", ["-#{unquote(sig)}", "#{job.pid}"])
          {out, 7} = finish(job)
          assert out =~ @interrupted
          assert marks(ctx) == []
          assert started(ctx) == ""

          {out, 0} = run(ctx, ["scrape"])
          refute out =~ @waits
          assert models(ctx) == "model browser-profile\n"
        end

        @tag proof: false
        test "example 20: login interrupted (#{sig}) before its checks removes its own mark",
             ctx do
          pause(ctx, "login-published", "signin-substack.")
          job = start(ctx, ["login"])
          await_paused(ctx, "login-published")
          mark = "signin-substack.#{job.pid}"
          assert marks(ctx) == [mark]

          System.cmd("kill", ["-#{unquote(sig)}", "#{job.pid}"])
          unpause(ctx, "login-published")
          {out, 7} = finish(job)
          assert out =~ @interrupted
          refute out =~ "Type yes"
          assert marks(ctx) == []
          assert started(ctx) == ""

          {_out, 0} = run(ctx, ["scrape"])
          assert models(ctx) == "model browser-profile\n"
        end
      end

      for sig <- ~w(TERM HUP) do
        test "a signal (#{sig}) once its Chrome is started leaves the mark to the window", ctx do
          {job, mark} = open_signin(ctx)
          before = mark_text(ctx, mark)
          chrome = lock_pid(ctx.profile)

          System.cmd("kill", ["-#{unquote(sig)}", "#{job.pid}"])
          {out, status} = finish(job)
          assert status != 0
          refute out =~ @interrupted
          assert marks(ctx) == [mark]
          assert mark_text(ctx, mark) == before
          assert alive?(chrome)

          {out, 0} = run(ctx, ["scrape"])
          assert out =~ @waits
          assert models(ctx) == ""
        end
      end

      @tag proof: false
      test "example 21: --closed racing a new sign-in never removes a live login's mark", ctx do
        File.mkdir_p!(ctx.state)
        dead = dead_pid()
        a = "signin-substack.#{dead}"
        a_path = Path.join(ctx.state, a)
        a_body = "key=substack\npid=#{dead}\nend\n"
        File.write!(a_path, a_body)

        # (a) The closing mark is published and A listed; a login now refuses.
        pause(ctx, "closed-listed", "closing-substack.")
        closed = start(ctx, ["login", "--closed", "substack"])
        await_paused(ctx, "closed-listed")
        {out, 8} = login(ctx)
        assert out =~ "the witness is closing sign-ins on the substack profile"
        assert started(ctx) == ""
        assert marks(ctx) == [a]
        answer(closed, "no")
        unpause(ctx, "closed-listed")
        {out, 8} = finish(closed)
        assert out =~ "nothing was removed"
        assert marks(ctx) == [a]

        # (b) Login B publishes first; --closed offers A only and removes A only.
        pause(ctx, "login-published", "signin-substack.")
        login_b = start(ctx, ["login"])
        await_paused(ctx, "login-published")
        b = "signin-substack.#{login_b.pid}"
        b_body = mark_text(ctx, b)

        {out, 0} = run(ctx, ["login", "--closed", "substack"], input: "yes\n")
        assert out =~ "its login (pid #{login_b.pid}) is running; that sign-in is its own to end"
        assert out =~ "removed #{a_path}"
        assert marks(ctx) == [b]
        assert mark_text(ctx, b) == b_body

        unpause(ctx, "login-published")
        answer(login_b, "yes")
        await_held(ctx, login_b)
        signal(ctx, "close")
        await_text(login_b, "Press Enter once every sign-in window")
        answer(login_b, "")
        assert {_, 0} = finish(login_b)
        File.rm!(Path.join(ctx.root, "close"))

        # (c) Its closing mark deleted between the yes and the removal: a
        # login fired then publishes C, and the removal still touches A
        # alone, by name. (A, waiting on the witness, refuses any login
        # that reads it, so C is held by a hook before its checks and
        # opens its window once A is gone.)
        File.write!(a_path, a_body)
        File.rm!(Path.join(ctx.root, "started"))
        File.rm!(Path.join(ctx.root, "go-login-published"))
        pause(ctx, "login-published", "signin-substack.")
        pause(ctx, "closed-confirmed", "closing-substack.")
        act(ctx, "closed-confirmed", ~s(rm -f "#{ctx.state}/$1"\n))
        closed = start(ctx, ["login", "--closed", "substack"])
        answer(closed, "yes")
        await_paused(ctx, "closed-confirmed")
        assert marks(ctx, "closing") == []

        login_c = start(ctx, ["login"])
        c = "signin-substack.#{login_c.pid}"
        await(fn -> c in marks(ctx) end, "C's mark")
        c_body = mark_text(ctx, c)

        unpause(ctx, "closed-confirmed")
        {out, 0} = finish(closed)
        assert out =~ "removed #{a_path}"
        assert marks(ctx) == [c]
        assert mark_text(ctx, c) == c_body

        unpause(ctx, "login-published")
        answer(login_c, "yes")
        await_held(ctx, login_c)
        assert started(ctx) == sign_in_line(ctx)
        signal(ctx, "close")
        await_text(login_c, "Press Enter once every sign-in window")
        answer(login_c, "")
        assert {_, 0} = finish(login_c)

        # (d) A login whose pid names a mark already there writes nothing
        # and refuses: the hook places that mark as its publishing starts.
        File.rm!(Path.join(ctx.root, "started"))

        act(ctx, "mark-writing", """
        case "$1" in signin-substack.*) printf 'key=substack\\npid=%s\\nend\\n' "${1##*.}" > "#{ctx.state}/$1" ;; esac
        """)

        {out, 8} = login(ctx)
        assert out =~ "is already in #{ctx.state} and this login did not make it"
        assert started(ctx) == ""
        assert [d] = marks(ctx)

        assert mark_text(ctx, d) ==
                 "key=substack\npid=#{String.replace_prefix(d, "signin-substack.", "")}\nend\n"
      end
    end
  end
end

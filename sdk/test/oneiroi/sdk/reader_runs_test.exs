defmodule Oneiroi.SDK.ReaderRunsTest do
  @moduledoc """
  A reader run and an open sign-in never share a profile (xenia#23, with
  xenia#22): the runs' side of task #47's acceptance examples, each named
  by its number, on both platforms unless it names one, in proof mode
  unless it names witness mode. The shims and hooks are
  `Oneiroi.SDK.ReaderHarness`'s; a race is driven through hooks, never by
  timing.
  """
  use ExUnit.Case, async: true

  import Oneiroi.SDK.ReaderHarness

  @waits "a sign-in is open on the substack profile; this run waits for next time"

  setup tags do
    ctx = new(tags[:platform] || "wsl", proof: Map.get(tags, :proof, true))
    on_exit(fn -> cleanup(ctx) end)
    ctx
  end

  # A sign-in open on a profile: login started in the background, its
  # mark naming its Chrome, which holds the profile.
  defp open_signin(ctx, opts \\ []) do
    key = Keyword.get(opts, :key, "substack")
    job = start(ctx, ["login" | if(key == "substack", do: [], else: [key])], opts)
    if Keyword.get(opts, :yes), do: answer(job, "yes")
    await(fn -> match?([_], marks(ctx, "signin", key)) end, "a sign-in mark")
    [mark] = marks(ctx, "signin", key)
    await(fn -> length(mark_pids(ctx, mark)) >= 2 end, "the mark naming its Chrome")
    if Keyword.get(opts, :held, true), do: await_held(ctx, job, key)
    {job, mark}
  end

  defp close_signin(ctx, job) do
    signal(ctx, "close")
    finish(job)
  end

  for platform <- ~w(wsl mac) do
    describe "on #{platform}" do
      @describetag platform: platform

      test "example 1: a scheduled scrape during a sign-in stands down", ctx do
        File.mkdir_p!(ctx.state)
        File.write!(Path.join(ctx.state, "last-scrape"), "2026-12-01T00:00:00Z")
        {job, _mark} = open_signin(ctx)

        {out, status} = run(ctx, ["scrape"])
        assert status == 0
        assert out =~ @waits
        assert models(ctx) == ""
        assert File.read!(Path.join(ctx.state, "last-scrape")) == "2026-12-01T00:00:00Z"

        assert {_, 0} = close_signin(ctx, job)
      end

      test "example 2: a send stands down without spending a try, and sends at the next run",
           ctx do
        reply_waiting(ctx)
        {job, _mark} = open_signin(ctx)

        {out, 0} = run(ctx, ["send"])
        assert out =~ @waits
        assert models(ctx) == ""
        refute read(Path.join(ctx.state, "tries")) =~ "1"
        assert posts(ctx) == ""

        assert {_, 0} = close_signin(ctx, job)
        {out, 0} = run(ctx, ["send"])
        assert models(ctx) == "model browser-profile\n"
        assert posts(ctx) == "POST /v1/residents/r1/replies/1/sent\n"
        assert out =~ "reply #1 sent"
        refute read(Path.join(ctx.state, "tries")) =~ "1"
      end

      test "example 3: a presence run stands down", ctx do
        File.mkdir_p!(Path.join([ctx.reader, "node", "node_modules", "playwright-core"]))
        api(ctx, "reader/presence", [%{number: 4, action: "like"}])
        {job, _mark} = open_signin(ctx)

        {out, status} = run(ctx, ["presence"])
        assert status == 0
        assert out =~ @waits
        assert models(ctx) == ""
        assert read(Path.join(ctx.state, "presence-tries")) == ""

        close_signin(ctx, job)
      end

      test "example 4: a route on a named profile stands down while a send elsewhere goes ahead",
           ctx do
        reply_waiting(ctx)

        api(ctx, "reader/routes", %{
          routes: [
            %{
              built_in: true,
              direction: "sink",
              state: "ready",
              runner: "send",
              pending: [%{number: 1}]
            },
            %{
              built_in: false,
              direction: "source",
              state: "ready",
              pending: [
                %{
                  number: 5,
                  prompt: "herons",
                  sites: ["https://bsky.app"],
                  browser: "profile-bluesky"
                }
              ]
            }
          ],
          profiles: [
            %{
              key: "substack",
              browser: "browser-profile",
              origin: "https://substack.com",
              sites: ["https://substack.com"]
            },
            %{key: "gmail", browser: nil, origin: "https://mail.google.com", sites: []},
            %{
              key: "bluesky",
              browser: "profile-bluesky",
              origin: "https://bsky.app",
              sites: ["https://bsky.app"]
            }
          ]
        })

        api(ctx, "waiting", %{replies: [%{number: 1}], routes: [%{number: 5}]})
        bluesky = Path.join(ctx.reader, "profile-bluesky")
        {job, _mark} = open_signin(ctx, key: "bluesky", profile: bluesky)

        {out, 0} = run(ctx, ["wait"])
        assert out =~ "a sign-in is open on the bluesky profile; this run waits for next time"
        assert models(ctx) == "model browser-profile\n"
        assert posts(ctx) =~ "replies/1/sent"
        assert read(Path.join(ctx.state, "route-tries")) == ""

        close_signin(ctx, job)
      end

      test "example 5: a digest stands down", ctx do
        api(ctx, "digests", [%{number: 7, since: "2026-12-01T00:00:00Z"}])
        {job, _mark} = open_signin(ctx)

        {out, 0} = run(ctx, ["digest"])
        assert out =~ @waits
        assert models(ctx) == ""
        assert read(Path.join(ctx.state, "digest-tries")) == ""

        close_signin(ctx, job)
      end

      test "example 8: the race, both orders, never starts a Chrome and a model on one profile",
           ctx do
        # (a) The run takes the lock and its mark first; login then refuses.
        pause(ctx, "run-marked", "run-substack.")
        run_job = start(ctx, ["scrape"])
        await_paused(ctx, "run-marked")

        {out, status} = run(ctx, ["login"])
        assert status == 7
        assert out =~ "a reader run is in progress"
        assert started(ctx) == ""
        assert marks(ctx) == []

        unpause(ctx, "run-marked")
        assert {_, 0} = finish(run_job)
        assert models(ctx) == "model browser-profile\n"
        refute_both_started(ctx)

        # (b) Login takes its mark first; the run then stands down.
        File.rm!(Path.join(ctx.root, "models"))
        pause(ctx, "login-published", "signin-substack.")
        login = start(ctx, ["login"])
        await_paused(ctx, "login-published")

        {out, 0} = run(ctx, ["scrape"])
        assert out =~ @waits
        assert models(ctx) == ""

        unpause(ctx, "login-published")
        await_held(ctx, login)
        assert {_, 0} = close_signin(ctx, login)
        refute_both_started(ctx)
      end

      test "example 9: a stale mark is passed over and a later sign-in marks its own", ctx do
        File.mkdir_p!(ctx.state)
        login_pid = dead_pid()
        chrome_pid = dead_pid()
        stale = "signin-substack.#{login_pid}"

        File.write!(
          Path.join(ctx.state, stale),
          "key=substack\npid=#{login_pid}\nholder=#{chrome_pid}\nend\n"
        )

        {_out, 0} = run(ctx, ["scrape"])
        assert models(ctx) == "model browser-profile\n"
        refute File.exists?(Path.join(ctx.state, stale))

        {job, mark} = open_signin(ctx)
        assert mark == "signin-substack.#{job.pid}"
        close_signin(ctx, job)
      end

      test "example 12: past the bound nothing is released, and a send stands down at no cost",
           ctx do
        reply_waiting(ctx)

        {job, _mark} =
          open_signin(ctx,
            env: [{"CHROME_SHIM", "lingergate"}, {"ONEIROI_READER_LOGIN_HOLD_SECONDS", "1"}],
            held: false
          )

        await_text(job, "Chrome has not taken hold of the substack profile after 1s")
        assert [_] = marks(ctx)

        {out, 0} = run(ctx, ["send"])
        assert out =~ @waits
        assert models(ctx) == ""
        assert posts(ctx) == ""

        {out, status} = close_signin(ctx, job)
        assert status == 6
        assert out =~ "login never saw it hold the substack profile"
        assert marks(ctx) == []

        {_out, 0} = run(ctx, ["send"])
        assert posts(ctx) == "POST /v1/residents/r1/replies/1/sent\n"
        refute read(Path.join(ctx.state, "tries")) =~ "1"
      end

      test "example 13: a mark seen at every moment of its making", ctx do
        # Before the rename, the run sees no mark, and login has opened nothing.
        for point <- ~w(mark-writing mark-written) do
          File.rm(Path.join(ctx.root, "models"))
          pause(ctx, point, "signin-substack.")
          login = start(ctx, ["login"])
          await_paused(ctx, point)

          {_out, 0} = run(ctx, ["scrape"])
          assert models(ctx) == "model browser-profile\n"
          assert started(ctx) == ""

          unpause(ctx, point)
          await_held(ctx, login)
          {_, 0} = close_signin(ctx, login)
          File.rm!(Path.join(ctx.root, "started"))
          File.rm!(Path.join(ctx.root, "close"))
          File.rm!(Path.join(ctx.root, "go-#{point}"))
        end

        # After it, a whole mark, and the run stands down.
        File.rm(Path.join(ctx.root, "models"))
        pause(ctx, "mark-published", "signin-substack.")
        login = start(ctx, ["login"])
        await_paused(ctx, "mark-published")
        [mark] = marks(ctx)
        assert mark_text(ctx, mark) == "key=substack\npid=#{login.pid}\nend\n"

        {out, 0} = run(ctx, ["scrape"])
        assert out =~ @waits
        assert models(ctx) == ""
        unpause(ctx, "mark-published")
        await_held(ctx, login)
        close_signin(ctx, login)

        # A mark placed by hand with no pid, and one that cannot be read.
        for {body, mode} <- [
              {"key=substack\nend\n", 0o600},
              {"key=substack\npid=1\nend\n", 0o000}
            ] do
          File.rm(Path.join(ctx.root, "started"))
          hand = Path.join(ctx.state, "signin-substack.1")
          File.write!(hand, body)
          File.chmod!(hand, mode)

          {out, 0} = run(ctx, ["scrape"])
          assert out =~ "the substack profile's sign-in mark at #{hand} can't be read"
          assert out =~ "remove it if no sign-in is open"
          assert models(ctx) == ""
          assert File.exists?(hand)

          {out, status} = run(ctx, ["login"])
          assert status == 8
          assert out =~ "the substack profile's sign-in mark at #{hand} can't be read"
          assert started(ctx) == ""
          assert File.exists?(hand)
          File.chmod!(hand, 0o600)
          assert File.read!(hand) == body
          File.rm!(hand)
        end
      end

      test "example 15: login dies, the window lives, and the mark holds until it provably ends",
           ctx do
        {job, mark} = open_signin(ctx)
        chrome = lock_pid(ctx.profile)
        {_, 137} = kill(job)
        assert mark_pids(ctx, mark) == ["#{job.pid}", chrome]

        {out, 0} = run(ctx, ["scrape"])
        assert out =~ @waits
        assert models(ctx) == ""

        signal(ctx, "close")
        await(fn -> not alive?(chrome) end, "the window's end")
        {_out, 0} = run(ctx, ["scrape"])
        assert models(ctx) == "model browser-profile\n"
        assert marks(ctx) == []
      end

      test "example 15, a variant: a window handed on after login died keeps the mark", ctx do
        {job, mark} = open_signin(ctx, env: [{"CHROME_SHIM", "pass"}])
        first = lock_pid(ctx.profile)
        {_, 137} = kill(job)

        signal(ctx, "hand")
        await(fn -> lock_pid(ctx.profile) not in [nil, first] end, "the successor's hold")
        await(fn -> not alive?(first) end, "the first Chrome's exit")
        assert Enum.all?(mark_pids(ctx, mark), &(not alive?(&1)))

        {out, 0} = run(ctx, ["scrape"])
        assert out =~ @waits
        assert models(ctx) == ""
        assert marks(ctx) == [mark]

        second = lock_pid(ctx.profile)
        signal(ctx, "close2")
        await(fn -> not alive?(second) end, "the successor's exit")
        {_out, 0} = run(ctx, ["scrape"])
        assert models(ctx) == "model browser-profile\n"
      end

      test "example 16: the launched pid passes the window on, and the mark follows it", ctx do
        reply_waiting(ctx)
        {job, mark} = open_signin(ctx, env: [{"CHROME_SHIM", "pass"}])
        first = lock_pid(ctx.profile)

        signal(ctx, "hand")
        await_text(job, "the window passed to Chrome pid")
        second = lock_pid(ctx.profile)
        refute text(job) =~ "the window is closed"
        assert mark_pids(ctx, mark) == ["#{job.pid}", first, second]
        assert text(job) =~ "the window passed to Chrome pid #{second}"

        {out, 0} = run(ctx, ["send"])
        assert out =~ @waits
        assert models(ctx) == ""
        assert posts(ctx) == ""

        signal(ctx, "close2")
        {out, 0} = finish(job)
        assert out =~ "the window is closed; the substack profile keeps whatever you signed in to"
        assert marks(ctx) == []

        {_out, 0} = run(ctx, ["send"])
        assert posts(ctx) == "POST /v1/residents/r1/replies/1/sent\n"
      end

      test "example 16, a variant: an unreadable lock at the handoff keeps the mark for the witness",
           ctx do
        reply_waiting(ctx)

        {job, mark} =
          open_signin(ctx, env: [{"CHROME_SHIM", "pass"}, {"SUCCESSOR_LOCK", "unreadable"}])

        signal(ctx, "hand")
        await_text(job, "login can't tell whether the window on the substack profile is closed")
        assert marks(ctx) == [mark]

        {out, 0} = run(ctx, ["send"])
        assert out =~ "Chrome lock at #{ctx.profile}/SingletonLock can't be read" or out =~ @waits
        assert models(ctx) == ""
        assert posts(ctx) == ""

        answer(job, "")
        assert {_, 0} = finish(job)
        assert marks(ctx) == []
      end

      @tag proof: false
      test "example 18: witness mode, login dead, an unrecorded successor, an empty lock", ctx do
        reply_waiting(ctx)

        {job, mark} =
          open_signin(ctx,
            env: [{"CHROME_SHIM", "pass"}, {"SHIM_GAP", "1"}, {"SUCCESSOR_LOCK", "none"}],
            yes: true
          )

        {_, 137} = kill(job)
        signal(ctx, "hand")
        signal(ctx, "procs-empty")
        await(fn -> lock_pid(ctx.profile) == nil end, "an empty lock")

        await(
          fn -> Enum.all?(mark_pids(ctx, mark), &(not alive?(&1))) end,
          "every pid in the mark gone"
        )

        for _ <- 1..2 do
          {out, 0} = run(ctx, ["send"])
          assert out =~ "a sign-in mark on the substack profile is waiting on the witness"
          assert out =~ "reader.sh login --closed substack"
          assert out =~ Path.join(ctx.state, mark)
          assert models(ctx) == ""
          assert posts(ctx) == ""
        end

        for input <- ["no\n", nil] do
          {out, 8} = run(ctx, ["login", "--closed", "substack"], input: input)
          assert out =~ "nothing was removed"
          assert marks(ctx) == [mark]
        end

        {out, 0} = run(ctx, ["login", "--closed", "substack"], input: "yes\n")
        assert out =~ "removed #{Path.join(ctx.state, mark)}"
        assert marks(ctx) == []

        {_out, 0} = run(ctx, ["send"])
        assert posts(ctx) == "POST /v1/residents/r1/replies/1/sent\n"
        refute read(Path.join(ctx.state, "tries")) =~ "1"
      end

      test "example 19: the handoff's gap is held, not closed", ctx do
        {job, mark} = open_signin(ctx, env: [{"CHROME_SHIM", "pass"}, {"SHIM_GAP", "1"}])
        first = lock_pid(ctx.profile)

        signal(ctx, "hand")
        await_text(job, "the window passed to Chrome pid")
        assert lock_pid(ctx.profile) == nil
        [_, ^first, successor] = mark_pids(ctx, mark)
        assert alive?(successor)
        refute text(job) =~ "the window is closed"

        {out, 0} = run(ctx, ["scrape"])
        assert out =~ @waits
        assert models(ctx) == ""

        signal(ctx, "take")
        await(fn -> lock_pid(ctx.profile) == successor end, "the successor's hold")
        signal(ctx, "close2")
        {out, 0} = finish(job)
        assert out =~ "the window is closed; the substack profile keeps whatever you signed in to"
        assert marks(ctx) == []
      end

      test "example 19, with login killed in the gap: the run still stands down", ctx do
        {job, _mark} = open_signin(ctx, env: [{"CHROME_SHIM", "pass"}, {"SHIM_GAP", "1"}])

        signal(ctx, "hand")
        await_text(job, "the window passed to Chrome pid")
        {_, 137} = kill(job)

        {out, 0} = run(ctx, ["scrape"])
        assert out =~ @waits
        assert models(ctx) == ""
      end

      test "example 19, with the process table unreadable in the gap: held on both sides", ctx do
        {job, mark} = open_signin(ctx, env: [{"CHROME_SHIM", "pass"}, {"SHIM_GAP", "1"}])

        signal(ctx, "procs-fail")
        signal(ctx, "hand")
        await_text(job, "login can't tell whether the window on the substack profile is closed")
        assert marks(ctx) == [mark]

        {_, 137} = kill(job)
        await(fn -> lock_pid(ctx.profile) == nil end, "the lock released in the gap")

        {out, 0} = run(ctx, ["scrape"])
        assert out =~ @waits
        assert models(ctx) == ""
      end
    end
  end
end

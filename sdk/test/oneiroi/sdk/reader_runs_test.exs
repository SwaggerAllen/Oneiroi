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

  @pub "https://strutco.substack.com"
  @piece %{
    path: "writing/owe.md",
    title: "What I Owe My Daughters",
    decided_at: "2026-11-22T00:00:00.000000Z"
  }
  @watch Map.put(@piece, :draft_url, @pub <> "/publish/post/226121944")
  @default "the run ended without a draft and didn't say why"

  defp listing(ctx, drafts, watch \\ []) do
    waiting =
      for p <- drafts ++ watch,
          do: %{path: p.path, step: if(p in drafts, do: "draft", else: "watch")}

    api(ctx, "waiting", %{pieces: waiting, replies: []})
    api(ctx, "reader/pieces", %{to_draft: drafts, to_watch: watch})
  end

  defp tick(ctx, n \\ 1) do
    for _ <- 1..n do
      {log, 0} = run(ctx, ["wait"])
      log
    end
    |> Enum.join()
  end

  defp last_look(ctx, seconds) do
    File.write!(
      Path.join(ctx.state, "last-look"),
      to_string(System.system_time(:second) - seconds)
    )
  end

  defp looks(ctx), do: Path.join(ctx.root, "looks") |> File.read!() |> byte_size()

  defp reports(ctx, kind) do
    route = "/v1/residents/r1/reader/pieces/" <> kind
    for {"POST", ^route, b} <- bodies(ctx), do: b
  end

  describe "draft watch" do
    setup ctx do
      File.write!(Path.join(ctx.config, "reader.conf"), "SUBSTACK_PUBLICATION=#{@pub}\n", [
        :append
      ])

      File.mkdir_p!(ctx.state)
      listing(ctx, [@piece])
      :ok
    end

    test "1. two waits an hour for a day of an unpublished draft", ctx do
      listing(ctx, [], [%{@watch | draft_url: @pub <> "/publish/post/42"}])

      for _ <- 1..24 do
        last_look(ctx, 3601)
        tick(ctx, 2)
      end

      assert model_count(ctx) == 0
      assert looks(ctx) == 24
      assert bodies(ctx) == []
    end

    test "12. ten waits with no draft stop at three tries and one accepted report", ctx do
      tick(ctx, 10)
      assert model_count(ctx) == 3

      assert reports(ctx, "failed") == [
               %{"path" => @piece.path, "decided_at" => @piece.decided_at, "reason" => @default}
             ]
    end

    @live %{"path" => @piece.path, "url" => @pub <> "/p/what-i-owe-my-daughters"}
    @other %{@piece | path: "writing/other.md", title: "Other"}

    test "2. a recent look never delays drafting or gives the model watched pieces", ctx do
      last_look(ctx, 60)
      listing(ctx, [@other], [@watch])
      tick(ctx)
      assert model_count(ctx) == 1

      assert inputs(ctx) == [
               %{"publication" => @pub, "to_draft" => [JSON.decode!(JSON.encode!(@other))]}
             ]

      assert looks(ctx) == 0
    end

    test "3. matching number reports the HTTPS canonical URL once", ctx do
      listing(ctx, [], [%{@watch | title: "Before editing"}])
      tick(ctx, 2)
      assert reports(ctx, "published") == [@live]
      assert model_count(ctx) == 0
      assert looks(ctx) == 1
      args = File.read!(Path.join(ctx.root, "archive-args"))
      assert args =~ "-q -sS --proto =https --max-time 30"
      refute args =~ ~r/-K|Authorization|cookie/i
    end

    test "4. title cannot override a different number", ctx do
      listing(ctx, [], [%{@watch | draft_url: @pub <> "/publish/post/42"}])
      tick(ctx)
      assert looks(ctx) == 1
      assert bodies(ctx) == []
    end

    test "5. without a number only one exact title after a known approval qualifies", ctx do
      no_id = %{@watch | draft_url: @pub <> "/publish/posts"}

      listing(ctx, [], [
        no_id,
        %{no_id | path: "older", decided_at: "2026-11-23T00:50:18.718001Z"},
        %{no_id | path: "equal", decided_at: "2026-11-23T00:50:18.718000Z"},
        Map.delete(%{no_id | path: "unknown"}, :decided_at)
      ])

      tick(ctx)
      assert reports(ctx, "published") == [@live]
      assert looks(ctx) == 1

      change_posts(ctx, fn [first, second | _] ->
        [first, Map.merge(second, Map.take(first, ["title", "post_date"]))]
      end)

      listing(ctx, [], [no_id])
      last_look(ctx, 3601)
      tick(ctx)
      assert looks(ctx) == 2
      assert reports(ctx, "published") == [@live]
    end

    test "6. a refused address is found again and accepted an hour later", ctx do
      listing(ctx, [], [@watch])
      respond(ctx, "reader/pieces/published", ["500", "204"])
      tick(ctx, 2)
      assert reports(ctx, "published") == [@live]
      last_look(ctx, 3601)
      tick(ctx)
      assert reports(ctx, "published") == [@live, @live]
      assert looks(ctx) == 2
      assert model_count(ctx) == 0
    end

    test "7. failed archive reads are logged and still cost only one request an hour", ctx do
      listing(ctx, [], [@watch])

      for {{status, body, log}, i} <-
            Enum.with_index(
              [
                {"500", "{}", "500"},
                {"000", "", "no answer"},
                {"200", "<html>", "HTML"},
                {"200", "{}", "without a posts list"}
              ],
              1
            ) do
        last_look(ctx, 3601)
        File.write!(Path.join(ctx.root, "archive-status"), status)
        File.write!(Path.join(ctx.root, "archive"), body)
        assert tick(ctx, 2) =~ log
        assert looks(ctx) == i
      end

      assert bodies(ctx) == []
    end

    test "7. a non-HTTPS canonical URL is logged and skipped", ctx do
      change_posts(ctx, fn [p | _] -> [Map.put(p, "canonical_url", "http://example.org")] end)
      listing(ctx, [], [@watch])
      assert tick(ctx) =~ "no HTTPS"
      assert bodies(ctx) == []
    end

    test "8. the public look proceeds during sign-in even with drafting pending", ctx do
      listing(ctx, [@other], [@watch])
      {job, _} = open_signin(ctx)
      tick(ctx)
      assert reports(ctx, "published") == [@live]
      assert looks(ctx) == 1
      assert models(ctx) == ""
      close_signin(ctx, job)
    end

    test "8. a reply in the same wait does not hide the public check", ctx do
      reply_waiting(ctx)
      listing(ctx, [], [@watch])

      api(ctx, "waiting", %{
        pieces: [%{path: @watch.path, step: "watch"}],
        replies: [%{number: 1}]
      })

      tick(ctx)
      assert reports(ctx, "published") == [@live]
      assert model_count(ctx) == 1
    end

    test "9. no watches means no archive request", ctx do
      tick(ctx)
      assert looks(ctx) == 0
    end

    test "10. manual publish forces a look even one minute later", ctx do
      listing(ctx, [], [@watch])
      last_look(ctx, 60)
      run(ctx, ["publish"])
      assert looks(ctx) == 1
    end

    test "13. the last reason is limited to 300 characters", ctx do
      last = String.duplicate("é", 300)

      for reason <- ["First.", "Second.", last <> "!"] do
        model_writes(ctx, "undrafted", %{path: @piece.path, reason: reason})
        tick(ctx)
      end

      assert [%{"reason" => ^last}] = reports(ctx, "failed")
    end

    test "14. refused failures are posted every wait until accepted", ctx do
      respond(ctx, "reader/pieces/failed", ["500", "422", "000:7", "204"])

      for n <- 1..7 do
        tick(ctx)
        assert length(reports(ctx, "failed")) == min(4, max(0, n - 2))
      end

      assert model_count(ctx) == 3
      assert length(Enum.uniq(reports(ctx, "failed"))) == 1
    end

    test "15. a new approval starts three new tries, manual runs share the limit", ctx do
      tick(ctx, 3)
      run(ctx, ["publish"])
      assert model_count(ctx) == 3
      fresh = "2026-11-24T00:00:00Z"
      listing(ctx, [%{@piece | decided_at: fresh}])
      tick(ctx)
      assert model_count(ctx) == 4
      tick(ctx, 3)
      assert model_count(ctx) == 6
      assert [_, %{"decided_at" => ^fresh}] = reports(ctx, "failed")
    end

    test "16. the second try succeeds", ctx do
      tick(ctx)
      draft(ctx, @piece)
      tick(ctx, 3)
      assert model_count(ctx) == 2
      assert length(reports(ctx, "drafted")) == 1
      assert reports(ctx, "failed") == []
    end

    test "17. each piece gets its own run even when the first fails", ctx do
      listing(ctx, [@piece, @other])
      draft(ctx, @other)
      tick(ctx)
      assert [%{"path" => "writing/other.md"}] = reports(ctx, "drafted")

      assert Enum.map(inputs(ctx), fn %{"to_draft" => [p]} -> p["path"] end) == [
               @piece.path,
               @other.path
             ]

      tick(ctx, 2)
      assert [%{"path" => "writing/owe.md"}] = reports(ctx, "failed")
      assert model_count(ctx) == 4
    end

    for saved <- [true, false] do
      test "18. killed third run with draft saved = #{saved}", ctx do
        tick(ctx, 2)
        if unquote(saved), do: draft(ctx, @piece)
        act(ctx, "publish-run", ~s(kill -9 "$2"))
        assert {_, 137} = run(ctx, ["wait"])
        assert bodies(ctx) == []
        File.touch!(Path.join(ctx.state, "lock"), System.system_time(:second) - 3700)
        tick(ctx)
        assert model_count(ctx) == 3

        if unquote(saved) do
          assert length(reports(ctx, "drafted")) == 1
          assert reports(ctx, "failed") == []
        else
          assert [%{"reason" => "the run was cut off"}] = reports(ctx, "failed")
        end
      end
    end

    test "18. a killed model leaves the cut-off reason even if the reader survives", ctx do
      tick(ctx, 2)
      File.write!(Path.join(ctx.root, "kill-model"), "")
      tick(ctx, 2)
      assert model_count(ctx) == 3
      assert [%{"reason" => "the run was cut off"}] = reports(ctx, "failed")
    end

    test "19. sign-in spends no tries but allows an owed failure", ctx do
      respond(ctx, "reader/pieces/failed", ["500", "204"])
      tick(ctx, 3)
      listing(ctx, [@other, @piece])
      {job, _} = open_signin(ctx)
      tick(ctx, 5)
      assert length(reports(ctx, "failed")) == 2
      assert model_count(ctx) == 3
      close_signin(ctx, job)
      tick(ctx, 4)
      assert model_count(ctx) == 6
    end

    test "20. cannot write the count, so no model run", ctx do
      File.write!(Path.join(ctx.state, "draft-tries"), "blocked")
      assert tick(ctx) =~ "cannot write draft count"
      assert model_count(ctx) == 0
    end

    test "21. a drafted piece wins over a reason", ctx do
      tick(ctx, 2)
      draft(ctx, @piece)
      model_writes(ctx, "undrafted", %{path: @piece.path, reason: "No."})
      tick(ctx)
      assert length(reports(ctx, "drafted")) == 1
      assert reports(ctx, "failed") == []
    end

    test "bad output: non-object, wrong path and malformed reasons leave valid drafts intact",
         ctx do
      for {bad, i} <-
            Enum.with_index([
              7,
              [%{path: @piece.path, reason: "No."}],
              %{path: @other.path, reason: "No."},
              %{path: @piece.path, reason: 1}
            ]) do
        fresh = "2026-11-24T00:00:0#{i}Z"
        listing(ctx, [%{@piece | decided_at: fresh}, %{@other | decided_at: fresh}])
        model_writes(ctx, "undrafted", bad)
        draft(ctx, @other)
        tick(ctx, 3)

        assert List.last(reports(ctx, "failed")) == %{
                 "path" => @piece.path,
                 "decided_at" => fresh,
                 "reason" => @default
               }

        assert List.last(reports(ctx, "drafted"))["decided_at"] == fresh
      end
    end
  end

  defp inputs(ctx),
    do: Path.join(ctx.root, "piece-runs") |> File.stream!() |> Enum.map(&JSON.decode!/1)

  defp draft(ctx, p),
    do: model_writes(ctx, "drafted", [7, %{path: p.path, url: @watch.draft_url}])

  defp change_posts(ctx, fun) do
    file = Path.join(ctx.root, "archive")
    archive = File.read!(file) |> JSON.decode!() |> Map.update!("posts", fun)
    File.write!(file, JSON.encode!(archive))
  end
end

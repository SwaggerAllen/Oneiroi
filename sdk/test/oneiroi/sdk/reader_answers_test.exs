defmodule Oneiroi.SDK.ReaderAnswersTest do
  @moduledoc """
  The reader does the work once and reports it again (xenia#32,
  xenia#33): the reader's side of task 288's tests, each named by its
  number in the design (house/strut:doc/shared/lily/design/reader-answer-retries.md@d84dfc1,
  section 4). Tests 1 to 11 and 28 to 35 run for a digest, a research
  question and a route run; the server's side (5, 6, 12, 37, 38) is
  `Oneiroi.Seshat.LandedTest`'s, and 41's `OneiroiWeb.PiecesRoutesTest`'s. Oneiroi's answers are the curl shim's,
  queued per path; the model's are the claude shim's.
  """
  use ExUnit.Case, async: true

  import Oneiroi.SDK.ReaderHarness

  setup do
    ctx = new("wsl")
    on_exit(fn -> cleanup(ctx) end)

    # A folder a test made unwritable is made writable again first, or
    # the clean-up leaves it behind for a later run's reader of the same
    # name.
    on_exit(fn ->
      for dir <- ~w(answers sent drafted published),
          do: File.chmod(Path.join(ctx.state, dir), 0o700)
    end)

    ctx
  end

  @profiles [
    %{
      key: "substack",
      browser: "browser-profile",
      origin: "https://substack.com",
      sites: ["https://substack.com"]
    },
    %{key: "gmail", browser: nil, origin: "https://mail.google.com", sites: []},
    %{key: "research", browser: "research-profile", origin: nil, sites: ["https://example.org"]},
    %{
      key: "bluesky",
      browser: "profile-bluesky",
      origin: "https://bsky.app",
      sites: ["https://bsky.app"]
    }
  ]

  # Each kind: how its number is opened and closed, its job, what its
  # run writes, and where its answer and failure go.
  @kinds %{
    "digest" => %{
      job: "digest",
      answer: "digests/N/answer",
      failed: "digests/N/failed",
      written: %{
        summary: "A quiet week.",
        items: [%{source: "SURA", title: "Against SURA", link: "https://x.test/a", notes: "n"}]
      },
      other: %{summary: "Another week.", items: []}
    },
    "research" => %{
      job: "research",
      answer: "research/N/answer",
      failed: "research/N/failed",
      written: %{
        summary: "Herons nest early.",
        sources: [%{url: "https://example.org/herons", title: "Herons", notes: "n"}]
      },
      other: %{summary: "Other.", sources: []}
    },
    "route" => %{
      job: "route",
      answer: "reader/routes/runs/N/landed",
      failed: "reader/routes/runs/N/failed",
      written: %{title: "Herons", text: "Two herons at the marsh."},
      other: %{title: "Other", text: "Another reading."}
    }
  }

  defp open(ctx, "digest", numbers),
    do: api(ctx, "digests", Enum.map(numbers, &%{number: &1, since: "2026-12-01T00:00:00Z"}))

  defp open(ctx, "research", numbers),
    do: api(ctx, "research", Enum.map(numbers, &%{number: &1, question: "herons?", urls: []}))

  defp open(ctx, "route", numbers), do: routes(ctx, "ready", numbers)

  defp routes(ctx, state, numbers, profiles \\ @profiles) do
    pending =
      if state == "ready",
        do:
          Enum.map(
            numbers,
            &%{
              number: &1,
              prompt: "herons",
              sites: ["https://bsky.app"],
              browser: "profile-bluesky"
            }
          ),
        else: []

    api(ctx, "reader/routes", %{
      routes: [
        %{key: "marsh", built_in: false, direction: "source", state: state, pending: pending}
      ],
      profiles: profiles
    })
  end

  defp path(kind, which, n), do: String.replace(@kinds[kind][which], "N", to_string(n))
  defp full(kind, which, n), do: "POST /v1/residents/r1/" <> path(kind, which, n)

  defp count(ctx, line),
    do: ctx |> posts() |> String.split("\n", trim: true) |> Enum.count(&(&1 == line))

  defp raw(ctx, kind, which, n) do
    prefix = "/v1/residents/r1/" <> path(kind, which, n) <> " "

    ctx.root
    |> Path.join("raw-bodies")
    |> read()
    |> String.split("\n", trim: true)
    |> Enum.filter(&String.starts_with?(&1, prefix))
    |> Enum.map(&(&1 |> String.replace_prefix(prefix, "") |> Base.decode64!()))
  end

  defp answers(ctx), do: Path.join(ctx.state, "answers")
  defp saved(ctx, kind, n), do: Path.join(answers(ctx), "#{kind}-#{n}.json")
  defp work(ctx, name), do: Path.join([ctx.reader, "work", name])

  defp job(ctx, kind, opts \\ []) do
    {out, 0} = run(ctx, [@kinds[kind].job], opts)
    out
  end

  defp waits(ctx, kind, n), do: for(_ <- 1..n, do: job(ctx, kind)) |> Enum.join()

  defp unlock(ctx), do: File.rm_rf!(Path.join(ctx.state, "lock"))

  for kind <- ~w(digest research route) do
    describe "a #{kind}" do
      @describetag kind: kind

      test "test 1: refused (500) every time: one model run, six identical sends, one failure",
           %{kind: kind} = ctx do
        open(ctx, kind, [1])
        model_writes(ctx, kind, @kinds[kind].written)
        respond(ctx, path(kind, :answer, 1), ["500"])

        out = waits(ctx, kind, 6)
        assert model_count(ctx) == 1
        assert count(ctx, full(kind, :answer, 1)) == 6
        assert [body] = raw(ctx, kind, :answer, 1) |> Enum.uniq()
        assert JSON.decode!(body)["summary"] || JSON.decode!(body)["text"]
        assert count(ctx, full(kind, :failed, 1)) == 1
        [failure] = raw(ctx, kind, :failed, 1)

        assert JSON.decode!(failure)["reason"] =~
                 "did not accept it in 6 sends (last answer: 500)"

        assert out =~ "send 6 of 6"

        posts = posts(ctx)
        _ = job(ctx, kind)
        assert posts(ctx) == posts
        assert model_count(ctx) == 1
      end

      test "test 2 and test 31: a 422, and no answer from a timeout (28), count as sends",
           %{kind: kind} = ctx do
        open(ctx, kind, [1, 2])
        model_writes(ctx, kind, @kinds[kind].written)
        respond(ctx, path(kind, :answer, 1), ["422"])
        respond(ctx, path(kind, :answer, 2), ["000:28"])

        if kind == "digest" do
          # A digest is one at a time: the first, then the second.
          waits(ctx, kind, 6)
          assert count(ctx, full(kind, :answer, 1)) == 6
          assert JSON.decode!(hd(raw(ctx, kind, :failed, 1)))["reason"] =~ "(last answer: 422)"
          open(ctx, kind, [2])
          waits(ctx, kind, 6)
        else
          waits(ctx, kind, 6)
          assert count(ctx, full(kind, :answer, 1)) == 6
          assert JSON.decode!(hd(raw(ctx, kind, :failed, 1)))["reason"] =~ "(last answer: 422)"
        end

        assert count(ctx, full(kind, :answer, 2)) == 6
        assert JSON.decode!(hd(raw(ctx, kind, :failed, 2)))["reason"] =~ "(last answer: 000)"
        assert model_count(ctx) == 2
      end

      test "test 3 and test 36: refused once, then a 204: one model run, the saved answer gone",
           %{kind: kind} = ctx do
        open(ctx, kind, [1])
        model_writes(ctx, kind, @kinds[kind].written)
        respond(ctx, path(kind, :answer, 1), ["500", "204"])

        waits(ctx, kind, 2)
        assert model_count(ctx) == 1
        assert count(ctx, full(kind, :answer, 1)) == 2
        refute File.exists?(saved(ctx, kind, 1))
      end

      test "test 4: recorded, then a 500: the next wait runs nothing and posts nothing",
           %{kind: kind} = ctx do
        open(ctx, kind, [1])
        model_writes(ctx, kind, @kinds[kind].written)
        respond(ctx, path(kind, :answer, 1), ["500"])
        job(ctx, kind)
        assert File.exists?(saved(ctx, kind, 1))

        # Oneiroi recorded it: the open list no longer names it.
        open(ctx, kind, [])
        posts = posts(ctx)
        job(ctx, kind)
        assert posts(ctx) == posts
        assert model_count(ctx) == 1
        refute File.exists?(saved(ctx, kind, 1))
        refute File.exists?(Path.join(answers(ctx), "#{kind}-1.failed"))
      end

      test "test 7: the failure refused: later waits post only it, then stop once it lands",
           %{kind: kind} = ctx do
        open(ctx, kind, [1])
        model_writes(ctx, kind, nil)
        respond(ctx, path(kind, :failed, 1), ["500", "500", "200"])

        waits(ctx, kind, 2)
        assert model_count(ctx) == 2
        assert count(ctx, full(kind, :failed, 1)) == 1

        waits(ctx, kind, 2)
        assert model_count(ctx) == 2
        assert count(ctx, full(kind, :failed, 1)) == 3

        assert ctx |> posts() |> String.split("\n", trim: true) |> Enum.uniq() == [
                 full(kind, :failed, 1)
               ]

        waits(ctx, kind, 2)
        assert count(ctx, full(kind, :failed, 1)) == 3
        assert model_count(ctx) == 2
      end

      test "test 8: a run that writes nothing is tried twice, then said failed",
           %{kind: kind} = ctx do
        open(ctx, kind, [1])
        model_writes(ctx, kind, nil)
        out = waits(ctx, kind, 2)
        assert model_count(ctx) == 2, out
        assert out =~ "said failed"
        [failure] = raw(ctx, kind, :failed, 1)
        assert JSON.decode!(failure)["reason"] =~ "the reader ran twice and wrote"
      end

      test "test 9: one empty run, then a good one refused: two runs, sends counted apart",
           %{kind: kind} = ctx do
        open(ctx, kind, [1])
        model_writes(ctx, kind, nil)
        job(ctx, kind)
        model_writes(ctx, kind, @kinds[kind].written)
        respond(ctx, path(kind, :answer, 1), ["500"])

        waits(ctx, kind, 7)
        assert model_count(ctx) == 2
        assert count(ctx, full(kind, :answer, 1)) == 6
        assert count(ctx, full(kind, :failed, 1)) == 1
      end

      test "test 11: a saved answer cut short is compiled again within the two runs",
           %{kind: kind} = ctx do
        open(ctx, kind, [1])
        model_writes(ctx, kind, @kinds[kind].written)
        respond(ctx, path(kind, :answer, 1), ["500", "200"])
        job(ctx, kind)
        File.write!(saved(ctx, kind, 1), ~s({"summ))

        out = job(ctx, kind)
        assert out =~ "is not whole"
        assert model_count(ctx) == 2
        assert count(ctx, full(kind, :answer, 1)) == 2
        refute File.exists?(saved(ctx, kind, 1))
      end

      test "test 28: state/ cannot be written: no model run, nothing counted, the log says why",
           %{kind: kind} = ctx do
        open(ctx, kind, [1])
        model_writes(ctx, kind, @kinds[kind].written)
        File.mkdir_p!(answers(ctx))
        File.chmod!(answers(ctx), 0o500)

        out = job(ctx, kind)
        File.chmod!(answers(ctx), 0o700)
        assert out =~ "can't write to"
        assert model_count(ctx) == 0
        assert read(Path.join(ctx.state, "#{kind}-tries")) == ""
        assert posts(ctx) == ""
      end

      test "test 29: the save fails once after a good run: nothing sent, then the same answer is",
           %{kind: kind} = ctx do
        open(ctx, kind, [1])
        model_writes(ctx, kind, @kinds[kind].written)
        act(ctx, "keeping", ~s(chmod 500 "#{answers(ctx)}"\n))

        out = job(ctx, kind)
        assert out =~ "could not be saved"
        assert posts(ctx) == ""
        assert read(Path.join(ctx.state, "#{kind}-tries")) == ""

        File.rm!(Path.join(ctx.root, "act-keeping"))
        File.chmod!(answers(ctx), 0o700)
        job(ctx, kind)
        assert model_count(ctx) == 1
        assert count(ctx, full(kind, :answer, 1)) == 1
        refute File.exists?(saved(ctx, kind, 1))
      end

      test "test 30: a refused connection (7) or an unknown name (6) is no send",
           %{kind: kind} = ctx do
        open(ctx, kind, [1])
        model_writes(ctx, kind, @kinds[kind].written)

        respond(
          ctx,
          path(kind, :answer, 1),
          List.duplicate("000:7", 4) ++ List.duplicate("000:6", 4) ++ ["200"]
        )

        out = waits(ctx, kind, 9)
        assert out =~ "never left (curl 7)"
        assert out =~ "never left (curl 6)"
        assert model_count(ctx) == 1
        assert count(ctx, full(kind, :answer, 1)) == 9
        assert count(ctx, full(kind, :failed, 1)) == 0
        refute File.exists?(saved(ctx, kind, 1))
      end

      test "test 35: Oneiroi recorded the failure, then answered 500: nothing more",
           %{kind: kind} = ctx do
        open(ctx, kind, [1])
        model_writes(ctx, kind, nil)
        respond(ctx, path(kind, :failed, 1), ["500"])
        waits(ctx, kind, 2)
        assert count(ctx, full(kind, :failed, 1)) == 1

        open(ctx, kind, [])
        posts = posts(ctx)
        job(ctx, kind)
        assert posts(ctx) == posts
        assert model_count(ctx) == 2
        refute File.exists?(Path.join(answers(ctx), "#{kind}-1.failed"))
      end
    end
  end

  # A killed run's answer, with the input naming its number: what each
  # kind's run leaves in work/.
  defp left(ctx, "digest", n, answer) do
    File.mkdir_p!(work(ctx, ""))
    File.write!(work(ctx, "digest.json"), JSON.encode!(%{number: n, since: "x"}))
    File.write!(work(ctx, "digested.json"), JSON.encode!(answer))
  end

  defp left(ctx, "research", n, answer) do
    File.mkdir_p!(work(ctx, ""))
    File.write!(work(ctx, "research.json"), JSON.encode!(%{number: n, question: "q"}))
    File.write!(work(ctx, "found.json"), JSON.encode!(answer))
  end

  defp left(ctx, "route", n, answer) do
    File.mkdir_p!(work(ctx, ""))
    File.write!(work(ctx, "route.json"), JSON.encode!(%{number: n, route: "marsh", request: "r"}))
    File.write!(work(ctx, "landed.json"), JSON.encode!(answer))
  end

  for kind <- ~w(digest research route) do
    describe "a #{kind}'s killed run" do
      @describetag kind: kind

      test "test 32: a good answer left in work/ is sent with no model run",
           %{kind: kind} = ctx do
        open(ctx, kind, [1])
        left(ctx, kind, 1, @kinds[kind].written)

        out = job(ctx, kind)
        assert model_count(ctx) == 0
        assert count(ctx, full(kind, :answer, 1)) == 1, out

        # A run's input names its number.
        open(ctx, kind, [2])
        model_writes(ctx, kind, nil)
        job(ctx, kind)

        input = %{
          "digest" => "digest.json",
          "research" => "research.json",
          "route" => "route.json"
        }

        assert JSON.decode!(File.read!(work(ctx, input[kind])))["number"] == 2

        if kind == "route",
          do: assert(JSON.decode!(File.read!(work(ctx, "route.json")))["route"] == "marsh")
      end

      test "test 33: its number no longer open: nothing sent, not used for the next",
           %{kind: kind} = ctx do
        open(ctx, kind, [2])
        left(ctx, kind, 1, @kinds[kind].written)
        model_writes(ctx, kind, nil)

        job(ctx, kind)
        assert count(ctx, full(kind, :answer, 1)) == 0
        assert count(ctx, full(kind, :answer, 2)) == 0
        assert model_count(ctx) == 1
      end

      test "test 34: killed between clearing the old answer and writing the input, and just after",
           %{kind: kind} = ctx do
        open(ctx, kind, [2])
        left(ctx, kind, 1, @kinds[kind].written)
        model_writes(ctx, kind, @kinds[kind].other)

        for point <- ~w(input-cleared input-written) do
          act(ctx, point, ~s(kill -9 "$2"\n))
          {_out, _} = run(ctx, [@kinds[kind].job])
          File.rm!(Path.join(ctx.root, "act-#{point}"))
          unlock(ctx)
          model_writes(ctx, kind, nil)
          job(ctx, kind)
          unlock(ctx)
          model_writes(ctx, kind, @kinds[kind].other)
        end

        # Never the old answer, for any number.
        bodies = raw(ctx, kind, :answer, 2) ++ raw(ctx, kind, :answer, 1)

        refute Enum.any?(
                 bodies,
                 &(&1 =~ "Two herons" or &1 =~ "quiet week" or &1 =~ "nest early")
               )
      end
    end
  end

  test "test 10: a sign-in open on the profile, or no allowlist: a saved answer is still sent, no model runs",
       ctx do
    for kind <- ~w(digest research route), do: open(ctx, kind, [1])

    for kind <- ~w(digest research route) do
      model_writes(ctx, kind, @kinds[kind].written)
      respond(ctx, path(kind, :answer, 1), ["500", "200"])
      job(ctx, kind)
    end

    assert model_count(ctx) == 3

    jobs =
      for key <- ~w(substack bluesky) do
        job = start(ctx, ["login" | if(key == "substack", do: [], else: [key])])
        await(fn -> match?([_], marks(ctx, "signin", key)) end, "a sign-in mark")
        [mark] = marks(ctx, "signin", key)
        await(fn -> length(mark_pids(ctx, mark)) >= 2 end, "the mark naming its Chrome")
        await_held(ctx, job, key)
        job
      end

    # Research's allowlist gone: a send needs none.
    profiles = Enum.map(@profiles, &if(&1.key == "research", do: %{&1 | sites: []}, else: &1))
    routes(ctx, "ready", [1], profiles)

    for kind <- ~w(digest research route), do: job(ctx, kind)
    assert model_count(ctx) == 3
    for kind <- ~w(digest research route), do: assert(count(ctx, full(kind, :answer, 1)) == 2)

    signal(ctx, "close")
    Enum.each(jobs, &finish/1)
  end

  test "test 13: two open questions, the first refused: the second answered in the same wait",
       ctx do
    open(ctx, "research", [1, 2])
    model_writes(ctx, "research", @kinds["research"].written)
    respond(ctx, path("research", :answer, 1), ["500"])

    job(ctx, "research")
    assert model_count(ctx) == 2
    assert count(ctx, full("research", :answer, 1)) == 1
    assert count(ctx, full("research", :answer, 2)) == 1
    refute File.exists?(saved(ctx, "research", 2))
  end

  test "test 14: a route's profile revoked while its reading is saved: kept, then sent", ctx do
    open(ctx, "route", [1])
    model_writes(ctx, "route", @kinds["route"].written)
    respond(ctx, path("route", :answer, 1), ["500", "200"])
    job(ctx, "route")

    routes(ctx, "unable", [1])
    posts = posts(ctx)
    job(ctx, "route")
    assert posts(ctx) == posts
    assert File.exists?(saved(ctx, "route", 1))

    open(ctx, "route", [1])
    job(ctx, "route")
    assert model_count(ctx) == 1
    assert count(ctx, full("route", :answer, 1)) == 2
    refute File.exists?(saved(ctx, "route", 1))
  end

  test "test 37: every send of one saved digest has identical bytes; a new compile a new compiled_at",
       ctx do
    open(ctx, "digest", [1])
    model_writes(ctx, "digest", @kinds["digest"].written)
    respond(ctx, path("digest", :answer, 1), ["500", "500", "200"])
    waits(ctx, "digest", 3)
    assert [body] = raw(ctx, "digest", :answer, 1) |> Enum.uniq()
    assert length(raw(ctx, "digest", :answer, 1)) == 3
    first = JSON.decode!(body)["compiled_at"]
    assert first =~ ~r/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$/

    Process.sleep(1100)
    open(ctx, "digest", [2])
    job(ctx, "digest")
    [second] = raw(ctx, "digest", :answer, 2)
    refute JSON.decode!(second)["compiled_at"] == first
  end

  # Replies (xenia#33).

  defp reply(n, to \\ "max"),
    do: %{
      number: n,
      platform: "substack",
      account: "theperennial",
      thread: "t#{n}",
      to: to,
      text: "Reply #{n}."
    }

  defp replies(ctx, numbers), do: api(ctx, "replies", Enum.map(numbers, &reply/1))
  defp send(ctx), do: elem(run(ctx, ["send"]), 0)
  defp sent(n), do: "POST /v1/residents/r1/replies/#{n}/sent"

  defp outbox(ctx),
    do: ctx |> work("outbox.json") |> File.read!() |> JSON.decode!() |> Enum.map(& &1["number"])

  describe "a reply" do
    test "test 15: every report refused over ten waits: one run, a report each wait", ctx do
      replies(ctx, [1])
      respond(ctx, "replies/1/sent", ["500"])
      for _ <- 1..10, do: send(ctx)
      assert model_count(ctx) == 1
      assert count(ctx, sent(1)) == 10
    end

    test "test 16: no answer, then a 204: the reports stop, the reply never sent again", ctx do
      replies(ctx, [1])
      respond(ctx, "replies/1/sent", ["000:28", "000:7", "204"])
      for _ <- 1..5, do: send(ctx)
      assert model_count(ctx) == 1
      assert count(ctx, sent(1)) == 3
    end

    test "test 17: recorded sent, then a 500: the next wait posts nothing and runs nothing",
         ctx do
      replies(ctx, [1])
      respond(ctx, "replies/1/sent", ["500"])
      send(ctx)
      replies(ctx, [])
      send(ctx)
      assert count(ctx, sent(1)) == 1
      assert model_count(ctx) == 1
    end

    test "test 18: two replies, killed after the first report: neither is sent again", ctx do
      replies(ctx, [1, 2])
      act(ctx, "reported", ~s(kill -9 "$2"\n))
      {_out, _} = run(ctx, ["send"])
      File.rm!(Path.join(ctx.root, "act-reported"))
      unlock(ctx)
      assert File.exists?(Path.join([ctx.state, "sent", "reply-1.json"]))
      assert File.exists?(Path.join([ctx.state, "sent", "reply-2.json"]))

      send(ctx)
      assert model_count(ctx) == 1
      assert count(ctx, sent(2)) == 1
    end

    test "test 19: killed before the record, with sent.json there: recorded, not sent", ctx do
      replies(ctx, [1])
      File.mkdir_p!(work(ctx, ""))
      File.write!(work(ctx, "outbox.json"), JSON.encode!([reply(1)]))

      File.write!(
        work(ctx, "sent.json"),
        JSON.encode!([%{number: 1, url: "https://substack.com/c/1"}])
      )

      out = send(ctx)
      assert model_count(ctx) == 0
      assert count(ctx, sent(1)) == 1
      refute out =~ "approved repl"
      assert [{"POST", _, %{"url" => "https://substack.com/c/1"}}] = bodies(ctx)
    end

    test "test 20: a 422 to an address: the next report carries none and is accepted", ctx do
      replies(ctx, [1])
      respond(ctx, "replies/1/sent", ["422", "200"])
      send(ctx)
      send(ctx)
      send(ctx)
      assert [{_, _, %{"url" => _}}, {_, _, second}] = bodies(ctx)
      assert second == %{}
      assert model_count(ctx) == 1
    end

    test "test 21: the record cannot be written: no model run, and the log says why", ctx do
      replies(ctx, [1])
      File.mkdir_p!(Path.join(ctx.state, "sent"))
      File.chmod!(Path.join(ctx.state, "sent"), 0o500)
      out = send(ctx)
      File.chmod!(Path.join(ctx.state, "sent"), 0o700)
      assert out =~ "can't write its record of sent replies"
      assert model_count(ctx) == 0
    end

    test "test 22 and test 39: a reported reply beside a new one: only the new one reaches the model",
         ctx do
      replies(ctx, [1])
      respond(ctx, "replies/1/sent", ["500"])
      send(ctx)
      api(ctx, "replies", [reply(1), reply(2, "max")])
      send(ctx)
      assert model_count(ctx) == 2
      assert outbox(ctx) == [2]
    end

    test "test 23: a reply the run did not report is tried three times, then left", ctx do
      replies(ctx, [1])
      model_writes(ctx, "send", [])
      out = for(_ <- 1..4, do: send(ctx)) |> Enum.join()
      assert model_count(ctx) == 3
      assert out =~ "reply #1 left for the witness"
      assert posts(ctx) == ""
    end

    test "test 40: sent, but the record cannot be written after: nothing reported, then it is",
         ctx do
      replies(ctx, [1])
      sent_dir = Path.join(ctx.state, "sent")
      act(ctx, "sent-run", ~s(chmod 500 "#{sent_dir}"\n))
      out = send(ctx)
      assert out =~ "could not be recorded"
      assert posts(ctx) == ""
      File.rm!(Path.join(ctx.root, "act-sent-run"))

      out = send(ctx)
      assert out =~ "could not be recorded"
      assert model_count(ctx) == 1
      assert posts(ctx) == ""

      File.chmod!(sent_dir, 0o700)
      send(ctx)
      send(ctx)
      assert model_count(ctx) == 1
      assert count(ctx, sent(1)) == 1
    end

    test "a report alone starts no model run from wait", ctx do
      replies(ctx, [1])
      api(ctx, "waiting", %{replies: [reply(1)]})
      respond(ctx, "replies/1/sent", ["500", "200"])
      {_out, 0} = run(ctx, ["wait"])
      {out, 0} = run(ctx, ["wait"])
      refute out =~ "approved repl"
      assert model_count(ctx) == 1
      assert count(ctx, sent(1)) == 2
    end
  end

  # Drafts and published addresses (seshat/library#10).

  @piece "writing/herons.md"
  defp publication(ctx) do
    File.write!(
      Path.join(ctx.config, "reader.conf"),
      File.read!(Path.join(ctx.config, "reader.conf")) <>
        "SUBSTACK_PUBLICATION=https://pub.example\n"
    )
  end

  defp to_draft(ctx, decided_at, watch \\ []),
    do:
      api(ctx, "reader/pieces", %{
        to_draft:
          if(decided_at, do: [%{path: @piece, title: "Herons", decided_at: decided_at}], else: []),
        to_watch: watch
      })

  defp publish(ctx), do: elem(run(ctx, ["publish"]), 0)
  @drafted "POST /v1/residents/r1/reader/pieces/drafted"
  @published "POST /v1/residents/r1/reader/pieces/published"
  defp drafted_bodies(ctx),
    do: for({_, "/v1/residents/r1/reader/pieces/drafted", b} <- bodies(ctx), do: b)

  describe "a piece" do
    setup ctx do
      publication(ctx)
      :ok
    end

    test "test 24 and test 41: a drafted report refused: one run, one draft, reported each wait, with its approval",
         ctx do
      to_draft(ctx, "2026-12-30T10:00:00Z")
      model_writes(ctx, "drafted", [%{path: @piece, url: "https://pub.example/publish/post/1"}])
      respond(ctx, "reader/pieces/drafted", ["500"])
      for _ <- 1..4, do: publish(ctx)
      assert model_count(ctx) == 1
      assert count(ctx, @drafted) == 4

      assert Enum.uniq(drafted_bodies(ctx)) == [
               %{
                 "path" => @piece,
                 "url" => "https://pub.example/publish/post/1",
                 "decided_at" => "2026-12-30T10:00:00Z"
               }
             ]
    end

    test "test 25 and test 39: approved again while the old report is owed: a new draft, its own address",
         ctx do
      to_draft(ctx, "2026-12-30T10:00:00Z")
      model_writes(ctx, "drafted", [%{path: @piece, url: "https://pub.example/publish/post/1"}])
      respond(ctx, "reader/pieces/drafted", ["500", "200"])
      publish(ctx)

      to_draft(ctx, "2026-12-31T09:00:00Z")
      model_writes(ctx, "drafted", [%{path: @piece, url: "https://pub.example/publish/post/2"}])
      publish(ctx)
      assert model_count(ctx) == 2

      assert [first, second] = drafted_bodies(ctx)
      assert first["decided_at"] == "2026-12-30T10:00:00Z"

      assert second == %{
               "path" => @piece,
               "url" => "https://pub.example/publish/post/2",
               "decided_at" => "2026-12-31T09:00:00Z"
             }

      # Accepted, and still listed: not drafted or reported again.
      publish(ctx)
      assert model_count(ctx) == 2
      assert count(ctx, @drafted) == 2
    end

    test "test 26: a draft with no usable address: not drafted again, reported at the posts page",
         ctx do
      to_draft(ctx, "2026-12-30T10:00:00Z")
      model_writes(ctx, "drafted", [%{path: @piece, url: nil}])
      respond(ctx, "reader/pieces/drafted", ["500", "200"])
      out = publish(ctx)
      assert out =~ "found by its title"
      publish(ctx)
      assert model_count(ctx) == 1
      assert [%{"url" => "https://pub.example/publish/posts"}, _] = drafted_bodies(ctx)
    end

    test "test 27: a published report refused, then accepted: no run for that piece between",
         ctx do
      watch = [%{path: @piece, draft_url: "https://pub.example/publish/post/1"}]
      to_draft(ctx, nil, watch)
      model_writes(ctx, "published", [%{path: @piece, url: "https://pub.example/p/herons"}])
      respond(ctx, "reader/pieces/published", ["500", "200"])
      publish(ctx)
      publish(ctx)
      publish(ctx)
      assert model_count(ctx) == 1
      assert count(ctx, @published) == 2

      # No longer watched: the saved address goes.
      to_draft(ctx, nil, [])
      publish(ctx)
      assert File.ls!(Path.join(ctx.state, "published")) == []
    end

    test "test 40: drafted, but the record cannot be written after: nothing reported, then it is",
         ctx do
      to_draft(ctx, "2026-12-30T10:00:00Z")
      model_writes(ctx, "drafted", [%{path: @piece, url: "https://pub.example/publish/post/1"}])
      dir = Path.join(ctx.state, "drafted")
      act(ctx, "publish-run", ~s(chmod 500 "#{dir}"\n))
      out = publish(ctx)
      assert out =~ "could not be recorded"
      File.rm!(Path.join(ctx.root, "act-publish-run"))
      publish(ctx)
      assert posts(ctx) == ""
      assert model_count(ctx) == 1

      File.chmod!(dir, 0o700)
      publish(ctx)
      assert model_count(ctx) == 1
      assert count(ctx, @drafted) == 1
    end
  end

  # 288.4 round 2: an answer whose request cannot be built, and one bad
  # entry beside good ones.

  @unbuildable %{
    "digest" => %{summary: "A quiet week.", items: ["a title"]},
    "research" => %{summary: "Herons nest early.", sources: ["https://example.org/herons"]}
  }

  for kind <- ~w(digest research) do
    describe "a #{kind} whose answer makes no request" do
      @describetag kind: kind

      test "round 2 (a): a run writing a string among its entries is an empty run: two runs, one failure",
           %{kind: kind} = ctx do
        open(ctx, kind, [1])
        model_writes(ctx, kind, @unbuildable[kind])

        out = waits(ctx, kind, 3)
        assert model_count(ctx) == 2
        assert count(ctx, full(kind, :answer, 1)) == 0
        assert count(ctx, full(kind, :failed, 1)) == 1
        assert out =~ "said failed"

        refute File.exists?(
                 work(ctx, if(kind == "digest", do: "digested.json", else: "found.json"))
               )
      end

      test "round 2 (b): left in work/ by a killed run, it does not stop the job",
           %{kind: kind} = ctx do
        left(ctx, kind, 1, @unbuildable[kind])
        model_writes(ctx, kind, @kinds[kind].written)

        if kind == "research" do
          # Another open question is still answered.
          open(ctx, kind, [1, 2])
          job(ctx, kind)
          assert count(ctx, full(kind, :answer, 1)) == 1
          assert count(ctx, full(kind, :answer, 2)) == 1
          assert model_count(ctx) == 2
        else
          open(ctx, kind, [1])
          job(ctx, kind)
          assert count(ctx, full(kind, :answer, 1)) == 1
          assert model_count(ctx) == 1
        end
      end
    end
  end

  test "round 2: both saved answers cut short: the reason never says none was written", ctx do
    open(ctx, "digest", [1])
    model_writes(ctx, "digest", @kinds["digest"].written)
    respond(ctx, path("digest", :answer, 1), ["500"])

    for _ <- 1..2 do
      job(ctx, "digest")
      File.write!(saved(ctx, "digest", 1), ~s({"summ))
    end

    job(ctx, "digest")
    assert model_count(ctx) == 2
    [failure] = raw(ctx, "digest", :failed, 1)
    reason = JSON.decode!(failure)["reason"]
    refute reason =~ "wrote no"
    assert reason =~ "cut short"
  end

  describe "round 2: a bad entry beside a good one" do
    test "sent.json: the valid reply is recorded and reported, with one model run", ctx do
      replies(ctx, [1])
      model_writes(ctx, "send", ["oops", %{number: 1, url: "https://substack.com/c/1"}])
      respond(ctx, "replies/1/sent", ["500", "200"])
      send(ctx)
      assert File.exists?(Path.join([ctx.state, "sent", "reply-1.json"]))
      send(ctx)
      send(ctx)
      assert model_count(ctx) == 1
      assert count(ctx, sent(1)) == 2
      assert [{_, _, %{"url" => "https://substack.com/c/1"}} | _] = bodies(ctx)
    end

    test "drafted.json: the valid draft is recorded and reported, with one model run", ctx do
      publication(ctx)
      to_draft(ctx, "2026-12-30T10:00:00Z")

      model_writes(ctx, "drafted", [
        "oops",
        %{path: @piece, url: "https://pub.example/publish/post/1"}
      ])

      respond(ctx, "reader/pieces/drafted", ["500", "200"])
      publish(ctx)
      publish(ctx)
      publish(ctx)
      assert model_count(ctx) == 1
      assert count(ctx, @drafted) == 2
      assert [%{"url" => "https://pub.example/publish/post/1"} | _] = drafted_bodies(ctx)
    end

    test "published.json: the valid address is kept and reported, with one model run", ctx do
      publication(ctx)
      watch = [%{path: @piece, draft_url: "https://pub.example/publish/post/1"}]
      to_draft(ctx, nil, watch)
      model_writes(ctx, "published", [7, %{path: @piece, url: "https://pub.example/p/herons"}])
      respond(ctx, "reader/pieces/published", ["500", "200"])
      publish(ctx)
      publish(ctx)
      assert model_count(ctx) == 1
      assert count(ctx, @published) == 2
    end
  end
end

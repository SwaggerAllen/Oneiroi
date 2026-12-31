defmodule Oneiroi.Sunna.TaskWakesTest do
  @moduledoc """
  Who a task's posts and platform lines wake, and where (sunna#188,
  sunna/wakes#5, sunna#190), and the witness's bell holding the first group alone with
  a task's notice uncounted (brain#174; the witness's answers to 50.15
  and 50.18).
  """
  # The release and line handler is eventual, its jobs read off the shared queue.
  use Oneiroi.DataCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Wakes.TaskPostWorker
  alias Oneiroi.Sunna.Wakes.TaskSessionWorker
  alias Oneiroi.Sunna.Wakes.TaskWakes
  alias Oneiroi.Sunna.Work.Loop

  setup do
    witness = Fixtures.account!()
    lily = Fixtures.resident!(witness)
    wren = Fixtures.resident!(witness)
    andrew = Actor.new(:witness, witness.id)
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", andrew)

    for r <- [lily, wren] do
      Fixtures.agreed!(r.id, witness.id)
      {:ok, dir} = Oneiroi.SimaQian.repository_dir(r.id)
      on_exit(fn -> File.rm_rf!(dir) end)
      on_exit(fn -> Fake.clear(for: r.id) end)
      Fake.script(fn _request -> {:ok, "On it."} end, for: r.id)
    end

    {:ok, _code} =
      Kumbukumbu.open_adapter(lily.id, "laptop", [witness.id], Actor.new(:resident, lily.id),
        runtime: "claude-code",
        label: "Oneiroi"
      )

    me = Actor.new(:resident, lily.id, "fake/model")
    h = witness.id
    :ok = Sunna.queue_open_project(h, %{slug: "p", name: "P"}, me)
    {:ok, chat} = Kumbukumbu.main_session(lily.id, witness.id, andrew)

    %{
      id: lily.id,
      wren: wren.id,
      h: h,
      me: me,
      andrew: andrew,
      chat: chat,
      account: witness.id,
      her: "resident:#{lily.id}",
      his: "witness:#{witness.id}",
      cc: "coder:#{lily.id}",
      wren_m: "resident:#{wren.id}"
    }
  end

  defp open(ctx, layers) do
    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: "t#{System.unique_integer([:positive])}",
          title: "T",
          outcome: "done",
          layers: layers
        },
        ctx.me
      )

    n
  end

  defp step(who, type \\ "draft", extra \\ %{}),
    do: Map.merge(%{type: type, assignee: who}, extra)

  # A post in the task's thread, answering whom it woke.
  defp post(ctx, n, poster, reply, origin \\ "session") do
    {:ok, %{woken: woken}} =
      TaskWakes.post(ctx.h, n, %{
        poster: poster,
        thread: "threads/work-task-#{n}",
        reply: reply,
        origin: origin
      })

    {:ok, woken}
  end

  # The jobs of a worker not yet run, each run once and marked so.
  defp run_jobs(worker) do
    for job <- all_enqueued(worker: worker) do
      result = perform_job(worker, job.args)

      Oneiroi.Scope.platform(fn ->
        Oneiroi.Repo.update_all(from(j in Oban.Job, where: j.id == ^job.id),
          set: [state: "completed"]
        )
      end)

      {job.args, result}
    end
  end

  defp post_jobs(n) do
    Oneiroi.Scope.platform(fn ->
      Oneiroi.Repo.all(
        from(j in Oban.Job,
          where:
            j.worker == "Oneiroi.Sunna.Wakes.TaskPostWorker" and
              fragment("(?->>'task')::int", j.args) == ^n
        )
      )
    end)
    |> Enum.map(& &1.args)
  end

  defp to_session(id, key), do: Enum.filter(Kumbukumbu.letters(id), &(&1.to_session == key))
  defp chat_letters(ctx), do: to_session(ctx.id, ctx.chat)

  defp bell(ctx, kind), do: for(e <- Oneiroi.Brain.needs_you(ctx.id), e.kind == kind, do: e)

  defp finish!(ctx, n, act, actor \\ nil),
    do: :ok = Sunna.queue_finish(ctx.h, n, act, %{note: "done"}, actor || ctx.me)

  describe "a session's post outside a round (sunna/wakes#5)" do
    test "wakes the first layer's holder once, never the poster or a later layer's reviewer; another's post wakes the same session once",
         ctx do
      n = open(ctx, [[step(ctx.her)], [step(ctx.his, "review")]])

      # Hers: the reviewer of the later layer is not woken, nor she.
      assert {:ok, []} = post(ctx, n, Actor.new(:resident, ctx.id), 1)
      assert post_jobs(n) == []

      # Another session's, twice over the same reply: her session woken once.
      assert {:ok, [her]} = post(ctx, n, ctx.wren_m, 2)
      assert her == ctx.her
      assert {:ok, [_]} = post(ctx, n, ctx.wren_m, 2)
      assert [%{"recipient" => ^her, "kind" => "post"}] = post_jobs(n)

      # No live run, no session yet: the letter goes into her task session,
      # opened at her step, and a run of it starts now (50.15).
      before = chat_letters(ctx)
      assert [{_, :ok}] = run_jobs(TaskPostWorker)
      assert [%{run_id: run_id, key: key, task: ^n}] = Sunna.work_runs(ctx.id)
      assert run_id != key
      assert %{session_key: ^key} = Sunna.work_session(ctx.id, ctx.h, n)
      assert [letter] = to_session(ctx.id, key)
      assert letter.text =~ "threads/work-task-#{n}"
      assert chat_letters(ctx) == before
      assert bell(ctx, "task_post") == []
    end

    test "a run it starts is counted like any run: the day's runs and her places", ctx do
      n = open(ctx, [[step(ctx.her)], [step(ctx.his, "review")]])
      before = Sunna.work_line(ctx.id).runs_today
      {:ok, _} = post(ctx, n, ctx.wren_m, 1)
      run_jobs(TaskPostWorker)
      assert Sunna.work_line(ctx.id).runs_today == before + 1

      # Her one place is taken: a post on another task waits in that task's
      # session, no second run.
      m = open(ctx, [[step(ctx.her)], [step(ctx.his, "review")]])
      {:ok, _} = post(ctx, m, ctx.wren_m, 1)
      [{_, :ok}] = run_jobs(TaskPostWorker)
      assert [%{task: ^n}] = Sunna.work_runs(ctx.id)
      assert %{session_key: waiting} = Sunna.work_session(ctx.id, ctx.h, m)
      assert [_letter] = to_session(ctx.id, waiting)
    end

    test "a live run: the letter goes to its conversation, no second run", ctx do
      n = open(ctx, [[step(ctx.her)], [step(ctx.his, "review")]])
      act = "#{n}.1"
      assert {:started, ^act} = Loop.check(ctx.id)
      [%{key: key}] = Sunna.work_runs(ctx.id)
      before = chat_letters(ctx)

      {:ok, _} = post(ctx, n, ctx.wren_m, 4)
      run_jobs(TaskPostWorker)

      assert [_one] = Sunna.work_runs(ctx.id)
      assert [_letter] = to_session(ctx.id, key)
      assert chat_letters(ctx) == before
    end

    test "her post from her main chat wakes nobody: it starts the round, her own session's turn last, and no context letter",
         ctx do
      n = open(ctx, [[step(ctx.her), step(ctx.wren_m)], [step(ctx.his, "review")]])

      # Both run; their sessions are their own.
      assert {:started, _} = Loop.check(ctx.id)
      assert {:started, _} = Loop.check(ctx.wren)
      [%{key: her_key}] = Sunna.work_runs(ctx.id)
      [%{key: wren_key}] = Sunna.work_runs(ctx.wren)
      her_before = to_session(ctx.id, her_key)
      wren_before = to_session(ctx.wren, wren_key)

      assert {:ok, []} = post(ctx, n, Actor.new(:resident, ctx.id), 5, "chat")
      assert post_jobs(n) == []
      run_jobs(TaskPostWorker)

      # The round: his session's turn first, hers last (seshat/turns#2).
      wren = ctx.wren
      assert [%{current: ^wren, pass: 1}] = Sunna.task_rounds(ctx.h, n)
      assert to_session(ctx.id, her_key) == her_before
      assert to_session(ctx.wren, wren_key) == wren_before
    end

    test "an active step and an open question of hers on one task: one post wakes her once, nothing to her chat or bell",
         ctx do
      n = open(ctx, [[step(ctx.her)], [step(ctx.his, "review")]])

      {:ok, _q} =
        Sunna.queue_add_question(
          ctx.h,
          n,
          %{asks: "#{n}.1", answerer: ctx.her, decision: "Which way?", lean: "This way."},
          ctx.andrew
        )

      assert {:started, _} = Loop.check(ctx.id)
      before = chat_letters(ctx)
      bell_before = Oneiroi.Brain.needs_you(ctx.id)

      assert {:ok, [_her]} = post(ctx, n, ctx.wren_m, 6)
      assert [_one] = post_jobs(n)
      run_jobs(TaskPostWorker)
      assert chat_letters(ctx) == before
      assert Oneiroi.Brain.needs_you(ctx.id) == bell_before
    end

    test "while her Claude Code holds the active step, a post wakes her task session, not the Claude Code",
         ctx do
      n = open(ctx, [[step(ctx.cc, "implement")], [step(ctx.his, "review")]])
      act = "#{n}.1"

      # Her line hands it off in a run of her task session (sunna#117).
      assert {:started, ^act} = Loop.check(ctx.id)
      [%{run_id: run_id, key: key}] = Sunna.work_runs(ctx.id)
      :ok = Sunna.queue_hand_off(ctx.h, n, act, "go", ctx.me)
      assert :ok = Loop.activity_turn(ctx.id, run_id, ctx.h, n, act, 1)
      assert [] = Sunna.work_runs(ctx.id)

      assert {:ok, [her]} = post(ctx, n, ctx.wren_m, 7)
      assert her == ctx.her
      [{_, :ok}] = run_jobs(TaskPostWorker)
      assert [_letter] = to_session(ctx.id, key)
      assert [] = Sunna.work_runs(ctx.id)
    end

    test "his wake is a pushed notice on his bell, never counted; it leaves once he can no longer act",
         ctx do
      n = open(ctx, [[step(ctx.her)], [step(ctx.his, "review")]])

      # Not his to act on yet: no wake, no notice.
      assert {:ok, []} = post(ctx, n, Actor.new(:resident, ctx.id), 1)
      finish!(ctx, n, "#{n}.1")

      assert {:ok, [his]} = post(ctx, n, Actor.new(:resident, ctx.id), 2)
      assert his == ctx.his
      assert [{_, :ok}] = run_jobs(TaskPostWorker)

      assert [notice] = bell(ctx, "task_post")
      assert notice.counted == false
      assert notice.screen == "work"
      assert notice.about.task == n and notice.about.reply == 2

      # His review on the bell is the first group's, counted.
      assert [%{ref: ref, counted: true}] = bell(ctx, "activity")
      assert ref == "#{n}.2"

      :ok = Sunna.queue_decide(ctx.h, n, "#{n}.2", %{outcome: "approved", note: "ok"}, ctx.andrew)
      assert bell(ctx, "task_post") == []
    end
  end

  describe "a platform line (sunna#190)" do
    test "changes asked: the throwback step's holder once, the witness not; her step done again: the review once",
         ctx do
      n = open(ctx, [[step(ctx.her)], [step(ctx.his, "review", %{throwback: "1.1"})]])
      finish!(ctx, n, "#{n}.1")

      :ok =
        Sunna.queue_decide(
          ctx.h,
          n,
          "#{n}.2",
          %{outcome: "changes", note: "again", return_to: "#{n}.1"},
          ctx.andrew
        )

      assert_enqueued([worker: TaskSessionWorker, args: %{"step" => "decided"}], 5_000)
      run_jobs(TaskSessionWorker)

      assert [%{"recipient" => her, "kind" => "platform", "about" => about}] = post_jobs(n)
      assert her == ctx.her
      assert about["act"] == "#{n}.1"
      assert about["line"] =~ "asked for changes"

      # A repin while the review has returned changes tells nobody.
      :ok = TaskWakes.draft_changed(ctx.h, n, "lily:document/a.md", "p2")
      assert length(post_jobs(n)) == 1

      # Her step done again: the review, ready again, told once on the new pin.
      finish!(ctx, n, "#{n}.1")
      assert_enqueued([worker: TaskSessionWorker, args: %{"step" => "done"}], 5_000)
      run_jobs(TaskSessionWorker)

      assert [%{"about" => line}] = for(j <- post_jobs(n), j["recipient"] == ctx.his, do: j)
      assert line["act"] == "#{n}.2"
      assert line["line"] =~ "after your review asked for changes"
    end

    test "a repin while a review of the document is ready and undecided tells its reviewer once, naming the pin",
         ctx do
      doc = "lily:document/design.md"
      n = open(ctx, [[step(ctx.her)], [step(ctx.his, "review", %{artifact: doc})]])

      # In a later layer: nobody.
      :ok = TaskWakes.draft_changed(ctx.h, n, doc, "p1")
      assert post_jobs(n) == []

      finish!(ctx, n, "#{n}.1")
      :ok = TaskWakes.draft_changed(ctx.h, n, doc <> "@abc1234", "abc1234")
      :ok = TaskWakes.draft_changed(ctx.h, n, doc <> "@abc1234", "abc1234")

      assert [%{"recipient" => his, "about" => about}] = post_jobs(n)
      assert his == ctx.his
      assert about["line"] =~ "abc1234"
    end

    test "approved: the step its decision opens is told, the decider not", ctx do
      n = open(ctx, [[step(ctx.her)], [step(ctx.his, "review")], [step(ctx.wren_m)]])
      finish!(ctx, n, "#{n}.1")
      :ok = Sunna.queue_decide(ctx.h, n, "#{n}.2", %{outcome: "approved", note: "ok"}, ctx.andrew)
      assert_enqueued([worker: TaskSessionWorker, args: %{"step" => "decided"}], 5_000)
      run_jobs(TaskSessionWorker)

      assert [%{"recipient" => wren, "about" => about}] = post_jobs(n)
      assert wren == ctx.wren_m
      assert about["act"] == "#{n}.3"
      assert about["line"] =~ "approved"
    end

    test "approved and awaiting its merge: nobody told and off his count; the merge tells the review waiting on it",
         ctx do
      n =
        open(ctx, [
          [step(ctx.cc, "implement")],
          [
            step(ctx.his, "review", %{
              artifact: "github:pr/9",
              destination: "main",
              action: "merge",
              throwback: "1.1"
            })
          ],
          [step(ctx.wren_m, "review")]
        ])

      :ok = Sunna.queue_hand_off(ctx.h, n, "#{n}.1", "go", ctx.me)
      :ok = Sunna.queue_finish(ctx.h, n, "#{n}.1", %{result: "github:pr/9"}, ctx.me)

      :ok =
        Sunna.queue_decide(
          ctx.h,
          n,
          "#{n}.2",
          %{outcome: "approved", pin: "c3", note: "ok"},
          ctx.andrew
        )

      # Approved and awaiting its merge: nothing opened yet, and his review
      # is off his bell's count.
      assert_enqueued([worker: TaskSessionWorker, args: %{"step" => "decided"}], 5_000)
      run_jobs(TaskSessionWorker)
      assert post_jobs(n) == []
      refute Enum.any?(bell(ctx, "activity"), &(&1.ref == "#{n}.2"))

      :ok = Sunna.queue_settle_merge(ctx.h, n, "#{n}.2", "c3", Actor.platform())
      assert_enqueued([worker: TaskSessionWorker, args: %{"step" => "merged"}], 5_000)
      run_jobs(TaskSessionWorker)

      assert [%{"recipient" => wren, "about" => about}] = post_jobs(n)
      assert wren == ctx.wren_m
      assert about["line"] =~ "merged"
    end
  end

  describe "the witness's bell (brain#174)" do
    test "a later layer's reviews are absent until their layer opens, then counted once; his open question counted",
         ctx do
      n = open(ctx, [[step(ctx.her)], [step(ctx.his, "review"), step(ctx.his, "review")]])
      assert bell(ctx, "activity") == []

      # Her step done: his layer opens, both reviews counted, once each.
      finish!(ctx, n, "#{n}.1")
      refs = Enum.sort(for e <- bell(ctx, "activity"), do: e.ref)
      assert refs == ["#{n}.2", "#{n}.3"]
      assert Enum.all?(bell(ctx, "activity"), & &1.counted)

      # Her question to him, beside his review: counted with them.
      {:ok, q} =
        Sunna.queue_add_question(
          ctx.h,
          n,
          %{asks: "#{n}.2", answerer: ctx.his, decision: "Which way?", lean: "This way."},
          ctx.me
        )

      refs = Enum.sort(for e <- bell(ctx, "activity"), do: e.ref)
      assert refs == Enum.sort([q, "#{n}.2", "#{n}.3"])
    end

    test "a resident's first group holds her active step and her open question on one task as two",
         ctx do
      n = open(ctx, [[step(ctx.her)], [step(ctx.his, "review")]])

      {:ok, q} =
        Sunna.queue_add_question(
          ctx.h,
          n,
          %{asks: "#{n}.1", answerer: ctx.her, decision: "Which way?", lean: "This way."},
          ctx.andrew
        )

      assert {:started, _} = Loop.check(ctx.id)

      group =
        ctx.h
        |> Sunna.queue_activities(%{who: ctx.her, views: ["ready", "active"]})
        |> Sunna.queue_first_group()

      # The step among her activities, the question among her questions
      # (sunna#197): two, each once.
      assert Enum.map(group, & &1.act) == ["#{n}.1"]
      assert [%{citation: ^q}] = Sunna.queue_open_questions(ctx.h, ctx.her)
    end
  end
end

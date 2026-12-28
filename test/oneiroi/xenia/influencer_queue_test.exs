defmodule Oneiroi.Xenia.InfluencerQueueTest do
  @moduledoc """
  Influencer through the real queue (xenia#26 to #31; sunna/work#9, #10;
  sunna/queue#35, #40): the `influencer-day` starter defined by the
  ordinary template path, opened by hand and by a schedule, its pass
  started by her line or by the schedule with the plugin's one run order,
  its review closed on the ledger's record and its delivery settled. The
  ledger halves of these examples are influencer_test.exs's; each test
  here is the queue half, named by its number.
  """
  # Sync: the Substack fake and the fake clock are one for the whole node.
  use Oneiroi.DataCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Nisaba.Provider.Fake, as: Model
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Checkins.Steps
  alias Oneiroi.Sunna.Queue
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Queue.Templates
  alias Oneiroi.Sunna.Work.Loop
  alias Oneiroi.Sunna.Work.StepRuns
  alias Oneiroi.Xenia
  alias Oneiroi.Xenia.Presence
  alias Oneiroi.Xenia.Substack.Fake

  setup tags do
    Clock.Fake.put(tags[:at] || ~U[2026-12-10 06:00:00.000000Z])
    w = Fixtures.account!()
    a = Actor.new(:witness, w.id)
    :ok = Gaia.store_key(w.id, "sk-or-test", a)
    r = Fixtures.resident!(w)
    unless tags[:held], do: Fixtures.agreed!(r.id, w.id)
    {:ok, dir} = Oneiroi.SimaQian.repository_dir(r.id)
    on_exit(fn -> File.rm_rf!(dir) end)
    on_exit(&Fake.clear/0)
    script(r.id)
    {:ok, id: r.id, h: w.id, a: a, her: Actor.new(:resident, r.id, "fake/model")}
  end

  # Every turn's request comes back to the test, its words searchable.
  defp script(id) do
    pid = self()

    Model.script(
      fn request ->
        send(pid, {:prompt, id, inspect(request, limit: :infinity, printable_limit: :infinity)})
        {:ok, "Done for now."}
      end,
      for: id
    )
  end

  # ---- the household ----

  defp on!(c, accounts \\ ~w(a b c)) do
    Fake.put_profile(42, for(k <- accounts, do: account(k)))
    :ok = Xenia.set_presence(c.id, true, "allenstrut", c.a)
    {:ok, _} = Xenia.refresh_follows(c.id, c.a)
    :ok = Xenia.attest_presence(c.id, "subscription", "subscribed to the list", c.a)
    :ok = Xenia.attest_presence(c.id, "mask", "the mask is filled in", c.a)
  end

  defp account(key),
    do: %{
      key: key,
      name: String.upcase(key),
      host: "https://#{key}.substack.com",
      publication_id: 1,
      author_id: 1
    }

  # One new post an account, so a draw has something to read.
  defp items!(accounts \\ ~w(a b c), prefix \\ "p") do
    for {k, n} <- Enum.with_index(accounts, 1) do
      Fake.put_items(k, [
        %{
          key: "p-#{System.unique_integer([:positive])}",
          kind: "post",
          account: k,
          title: "T#{n}",
          url: "https://#{k}.substack.com/p/#{prefix}#{n}",
          at: DateTime.add(Clock.now(), -3600),
          likes: n,
          comments: 0,
          restacks: 0,
          excerpt: "x"
        }
      ])
    end
  end

  # Influencer enabled, the outreach project open and `influencer-day`
  # defined from its starter through the ordinary template path.
  defp enabled!(c) do
    :ok = Queue.restream_ensure(c.h)
    :ok = Queue.enable_plugin(c.h, "influencer", %{"resident" => "resident:" <> c.id}, nil, c.a)

    :ok =
      Sunna.queue_open_project(
        c.h,
        %{slug: "outreach", name: "Outreach", owner: "witness:" <> c.h},
        c.a
      )

    :ok = Sunna.queue_define_template(c.h, "influencer-day", %{from: "influencer-day"}, c.a)
  end

  defp by_hand!(c, slug, template \\ "influencer-day") do
    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        c.h,
        %{
          project: "outreach",
          slug: slug,
          title: "A day",
          outcome: "Presence for a day",
          template: template,
          roles: %{"resident" => "resident:" <> c.id}
        },
        c.a
      )

    n
  end

  # The tasks opened by hand, each its backlog entry open, in order.
  defp open_backlog!(c, tasks) do
    :ok = Sunna.queue_arrange(c.h, for(t <- tasks, do: %{"task" => t, "open" => true}), c.a)
  end

  defp schedule!(c) do
    {:ok, _} =
      Sunna.set_checkin(c.id, "community", "Community", "10:00", c.a,
        template: "influencer-day",
        project: "outreach"
      )
  end

  defp at(c, instant) do
    Clock.Fake.put(instant)
    :ok = Sunna.tick(c.id)
  end

  # Another resident of the house, who answers too.
  defp resident!(c, mode \\ :agreed) do
    r = Fixtures.resident!(%{id: c.h})
    unless mode == :held, do: Fixtures.agreed!(r.id, c.h)
    script(r.id)
    r.id
  end

  # ---- reads ----

  defp page(c, n), do: Sunna.queue_task(c.h, n)
  defp acts(c, n), do: List.flatten(page(c, n).layers)
  defp act(c, n, type), do: Enum.find(acts(c, n), &(key(&1) == type))
  defp key(a), do: a.plugin |> to_string() |> String.split("@") |> hd()
  defp status(c, n, type), do: act(c, n, type).status
  defp history(c, n), do: page(c, n).history

  defp outreach(c), do: Sunna.queue_tasks(c.h, project: "outreach")

  defp run_of(id, c, n, type), do: StepRuns.latest(id, c.h, act(c, n, type).act_id)

  defp perform(id, r, turn, extra \\ %{}),
    do:
      StepRuns.perform(
        Map.merge(%{"step_run" => id, "run_id" => r.run_id, "turn" => turn}, extra)
      )

  # The pass's run before its first turn, its turn, what she stages in it
  # (`stage` items, read first), then the turn's end.
  defp pass!(c, n, stage \\ 0) do
    r = run_of(c.id, c, n, "influencer.pass")
    assert r.state == "claimed"
    :ok = perform(c.id, r, 1)

    case Presence.pass_of_task(c.id, n) do
      nil -> :ok
      pass -> stage!(c, pass, stage)
    end

    case run_of(c.id, c, n, "influencer.pass") do
      %{state: "running"} = r -> :ok = perform(c.id, r, "after", %{"k" => 1})
      _closed -> :ok
    end
  end

  defp stage!(c, pass, k) do
    for item <-
          pass
          |> then(&Presence.with_reads(c.id, &1).reads)
          |> Enum.sort_by(& &1.item)
          |> Enum.take(k) do
      {:ok, _} = Xenia.presence_read(c.id, pass.number, item.item, c.her)

      {:ok, number} =
        Xenia.stage_interaction(c.id, %{pass: pass.number, item: item.item, kind: "like"}, c.her)

      number
    end
  end

  # The platform's own runs of the task's influencer steps, through.
  defp platform!(c, n, type) do
    case run_of(c.h, c, n, type) do
      %{state: "claimed"} = r -> :ok = perform(c.h, r, 1)
      _none -> :ok
    end
  end

  defp tick!(c), do: :ok = StepRuns.tick(c.id)

  defp prompt!(id) do
    assert_received {:prompt, ^id, words}
    words
  end

  defp interactions(c, n),
    do: for(%{interaction: i} <- Xenia.presence_interactions(c.id, nil), i.pass == n, do: i)

  # ---- the examples ----

  defp whats(c, n), do: Enum.map(history(c, n), &{&1.what, &1.act_id})

  test "A12 (queue): an empty pass finishes; the delivery and then the review are skipped in one platform act naming the pass, never approved",
       c do
    on!(c)
    items!()
    enabled!(c)
    n = by_hand!(c, "empty")
    assert {:started, _} = Loop.check(c.id)
    pass!(c, n, 0)
    pass = Presence.pass_of_task(c.id, n)
    assert status(c, n, "influencer.pass") == "done"
    assert act(c, n, "influencer.pass").note =~ "pass #{pass.number} (#{pass.day}) staged nothing"
    tick!(c)

    review = act(c, n, "influencer.review")
    delivery = act(c, n, "influencer.deliver")
    assert {review.status, delivery.status} == {"skipped", "skipped"}
    assert delivery.note =~ "Pass #{pass.number} staged nothing"
    assert review.note =~ "Pass #{pass.number} staged nothing"
    assert is_nil(review.approved_pin) and is_nil(review.decision)

    # The delivery first, then the review, one after the other, the
    # platform's; nothing approved and no gate changed.
    skips = Enum.drop_while(whats(c, n), &(&1 != {"skipped", delivery.act_id}))
    assert [{"skipped", _}, {"skipped", r} | _] = skips
    assert r == review.act_id
    refute Enum.any?(history(c, n), &(&1.what in ["approved", "gate added", "gate dropped"]))
    assert page(c, n).task.status == "complete"
  end

  test "A50 (queue): presence off, the scheduled day and the same task by hand alike: the pass finishes saying so, the rest skipped, no draw, no turn",
       c do
    on!(c)
    enabled!(c)
    schedule!(c)
    :ok = Xenia.set_presence(c.id, false, "allenstrut", c.a)

    at(c, ~U[2026-12-10 10:00:00.000000Z])
    assert [%{number: n}] = outreach(c)
    by = by_hand!(c, "by-hand")
    assert {:started, _} = Loop.check(c.id)

    for t <- [n, by] do
      pass!(c, t)
      tick!(c)
      assert act(c, t, "influencer.pass").note =~ "Presence is off: no pass drawn, and no turn."
      assert status(c, t, "influencer.deliver") == "skipped"
      assert status(c, t, "influencer.review") == "skipped"
      assert is_nil(Presence.pass_of_task(c.id, t))
      refute Enum.any?(history(c, t), &(&1.what in ["approved", "failed"]))
    end

    refute_received {:prompt, _, _}
  end

  @tag held: true
  test "A50 (queue): held at 10:00 and released at 14:00, her pass waits and runs at 14:00",
       c do
    on!(c)
    items!()
    enabled!(c)
    schedule!(c)
    at(c, ~U[2026-12-10 10:00:00.000000Z])
    assert [%{number: n}] = outreach(c)
    assert is_nil(run_of(c.id, c, n, "influencer.pass"))
    assert status(c, n, "influencer.pass") == "pending"

    Fixtures.agreed!(c.id, c.h)
    at(c, ~U[2026-12-10 14:00:00.000000Z])
    pass!(c, n, 1)
    assert status(c, n, "influencer.pass") == "done"
    assert Presence.pass_of_task(c.id, n).drawn_at == ~U[2026-12-10 14:00:00.000000Z]
  end

  @tag held: true
  test "A50 (queue): held all day, the task expires at the next claim, its history saying the pass never ran because she was held",
       c do
    on!(c)
    enabled!(c)
    schedule!(c)
    at(c, ~U[2026-12-10 10:00:00.000000Z])
    assert [%{number: n}] = outreach(c)
    at(c, ~U[2026-12-11 10:00:00.000000Z])

    assert page(c, n).task.status == "dropped"
    drop = Enum.find(history(c, n), &(&1.what == "dropped"))
    assert drop.note =~ "\"The day's pass\" never ran: its holder was held"
    assert is_nil(Presence.pass_of_task(c.id, n))
  end

  test "A59 (queue): a task opened by hand at 14:00 takes a backlog place; her line starts its pass, which finishes empty naming the pass drawn, and nothing goes twice",
       c do
    on!(c)
    items!()
    enabled!(c)
    schedule!(c)
    at(c, ~U[2026-12-10 10:00:00.000000Z])
    assert [%{number: first}] = outreach(c)
    pass!(c, first, 1)
    drawn = Presence.pass_of_task(c.id, first)

    Clock.Fake.put(~U[2026-12-10 14:00:00.000000Z])
    # A schedule's task never enters triage (sunna/queue#6).
    assert is_nil(page(c, first).task.triage)
    n = by_hand!(c, "second")
    assert Queue.backlog_place?(page(c, n).task)
    assert {:started, _} = Loop.check(c.id)
    pass!(c, n)
    tick!(c)

    assert act(c, n, "influencer.pass").note =~
             "Pass #{drawn.number} was drawn today (2026-12-10) for task ##{first}"

    assert status(c, n, "influencer.deliver") == "skipped"
    assert status(c, n, "influencer.review") == "skipped"
    assert act(c, n, "influencer.review").note =~ "names no pass"
    assert page(c, n).task.status == "complete"
    assert is_nil(Presence.pass_of_task(c.id, n))
    assert length(Xenia.presence_passes(c.id, 10)) == 1
  end

  test "T150 (sunna/queue#6, #35): filed by hand by a resident, an influencer day opens in triage, and nothing of it is skipped or started until it is accepted",
       c do
    on!(c)
    items!()
    enabled!(c)

    {:ok, n} =
      Sunna.queue_open_task(
        c.h,
        %{
          project: "outreach",
          slug: "filed",
          title: "A day",
          outcome: "Presence for a day",
          template: "influencer-day",
          roles: %{"resident" => "resident:" <> c.id}
        },
        c.her
      )

    assert page(c, n).task.triage == "open"
    pass = act(c, n, "influencer.pass").act_id

    tick!(c)
    :ok = StepRuns.advance(c.h, n)
    :ok = Sunna.start_step(c.h, n, pass)
    assert :not_started = StepRuns.start_from_line(c.h, n, pass)

    for type <- ~w(influencer.pass influencer.review influencer.deliver) do
      assert status(c, n, type) == "pending", type
      assert is_nil(run_of(c.id, c, n, type)), type
      assert is_nil(run_of(c.h, c, n, type)), type
    end

    # Accepted, it is the line's like any task by hand.
    {:ok, _} = Sunna.queue_triage_accept_standing(c.h, n, "accepted for the test")
    assert Queue.backlog_place?(page(c, n).task)
    open_backlog!(c, [n])
    assert {:started, _} = Loop.check(c.id)
    assert %{state: "claimed"} = run_of(c.id, c, n, "influencer.pass")
  end

  defp gate_b!(c, b) do
    :ok =
      Sunna.queue_template_gate(
        c.h,
        "influencer-day",
        %{
          change: "add",
          guards: "3.1",
          spec: %{assignee: "resident:" <> b},
          note: "B reads the day"
        },
        c.a
      )
  end

  test "A60 (queue): a review B holds, added by the gate act, is started by the schedule outside her line's caps with the ordinary review guidance; her decision ends it",
       c do
    b = resident!(c)
    on!(c)
    items!()
    enabled!(c)
    gate_b!(c, b)
    schedule!(c)
    configure(%{{:sunna, :work_runs_a_day} => 0})

    # Her line takes nothing today: a draft of hers in the backlog waits.
    {:ok, own} =
      Oneiroi.Fixtures.queue_open_task(
        c.h,
        %{
          project: "outreach",
          slug: "b-draft",
          title: "Her own",
          outcome: "A draft",
          layers: [[%{name: "Draft", type: "draft", assignee: "resident:" <> b, artifact: "x"}]]
        },
        c.a
      )

    _ = Loop.check(b)
    assert [%{status: "pending"}] = acts(c, own)

    at(c, ~U[2026-12-10 10:00:00.000000Z])
    assert [%{number: n} | _] = Enum.filter(outreach(c), &(&1.template == "influencer-day"))
    pass!(c, n, 1)
    tick!(c)
    platform!(c, n, "influencer.review")
    [one] = interactions(c, Presence.pass_of_task(c.id, n).number)
    :ok = Xenia.decide_interaction(c.id, one.number, "approve", nil, c.a)
    assert status(c, n, "influencer.review") == "done"

    tick!(c)
    bs = Enum.find(acts(c, n), &(&1.assignee == "resident:" <> b))
    r = StepRuns.latest(b, c.h, bs.act_id)
    assert %{state: "claimed", plugin: "queue.review@1"} = r
    assert bs.status == "active"
    :ok = perform(b, r, 1)
    words = prompt!(b)
    # The ordinary review guidance, on the day the pass wrote.
    assert words =~ "folder/work/influencer/task-#{n}/"

    # The template holds it from his gate act alone: defined from the
    # starter without it, then the gate act's definition.
    assert %{version: 2, layers: %{"layers" => [_, _, [added], _]}} =
             Reads.template(c.h, "influencer-day")

    assert added["assignee"] == "resident:" <> b
    refute Enum.any?(history(c, n), &(&1.what == "gate added"))

    :ok =
      Sunna.queue_decide(
        c.h,
        n,
        bs.act_id,
        %{outcome: "approved", pin: "b-read", note: "fine"},
        Actor.new(:resident, b)
      )

    assert Enum.find(acts(c, n), &(&1.act_id == bs.act_id)).status == "done"
    tick!(c)
    platform!(c, n, "influencer.deliver")
    Clock.Fake.put(DateTime.add(Clock.now(), 360 * 60 + 1))
    hands = Actor.new(:hands, "reader")
    :ok = Xenia.claim_interaction(c.id, one.number, "t1", hands)
    :ok = Xenia.interaction_sent(c.id, one.number, nil, "t1", hands)
    assert status(c, n, "influencer.deliver") == "done"
    assert page(c, n).task.status == "complete"
  end

  test "A63 (queue): opened by hand on Friday, started Saturday, it draws Saturday's day; a failed run resumes it on Sunday; runs cut before the draw draw Sunday's",
       c do
    on!(c)
    items!()
    enabled!(c)
    Clock.Fake.put(~U[2026-12-11 12:00:00.000000Z])
    n = by_hand!(c, "friday")
    Clock.Fake.put(~U[2026-12-12 09:00:00.000000Z])
    assert {:started, _} = Loop.check(c.id)
    r = run_of(c.id, c, n, "influencer.pass")
    :ok = perform(c.id, r, 1)
    pass = Presence.pass_of_task(c.id, n)
    assert pass.day == "2026-12-12"

    assert Oneiroi.SimaQian.repo_text({:resident, c.id}, "work/influencer/task-#{n}/state.md") =~
             "day: 2026-12-12"

    # The run fails after the draw; he retries on Sunday: Saturday's pass.
    :ok = perform(c.id, r, "after", %{"k" => 1, "failure" => "the model fell over"})
    assert status(c, n, "influencer.pass") == "failed"
    Clock.Fake.put(~U[2026-12-13 09:00:00.000000Z])
    :ok = Sunna.queue_reopen(c.h, n, act(c, n, "influencer.pass").act_id, "again", c.a)
    assert {:started, _} = Loop.check(c.id)
    :ok = perform(c.id, run_of(c.id, c, n, "influencer.pass"), 1)
    assert Presence.pass_of_task(c.id, n).number == pass.number
    assert run_of(c.id, c, n, "influencer.pass").opened["day"] == "2026-12-12"
    # Its turn ends, so its run frees her one place (sunna/work#9).
    :ok = perform(c.id, run_of(c.id, c, n, "influencer.pass"), "after", %{"k" => 1})

    # Another task whose every run was cut before the draw draws Sunday's.
    Clock.Fake.put(~U[2026-12-12 09:00:00.000000Z])
    m = by_hand!(c, "cut")
    open_backlog!(c, [n, m])
    assert {:started, _} = Loop.check(c.id)

    :ok =
      StepRuns.cut(Map.put(run_of(c.id, c, m, "influencer.pass"), :id, c.id), "cut for the test")

    Clock.Fake.put(~U[2026-12-14 09:00:00.000000Z])
    items!(~w(a b c), "q")
    assert {:started, _} = Loop.check(c.id)
    :ok = perform(c.id, run_of(c.id, c, m, "influencer.pass"), 1)
    assert Presence.pass_of_task(c.id, m).day == "2026-12-14"
  end

  test "A69 (queue): an empty draw with B's review on the day: the delivery and influencer.review skipped in one act, B's review opens with the empty finish and the folder, and the task waits for her",
       c do
    b = resident!(c)
    on!(c)
    enabled!(c)
    gate_b!(c, b)
    schedule!(c)
    at(c, ~U[2026-12-10 10:00:00.000000Z])
    assert [%{number: n}] = outreach(c)
    pass!(c, n)
    tick!(c)

    pass_note = act(c, n, "influencer.pass").note
    assert pass_note =~ "staged nothing"
    assert status(c, n, "influencer.deliver") == "skipped"
    assert status(c, n, "influencer.review") == "skipped"

    bs = Enum.find(acts(c, n), &(&1.assignee == "resident:" <> b))
    assert bs.status == "active"
    r = StepRuns.latest(b, c.h, bs.act_id)
    :ok = perform(b, r, 1)
    words = prompt!(b)
    assert words =~ "staged nothing"
    assert words =~ "folder/work/influencer/task-#{n}/"
    assert page(c, n).task.status == "open"

    # Not decided by the next claim: the task expires, her review never decided.
    at(c, ~U[2026-12-11 10:00:00.000000Z])
    assert page(c, n).task.status == "dropped"
    assert Enum.find(acts(c, n), &(&1.act_id == bs.act_id)).status == "active"
    refute Enum.any?(history(c, n), &(&1.what == "approved"))
  end

  test "A69 (queue): she approves B's review, and only then is the empty day complete", c do
    b = resident!(c)
    on!(c)
    enabled!(c)
    gate_b!(c, b)
    schedule!(c)
    at(c, ~U[2026-12-10 10:00:00.000000Z])
    assert [%{number: n}] = outreach(c)
    pass!(c, n)
    tick!(c)
    bs = Enum.find(acts(c, n), &(&1.assignee == "resident:" <> b))
    assert page(c, n).task.status == "open"

    :ok =
      Sunna.queue_decide(
        c.h,
        n,
        bs.act_id,
        %{outcome: "approved", pin: "b-read", note: "nothing there"},
        Actor.new(:resident, b)
      )

    assert page(c, n).task.status == "complete"
  end

  test "A70 (queue): the pass skipped by hand before it runs: no state file, the delivery and influencer.review skipped, B's prompt has his note and no folder",
       c do
    b = resident!(c)
    on!(c)
    items!()
    enabled!(c)
    gate_b!(c, b)
    schedule!(c)
    at(c, ~U[2026-12-10 10:00:00.000000Z])
    assert [%{number: n}] = outreach(c)
    pa = act(c, n, "influencer.pass")
    :ok = Sunna.queue_skip(c.h, n, pa.act_id, "not today", c.a)
    # Its claimed run, queued before the skip, is cut, never begun.
    :ok = perform(c.id, run_of(c.id, c, n, "influencer.pass"), 1)
    assert run_of(c.id, c, n, "influencer.pass").state == "cut"
    assert is_nil(Presence.pass_of_task(c.id, n))
    tick!(c)

    assert status(c, n, "influencer.deliver") == "skipped"
    assert status(c, n, "influencer.review") == "skipped"
    assert act(c, n, "influencer.review").note =~ "names no pass"

    refute Oneiroi.SimaQian.repo_text({:resident, c.id}, "work/influencer/task-#{n}/state.md")

    bs = Enum.find(acts(c, n), &(&1.assignee == "resident:" <> b))
    r = StepRuns.latest(b, c.h, bs.act_id)
    :ok = perform(b, r, 1)
    words = prompt!(b)
    assert words =~ "not today"
    assert StepRuns.latest(b, c.h, bs.act_id).state == "running"
  end

  @tag :a70_held
  test "A70 (queue): with B held, her review waits", c do
    b = resident!(c, :held)
    on!(c)
    enabled!(c)
    gate_b!(c, b)
    schedule!(c)
    at(c, ~U[2026-12-10 10:00:00.000000Z])
    assert [%{number: n}] = outreach(c)
    :ok = Sunna.queue_skip(c.h, n, act(c, n, "influencer.pass").act_id, "not today", c.a)
    tick!(c)
    bs = Enum.find(acts(c, n), &(&1.assignee == "resident:" <> b))
    assert bs.view == "ready" and bs.status == "pending"
    assert is_nil(StepRuns.latest(b, c.h, bs.act_id))
  end

  test "A72 (queue): opened by the schedule, by hand, and from his template with a draft in front, the pass gets the same guidance, ledger calls and close",
       c do
    on!(c)
    enabled!(c)
    [first | _] = Templates.starters()["influencer-day"].layers

    :ok =
      Sunna.queue_define_template(
        c.h,
        "drafted-day",
        %{
          title: "A drafted day",
          layers:
            [[%{name: "Draft", type: "draft", role: "resident", artifact: "notes"}]] ++
              Templates.starters()["influencer-day"].layers
        },
        c.a
      )

    assert first

    schedule!(c)
    items!()
    at(c, ~U[2026-12-10 10:00:00.000000Z])
    assert [%{number: scheduled}] = outreach(c)
    pass!(c, scheduled, 1)

    Clock.Fake.put(~U[2026-12-11 10:00:00.000000Z])
    items!(~w(a b c), "h")
    hand = by_hand!(c, "hand")
    # Yesterday's scheduled task expires at today's claim; this one is the line's.
    assert {:started, _} = Loop.check(c.id)
    pass!(c, hand, 1)

    Clock.Fake.put(~U[2026-12-12 10:00:00.000000Z])
    items!(~w(a b c), "d")
    drafted = by_hand!(c, "drafted", "drafted-day")
    open_backlog!(c, [hand, drafted])
    d = Enum.find(acts(c, drafted), &(&1.type == "draft"))
    :ok = Sunna.queue_finish(c.h, drafted, d.act_id, %{note: "drafted", result: "notes"}, c.her)
    assert {:started, _} = Loop.check(c.id)
    pass!(c, drafted, 1)

    runs = for t <- [scheduled, hand, drafted], do: run_of(c.id, c, t, "influencer.pass")
    assert runs |> Enum.map(& &1.plugin) |> Enum.uniq() == ["influencer.pass@1"]
    assert runs |> Enum.map(& &1.rendered["hash"]) |> Enum.uniq() |> length() == 1

    assert Enum.all?(
             runs,
             &(&1.state == "completed" and Map.keys(&1.opened) |> Enum.sort() == ["day", "pass"])
           )

    for t <- [scheduled, hand, drafted] do
      a = act(c, t, "influencer.pass")
      assert a.status == "done"
      assert a.note =~ ~r/^pass \d+ \(2026-12-1\d\) staged 1: #\d+ like on /
      text = Oneiroi.SimaQian.repo_text({:resident, c.id}, "work/influencer/task-#{t}/state.md")
      refute text =~ "schedule"
      refute text =~ "hand"
      assert %{task: ^t} = Presence.pass_of_task(c.id, t)
    end
  end

  test "A81 (queue): a check-in opened by hand takes a backlog place; her line starts it in her main chat, the note leaves the time out, and her 21:00 one still comes",
       c do
    {:ok, _} = Sunna.set_checkin(c.id, "evening", "Evening", "21:00", c.a)
    :ok = Queue.restream_ensure(c.h)
    at(c, ~U[2026-12-10 06:00:00.000000Z])

    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        c.h,
        %{
          project: "check-ins",
          slug: "call",
          title: "After the call",
          outcome: "Asked how the call went",
          template: "resident-checkin",
          roles: %{"resident" => "resident:" <> c.id}
        },
        c.a
      )

    Clock.Fake.put(~U[2026-12-10 14:00:00.000000Z])
    assert Queue.backlog_place?(page(c, n).task)
    assert {:started, _} = Loop.check(c.id)
    [a] = acts(c, n)
    assert a.status == "active"
    r = Steps.work(c.id).checkin_runs |> Map.values() |> Enum.find(&(&1.task == n))
    :ok = Steps.perform(%{"checkin_step" => r.id, "run_id" => r.run_id})
    words = prompt!(c.id)
    refute words =~ "14:00"

    at(c, ~U[2026-12-10 21:00:00.000000Z])
    assert Enum.any?(Sunna.queue_tasks(c.h), &(&1.checkin && &1.checkin["key"] == "evening"))
  end

  test "A17 (queue): influencer's review dropped, the delivery taken; a gate added in front of it restores influencer.review, returns the delivery to waiting, ends the drop, claims nothing, and its finish names the restored review's approved pin",
       c do
    on!(c)
    items!()
    enabled!(c)
    n = by_hand!(c, "regated")
    assert {:started, _} = Loop.check(c.id)
    pass!(c, n, 1)
    review = act(c, n, "influencer.review")

    :ok =
      Sunna.queue_change_gate(
        c.h,
        n,
        %{change: "drop", review: review.act_id, note: "trusted"},
        c.a
      )

    tick!(c)
    platform!(c, n, "influencer.deliver")
    delivery = act(c, n, "influencer.deliver")
    assert delivery.status == "active"
    [one] = interactions(c, Presence.pass_of_task(c.id, n).number)
    :ok = Xenia.decide_interaction(c.id, one.number, "approve", nil, c.a)
    Clock.Fake.put(DateTime.add(Clock.now(), 360 * 60 + 1))
    assert Enum.map(Xenia.presence_due(c.id, nil), & &1.number) == [one.number]

    :ok =
      Sunna.queue_change_gate(
        c.h,
        n,
        %{
          change: "add",
          guards: delivery.act_id,
          spec: %{assignee: "witness:" <> c.h},
          note: "after all"
        },
        c.a
      )

    assert status(c, n, "influencer.deliver") == "pending"
    assert Enum.any?(history(c, n), &(&1.what == "gate added" and &1.outcome == "#{n}/drop1"))

    assert Enum.any?(
             history(c, n),
             &(&1.what == "returned to waiting" and &1.act_id == delivery.act_id)
           )

    hands = Actor.new(:hands, "reader")
    assert Xenia.presence_due(c.id, nil) == []

    assert {:error, %{kind: :xenia_presence_delivery_closed}} =
             Xenia.claim_interaction(c.id, one.number, "t1", hands)

    # Its guard restored (xenia#29): an influencer.review, never a plain
    # queue.review; the day's decisions already closed, it closes at once.
    added = act(c, n, "influencer.review")
    refute added.act_id == review.act_id
    refute Enum.any?(acts(c, n), &(key(&1) == "queue.review"))
    tick!(c)
    platform!(c, n, "influencer.review")
    assert status(c, n, "influencer.review") == "done"

    tick!(c)
    platform!(c, n, "influencer.deliver")
    assert status(c, n, "influencer.deliver") == "active"
    :ok = Xenia.claim_interaction(c.id, one.number, "t1", hands)
    :ok = Xenia.interaction_sent(c.id, one.number, nil, "t1", hands)
    assert status(c, n, "influencer.deliver") == "done"

    done = Enum.find(history(c, n), &(&1.what == "done" and &1.act_id == delivery.act_id))
    assert done.pin == act(c, n, "influencer.review").approved_pin
    assert done.pin == "presence:#{c.id}/pass-1"
  end

  test "B9a (queue): another review between influencer.review and the delivery guards nothing; a drop of influencer.review still names the delivery, and adding it back restores it, the delivery waiting for his decisions and finishing on its pin",
       c do
    on!(c)
    items!()
    enabled!(c)
    n = by_hand!(c, "between")
    assert {:started, _} = Loop.check(c.id)
    pass!(c, n, 1)
    review = act(c, n, "influencer.review")
    delivery = act(c, n, "influencer.deliver")

    :ok =
      Sunna.queue_change_gate(
        c.h,
        n,
        %{
          change: "add",
          guards: delivery.act_id,
          spec: %{assignee: "witness:" <> c.h},
          note: "a second read"
        },
        c.a
      )

    # His influencer.review stands: the added one is a plain review, and
    # guards nothing there.
    other = act(c, n, "queue.review")
    sheet = Sunna.queue_gate_sheet(c.h, n, c.a)
    assert Enum.find(sheet.reviews, &(&1.id == review.act_id)).guards == [delivery.act_id]
    assert Enum.find(sheet.reviews, &(&1.id == other.act_id)).guards == []

    :ok =
      Sunna.queue_change_gate(
        c.h,
        n,
        %{change: "drop", review: review.act_id, note: "trusted"},
        c.a
      )

    assert [%{gated: [gated], ended: nil}] = Sunna.queue_gate_sheet(c.h, n, c.a).dropped
    assert gated == delivery.act_id

    :ok =
      Sunna.queue_change_gate(
        c.h,
        n,
        %{
          change: "add",
          guards: delivery.act_id,
          spec: %{assignee: "witness:" <> c.h},
          note: "after all"
        },
        c.a
      )

    restored = act(c, n, "influencer.review")
    refute restored.act_id == review.act_id
    assert [%{ended: %{}}] = Sunna.queue_gate_sheet(c.h, n, c.a).dropped
    assert Enum.any?(history(c, n), &(&1.what == "gate added" and &1.outcome == "#{n}/drop1"))

    # The other review approved by hand: the delivery still waits for his
    # decisions, on the restored review.
    :ok =
      Sunna.queue_decide(
        c.h,
        n,
        other.act_id,
        %{outcome: "approved", pin: "his-read", note: "go"},
        c.a
      )

    tick!(c)
    platform!(c, n, "influencer.review")
    assert status(c, n, "influencer.review") == "active"
    assert status(c, n, "influencer.deliver") == "pending"

    assert {:error, _} =
             Sunna.queue_decide(
               c.h,
               n,
               restored.act_id,
               %{outcome: "approved", pin: "his-read", note: "by hand"},
               c.a
             )

    [one] = interactions(c, Presence.pass_of_task(c.id, n).number)
    :ok = Xenia.decide_interaction(c.id, one.number, "approve", nil, c.a)
    assert status(c, n, "influencer.review") == "done"
    tick!(c)
    platform!(c, n, "influencer.deliver")
    assert status(c, n, "influencer.deliver") == "active"
    Clock.Fake.put(DateTime.add(Clock.now(), 360 * 60 + 1))
    hands = Actor.new(:hands, "reader")
    :ok = Xenia.claim_interaction(c.id, one.number, "t1", hands)
    :ok = Xenia.interaction_sent(c.id, one.number, nil, "t1", hands)
    assert status(c, n, "influencer.deliver") == "done"

    done = Enum.find(history(c, n), &(&1.what == "done" and &1.act_id == delivery.act_id))
    assert done.pin == "presence:#{c.id}/pass-1"
    refute done.pin == "his-read"
  end

  test "B9a (queue): a review added between influencer.review and the delivery, approved by hand, never stands in for his decisions: the delivery finishes on influencer.review's pin",
       c do
    on!(c)
    items!()
    enabled!(c)
    n = by_hand!(c, "second-read")
    assert {:started, _} = Loop.check(c.id)
    pass!(c, n, 1)
    delivery = act(c, n, "influencer.deliver")

    :ok =
      Sunna.queue_change_gate(
        c.h,
        n,
        %{
          change: "add",
          guards: delivery.act_id,
          spec: %{assignee: "witness:" <> c.h},
          note: "a second read"
        },
        c.a
      )

    other = act(c, n, "queue.review")
    tick!(c)
    platform!(c, n, "influencer.review")
    [one] = interactions(c, Presence.pass_of_task(c.id, n).number)
    :ok = Xenia.decide_interaction(c.id, one.number, "approve", nil, c.a)
    assert status(c, n, "influencer.review") == "done"

    :ok =
      Sunna.queue_decide(
        c.h,
        n,
        other.act_id,
        %{outcome: "approved", pin: "his-read", note: "go"},
        c.a
      )

    tick!(c)
    platform!(c, n, "influencer.deliver")
    assert status(c, n, "influencer.deliver") == "active"
    Clock.Fake.put(DateTime.add(Clock.now(), 360 * 60 + 1))
    hands = Actor.new(:hands, "reader")
    :ok = Xenia.claim_interaction(c.id, one.number, "t1", hands)
    :ok = Xenia.interaction_sent(c.id, one.number, nil, "t1", hands)
    assert status(c, n, "influencer.deliver") == "done"

    done = Enum.find(history(c, n), &(&1.what == "done" and &1.act_id == delivery.act_id))
    assert done.pin == act(c, n, "influencer.review").approved_pin
  end

  # ---- B12: a refused close changes nothing ----

  test "B12 (queue): another resident's drop or archive is refused before the day is settled: the ledger, its runs and the task unchanged; the witness's drop still settles first",
       c do
    b = resident!(c)
    on!(c)
    items!()
    enabled!(c)
    n = by_hand!(c, "refused")
    assert {:started, _} = Loop.check(c.id)
    pass!(c, n, 1)
    pass = Presence.pass_of_task(c.id, n)
    staged = interactions(c, pass.number)
    assert [_] = staged
    them = Actor.new(:resident, b, "fake/model")

    seen = fn ->
      {page(c, n).task.status, Enum.map(acts(c, n), &{&1.act_id, &1.status}),
       run_of(c.h, c, n, "influencer.review"), run_of(c.h, c, n, "influencer.deliver"),
       Presence.pass(c.id, pass.number).settled_at, interactions(c, pass.number)}
    end

    before = seen.()
    assert elem(before, 4) == nil

    assert {:error, %{kind: :sunna_queue_not_yours}} =
             Sunna.queue_drop(c.h, n, "not mine to drop", them)

    assert seen.() == before

    assert {:error, %{kind: :sunna_queue_not_yours}} =
             Sunna.queue_archive(c.h, n, "not mine to archive", them)

    assert seen.() == before

    assert {:error, %{kind: :sunna_queue_not_yours}} =
             Sunna.drop_settled(c.h, n, them, "not mine to drop")

    assert seen.() == before

    :ok = Sunna.queue_drop(c.h, n, "done with the day", c.a)
    assert page(c, n).task.status == "dropped"
    refute is_nil(Presence.pass(c.id, pass.number).settled_at)
  end

  # ---- sunna/work#9: a plugin step her line starts counts as any ----

  test "work#9: her line's start of a backlog task's plugin step counts against her places, her household's and the day's runs",
       c do
    on!(c)
    items!()
    enabled!(c)
    n = by_hand!(c, "counted")
    second = by_hand!(c, "second")
    open_backlog!(c, [n, second])
    assert {:started, _} = Loop.check(c.id)
    assert %{state: "claimed"} = run_of(c.id, c, n, "influencer.pass")

    assert Loop.line(c.id).runs_today == 1
    assert Loop.household_parallel(c.h).household_live == 1

    # Her one place is taken by the pass: the second waits.
    refute match?({:started, _}, Loop.check(c.id))
    assert is_nil(run_of(c.id, c, second, "influencer.pass"))

    # Its run ended, the place is free again; the day's run stays spent.
    pass!(c, n, 0)
    assert Loop.household_parallel(c.h).household_live == 0
    assert Loop.line(c.id).runs_today == 1
    assert {:started, _} = Loop.check(c.id)
    assert Loop.line(c.id).runs_today == 2
  end

  test "work#9: a scheduled task's plugin step runs outside her line's places, her household's and the day's runs",
       c do
    on!(c)
    items!()
    enabled!(c)
    schedule!(c)
    at(c, ~U[2026-12-10 10:00:00.000000Z])
    assert [%{number: n}] = outreach(c)
    assert %{state: "claimed"} = run_of(c.id, c, n, "influencer.pass")

    assert Loop.line(c.id).runs_today == 0
    assert Loop.household_parallel(c.h).household_live == 0
  end
end

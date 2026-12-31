defmodule Oneiroi.Sunna.PluginsCheckinsTest do
  @moduledoc """
  A schedule names a task template (sunna/checkins#3 to #11): the
  activity plugins' examples this part owns (sunna/queue#41's A35, A36,
  A51, A53, A54's reopen half, A56, A58 and A77 to A89, A79 being
  checkins_test.exs's thirty-six), and the night chain (#10).
  """
  # The schedule's clock is the fake clock, global to the node.
  use Oneiroi.DataCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  alias Commanded.Aggregates.Aggregate
  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Seshat.Sheet.Checkins, as: HouseCheckins
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Checkins.Claims
  alias Oneiroi.Sunna.Checkins.Steps
  alias Oneiroi.Sunna.Commands.ChangeCheckinRun
  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Commands.ScheduleRouter
  alias Oneiroi.Sunna.Commands.WorkRouter
  alias Oneiroi.Sunna.FreeTime.FreeTimes
  alias Oneiroi.Sunna.Queue
  alias Oneiroi.Sunna.Schedules.Service, as: ScheduleService
  alias Oneiroi.Sunna.Work.Loop
  alias Oneiroi.Sunna.Work.StepRuns
  alias Oneiroi.Test.RunsPlugin

  setup do
    Clock.Fake.put(~U[2026-12-10 06:00:00.000000Z])
    w = Fixtures.account!()
    a = Actor.new(:witness, w.id)
    :ok = Gaia.store_key(w.id, "sk-or-test", a)
    r = Fixtures.resident!(w)
    Fixtures.agreed!(r.id, w.id)
    Fake.reply("Good morning.", for: r.id)
    {:ok, _} = Sunna.set_checkin(r.id, "morning", "Morning", "07:00", a)
    {:ok, id: r.id, h: w.id, a: a}
  end

  defp at(c, instant) do
    Clock.Fake.put(instant)
    :ok = Sunna.tick(c.id)
  end

  defp house_at(c, instant) do
    Clock.Fake.put(instant)
    :ok = Oneiroi.Seshat.tick_house_checkins(c.h)
  end

  defp tasks(c, project \\ "check-ins"), do: Sunna.queue_tasks(c.h, project: project)
  defp occurrences(c), do: Sunna.checkin_occurrences(:resident, c.id)

  defp runs(id), do: Steps.work(id).checkin_runs |> Map.values()
  defp run(id), do: id |> runs() |> Enum.max_by(&{&1.task, &1.number})
  defp perform(id), do: Steps.perform(%{"checkin_step" => id, "run_id" => run(id).run_id})
  defp perform_run(r), do: Steps.perform(%{"checkin_step" => r.id, "run_id" => r.run_id})
  defp start(r), do: Sunna.checkin_start(r.id, r.run_id, "turn-#{r.number}")
  defp finish(r, result), do: Sunna.checkin_end(r.id, r.run_id, "turn-#{r.number}", result)

  defp fail(id) do
    r = run(id)
    :ok = start(r)
    :ok = finish(r, {:error, :provider})
    r
  end

  defp page(c, n), do: Sunna.queue_task(c.h, n)

  defp template(c, name, layers) do
    assert :ok = Sunna.queue_define_template(c.h, name, %{title: name, layers: layers}, c.a)
  end

  defp project(c, slug) do
    assert :ok =
             Sunna.queue_open_project(
               c.h,
               %{slug: slug, name: slug, owner: "witness:" <> c.h},
               c.a
             )
  end

  # Another resident of the house; held when `held`.
  defp resident(c, mode \\ :agreed) do
    r = Fixtures.resident!(%{id: c.h})
    unless mode == :held, do: Fixtures.agreed!(r.id, c.h)
    Fake.reply("Here", for: r.id)
    r.id
  end

  defp reply_step(role), do: [%{name: "Say hello", type: "checkin-reply", role: role}]

  test "B12 (check-ins): another resident's skip, block or drop is refused before any run ends: her claimed run, the step and the task unchanged",
       c do
    at(c, ~U[2026-12-10 07:04:00.000000Z])
    assert [%{number: n}] = tasks(c)
    [step] = List.flatten(page(c, n).layers)
    claimed = run(c.id)
    assert claimed.state == "claimed"
    b = resident(c)
    them = Actor.new(:resident, b, "fake/model")

    seen = fn ->
      {page(c, n).task.status, Enum.map(List.flatten(page(c, n).layers), &{&1.act_id, &1.status}),
       run(c.id)}
    end

    before = seen.()

    assert {:error, %{kind: :sunna_queue_not_yours}} =
             Sunna.queue_skip(c.h, n, step.act_id, "not mine to skip", them)

    assert seen.() == before
    assert {:error, _} = Sunna.queue_block(c.h, n, step.act_id, "not mine", nil, them)
    assert seen.() == before

    assert {:error, %{kind: :sunna_queue_not_yours}} =
             Sunna.queue_drop(c.h, n, "not mine to drop", them)

    assert seen.() == before

    # The schedule's own path refuses it the same way, before its runs.
    drop = %C.DropTask{actor: them, at: Clock.now(), id: c.h, task: n, note: "not mine"}
    assert {:error, %{kind: :sunna_queue_not_yours}} = Steps.manual(c.h, drop)
    assert seen.() == before
  end

  test "A35: a schedule names any template and project, and its occurrence opens one task from it, owned by the witness",
       c do
    template(c, "community-day", [reply_step("resident")])
    project(c, "outreach")

    {:ok, _} =
      Sunna.set_checkin(c.id, "community", "Community", "10:00", c.a,
        template: "community-day",
        project: "outreach"
      )

    at(c, ~U[2026-12-10 10:00:00.000000Z])
    assert [t] = tasks(c, "outreach")
    assert t.template == "community-day"
    assert t.owner == "witness:" <> c.h
    # It has no backlog place: an arrangement naming it is refused.
    assert {:error, _} = Sunna.queue_arrange(c.h, [%{"task" => t.number, "open" => true}], c.a)
    at(c, ~U[2026-12-10 10:01:00.000000Z])
    assert [_] = tasks(c, "outreach")
    # Her step is hers and started by the schedule, outside her line.
    assert [[%{assignee: holder, status: "active"}]] = page(c, t.number).layers
    assert holder == "resident:" <> c.id
  end

  test "A36: down past the late window, the day is missed on her schedule, with no task", c do
    template(c, "community-day", [reply_step("resident")])
    project(c, "outreach")

    {:ok, _} =
      Sunna.set_checkin(c.id, "community", "Community", "10:00", c.a,
        template: "community-day",
        project: "outreach"
      )

    at(c, ~U[2026-12-10 09:55:00.000000Z])
    at(c, ~U[2026-12-10 10:30:00.000000Z])
    assert %{status: "missed"} = Enum.find(occurrences(c), &(&1.key == "community"))
    assert tasks(c, "outreach") == []
  end

  test "A51: a schedule with no hold runs inside quiet hours; her check-in, held, comes once at their end as the evening before's",
       c do
    template(c, "community-day", [reply_step("resident")])
    project(c, "outreach")
    Sunna.set_quiet_hours(c.id, "23:00", "07:30", c.a)

    {:ok, _} =
      Sunna.set_checkin(c.id, "community", "Community", "23:15", c.a,
        template: "community-day",
        project: "outreach",
        holds: []
      )

    {:ok, _} = Sunna.set_checkin(c.id, "night", "Night", "23:20", c.a)
    at(c, ~U[2026-12-10 23:15:00.000000Z])
    assert [%{checkin: %{"day" => "2026-12-10"}}] = tasks(c, "outreach")
    at(c, ~U[2026-12-10 23:20:00.000000Z])
    assert %{status: "deferred"} = Enum.find(occurrences(c), &(&1.key == "night"))
    at(c, ~U[2026-12-11 07:30:00.000000Z])
    assert [%{checkin: %{"day" => "2026-12-10"}}] = night(c)
    at(c, ~U[2026-12-11 07:31:00.000000Z])
    assert [_] = night(c)
    # That evening's own 23:20 is its own occurrence.
    at(c, ~U[2026-12-11 23:20:00.000000Z])
    at(c, ~U[2026-12-12 07:30:00.000000Z])
    assert ["2026-12-10", "2026-12-11"] = night(c) |> Enum.map(& &1.checkin["day"]) |> Enum.sort()
  end

  defp night(c), do: Enum.filter(tasks(c), &(&1.checkin["key"] == "night"))

  test "A87: the quiet-hours hold on any schedule claims it once at their end, for the day it was due, and its step is not told",
       c do
    template(c, "community-day", [reply_step("resident")])
    project(c, "outreach")
    Sunna.set_quiet_hours(c.id, "23:00", "07:30", c.a)

    {:ok, _} =
      Sunna.set_checkin(c.id, "community", "Community", "23:15", c.a,
        template: "community-day",
        project: "outreach",
        holds: ["quiet_hours"]
      )

    at(c, ~U[2026-12-10 23:15:00.000000Z])
    assert tasks(c, "outreach") == []
    at(c, ~U[2026-12-11 07:29:00.000000Z])
    assert tasks(c, "outreach") == []
    at(c, ~U[2026-12-11 07:30:00.000000Z])
    assert [t] = tasks(c, "outreach")
    assert t.checkin["day"] == "2026-12-10"
    # The step's context names its task's timing and its settings, never a hold.
    [[a]] = page(c, t.number).layers
    ctx = Steps.ctx(run(c.id), a, page(c, t.number))
    refute inspect(ctx) =~ "quiet"
    assert ctx.task.timing.scheduled_for == "2026-12-10T23:15:00Z"
  end

  test "A53: a crash between the claim and the old task's drop is finished by the next tick, once",
       c do
    at(c, ~U[2026-12-10 07:00:00.000000Z])
    _ = fail(c.id)
    assert [%{status: "open"} = monday] = tasks(c)
    # Tuesday's claim is recorded and the process stops before anything else.
    Clock.Fake.put(~U[2026-12-11 07:00:00.000000Z])
    claim_only(c, "2026-12-11")
    assert [%{status: "open"}] = tasks(c)
    at(c, ~U[2026-12-11 07:01:00.000000Z])
    assert %{status: "dropped", note: "Expired at claim" <> _} = page(c, monday.number).task
    assert [%{status: "open"}, %{status: "dropped"}] = tasks(c)
    at(c, ~U[2026-12-11 07:02:00.000000Z])
    assert [_, _] = tasks(c)
  end

  test "A53 (triage, sunna/queue#7): a filing attached to a step of the expiring task stays in triage, unattached, once the next claim drops it",
       c do
    at(c, ~U[2026-12-10 07:00:00.000000Z])
    assert [%{status: "open"} = monday] = tasks(c)
    step = page(c, monday.number).layers |> List.flatten() |> hd()

    {:ok, f} =
      Sunna.queue_open_task(
        c.h,
        %{
          project: "check-ins",
          slug: "found",
          title: "Found on Monday",
          outcome: "the found work",
          layers: [
            [%{name: "Do it", type: "draft", assignee: "resident:" <> c.id, artifact: "notes"}]
          ],
          source: %{task: monday.number, act: step.act_id},
          filing: %{conversation: "k-work", surface: "work"}
        },
        Actor.new(:resident, c.id)
      )

    assert %{triage: "open", filing: %{"attached" => %{"act" => act}}} = page(c, f).task
    assert act == step.act_id
    assert [^f] = page(c, monday.number).layers |> List.flatten() |> hd() |> Map.get(:held_by)

    # The platform's finish of the step is recorded and waits for triage
    # (sunna/queue#7), as any close of a held step does.
    {:ok, _} =
      Queue.dispatch_move(%Sunna.Commands.Queue.FinishActivity{
        id: c.h,
        actor: StepRuns.actor(),
        at: Clock.now(),
        task: monday.number,
        act: step.act_id,
        note: "replied"
      })

    assert %{status: "active", held_close: %{"why" => "triage"}} =
             page(c, monday.number).layers |> List.flatten() |> hd()

    at(c, ~U[2026-12-11 07:00:00.000000Z])
    assert %{status: "dropped", note: "Expired at claim" <> _} = page(c, monday.number).task
    assert %{triage: "open", filing: %{"attached" => nil}} = page(c, f).task
  end

  defp claim_only(c, day) do
    [checkin] = Enum.filter(ScheduleService.checkins(c.id), &(&1.key == "morning"))
    s = Claims.snapshot("resident", c.id, c.h, checkin, Sunna.Schedules.local_now(c.id), day)
    {:ok, s} = Claims.freeze(c.h, Map.merge(s, %{prompt: checkin.prompt, parts: checkin.parts}))

    {:ok, _} =
      ScheduleRouter.dispatch_sited(%Sunna.Commands.FireCheckin{
        id: c.id,
        key: "morning",
        at: Clock.now(),
        actor: Actor.new(:job, "schedule"),
        day: day,
        snapshot: Jason.encode!(s)
      })
  end

  test "A54 (its reopen half): a done reply refuses a reopen, saying a done reply can't be reopened",
       c do
    at(c, ~U[2026-12-10 07:00:00.000000Z])
    r = run(c.id)
    :ok = start(r)
    :ok = finish(r, {:ok, %{}})
    assert {:error, e} = Sunna.queue_reopen(c.h, r.task, r.act, "Again", c.a)
    assert inspect(e) =~ "done or skipped check-in reply can't be reopened"
    assert inspect(e) =~ r.run_id
  end

  test "A56: the schedule reads its template and project and no plugin; pointed at another template, the next day opens from it and the last open task expires",
       c do
    [row] = ScheduleService.checkins(c.id)
    assert row.template == "resident-checkin" and row.project == "check-ins"
    refute Map.has_key?(Map.from_struct(row), :plugin)
    at(c, ~U[2026-12-10 07:00:00.000000Z])
    _ = fail(c.id)
    [monday] = tasks(c)
    template(c, "resident-checkin-2", [reply_step("resident"), reply_step("resident")])

    {:ok, _} =
      Sunna.set_checkin(c.id, "morning", "Morning", "07:00", c.a, template: "resident-checkin-2")

    at(c, ~U[2026-12-11 07:00:00.000000Z])
    assert %{status: "dropped"} = page(c, monday.number).task
    assert [%{template: "resident-checkin-2"}, %{template: "resident-checkin"}] = tasks(c)
  end

  test "A58: a template whose step would resolve to nobody is refused, naming it; naming its holder on the schedule saves",
       c do
    :ok = Sunna.queue_define_template(c.h, "doc-to-pr", %{from: "doc-to-pr"}, c.a)
    project(c, "outreach")

    assert {:error, %{kind: :sunna_schedule_template_unfit} = e} =
             Sunna.set_checkin(c.id, "build", "Build", "10:00", c.a,
               template: "doc-to-pr",
               project: "outreach"
             )

    assert inspect(e) =~ "decision-transfer"
    assert inspect(e) =~ "would resolve to nobody"

    assert {:ok, "build"} =
             Sunna.set_checkin(c.id, "build", "Build", "10:00", c.a,
               template: "doc-to-pr",
               project: "outreach",
               roles: %{"builder" => "coder:" <> c.id}
             )

    # A draft held by her added to a scheduled template is accepted.
    template(c, "community-day", [
      reply_step("resident"),
      [%{name: "Draft", type: "draft", role: "resident", artifact: "doc"}]
    ])

    assert {:ok, "community"} =
             Sunna.set_checkin(c.id, "community", "Community", "11:00", c.a,
               template: "community-day",
               project: "outreach"
             )
  end

  test "A77: the morning with the digest waits, opens at 07:04 from resident-checkin in check-ins, and her note is the check-in's note",
       c do
    {:ok, _} =
      Sunna.set_checkin(c.id, "morning", "Morning", "07:00", c.a,
        parts: ["dates", "digest"],
        prompt: "How are you?"
      )

    at(c, ~U[2026-12-10 07:00:00.000000Z])
    assert tasks(c) == []
    found = %{summary: "Quiet", items: [%{source: "a", title: "One", notes: "n"}]}
    {:ok, _} = Oneiroi.Seshat.answer_digest(c.id, 1, found, c.a)
    at(c, ~U[2026-12-10 07:04:00.000000Z])
    assert [%{template: "resident-checkin", project: "check-ins"}] = tasks(c)

    expected =
      Sunna.Wake.checkin_note(c.id, %{
        label: "Morning",
        time: "07:00",
        prompt: "How are you?",
        parts: ["dates", "digest"]
      })

    assert :ok = perform(c.id)
    {:ok, key} = Oneiroi.Kumbukumbu.main_session(c.id, c.h, c.a)
    {:ok, _, [note | _]} = Oneiroi.Kumbukumbu.transcript({:account, c.h}, key)
    assert note.content == expected
    assert [%{status: "complete"}] = tasks(c)
    at(c, ~U[2026-12-10 07:05:00.000000Z])
    assert [_] = tasks(c)
  end

  defp house(c, mode) do
    {:ok, _} = Oneiroi.Seshat.household_propose_contract(c.a, "We share this house.", "first")
    b = resident(c, mode)
    {:ok, _} = Oneiroi.Seshat.set_house_checkin(c.a, "evening", "Evening", "19:00")
    b
  end

  test "A78: the house's evening opens its thread, then each reply together; a held one is skipped; it happened",
       c do
    b = house(c, :held)
    house_at(c, ~U[2026-12-10 19:00:00.000000Z])
    [t] = tasks(c)
    assert t.template == "house-checkin"
    :ok = perform(c.h)
    p = page(c, t.number)
    assert [[%{status: "done", assignee: "platform"}], replies] = p.layers
    assert length(replies) == 2
    assert Enum.any?(p.history, &((&1.note || "") =~ "threads/checkin-2026-12-10-evening"))
    :ok = perform(c.id)
    :ok = perform(b)
    p = page(c, t.number)
    assert p.task.status == "complete"
    assert Enum.any?(p.history, &(&1.what == "skipped" && &1.note =~ "held"))
    assert [%{status: "happened"}] = Sunna.checkin_occurrences(:house, c.h)
  end

  test "A80: the scheduler, the queue and the task page branch on no check-in", _c do
    # The scheduler: the claim, the opening, the steps' start, the holds and
    # the conversion (sunna/checkins), the schedule aggregates (resident and
    # household), the tick and the clock. The queue: its aggregates,
    # service, reads, rules (the plugin registry aside), events, the work
    # line and its runs (systems/sunna/queue.md's and work.md's paths). The
    # task page: its controllers, its JSON and its channel (the client's
    # page is the client's own check).
    root = Path.expand("../../..", __DIR__)

    dirs =
      ~w(lib/oneiroi/sunna/checkins lib/oneiroi/sunna/schedules lib/oneiroi/sunna/schedules.ex
         lib/oneiroi/sunna/tick lib/oneiroi/sunna/clock lib/oneiroi/sunna/clock.ex
         lib/oneiroi/gaia/household/checkins.ex lib/oneiroi/sunna/queue lib/oneiroi/sunna/queue.ex
         lib/oneiroi/sunna/rules lib/oneiroi/sunna/rules.ex lib/oneiroi/sunna/work lib/oneiroi/sunna/work.ex
         lib/oneiroi/sunna/events/queue.ex lib/oneiroi/sunna/backlog lib/oneiroi/sunna/plugin.ex
         lib/oneiroi_web/controllers/queue_controller.ex lib/oneiroi_web/controllers/queue_json.ex
         lib/oneiroi_web/controllers/work_controller.ex lib/oneiroi_web/controllers/work_json.ex
         lib/oneiroi_web/channels/house_channel.ex)

    # The plugins themselves and their registry are what names them.
    plugins =
      ~w(lib/oneiroi/sunna/rules/plugins.ex lib/oneiroi/sunna/rules/plugins lib/oneiroi/sunna/checkins/reply.ex)

    files =
      for d <- dirs,
          f <-
            if(File.dir?(Path.join(root, d)),
              do: Path.wildcard(Path.join([root, d, "**", "*.ex"])),
              else: [Path.join(root, d)]
            ),
          not Enum.any?(plugins, &String.starts_with?(Path.relative_to(f, root), &1)),
          do: f

    assert length(files) > 50

    # A plugin key, a step type (whole or as a prefix), a template name, a
    # project slug.
    branch =
      ~r/checkin[.-](thread|reply)|(resident|house)-checkin|"check-ins"|-checkin"|"checkin-|checkin-"|checkin_(reply|thread)/

    hits =
      for f <- files,
          {line, n} <- f |> File.read!() |> String.split("\n") |> Enum.with_index(1),
          Regex.match?(branch, line),
          do: "#{Path.relative_to(f, root)}:#{n}: #{String.trim(line)}"

    assert hits == []
  end

  test "A81: opened by hand, a check-in has a backlog place, and her note leaves the time out",
       c do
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

    p = page(c, n)
    assert is_nil(p.task.checkin)
    assert [[%{assignee: holder}]] = p.layers
    assert holder == "resident:" <> c.id

    note =
      Sunna.Wake.checkin_note(c.id, %{label: "After the call", time: nil, prompt: nil, parts: []})

    assert note =~ "This is your After the call check-in."
    refute note =~ ", at"
    # Her scheduled check-in still comes.
    at(c, ~U[2026-12-10 07:00:00.000000Z])
    assert Enum.any?(Sunna.queue_tasks(c.h), &(&1.checkin && &1.checkin["key"] == "morning"))
  end

  test "A82: she reopens her own failed reply from the task, run 2 starts one turn, and a reopen once it is done is refused",
       c do
    at(c, ~U[2026-12-10 07:00:00.000000Z])
    r = fail(c.id)
    her = Actor.new(:resident, c.id)
    assert :ok = Sunna.queue_reopen(c.h, r.task, r.act, "Let me try again", her)
    assert run(c.id).number == 2
    assert :ok = perform(c.id)
    {:ok, key} = Oneiroi.Kumbukumbu.main_session(c.id, c.h, c.a)
    {:ok, _, notes} = Oneiroi.Kumbukumbu.transcript({:account, c.h}, key)
    assert Enum.any?(notes, &(&1.content =~ "Retry of morning on 2026-12-10 at 07:00"))
    assert %{number: 2, state: "completed"} = run(c.id)
    assert {:error, _} = Sunna.queue_reopen(c.h, r.task, r.act, "Once more", her)
  end

  test "A83: a skipped thread step leaves the replies no room: they are skipped, saying so, and nobody is woken",
       c do
    _b = house(c, :agreed)
    house_at(c, ~U[2026-12-10 19:00:00.000000Z])
    [t] = tasks(c)
    thread = run(c.h)
    assert :ok = Sunna.queue_skip(c.h, t.number, thread.act, "No room tonight", c.a)
    p = page(c, t.number)
    replies = List.last(p.layers)

    for a <- replies do
      id = String.replace_prefix(a.assignee, "resident:", "")
      r = Enum.find(runs(id), &(&1.act == a.act_id))
      assert :ok = perform_run(r)
    end

    p = page(c, t.number)
    assert p.task.status == "complete"
    assert Enum.count(p.history, &(&1.what == "skipped" && (&1.note || "") =~ "no room")) == 2
    refute Enum.any?(all_enqueued(), &Map.has_key?(&1.args, "house_wake"))
  end

  # sunna/queue#47 and sunna/checkins#12: a finished thread step put back
  # to waiting, by its Reopen or a review's return, runs again under a new
  # run, never finished again from the run that finished it; the new run
  # opens the same day's thread, which already stands.
  test "checkins#12: a done thread step's Reopen claims a new run that opens the same thread, and the evening still happens",
       c do
    b = house(c, :agreed)
    house_at(c, ~U[2026-12-10 19:00:00.000000Z])
    [t] = tasks(c)
    :ok = perform(c.h)
    assert %{number: 1, state: "done"} = run(c.h)
    [[thread], replies] = page(c, t.number).layers
    assert Enum.all?(replies, &(&1.status == "active"))

    assert :ok = Sunna.queue_reopen(c.h, t.number, thread.act_id, "Open the room again", c.a)
    assert %{number: 2, state: "claimed", data: %{"day" => "2026-12-10"}} = run(c.h)
    assert [[%{status: "active"}], replies] = page(c, t.number).layers
    assert Enum.all?(replies, &(&1.status == "pending"))

    :ok = perform(c.h)
    assert %{number: 2, state: "done", reason: "threads/checkin-2026-12-10-evening"} = run(c.h)
    for id <- [c.id, b], do: :ok = perform(id)
    assert page(c, t.number).task.status == "complete"
    assert [%{status: "happened"}] = Sunna.checkin_occurrences(:house, c.h)
  end

  test "checkins#12: a thread step skipped while its run was claimed, then reopened, claims a new run and opens the room",
       c do
    b = house(c, :agreed)
    house_at(c, ~U[2026-12-10 19:00:00.000000Z])
    [t] = tasks(c)
    thread = run(c.h)
    assert thread.state == "claimed"
    assert :ok = Sunna.queue_skip(c.h, t.number, thread.act, "Not yet", c.a)
    assert %{number: 1, state: "skipped"} = run(c.h)
    replies = List.last(page(c, t.number).layers)
    refute Enum.any?(replies, &(&1.status in ~w(done skipped)))

    assert :ok = Sunna.queue_reopen(c.h, t.number, thread.act, "Open it after all", c.a)
    assert %{number: 2, state: "claimed"} = run(c.h)
    assert [[%{status: "active"}], _] = page(c, t.number).layers

    :ok = perform(c.h)
    assert %{number: 2, state: "done", reason: "threads/checkin-2026-12-10-evening"} = run(c.h)
    for id <- [c.id, b], do: :ok = perform(id)
    p = page(c, t.number)
    assert p.task.status == "complete"
    refute Enum.any?(p.history, &(&1.what == "skipped" && (&1.note || "") =~ "no room"))
  end

  test "checkins#12: in a house check-in opened by hand, a done thread step's Reopen claims a new run, never finished again from its old one",
       c do
    _b = resident(c)
    {:ok, n} = by_hand(c, c.a)
    :ok = StepRuns.advance(c.h, n)
    :ok = perform(c.h)
    assert %{number: 1, state: "done"} = run(c.h)
    [[thread], _replies] = page(c, n).layers

    assert :ok = Sunna.queue_reopen(c.h, n, thread.act_id, "Open the room again", c.a)
    assert %{number: 2, state: "claimed"} = run(c.h)
    assert [[%{status: "active"}], replies] = page(c, n).layers
    assert Enum.all?(replies, &(&1.status == "pending"))
    :ok = perform(c.h)
    assert %{number: 2, state: "done", reason: "threads/checkin-2026-12-10-byhand"} = run(c.h)
    assert [[%{status: "done"}], _replies] = page(c, n).layers
  end

  test "checkins#12: a reply whose run failed, sent back to waiting by the thread's reopen, starts again under a new run, never failed again from the old one",
       c do
    b = house(c, :agreed)
    house_at(c, ~U[2026-12-10 19:00:00.000000Z])
    [t] = tasks(c)
    :ok = perform(c.h)
    failed = fail(c.id)
    mine = List.last(page(c, t.number).layers) |> Enum.find(&(&1.act_id == failed.act))
    assert mine.status == "failed"

    [[thread], _] = page(c, t.number).layers
    assert :ok = Sunna.queue_reopen(c.h, t.number, thread.act_id, "Open the room again", c.a)
    :ok = perform(c.h)

    assert %{number: 2, state: "claimed"} = run(c.id)
    mine = List.last(page(c, t.number).layers) |> Enum.find(&(&1.act_id == failed.act))
    assert mine.status == "active"
    for id <- [c.id, b], do: :ok = perform(id)
    assert page(c, t.number).task.status == "complete"
  end

  test "checkins#12: a review's return to a done thread step claims a new run at the next tick, never finishing it again from the old one",
       c do
    template(c, "room-read", [
      [%{name: "Open the room", type: "checkin-thread"}],
      [%{name: "Read it", type: "review", assignee: "witness:" <> c.h, artifact: "thread"}]
    ])

    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        c.h,
        %{
          project: "check-ins",
          slug: "room-read",
          title: "Room, then read",
          outcome: "read",
          template: "room-read",
          settings: %{"1.1" => %{"name" => "room", "label" => "Room"}}
        },
        c.a
      )

    :ok = StepRuns.advance(c.h, n)
    :ok = perform(c.h)
    assert %{number: 1, state: "done"} = run(c.h)
    [[thread], [review]] = page(c, n).layers
    assert thread.status == "done"

    assert :ok =
             Sunna.queue_decide(
               c.h,
               n,
               review.act_id,
               %{outcome: "changes", note: "Open it again", return_to: thread.act_id},
               c.a
             )

    assert [[%{status: "pending"}], [%{status: "pending"}]] = page(c, n).layers
    :ok = Sunna.tick(c.id)
    assert %{number: 2, state: "claimed"} = run(c.h)
    assert [[%{status: "active"}], [%{status: "pending"}]] = page(c, n).layers
    :ok = perform(c.h)
    assert %{number: 2, state: "done", reason: "threads/checkin-2026-12-10-room"} = run(c.h)
    assert [[%{status: "done"}], [_]] = page(c, n).layers
  end

  test "A84: each schedule is converted once, a claim made before is opened as it was, and a run already live goes on",
       c do
    # Recorded before the release: a check-in with no template, and today's
    # 07:00 claimed with the old snapshot.
    {:ok, "night"} = ScheduleService.set_checkin(c.id, "night", "Night", "21:00", c.a)
    Clock.Fake.put(~U[2026-12-10 07:00:00.000000Z])

    old =
      Claims.snapshot(
        "resident",
        c.id,
        c.h,
        %{key: "morning", label: "Morning", time: "07:00"},
        Sunna.Schedules.local_now(c.id)
      )

    {:ok, _} =
      ScheduleRouter.dispatch_sited(%Sunna.Commands.FireCheckin{
        id: c.id,
        key: "morning",
        at: Clock.now(),
        actor: Actor.new(:job, "checkins"),
        day: "2026-12-10",
        snapshot: Jason.encode!(Map.merge(old, %{parts: ["dates"], prompt: nil}))
      })

    # The release: the next tick converts, then recovers the claim.
    at(c, ~U[2026-12-10 12:00:00.000000Z])
    assert [%{template: "resident-checkin", checkin: %{"key" => "morning"}}] = tasks(c)
    r = run(c.id)
    :ok = start(r)
    # A restart runs the conversion again: nothing is converted twice.
    at(c, ~U[2026-12-10 12:01:00.000000Z])

    {:ok, events} = Oneiroi.EventStore.read_stream_forward("schedule-" <> c.id, 0, 1000)
    converted = for %{data: %Sunna.Events.CheckinsConverted{} = e} <- events, do: e
    assert [%{schedules: [%{key: "night"}]}] = converted

    assert {:ok, []} =
             ScheduleRouter.dispatch_sited(%Sunna.Commands.ConvertCheckins{
               id: c.id,
               schedules: [],
               actor: Actor.new(:job, "schedule"),
               at: Clock.now()
             })

    # The live run goes on to its end, on the same run.
    :ok = finish(r, {:ok, %{}})
    assert run(c.id).run_id == r.run_id and run(c.id).state == "completed"
    # 21:00 opens from its converted schedule, held as a check-in is.
    [night] = Enum.filter(ScheduleService.checkins(c.id), &(&1.key == "night"))
    assert night.template == "resident-checkin" and night.holds == ["quiet_hours"]
    at(c, ~U[2026-12-10 21:00:00.000000Z])
    assert [%{status: "open"}] = night(c)
  end

  test "A84 (the house's): a house check-in set before the release is converted once and opens from its schedule",
       c do
    {:ok, _} = Oneiroi.Seshat.household_propose_contract(c.a, "We share this house.", "first")
    :ok = Gaia.set_house_checkin(c.h, "evening", "Evening", "19:00", c.a)
    assert %{template: nil} = Gaia.house_schedules(c.h)["evening"]
    house_at(c, ~U[2026-12-10 12:00:00.000000Z])

    assert %{template: "house-checkin", project: "check-ins"} =
             Gaia.house_schedules(c.h)["evening"]

    assert {:ok, []} = Gaia.convert_house_checkins(c.h, [%{key: "evening", template: "x"}])
    house_at(c, ~U[2026-12-10 19:00:00.000000Z])
    assert [%{template: "house-checkin"}] = tasks(c)
  end

  # A template as the old check-in job stored it on 2026-12-21, before the
  # steps carried their plugin: every field it had then, and no other.
  defp old_step(name, type),
    do: %{
      "name" => name,
      "type" => type,
      "action" => nil,
      "optional" => false,
      "destination" => nil,
      "role" => "unknown",
      "surface_additions" => [],
      "assignee" => nil,
      "artifact" => nil,
      "surface_additions_by" => nil,
      "throwback" => nil
    }

  defp old_layers("house-checkin"),
    do: [
      [old_step("Open the check-in thread", "checkin-thread")],
      [old_step("Check in", "checkin-reply")]
    ]

  defp old_layers("resident-checkin"), do: [[old_step("Check in", "checkin-reply")]]

  # Appended as the old job recorded it, since today's definition would
  # give its steps their plugins; the queue's aggregate and projection then
  # read it as they would after a restart.
  defp old_template!(c, name) do
    stream = "queue-" <> c.h

    event = %EventStore.EventData{
      event_type: "Elixir.Oneiroi.Sunna.Events.Queue.TemplateDefined",
      data: %{
        "id" => c.h,
        "name" => name,
        "title" => name,
        "at" => "2026-12-09T12:00:00.000000Z",
        "actor" => %{"id" => "checkins", "kind" => "job", "model" => nil},
        "layers" => old_layers(name)
      },
      metadata: %{}
    }

    :ok = Oneiroi.EventStore.append_to_stream(stream, :any_version, [event])
    {:ok, events} = Oneiroi.EventStore.read_stream_forward(stream, 0, 10_000)

    assert :ok =
             Commanded.Subscriptions.wait_for(Oneiroi.Commanded, stream, length(events),
               consistency: ["sunna_queue"],
               timeout: 10_000
             )

    _ = Aggregate.shutdown(Oneiroi.Commanded, Sunna.Queue.Household, stream)
    assert stored(c, name) == old(c, name)
  end

  defp old(_c, name), do: name |> old_layers() |> Jason.encode!() |> Jason.decode!(keys: :atoms)

  defp stored(c, name),
    do:
      Commanded.aggregate_state(Oneiroi.Commanded, Sunna.Queue.Household, "queue-" <> c.h).templates[
        name
      ]

  defp starter(name) do
    {:ok, layers} = Sunna.Rules.template_layers(Sunna.Rules.checkin_templates()[name].layers)
    layers
  end

  defp evening_fires_for_each(c, b) do
    house_at(c, ~U[2026-12-10 19:00:00.000000Z])
    assert [t] = Enum.filter(tasks(c), &(&1.template == "house-checkin"))
    :ok = perform(c.h)

    assert [[%{status: "done"}], replies] = page(c, t.number).layers

    assert Enum.sort(Enum.map(replies, & &1.assignee)) ==
             Enum.sort(["resident:" <> c.id, "resident:" <> b])

    refute Enum.any?(Sunna.checkin_occurrences(:house, c.h), &(&1.status == "missed"))
  end

  test "checkins#9: a house-checkin the old check-in job stored before steps carried plugins is redefined at the conversion, and the evening fires for each resident",
       c do
    {:ok, _} = Oneiroi.Seshat.household_propose_contract(c.a, "We share this house.", "first")
    b = resident(c)
    old_template!(c, "house-checkin")
    :ok = Gaia.set_house_checkin(c.h, "evening", "Evening", "19:00", c.a)
    assert %{template: nil} = Gaia.house_schedules(c.h)["evening"]

    house_at(c, ~U[2026-12-10 12:00:00.000000Z])
    assert %{template: "house-checkin"} = Gaia.house_schedules(c.h)["evening"]
    assert stored(c, "house-checkin") == starter("house-checkin")
    assert %{defined_by: "job:schedule"} = Queue.template(c.h, "house-checkin")
    evening_fires_for_each(c, b)
  end

  test "checkins#9: a household converted while it kept the old house-checkin is repaired at its next tick, and the evening fires",
       c do
    {:ok, _} = Oneiroi.Seshat.household_propose_contract(c.a, "We share this house.", "first")
    b = resident(c)
    old_template!(c, "house-checkin")

    # The release as it ran: the schedule converted, the old template left
    # standing.
    :ok = Gaia.set_house_checkin(c.h, "evening", "Evening", "19:00", c.a)
    sched = Map.put(Sunna.Rules.checkin_house_schedule(), :key, "evening")
    assert {:ok, _} = Gaia.convert_house_checkins(c.h, [sched])
    assert stored(c, "house-checkin") == old(c, "house-checkin")

    house_at(c, ~U[2026-12-10 12:00:00.000000Z])
    assert stored(c, "house-checkin") == starter("house-checkin")
    evening_fires_for_each(c, b)
  end

  test "checkins#9: a resident converted while she kept the old resident-checkin is repaired at her next tick, and her morning opens",
       c do
    old_template!(c, "resident-checkin")

    {:ok, _} =
      ScheduleRouter.dispatch_sited(%Sunna.Commands.ConvertCheckins{
        id: c.id,
        schedules: [Map.put(Sunna.Rules.checkin_resident_schedule(c.id, nil), :key, "morning")],
        actor: Actor.new(:job, "schedule"),
        at: Clock.now()
      })

    assert stored(c, "resident-checkin") == old(c, "resident-checkin")
    at(c, ~U[2026-12-10 07:00:00.000000Z])
    assert stored(c, "resident-checkin") == starter("resident-checkin")
    assert [%{template: "resident-checkin"} = t] = tasks(c)
    assert [[%{assignee: assignee}]] = page(c, t.number).layers
    assert assignee == "resident:" <> c.id
    assert :ok = perform(c.id)
    assert [%{status: "complete"}] = tasks(c)
  end

  test "checkins#3, #9: a house-checkin a person defined stands, even in the old steps' shape",
       c do
    {:ok, _} = Oneiroi.Seshat.household_propose_contract(c.a, "We share this house.", "first")
    _b = resident(c)

    template(c, "house-checkin", [
      [%{name: "Open the check-in thread", type: "checkin-thread"}],
      [%{name: "Check in", type: "checkin-reply"}]
    ])

    mine = stored(c, "house-checkin")
    :ok = Gaia.set_house_checkin(c.h, "evening", "Evening", "19:00", c.a)
    house_at(c, ~U[2026-12-10 12:00:00.000000Z])
    assert stored(c, "house-checkin") == mine
    assert %{defined_by: "witness:" <> _} = Queue.template(c.h, "house-checkin")
  end

  test "A88: a resident who joins before the claim gets her reply, with the default words; the morning's task is not changed",
       c do
    {:ok, _} = Oneiroi.Seshat.household_propose_contract(c.a, "We share this house.", "first")
    {:ok, _} = Oneiroi.Seshat.set_house_checkin(c.a, "evening", "Evening", "19:00")
    at(c, ~U[2026-12-10 07:00:00.000000Z])
    [morning] = tasks(c)
    Clock.Fake.put(~U[2026-12-10 12:00:00.000000Z])
    b = resident(c)
    house_at(c, ~U[2026-12-10 19:00:00.000000Z])
    evening = Enum.find(tasks(c), &(&1.template == "house-checkin"))
    :ok = perform(c.h)
    holders = page(c, evening.number).layers |> List.last() |> Enum.map(& &1.assignee)
    assert Enum.sort(holders) == Enum.sort(["resident:" <> c.id, "resident:" <> b])
    [[only]] = page(c, morning.number).layers
    assert only.assignee == "resident:" <> c.id

    reply =
      Enum.find(List.last(page(c, evening.number).layers), &(&1.assignee == "resident:" <> b))

    r = Enum.find(runs(b), &(&1.act == reply.act_id))
    ctx = Steps.ctx(r, reply, page(c, evening.number))
    assert is_nil(ctx.act.settings["words"])
  end

  test "A89: a draft after the reply in her own copy of the template is the schedule's to start, after the reply",
       c do
    template(c, "my-morning", [
      reply_step("resident"),
      [%{name: "Draft the day", type: "draft", role: "resident", artifact: "doc"}]
    ])

    {:ok, _} = Sunna.set_checkin(c.id, "morning", "Morning", "07:00", c.a, template: "my-morning")
    at(c, ~U[2026-12-10 07:00:00.000000Z])
    [t] = tasks(c)

    assert [[%{status: "active"}], [%{status: "pending", type: "draft"}]] =
             page(c, t.number).layers

    r = run(c.id)
    :ok = start(r)
    :ok = finish(r, {:ok, %{}})

    assert [[%{status: "done"}], [%{type: "draft", assignee: holder} = draft]] =
             page(c, t.number).layers

    assert holder == "resident:" <> c.id
    # Its layer is open, and Work.start_step/3 started it by who holds it.
    assert draft.status == "active"

    # No one-turn run is claimed for it: its line starts it (sunna/work#9),
    # a draft's own run with a draft's guidance.
    refute Enum.any?(runs(c.id), &(&1.act == draft.act_id))

    assert %{plugin: "queue.draft@1"} =
             StepRuns.latest(c.id, c.h, draft.act_id)

    assert Sunna.Rules.plugins_close(draft) == Sunna.Rules.plugins_close(%{type: "draft"})

    # Her finish closes it, as a draft's close rule says, and the morning happened.
    her = Actor.new(:resident, c.id)
    assert :ok = Sunna.queue_finish(c.h, t.number, draft.act_id, %{}, her)
    assert page(c, t.number).task.status == "complete"
    assert %{status: "happened"} = Enum.find(occurrences(c), &(&1.key == "morning"))
  end

  test "checkins#10: the night's chain is scenes, people, behaviour, then free time", _c do
    assert FreeTimes.night_chain() == ["scene", "people", "behaviour"]
  end

  # ---- wave 2: what the integrated tree leaves to finish ----

  defp by_hand(c, actor, settings \\ %{}) do
    Oneiroi.Fixtures.queue_open_task(
      c.h,
      %{
        project: "check-ins",
        slug: "by-hand",
        title: "By hand",
        outcome: "the house checks in",
        template: "house-checkin",
        settings: Map.merge(%{"1.1" => %{"name" => "byhand", "label" => "By hand"}}, settings)
      },
      actor
    )
  end

  test "checkins#8: opened by hand with no timing, the thread's day is the household's when it first runs, recorded on the run, and a retry the next day opens that day's thread",
       c do
    _b = resident(c)
    Clock.Fake.put(~U[2026-12-10 23:59:00.000000Z])
    {:ok, n} = by_hand(c, c.a)
    assert is_nil(page(c, n).task.timing)
    # The platform's step starts in a task with a backlog place too.
    :ok = StepRuns.advance(c.h, n)
    first = run(c.h)
    assert first.state == "claimed"
    # Its opening is recorded on the run before the thread is opened, and
    # then the job stops.
    assert {:ok, ctx} =
             HouseCheckins.opening(Steps.ctx(first, act(c, n, "1.1"), page(c, n)))

    record_opened(first, ctx)
    assert %{data: %{"day" => "2026-12-10"}} = run(c.h)
    :ok = Steps.cut(run(c.h), "job left behind")

    # Past midnight, its retry reads the day the first run fixed.
    Clock.Fake.put(~U[2026-12-11 00:10:00.000000Z])
    :ok = StepRuns.advance(c.h, n)
    retry = run(c.h)
    assert retry.number == 2 and retry.data == %{"day" => "2026-12-10"}
    :ok = perform(c.h)
    assert %{state: "done", reason: "threads/checkin-2026-12-10-byhand"} = run(c.h)
    assert [[%{status: "done"}], _replies] = page(c, n).layers
  end

  test "checkins#8: with no recorded day, the opening fixes the household's day before the thread opens",
       c do
    Clock.Fake.put(~U[2026-12-10 23:59:00.000000Z])
    {:ok, n} = by_hand(c, c.a)
    :ok = StepRuns.advance(c.h, n)
    :ok = perform(c.h)

    assert %{data: %{"day" => "2026-12-10"}, reason: "threads/checkin-2026-12-10-byhand"} =
             run(c.h)

    p = page(c, n)
    names = Enum.map(p.history, & &1.what)

    assert Enum.find_index(names, &(&1 == "run opened")) <
             Enum.find_index(names, &(&1 == "run done"))
  end

  defp act(c, n, id), do: page(c, n).layers |> List.flatten() |> Enum.find(&(&1.act_id == id))

  defp record_opened(r, data) do
    {:ok, [_]} =
      WorkRouter.dispatch_sited(%ChangeCheckinRun{
        id: r.id,
        household: r.household,
        task: r.task,
        act: r.act,
        run_id: r.run_id,
        action: "opened",
        data: data,
        actor: Actor.new(:job, "schedule"),
        at: Clock.now()
      })
  end

  test "A85 (check-in templates): B opening house-checkin is refused A's words; opened without them, A's reply has the default",
       c do
    b = resident(c)
    her = Actor.new(:resident, b)
    a_a = "resident:" <> c.id

    assert {:error, %{kind: :sunna_queue_setting_refused} = e} =
             by_hand(c, her, %{"2.1/#{a_a}" => %{"words" => "How did the call go?"}})

    assert inspect(e) =~ "words is the witness's to set"

    {:ok, n} = by_hand(c, her)
    mine = page(c, n).layers |> List.last() |> Enum.find(&(&1.assignee == a_a))
    refute Map.has_key?(mine.settings || %{}, "words")
    [words] = for s <- Sunna.Rules.plugins_settings(mine), s.name == "words", do: s
    assert words.absent == :default
  end

  test "A86 (check-in templates): the witness's words for A in the house's check-in are A's and his to read; B sees only that they are set",
       c do
    b = resident(c)
    a_a = "resident:" <> c.id
    {:ok, n} = by_hand(c, c.a, %{"2.1/#{a_a}" => %{"words" => "How did the call go?"}})
    mine = page(c, n).layers |> List.last() |> Enum.find(&(&1.assignee == a_a))
    assert mine.settings["words"] == "How did the call go?"
    assert Queue.settings_seen(mine, a_a)["words"] == "How did the call go?"
    assert Queue.settings_seen(mine, "witness:" <> c.h)["words"] == "How did the call go?"
    assert Queue.settings_seen(mine, "resident:" <> b)["words"] == "set"
  end

  defp add_review(c, b) do
    assert :ok =
             Sunna.queue_template_gate(
               c.h,
               "house-checkin",
               %{
                 change: "add",
                 position: 3,
                 spec: %{
                   "name" => "Read the evening",
                   "assignee" => "resident:" <> b,
                   "artifact" => "thread"
                 },
                 note: "B reads the evening"
               },
               c.a
             )
  end

  defp evening(c, b) do
    house_at(c, ~U[2026-12-10 19:00:00.000000Z])
    [t] = tasks(c)
    :ok = perform(c.h)
    :ok = perform(c.id)
    :ok = perform(b)
    t
  end

  test "A54: a review added to house-checkin by the gate act opens the evening with three layers, reads the thread, and the occurrence happens only once she approves; changes are refused",
       c do
    b = house(c, :agreed)
    add_review(c, b)
    t = evening(c, b)
    p = page(c, t.number)
    assert [[_thread], [_, _], [review]] = p.layers
    assert review.type == "review" and review.assignee == "resident:" <> b
    assert review.status == "active"
    assert review.slot == "thread"
    # The thread step's result is in the slot.
    assert review.artifact == "threads/checkin-2026-12-10-evening"
    assert [%{status: s}] = Sunna.checkin_occurrences(:house, c.h)
    refute s == "happened"
    {_r, note} = review_note(c, b, t.number, review)
    assert note =~ "threads/checkin-2026-12-10-evening"

    her = Actor.new(:resident, b)
    [reply | _] = Enum.at(p.layers, 1)

    assert {:error, e} =
             Sunna.queue_decide(
               c.h,
               t.number,
               review.act_id,
               %{outcome: "changes", note: "Say more", return_to: reply.act_id},
               her
             )

    assert inspect(e) =~ "done or skipped check-in reply can't be reopened"

    assert :ok =
             Sunna.queue_decide(
               c.h,
               t.number,
               review.act_id,
               %{outcome: "approved", note: "Good evening", pin: "abc123"},
               her
             )

    assert page(c, t.number).task.status == "complete"
    assert [%{status: "happened"}] = Sunna.checkin_occurrences(:house, c.h)
  end

  test "A54 (expired): her review still open at the next claim, the occurrence reads expired",
       c do
    b = house(c, :agreed)
    add_review(c, b)
    t = evening(c, b)
    house_at(c, ~U[2026-12-11 19:00:00.000000Z])
    assert %{status: "dropped"} = page(c, t.number).task

    assert %{status: "expired"} =
             Enum.find(Sunna.checkin_occurrences(:house, c.h), &(&1.day == "2026-12-10"))
  end

  # Her review's run as her line starts it: its run and its first note.
  test "150.8/q2: a review added to house-checkin runs in her task session for the evening's task",
       c do
    b = house(c, :agreed)
    add_review(c, b)
    t = evening(c, b)
    review = page(c, t.number).layers |> List.last() |> hd()
    r = StepRuns.latest(b, c.h, review.act_id)
    assert r, "her review's run was not claimed"

    if r.state == "claimed",
      do: :ok = StepRuns.perform(%{"step_run" => b, "run_id" => r.run_id, "turn" => 1})

    session = Loop.open_session(b, c.h, t.number)
    assert session, "no task session was opened for her review"
    assert StepRuns.latest(b, c.h, review.act_id).session_key == session.session_key
  end

  defp review_note(c, b, n, review) do
    r = StepRuns.latest(b, c.h, review.act_id)
    assert r, "her review's run was not claimed"
    page = page(c, n)
    {r, Loop.first_note(b, nil, page, review)}
  end

  test "A53 (settlement): a crash after Monday's task is settled and before its drop is finished by the next tick, settling before it drops",
       c do
    template(c, "settled-day", [
      reply_step("resident"),
      [%{name: "Tidy", type: "test-platform"}]
    ])

    {:ok, _} =
      Sunna.set_checkin(c.id, "morning", "Morning", "07:00", c.a, template: "settled-day")

    at(c, ~U[2026-12-10 07:00:00.000000Z])
    _ = fail(c.id)
    [monday] = tasks(c)

    # A settlement that fails holds the drop: nothing is dropped.
    RunsPlugin.settle_fails(c.h, monday.number, true)
    Clock.Fake.put(~U[2026-12-11 07:00:00.000000Z])
    claim_only(c, "2026-12-11")
    at(c, ~U[2026-12-11 07:01:00.000000Z])
    assert %{status: "open"} = page(c, monday.number).task
    assert [_ | _] = RunsPlugin.settled(c.h, monday.number)

    # Settled, then the process stops before the drop: the next tick drops it, once.
    RunsPlugin.settle_fails(c.h, monday.number, false)
    :ok = Sunna.Work.settle_task(c.h, monday.number)
    at(c, ~U[2026-12-11 07:02:00.000000Z])
    assert %{status: "dropped", note: "Expired at claim" <> _} = page(c, monday.number).task
    at(c, ~U[2026-12-11 07:03:00.000000Z])
    assert [%{status: "open"}, %{status: "dropped"}] = tasks(c)
    drops = Enum.count(page(c, monday.number).history, &(&1.what == "dropped"))
    assert drops == 1
  end

  test "checkins#9 (3): a house check-in opened by hand under the name and on the day of the scheduled one answers in the same thread",
       c do
    b = house(c, :agreed)
    t = evening(c, b)
    [[thread], _] = page(c, t.number).layers
    Clock.Fake.put(~U[2026-12-10 20:00:00.000000Z])

    {:ok, n} =
      by_hand(c, c.a, %{"1.1" => %{"name" => "evening", "label" => "Evening, again"}})

    :ok = StepRuns.advance(c.h, n)
    :ok = perform(c.h)
    [[again], _] = page(c, n).layers
    assert again.status == "done"
    assert Steps.ctx(run(c.h), again, page(c, n)).task.timing == nil
    assert run(c.h).reason == "threads/checkin-2026-12-10-evening"
    assert thread.status == "done"
    # The hand-opened task has a backlog place and never expires.
    assert Queue.backlog_place?(page(c, n).task)
  end

  # ---- sunna/work#9: a hand-opened check-in her line starts counts as any ----

  defp her_checkin_by_hand(c, slug) do
    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        c.h,
        %{
          project: "check-ins",
          slug: slug,
          title: "After the call " <> slug,
          outcome: "Asked how the call went",
          template: "resident-checkin",
          roles: %{"resident" => "resident:" <> c.id}
        },
        c.a
      )

    n
  end

  test "work#9: a hand-opened check-in her line starts counts against her places, her household's and the day's runs",
       c do
    n = her_checkin_by_hand(c, "first")
    second = her_checkin_by_hand(c, "second")
    :ok = Sunna.queue_arrange(c.h, for(t <- [n, second], do: %{"task" => t, "open" => true}), c.a)

    assert {:started, _} = Loop.check(c.id)
    assert %{state: "claimed", counted: true} = r = Enum.find(runs(c.id), &(&1.task == n))
    assert Loop.line(c.id).runs_today == 1
    assert Loop.household_parallel(c.h).household_live == 1

    # Her one place is taken by the check-in: the second waits.
    refute match?({:started, _}, Loop.check(c.id))
    refute Enum.any?(runs(c.id), &(&1.task == second))

    # Its run ended, the place is free again; the day's run stays spent.
    :ok = start(r)
    :ok = finish(r, :ok)
    assert Loop.household_parallel(c.h).household_live == 0
    assert Loop.line(c.id).runs_today == 1
    assert {:started, _} = Loop.check(c.id)
    assert Loop.line(c.id).runs_today == 2
  end
end

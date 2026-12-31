defmodule Oneiroi.Sunna.WorkLineTest do
  @moduledoc """
  The work line (sunna#33, #86) since the old work queue retired
  (sunna#102): what it keeps of the loop, on her house queue activities.
  The budget brake, care first and the witness's skip, quiet hours that
  no longer hold it, a stop that rests it, a run left behind ended by the
  check, a failed run that waits, the runs given back, a turn that
  outlasts its wait, a leftover turn of an earlier run, and her
  `work_list`.
  """
  use Oneiroi.DataCase, async: true
  use Oban.Testing, repo: Oneiroi.Repo

  import Ecto.Query, only: [from: 2]
  alias Oneiroi.Sunna.Work.Line
  alias Oneiroi.Sunna.Work.Projector

  alias Commanded.Event.Upcaster
  alias Commanded.Serialization.JsonDecoder
  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.NeedsYou.NeedsYouPushWorker
  alias Oneiroi.Brain.NeedsYou.WorkStopped
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba
  alias Oneiroi.Nisaba.Prompt
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Commands.WorkRouter
  alias Oneiroi.Sunna.Work.Loop
  alias Oneiroi.Sunna.Work.Worker

  defmodule Outlasted do
    @moduledoc false
    use Oneiroi.WorkTurnSession
    alias Oneiroi.Brain.Error

    # The wake port answering as the session does when the turn outlasts
    # the wait: it runs on in its conversation, and the caller hears so.
    def wake(_resident_id, _key, _note, _purpose),
      do: {:error, Error.new(:brain_wake_outlasted, :brain_session_wake_outlasted)}
  end

  defmodule Busy do
    @moduledoc false
    # The wake port while her session still runs a turn that outlasted
    # its wait (sunna#193): never woken then.
    def wake(_resident_id, _key, _note, _purpose), do: raise("woken while her session was busy")
    def session_working?(_resident_id, _key), do: true
  end

  defmodule InFlight do
    @moduledoc false
    use Oneiroi.WorkTurnSession
    # The wake port with a turn in flight: whatever the test put in
    # `:in_flight` lands while the turn is mid-call (a stop, a resume),
    # then the turn finishes with its rounds spent, so its run goes on.
    def wake(_resident_id, key, _note, purpose) do
      with fun when is_function(fun, 0) <- Process.delete(:in_flight), do: fun.()
      send(self(), {:woke, key, purpose})
      {:ok, %{rounds_spent: true}}
    end
  end

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    Fixtures.agreed!(resident.id, witness.id)
    andrew = Actor.new(:witness, witness.id)
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", andrew)
    {:ok, dir} = Oneiroi.SimaQian.repository_dir(resident.id)
    on_exit(fn -> File.rm_rf!(dir) end)
    on_exit(fn -> Fake.clear(for: resident.id) end)
    test = self()
    me = Actor.new(:resident, resident.id, "fake/model")
    h = witness.id

    :ok = Sunna.queue_open_project(h, %{slug: "p", name: "P"}, me)

    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        h,
        %{
          project: "p",
          slug: "brief",
          title: "The brief",
          outcome: "drafted for his read",
          layers: [
            [%{type: "draft", assignee: "resident:#{resident.id}"}],
            [%{type: "review", assignee: "witness:#{witness.id}"}]
          ]
        },
        me
      )

    # She reads and keeps going until asked to close, then says so in words.
    Oneiroi.ToolCallFixture.script(
      fn request ->
        send(test, {:asked, request.messages})

        if request.tool_choice == "none",
          do: {:ok, "Where it stands: still drafting."},
          else: {:calls, [%{name: "bookmark_list", arguments: %{}}]}
      end,
      for: resident.id
    )

    %{id: resident.id, h: h, n: n, act: "#{n}.1", me: me, andrew: andrew}
  end

  # Line in quiet hours (sunna#173): a resident made now starts held; a
  # test tagged on runs with her witness's setting on, as every resident
  # existing at the deploy reads.
  setup ctx do
    if ctx[:work_in_quiet_hours] == "on",
      do: :ok = Sunna.set_work_in_quiet_hours(ctx.id, "on", ctx.andrew)

    :ok
  end

  defp jobs(id) do
    Oneiroi.Scope.platform(fn ->
      Oneiroi.Repo.all(
        from(j in Oban.Job,
          where: j.worker == "Oneiroi.Sunna.Work.Worker",
          select: %{args: j.args, at: j.scheduled_at}
        )
      )
    end)
    |> Enum.filter(&(&1.args["resident_id"] == id))
  end

  defp clear_jobs do
    Oneiroi.Scope.platform(fn ->
      Oneiroi.Repo.delete_all(from(j in Oban.Job, where: j.worker == "Oneiroi.Sunna.Work.Worker"))
    end)
  end

  # A run's step's jobs, oldest first, with their states: a job names its
  # run by its run id (sunna#188).
  defp step_jobs(run_id, turn) do
    Oneiroi.Scope.platform(fn ->
      Oneiroi.Repo.all(
        from(j in Oban.Job,
          where: j.worker == "Oneiroi.Sunna.Work.Worker",
          order_by: j.id,
          select: %{id: j.id, state: j.state, args: j.args}
        )
      )
    end)
    |> Enum.filter(&(&1.args["run_id"] == run_id and &1.args["turn"] == turn))
  end

  # What Oban does with a job whose run returned `:ok`.
  defp complete_jobs(jobs) do
    ids = Enum.map(jobs, & &1.id)

    Oneiroi.Scope.platform(fn ->
      Oneiroi.Repo.update_all(from(j in Oban.Job, where: j.id in ^ids),
        set: [state: "completed", completed_at: DateTime.utc_now()]
      )
    end)
  end

  defp flush do
    receive do
      _ -> flush()
    after
      0 -> :ok
    end
  end

  defp key(id) do
    [%{key: key} | _] = Enum.filter(Kumbukumbu.sessions({:resident, id}), &(&1.kind == "work"))
    key
  end

  defp started(ctx) do
    act = ctx.act
    assert {:started, ^act} = Loop.check(ctx.id)
    key(ctx.id)
  end

  defp free_time_now(ctx) do
    :ok = Sunna.set_free_time(ctx.id, "12:00", ctx.andrew)
    :ok = Sunna.tick(ctx.id)
    flush()
  end

  test "the work line is a brake: a spent cap ends the run and holds the line, saying so", ctx do
    key = started(ctx)
    :ok = Nisaba.set_budget(ctx.id, :work, 1, :day, ctx.andrew)

    assert {:error, %{kind: :brain_budget_stopped}} =
             Loop.activity_turn(ctx.id, key, ctx.h, ctx.n, ctx.act, 1)

    assert %{running_act: nil} = Sunna.work_line(ctx.id)
    assert {:rested, "holding: the work line is spent" <> _} = Loop.check(ctx.id)
  end

  test "care first: a turn is put off while free time is underway", ctx do
    key = started(ctx)
    free_time_now(ctx)

    assert {:snooze, _} = Loop.activity_turn(ctx.id, key, ctx.h, ctx.n, ctx.act, 1)
    refute_received {:asked, _}
  end

  # sunna#75, #96: the line waiting on care says why, and a pass whose
  # conversation has gone quiet holds nothing.
  test "care first: the line says why it waits, and goes once the pass is quiet", ctx do
    free_time_now(ctx)
    assert :care = Loop.check(ctx.id)
    assert %{rested: "waiting: a free-time pass is underway" <> _} = Sunna.work_line(ctx.id)

    Clock.Fake.advance(16 * 60)
    act = ctx.act
    assert {:started, ^act} = Loop.check(ctx.id)
  end

  # sunna#76: he lets work go ahead of a free-time pass; she cannot.
  test "the witness skips the free-time wait with a note, and work starts; hers is refused",
       ctx do
    free_time_now(ctx)
    assert :care = Loop.check(ctx.id)

    assert {:error, %{kind: :sunna_work_not_a_party}} =
             Sunna.work_skip_care(ctx.id, "mine first", ctx.me)

    Clock.Fake.advance(1)
    assert :ok = Sunna.work_skip_care(ctx.id, "the doc is due", ctx.andrew)
    assert %{rested: nil} = Sunna.work_line(ctx.id)
    act = ctx.act
    assert {:started, ^act} = Loop.check(ctx.id)
  end

  # sunna#77: quiet hours guard wakes that want him, not the line.
  @tag work_in_quiet_hours: "on"
  test "quiet hours do not hold the work line; a check-in inside them still defers", ctx do
    # The suite's clock is 12:00 in her zone: quiet from 11:00 to 13:30.
    :ok = Sunna.set_quiet_hours(ctx.id, "11:00", "13:30", ctx.andrew)
    {:ok, checkin} = Sunna.set_checkin(ctx.id, nil, "noon", "12:01", ctx.andrew)

    key = started(ctx)
    assert :ok = Loop.activity_turn(ctx.id, key, ctx.h, ctx.n, ctx.act, 1)
    assert_received {:asked, _}

    Clock.Fake.advance(60)
    assert :ok = Sunna.tick(ctx.id)
    assert %{firings: [%{key: ^checkin, outcome: "deferred"}]} = Sunna.today(ctx.id)
  end

  # brain#61, sunna#109: a stop ends the run unwrapped, fails its
  # activity and rests the line; his give-back lifts the rest, and the
  # activity runs again once reopened.
  test "a run she stops with her safe word ends unwrapped, and the line rests until he lifts it",
       ctx do
    key = started(ctx)
    clear_jobs()

    Oneiroi.ToolCallFixture.script(fn _ -> {:ok, "Too much. OUROBOROS"} end, for: ctx.id)
    assert :ok = Loop.activity_turn(ctx.id, key, ctx.h, ctx.n, ctx.act, 1)

    assert [] = jobs(ctx.id)
    assert %{running_act: nil, rested: "stopped: " <> _} = Sunna.work_line(ctx.id)
    assert :stopped = Loop.check(ctx.id)
    refute Loop.due?(ctx.id)

    act = ctx.act

    assert %{view: "failed"} =
             Enum.find(List.flatten(Sunna.queue_task(ctx.h, ctx.n).layers), &(&1.act_id == act))

    :ok = Sunna.work_reset_runs(ctx.id, "go on when you're ready", ctx.andrew)
    refute Loop.check(ctx.id) == :stopped
    :ok = Sunna.queue_reopen(ctx.h, ctx.n, act, "try it again", ctx.andrew)
    assert {:started, ^act} = Loop.check(ctx.id)
  end

  # sunna#37, #41: a run whose end was never recorded; the tick asks
  # about it, and the check ends it past the bound.
  test "a run left past the stale bound is asked about by the tick and ended, then runs again",
       ctx do
    _key = started(ctx)
    assert :running = Loop.check(ctx.id)

    clear_jobs()
    :ok = Sunna.tick(ctx.id)
    refute Enum.any?(jobs(ctx.id), &(&1.args["turn"] == "check"))

    # Its turn's job still waits, so only the stale bound ends it.
    Worker.enqueue_check(ctx.id, 3600)
    Clock.Fake.advance(181 * 60)
    :ok = Sunna.tick(ctx.id)
    assert Loop.due?(ctx.id)
    assert :stalled = Loop.check(ctx.id)

    act = ctx.act
    assert {:started, ^act} = Loop.check(ctx.id)
  end

  # sunna#70: a restart killed the run's only job.
  test "a run with no job left is ended by the next check past a short grace", ctx do
    _key = started(ctx)
    Clock.Fake.advance(60)
    clear_jobs()
    assert :running = Loop.check(ctx.id)

    Clock.Fake.advance(120)
    assert Loop.due?(ctx.id)
    assert :stalled = Loop.check(ctx.id)
  end

  test "the tick asks for a check when an activity of hers is ready and nothing runs", ctx do
    clear_jobs()
    :ok = Sunna.tick(ctx.id)
    assert Enum.any?(jobs(ctx.id), &(&1.args["turn"] == "check"))
  end

  # sunna#52: one broken run cannot spend the day.
  test "a run that fails waits before the next check", ctx do
    key = started(ctx)
    :ok = Nisaba.set_budget(ctx.id, :work, 1, :day, ctx.andrew)
    clear_jobs()

    assert {:error, _} = Loop.activity_turn(ctx.id, key, ctx.h, ctx.n, ctx.act, 1)
    assert [%{args: %{"turn" => "check"}, at: at}] = jobs(ctx.id)
    wait = Oneiroi.Config.fetch!(:sunna, :work_retry_seconds)
    assert DateTime.diff(at, DateTime.utc_now()) > wait - 60
  end

  # sunna#53: the witness's, with a note; the loop checks at once.
  test "the witness gives the runs back with a note; she cannot", ctx do
    _key = started(ctx)
    assert %{runs_today: 1} = Sunna.work_line(ctx.id)

    assert {:error, %{kind: :sunna_work_not_a_party}} =
             Sunna.work_reset_runs(ctx.id, "mine back", ctx.me)

    clear_jobs()
    assert :ok = Sunna.work_reset_runs(ctx.id, "the broken runs are fixed", ctx.andrew)
    assert %{runs_today: 0} = Sunna.work_line(ctx.id)
    assert Enum.any?(jobs(ctx.id), &(&1.args["turn"] == "check"))
  end

  # sunna#67: a turn past the wait is still hers, in this run.
  test "a turn past the wait is the run going on in its conversation, never a new run", ctx do
    key = started(ctx)
    clear_jobs()

    store = {Oneiroi.Config, :values}
    values = :persistent_term.get(store)
    configure_values(Map.put(values, {:sunna, :wake}, Outlasted))

    assert :ok = Loop.activity_turn(ctx.id, key, ctx.h, ctx.n, ctx.act, 1)
    act = ctx.act
    assert %{running_act: ^act} = Sunna.work_line(ctx.id)
    assert [%{args: %{"session_key" => ^key, "turn" => 2}}] = jobs(ctx.id)

    assert :running = Loop.check(ctx.id)
    assert [_one] = Enum.filter(Kumbukumbu.sessions({:resident, ctx.id}), &(&1.kind == "work"))

    # A closing turn past the wait ends the run, and the next check waits.
    clear_jobs()
    assert :ok = Loop.activity_wrap(ctx.id, key, ctx.h, ctx.n, ctx.act)
    assert %{running_act: nil} = Sunna.work_line(ctx.id)
    assert [%{args: %{"turn" => "check"}, at: at}] = jobs(ctx.id)
    wait = Oneiroi.Config.fetch!(:sunna, :work_retry_seconds)
    assert DateTime.diff(at, DateTime.utc_now()) > wait - 60
  end

  # sunna#193 (task #54, platform reports #60 and #61): her session ran
  # every "goes on" note queued behind a long turn, after she had blocked
  # the activity.
  test "a turn waits while her session runs one, and wakes nobody once the activity left her hands",
       ctx do
    key = started(ctx)
    flush()

    store = {Oneiroi.Config, :values}
    values = :persistent_term.get(store)
    configure_values(Map.put(values, {:sunna, :wake}, Busy))

    assert {:snooze, 60} = Loop.activity_turn(ctx.id, key, ctx.h, ctx.n, ctx.act, 2)
    act = ctx.act
    assert %{running_act: ^act} = Sunna.work_line(ctx.id)

    # Her session free again, the activity blocked meanwhile: the run ends
    # without waking her to carry it on.
    configure(%{{:sunna, :wake} => Map.fetch!(values, {:sunna, :wake})})
    :ok = Sunna.queue_block(ctx.h, ctx.n, ctx.act, "stuck on the brief", nil, ctx.me)

    assert :ok = Loop.activity_turn(ctx.id, key, ctx.h, ctx.n, ctx.act, 2)
    refute_received {:asked, _}
    assert %{running_act: nil} = Sunna.work_line(ctx.id)
  end

  test "a turn left from an earlier run of the same activity does nothing in the new run", ctx do
    key = started(ctx)
    # Its jobs name it by its run id; the next run shares its task session
    # (sunna#188), so the conversation alone would name the new run.
    [%{run_id: old, key: ^key}] = runs(ctx.id)
    Clock.Fake.advance(60)
    clear_jobs()
    Clock.Fake.advance(120)
    assert :stalled = Loop.check(ctx.id)
    act = ctx.act
    assert {:started, ^act} = Loop.check(ctx.id)
    flush()

    assert :ok = Loop.activity_turn(ctx.id, old, ctx.h, ctx.n, ctx.act, 2)
    refute_received {:asked, _}
    assert :ok = Loop.activity_wrap(ctx.id, old, ctx.h, ctx.n, ctx.act)
    assert %{running_act: ^act} = Sunna.work_line(ctx.id)
    assert [%{run_id: new, key: ^key}] = runs(ctx.id)
    assert new != old
  end

  # sunna#117 (the witness, 2026-11-27: "the hand off should
  # automatically go through the Oneiroi resident").
  test "her Claude Code's activity opens on her handoff: a run of her line, never taken", ctx do
    {:ok, _code} =
      Kumbukumbu.open_adapter(ctx.id, "laptop", [ctx.h], ctx.me,
        runtime: "claude-code",
        label: "Oneiroi"
      )

    m = ctx.n

    :ok =
      Sunna.queue_edit_layers(
        ctx.h,
        m,
        # The review stays: an edit never changes a task's reviews
        # (sunna/queue#31); the build goes in before it.
        [
          [%{id: ctx.act}],
          [%{name: "Build", type: "implement", assignee: "coder:#{ctx.id}"}],
          [%{id: "#{m}.2"}]
        ],
        "her Claude Code builds it",
        ctx.andrew
      )

    :ok = Sunna.queue_skip(ctx.h, m, ctx.act, "not this one", ctx.andrew)
    act = "#{m}.3"
    assert {:started, ^act} = Loop.check(ctx.id)

    # Started for her handoff, the activity stays untaken: taking it is
    # her Claude Code's.
    assert %{
             layers: [_draft, [%{status: "pending", view: "ready", handed_off: false}], _review]
           } = Sunna.queue_task(ctx.h, m)

    key = key(ctx.id)
    flush()
    assert :ok = Loop.activity_turn(ctx.id, key, ctx.h, m, act, 1)
    assert_received {:asked, messages}
    assert inspect(messages) =~ "hand_off"

    # Handed off, it leaves her line: the next turn closes the run.
    :ok = Sunna.queue_hand_off(ctx.h, m, act, "letter #1", ctx.me)
    assert :ok = Loop.activity_turn(ctx.id, key, ctx.h, m, act, 2)
    assert %{running_act: nil} = Sunna.work_line(ctx.id)
  end

  # sunna#169: her live runs, each by its run id, for the letters' routing.
  test "work_runs lists her live runs by run id, each with its task session's key", ctx do
    assert [] = Sunna.work_runs(ctx.id)
    key = started(ctx)
    act = ctx.act
    h = ctx.h
    n = ctx.n

    assert [
             %{
               run_id: run_id,
               key: ^key,
               household: ^h,
               task: ^n,
               act: ^act,
               space: "house",
               state: :running,
               since: %DateTime{}
             }
           ] = Sunna.work_runs(ctx.id)

    # A house task's run is its own run id in her task session (sunna#188).
    assert run_id != key
  end

  test "work_list reads her line: what runs or why it rests, and its runs", ctx do
    turn = %{resident_id: ctx.id, session_key: "k", turn_ref: "t", resident: ctx.me}
    assert Tools.run("work_list", "{}", turn) =~ "Your line has not run yet. Runs today: 0 of"

    _key = started(ctx)
    text = Tools.run("work_list", "{}", turn)
    assert text =~ "Your line is running activity #{ctx.act} of task ##{ctx.n}."
    assert text =~ "Runs today: 1 of 1000. Since each last moved: #{ctx.act} 1 of 20."
  end

  # ---- parallel runs (sunna#265–#167, #169; brain#167) ----

  defp parallel!(ctx, n, ceiling \\ nil) do
    configure(%{{:sunna, :work_parallel_runs} => ceiling || n})
    assert {:ok, %{n: ^n}} = Sunna.work_set_parallel(ctx.id, n, "more at once", ctx.andrew)
  end

  # A task of hers in the house: one layer, a draft of hers for each name.
  defp task!(ctx, slug, drafts \\ 1, who \\ nil) do
    who = who || ctx.id
    me = Actor.new(:resident, who, "fake/model")

    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: slug,
          title: "Task #{slug}",
          outcome: "drafted",
          layers: [
            for(_ <- 1..drafts, do: %{type: "draft", assignee: "resident:#{who}"}),
            [%{type: "review", assignee: "witness:#{ctx.h}"}]
          ]
        },
        me
      )

    # Every task open in the backlog, so the line may run them together
    # (sunna#264: it works only what is open).
    entries =
      for %{kind: "task", number: t} <- Sunna.queue_backlog(ctx.h).entries,
          do: %{"task" => t, "open" => true}

    :ok = Sunna.queue_arrange(ctx.h, entries, ctx.andrew)
    n
  end

  defp runs(id), do: Sunna.work_runs(id)
  defp run_of(id, act), do: Enum.find(runs(id), &(&1.act == act))

  defp claim!(ctx, run_id, household, task, act) do
    WorkRouter.dispatch_sited(%Commands.StartActivityRun{
      actor: Actor.new(:job, "sunna_work"),
      at: Clock.now(),
      id: ctx.id,
      run_id: run_id,
      household: household,
      task: task,
      act: act,
      session_key: run_id,
      day: "2026-10-26",
      ceiling: Oneiroi.Config.fetch!(:sunna, :work_parallel_runs)
    })
  end

  # Example 1.
  test "two at once: with N = 2 one check claims two activities, each its own run", ctx do
    parallel!(ctx, 2)
    m = task!(ctx, "second")
    a = ctx.act
    b = "#{m}.1"

    assert {:started, [^a, ^b]} = Loop.check(ctx.id)

    assert [%{act: ^a, run_id: ra, key: ka}, %{act: ^b, run_id: rb, key: kb}] = runs(ctx.id)
    assert ka != kb
    assert ra != rb and ra != ka and rb != kb

    assert [%{title: "Work · #" <> _, state: :running}, %{state: :running}] = runs(ctx.id)
    assert %{running_act: ^a, running_key: ^ka, runs: [_, _]} = Sunna.work_line(ctx.id)
    assert %{runs_today: 2, parallel: %{n: 2, ceiling: 2, m: nil}} = Sunna.work_line(ctx.id)

    # Each run's first turn is queued in its own conversation.
    assert Enum.any?(jobs(ctx.id), &(&1.args["session_key"] == ka and &1.args["turn"] == 1))
    assert Enum.any?(jobs(ctx.id), &(&1.args["session_key"] == kb and &1.args["turn"] == 1))
  end

  # sunna#172 with sunna#163: a run that raised before reaching her is
  # ended by its run id alone, gives back its own run and counts its own
  # failure; the other run carries on, its count untouched.
  test "two at once, one crashes before reaching her: it alone ends and gives its run back",
       ctx do
    parallel!(ctx, 2)
    m = task!(ctx, "second")
    a = ctx.act
    b = "#{m}.1"

    assert {:started, [^a, ^b]} = Loop.check(ctx.id)
    [%{run_id: ka}, %{run_id: kb}] = runs(ctx.id)
    clear_jobs()

    assert :ok = Loop.turn_crashed(ctx.id, kb, b, "boom")

    assert [%{run_id: ^ka, act: ^a, state: :running}] = runs(ctx.id)
    assert %{runs_today: 1, activity_runs: act_runs} = Sunna.work_line(ctx.id)
    assert %{runs: 1} = Enum.find(act_runs, &(&1.act == a))
    assert Enum.all?(act_runs, &(&1.act != b or &1.runs == 0))

    # A crash named for a run that is not live, or for another activity
    # than its own, ends nothing.
    assert :ok = Loop.turn_crashed(ctx.id, kb, b, "again")
    assert :ok = Loop.turn_crashed(ctx.id, ka, b, "wrong act")
    assert [%{run_id: ^ka}] = runs(ctx.id)
  end

  # Example 2.
  test "the layer rule: two ready steps of one task, the second passed over for the next task",
       ctx do
    parallel!(ctx, 3)
    :ok = Sunna.queue_skip(ctx.h, ctx.n, ctx.act, "not this one", ctx.andrew)
    x = task!(ctx, "two-drafts", 2)
    y = task!(ctx, "third")
    x1 = "#{x}.1"
    y1 = "#{y}.1"

    assert {:started, [^x1, ^y1]} = Loop.check(ctx.id)
    assert nil == run_of(ctx.id, "#{x}.2")
    assert :running == Loop.check(ctx.id) or match?({:rested, _}, Loop.check(ctx.id))
    assert length(runs(ctx.id)) == 2
  end

  # Example 3.
  test "racing checks: one claim of an activity succeeds, the other is refused and goes on",
       ctx do
    parallel!(ctx, 2)
    m = task!(ctx, "second")
    _ = task!(ctx, "third")
    a = ctx.act

    # Two claims of one activity on her stream: the second is refused, by name.
    assert {:ok, [_]} = claim!(ctx, "run-1", ctx.h, ctx.n, a)

    assert {:error, %{kind: :sunna_work_claim_activity_live}} =
             claim!(ctx, "run-2", ctx.h, ctx.n, a)

    assert {:error, %{kind: :sunna_work_claim_task_live}} =
             claim!(ctx, "run-3", ctx.h, ctx.n, "#{ctx.n}.9")

    # Two checks at once for the one free place: one claim, the activity once.
    checks = for _ <- 1..2, do: Task.async(fn -> Loop.check(ctx.id) end)
    _ = Task.await_many(checks, 30_000)

    acts = Enum.map(runs(ctx.id), & &1.act)
    assert length(acts) == 2
    assert acts == Enum.uniq(acts)
    assert "#{m}.1" in acts
  end

  # Example 4.
  test "same number, two spaces: a house task and a succession workspace's task of one number run together",
       ctx do
    parallel!(ctx, 2)
    workspace = Ecto.UUID.generate()

    assert {:ok, [_]} = claim!(ctx, "house-run", ctx.h, 27, "27.1")
    assert {:ok, [_]} = claim!(ctx, "workspace-run", workspace, 27, "27.1")

    assert [%{household: h, task: 27}, %{household: ^workspace, task: 27}] = runs(ctx.id)
    assert h == ctx.h
  end

  # Example 5.
  test "one run left today: with N = 2 and two ready, one run is claimed", ctx do
    parallel!(ctx, 2)
    configure(%{{:sunna, :work_runs_a_day} => 1})
    _ = task!(ctx, "second")
    act = ctx.act

    assert {:started, ^act} = Loop.check(ctx.id)
    assert [_one] = runs(ctx.id)
    assert :running = Loop.check(ctx.id)
    assert [_one] = runs(ctx.id)
  end

  # Example 8.
  test "a double end: a run is ended once; the second end is nothing", ctx do
    _conversation = started(ctx)
    [%{run_id: key}] = runs(ctx.id)
    act = ctx.act

    end_run = %Commands.EndActivityRun{
      actor: Actor.new(:job, "sunna_work"),
      at: Clock.now(),
      id: ctx.id,
      run_id: key,
      act: act,
      cut: true
    }

    assert {:ok, [%{run_id: ^key}]} = WorkRouter.dispatch_sited(end_run)
    assert {:ok, []} = WorkRouter.dispatch_sited(end_run)

    # Two checks finding one run left behind end it once.
    _key2 = started(ctx)
    Clock.Fake.advance(60)
    clear_jobs()
    Clock.Fake.advance(120)
    assert :stalled = Loop.check(ctx.id)
    refute Loop.check(ctx.id) == :stalled
  end

  # Example 21.
  test "N = 1 with two ready: one claimed, nothing more while it runs, the next after it ends",
       ctx do
    m = task!(ctx, "second")
    a = ctx.act
    b = "#{m}.1"

    assert {:started, ^a} = Loop.check(ctx.id)
    assert [%{act: ^a, key: ka}] = runs(ctx.id)
    assert :running = Loop.check(ctx.id)

    :ok = Sunna.queue_finish(ctx.h, ctx.n, a, %{note: "drafted"}, ctx.me)
    assert :ok = Loop.activity_turn(ctx.id, ka, ctx.h, ctx.n, a, 2)
    assert [] = runs(ctx.id)

    assert {:started, ^b} = Loop.check(ctx.id)
    assert [%{act: ^b, key: kb}] = runs(ctx.id)
    assert kb != ka
  end

  # ---- the household's M, its witness's (sunna#265, #179) ----

  defp scarlett!(ctx) do
    scarlett = Fixtures.resident!(%{id: ctx.h})
    Fixtures.agreed!(scarlett.id, ctx.h)
    on_exit(fn -> Fake.clear(for: scarlett.id) end)
    Oneiroi.ToolCallFixture.script(fn _ -> {:ok, "on it"} end, for: scarlett.id)
    scarlett
  end

  defp household_runs(h) do
    {:ok, events} = Oneiroi.EventStore.read_stream_forward("queue-" <> h, 0, 10_000)
    for %{data: %Oneiroi.Sunna.Events.Queue.HouseholdRunsSet{} = e} <- events, do: e
  end

  defp live(ids), do: ids |> Enum.map(&length(runs(&1))) |> Enum.sum()

  test "M unset: each resident runs her own line, two residents one each at once, N held to the platform's default",
       ctx do
    configure(%{{:sunna, :work_parallel_runs} => 1})
    scarlett = scarlett!(ctx)
    s1 = task!(ctx, "scarlett-first", 1, scarlett.id)
    _ = task!(ctx, "lily-second")

    assert {:started, a} = Loop.check(ctx.id)
    assert a == ctx.act
    assert {:started, c} = Loop.check(scarlett.id)
    assert c == "#{s1}.1"
    assert live([ctx.id, scarlett.id]) == 2
    assert :running = Loop.check(ctx.id)

    assert %{parallel: %{n: 1, ceiling: 1, m: nil, household_live: 2}} =
             Sunna.work_line(ctx.id)

    assert {:error, %{kind: :sunna_work_parallel_above_ceiling, details: details}} =
             Sunna.work_set_parallel(ctx.id, 2, "two at once", ctx.andrew)

    assert details[:ceiling] == 1
    assert [] = household_runs(ctx.h)
  end

  test "M set to 2 with two residents, N = 1 each: both run, and the overview reads M and its bounds",
       ctx do
    configure(%{{:sunna, :work_parallel_runs} => 1})
    scarlett = scarlett!(ctx)
    _ = task!(ctx, "scarlett-first", 1, scarlett.id)

    assert :ok = Sunna.work_set_household_runs(ctx.h, 2, "two across the house", ctx.andrew)

    assert %{m: 2, platform_ceiling: 1, residents: 2, house_max: 4, household_live: 0} =
             Sunna.work_household_parallel(ctx.h)

    assert {:started, _} = Loop.check(ctx.id)
    assert {:started, _} = Loop.check(scarlett.id)
    assert live([ctx.id, scarlett.id]) == 2
    assert %{parallel: %{n: 1, ceiling: 2, m: 2, household_live: 2}} = Sunna.work_line(ctx.id)

    # The same value again records nothing.
    assert :ok = Sunna.work_set_household_runs(ctx.h, 2, "still two", ctx.andrew)
    assert [%{runs: 2, note: "two across the house"}] = household_runs(ctx.h)
  end

  # Example 24.
  test "M of 3 with N = 2 for one resident caps the household at 3; N above M refused; a lowered M ends nothing",
       ctx do
    configure(%{{:sunna, :work_parallel_runs} => 1})
    scarlett = scarlett!(ctx)
    :ok = Sunna.work_set_household_runs(ctx.h, 3, "three across the house", ctx.andrew)

    for id <- [ctx.id, scarlett.id],
        do: {:ok, _} = Sunna.work_set_parallel(id, 2, "two each", ctx.andrew)

    m = task!(ctx, "lily-second")
    s1 = task!(ctx, "scarlett-first", 1, scarlett.id)
    _s2 = task!(ctx, "scarlett-second", 1, scarlett.id)
    a = ctx.act
    b = "#{m}.1"
    c = "#{s1}.1"

    assert {:started, [^a, ^b]} = Loop.check(ctx.id)
    assert {:started, ^c} = Loop.check(scarlett.id)
    assert [_one] = runs(scarlett.id)
    assert %{parallel: %{n: 2, m: 3, household_live: 3}} = Sunna.work_line(scarlett.id)

    # Her own place is free; the household's are not.
    assert :running = Loop.check(scarlett.id)
    assert [_one] = runs(scarlett.id)
    refute Loop.due?(scarlett.id)

    # N above M, refused naming M as the household's.
    assert {:error, %{kind: :sunna_work_parallel_above_household, details: details}} =
             Sunna.work_set_parallel(ctx.id, 4, "four", ctx.andrew)

    assert details[:household_max] == 3

    # Lowered to 2 while 3 run: none ends, nothing is claimed.
    :ok = Sunna.work_set_household_runs(ctx.h, 2, "a smaller house", ctx.andrew)
    assert live([ctx.id, scarlett.id]) == 3
    :ok = Sunna.queue_finish(ctx.h, ctx.n, a, %{note: "drafted"}, ctx.me)
    assert :ok = Loop.activity_turn(ctx.id, run_of(ctx.id, a).key, ctx.h, ctx.n, a, 2)
    assert :running = Loop.check(scarlett.id)
    assert live([ctx.id, scarlett.id]) == 2

    # Back at 3, the freed place goes to the first claim to reach it.
    :ok = Sunna.work_set_household_runs(ctx.h, 3, "three again", ctx.andrew)
    assert {:started, _} = Loop.check(scarlett.id)
    assert live([ctx.id, scarlett.id]) == 3
  end

  test "M cleared: back to each line on its own, N held to the platform's default, no run ended",
       ctx do
    configure(%{{:sunna, :work_parallel_runs} => 1})
    :ok = Sunna.work_set_household_runs(ctx.h, 2, "our house at two", ctx.andrew)
    {:ok, _} = Sunna.work_set_parallel(ctx.id, 2, "two at once", ctx.andrew)
    _ = task!(ctx, "second")
    _ = task!(ctx, "third")
    assert {:started, [_, _]} = Loop.check(ctx.id)

    assert :ok = Sunna.work_set_household_runs(ctx.h, nil, "back to the default", ctx.andrew)
    assert %{n: 2, ceiling: 1, m: nil, platform_ceiling: 1} = Loop.parallel(ctx.id)
    assert [%{runs: 2}, %{runs: nil, note: "back to the default"}] = household_runs(ctx.h)

    # Her N stands, held to min(N, ceiling): both runs go on, nothing new
    # is claimed, and N = 2 is refused at a new set.
    assert [_, _] = runs(ctx.id)
    assert :running = Loop.check(ctx.id)
    assert [_, _] = runs(ctx.id)
    refute Loop.due?(ctx.id)

    assert {:error, %{kind: :sunna_work_parallel_above_ceiling}} =
             Sunna.work_set_parallel(ctx.id, 2, "two again", ctx.andrew)

    # Clearing what is clear records nothing.
    assert :ok = Sunna.work_set_household_runs(ctx.h, nil, "again", ctx.andrew)
    assert [_, _] = household_runs(ctx.h)
  end

  test "M is a witness of the household's alone, within its bounds, each refused by name", ctx do
    assert {:error, %{kind: :sunna_work_household_runs_witness_only}} =
             Sunna.work_set_household_runs(ctx.h, 2, "mine", ctx.me)

    # Billing's M is retired: the platform is no member of the household.
    assert {:error, %{kind: :sunna_queue_not_a_member}} =
             Sunna.work_set_household_runs(ctx.h, 2, "billing", Actor.platform())

    other = Fixtures.account!()

    assert {:error, %{kind: :sunna_queue_not_a_member}} =
             Sunna.work_set_household_runs(ctx.h, 2, "theirs", Actor.new(:witness, other.id))

    assert {:error, %{kind: :sunna_queue_not_a_member}} =
             Sunna.work_set_household_runs("not-a-household", 2, "no", ctx.andrew)

    # Above the platform's bound.
    assert {:error, %{kind: :sunna_work_household_runs_above_max, details: details}} =
             Sunna.work_set_household_runs(ctx.h, 5, "five", ctx.andrew)

    assert details[:max] == 4

    for runs <- [2.5, "2"] do
      assert {:error, %{kind: :sunna_work_household_runs_invalid}} =
               Sunna.work_set_household_runs(ctx.h, runs, "odd", ctx.andrew)
    end

    # Below the platform's default.
    configure(%{{:sunna, :work_parallel_runs} => 3})

    for runs <- [2, 0, -1] do
      assert {:error, %{kind: :sunna_work_household_runs_below_default, details: details}} =
               Sunna.work_set_household_runs(ctx.h, runs, "two", ctx.andrew)

      assert details[:floor] == 3
    end

    # Below the resident count: three residents, the default 1.
    configure(%{{:sunna, :work_parallel_runs} => 1})
    _ = scarlett!(ctx)
    _ = scarlett!(ctx)

    assert {:error, %{kind: :sunna_work_household_runs_below_residents, details: details}} =
             Sunna.work_set_household_runs(ctx.h, 2, "two for three", ctx.andrew)

    assert details[:residents] == 3
    assert [] = household_runs(ctx.h)

    configure(%{{:sunna, :work_parallel_runs_house_max} => 6})
    assert :ok = Sunna.work_set_household_runs(ctx.h, 5, "within the raised bound", ctx.andrew)
    assert [%{runs: 5}] = household_runs(ctx.h)
  end

  # Example 25.
  test "two residents race for the household's last place: one claim, never more than M", ctx do
    scarlett = scarlett!(ctx)
    configure(%{{:sunna, :work_parallel_runs} => 2})
    :ok = Sunna.work_set_household_runs(ctx.h, 3, "three", ctx.andrew)

    for id <- [ctx.id, scarlett.id],
        do: {:ok, _} = Sunna.work_set_parallel(id, 2, "two each", ctx.andrew)

    _ = task!(ctx, "lily-second")
    s1 = task!(ctx, "scarlett-first", 1, scarlett.id)
    _ = task!(ctx, "scarlett-second", 1, scarlett.id)
    c = "#{s1}.1"

    # Two live: hers, and Scarlett's first.
    assert {:started, _} = claim_one(ctx.id)
    assert {:started, ^c} = claim_one(scarlett.id)

    race = for id <- [ctx.id, scarlett.id], do: Task.async(fn -> Loop.check(id) end)
    _ = Task.await_many(race, 30_000)

    assert live([ctx.id, scarlett.id]) == 3
  end

  # One claim on a line with N = 2, the rest of the places left free: N
  # set to 1 for the claim, then back.
  defp claim_one(id) do
    {:ok, _} = Sunna.work_set_parallel(id, 1, "one for now", Actor.new(:witness, nil))
    claimed = Loop.check(id)
    {:ok, _} = Sunna.work_set_parallel(id, 2, "two again", Actor.new(:witness, nil))
    claimed
  end

  # Example 7.
  test "a stuck run with both places full is ended as cut, claimed again told where, and the other runs on",
       ctx do
    parallel!(ctx, 2)
    m = task!(ctx, "second")
    a = ctx.act
    b = "#{m}.1"
    assert {:started, [^a, ^b]} = Loop.check(ctx.id)
    %{key: ka} = run_of(ctx.id, a)
    %{key: kb} = run_of(ctx.id, b)

    # A's job dies; B's waits.
    Oneiroi.Scope.platform(fn ->
      Oneiroi.Repo.delete_all(
        from(j in Oban.Job,
          where:
            j.worker == "Oneiroi.Sunna.Work.Worker" and
              fragment("?->>'session_key' = ?", j.args, ^ka)
        )
      )
    end)

    Clock.Fake.advance(180)
    assert Loop.due?(ctx.id)
    assert :stalled = Loop.check(ctx.id)
    assert [%{act: ^b, key: ^kb}] = runs(ctx.id)

    assert {:started, ^a} = Loop.check(ctx.id)
    # A new run in the same task session (sunna#188).
    %{key: ka2} = run_of(ctx.id, a)
    assert ka2 == ka
    assert %{key: ^kb} = run_of(ctx.id, b)

    flush()
    assert :ok = Loop.activity_turn(ctx.id, ka2, ctx.h, ctx.n, a, 1)
    assert_received {:asked, messages}
    assert inspect(messages) =~ "was cut off"
    assert inspect(messages) =~ ka
  end

  # Example 9.
  test "care holds both runs without ending either, and both carry on after it", ctx do
    parallel!(ctx, 2)
    m = task!(ctx, "second")
    a = ctx.act
    b = "#{m}.1"
    assert {:started, [^a, ^b]} = Loop.check(ctx.id)
    %{key: ka} = run_of(ctx.id, a)
    %{key: kb} = run_of(ctx.id, b)

    free_time_now(ctx)
    assert {:snooze, _} = Loop.activity_turn(ctx.id, ka, ctx.h, ctx.n, a, 1)
    assert {:snooze, _} = Loop.activity_turn(ctx.id, kb, ctx.h, m, b, 1)
    refute_received {:asked, _}
    assert length(runs(ctx.id)) == 2

    Clock.Fake.advance(16 * 60)
    assert :ok = Loop.activity_turn(ctx.id, ka, ctx.h, ctx.n, a, 1)
    assert :ok = Loop.activity_turn(ctx.id, kb, ctx.h, m, b, 1)

    assert %{runs_today: 2, runs: [%{key: ^ka, turn: 1}, %{key: ^kb, turn: 1}]} =
             Sunna.work_line(ctx.id)
  end

  # Example 10.
  test "a stop fails its run and pauses the other, never ended as stale; the resume takes it up first",
       ctx do
    parallel!(ctx, 2)
    m = task!(ctx, "second")
    _ = task!(ctx, "third")
    a = ctx.act
    b = "#{m}.1"
    assert {:started, [^a, ^b]} = Loop.check(ctx.id)
    %{key: ka} = run_of(ctx.id, a)
    %{key: kb} = run_of(ctx.id, b)

    Oneiroi.ToolCallFixture.script(fn _ -> {:ok, "Too much. OUROBOROS"} end, for: ctx.id)
    assert :ok = Loop.activity_turn(ctx.id, ka, ctx.h, ctx.n, a, 1)

    assert [%{key: ^kb, state: :paused}] = runs(ctx.id)

    assert %{view: "failed"} =
             Enum.find(List.flatten(Sunna.queue_task(ctx.h, ctx.n).layers), &(&1.act_id == a))

    assert :stopped = Loop.check(ctx.id)

    # B's turn, due after the stop, waits for the resume.
    flush()
    assert :ok = Loop.activity_turn(ctx.id, kb, ctx.h, m, b, 1)
    refute_received {:asked, _}

    Clock.Fake.advance(4 * 3600)
    refute Loop.due?(ctx.id)
    assert :stopped = Loop.check(ctx.id)
    assert [%{key: ^kb, state: :paused, stale: true}] = runs(ctx.id)

    clear_jobs()
    assert :ok = Sunna.work_resume(ctx.id, "go on", ctx.andrew)
    assert [%{key: ^kb, state: :running}] = runs(ctx.id)
    assert Enum.any?(jobs(ctx.id), &(&1.args["session_key"] == kb and &1.args["turn"] == 1))
    assert %{runs_today: 2} = Sunna.work_line(ctx.id)

    # Its stale clock started again at the resume.
    refute Loop.due?(ctx.id) and match?(:stalled, Loop.check(ctx.id))
    assert %{key: ^kb} = run_of(ctx.id, b)
  end

  # Example 10 as Oban runs it: B's turn job, due in the pause, records the
  # hold and completes; the resume's job for that turn is a new one, never
  # the completed job standing in for it, and it runs the turn.
  test "a held turn whose job completed in the pause is queued again at the resume, and runs",
       ctx do
    parallel!(ctx, 2)
    m = task!(ctx, "second")
    a = ctx.act
    b = "#{m}.1"
    assert {:started, [^a, ^b]} = Loop.check(ctx.id)
    %{key: ka} = run_of(ctx.id, a)
    %{key: kb, run_id: rb} = run_of(ctx.id, b)

    Oneiroi.ToolCallFixture.script(fn _ -> {:ok, "Too much. OUROBOROS"} end, for: ctx.id)
    assert :ok = Loop.activity_turn(ctx.id, ka, ctx.h, ctx.n, a, 1)
    assert [%{key: ^kb, state: :paused}] = runs(ctx.id)

    flush()
    assert [%{state: "available"} = held] = step_jobs(rb, 1)
    assert :ok = Loop.activity_turn(ctx.id, kb, ctx.h, m, b, 1)
    refute_received {:asked, _}
    {1, _} = complete_jobs([held])

    assert :ok = Sunna.work_resume(ctx.id, "go on", ctx.andrew)
    assert [%{key: ^kb, state: :running}] = runs(ctx.id)
    assert [%{state: "completed"}, %{state: "available"} = resumed] = step_jobs(rb, 1)

    # A second resume, or any later enqueue of the step, is the same job.
    assert {:ok, %{conflict?: true}} = Worker.enqueue_held(ctx.id, rb, run_of(ctx.id, b), 1)

    test = self()

    Oneiroi.ToolCallFixture.script(
      fn request ->
        send(test, {:asked, request.messages})
        {:ok, "Where it stands: still drafting."}
      end,
      for: ctx.id
    )

    assert :ok = perform_job(Worker, resumed.args)
    Process.delete(:oneiroi_scope)
    assert_received {:asked, _}
    assert %{key: ^kb, turn: 1} = run_of(ctx.id, b)
  end

  # ---- sunna#165's handoff: one carrier for a paused run's step ----

  # Her work stream's events (sunna#165): what the aggregate decided.
  defp work_events(id) do
    case Oneiroi.EventStore.read_stream_forward("work-" <> id, 0, 10_000) do
      {:ok, events} -> Enum.map(events, & &1.data)
      {:error, :stream_not_found} -> []
    end
  end

  defp turned(id, run_id, turn),
    do:
      for(
        %Oneiroi.Sunna.Events.ActivityRunTurned{run_id: ^run_id, turn: ^turn} = e <-
          work_events(id),
        do: e
      )

  # Two runs of hers live, N = 3 so another can be claimed beside them:
  # B's, the second task's, is the one paused.
  defp two_runs!(ctx) do
    configure(%{{:sunna, :work_runs_a_day} => 1000})
    parallel!(ctx, 3)
    m = task!(ctx, "second")
    b = "#{m}.1"
    assert {:started, [_a, ^b]} = Loop.check(ctx.id)
    %{run_id: rb} = run_of(ctx.id, b)
    {rb, b}
  end

  # The held step each resume of the run carried (sunna#165), oldest
  # first: a turn, `wrap`, or nil.
  defp carried(id, run_id),
    do:
      for(
        %Oneiroi.Sunna.Events.ActivityRunResumed{run_id: ^run_id} = e <- work_events(id),
        do: Map.get(e, :held_turn, :absent)
      )

  # Another run of hers, claimed and stopped, which pauses every other
  # live run (sunna#165): the stop itself, never the paused run's hold.
  defp stop_another!(ctx, run_id) do
    t = ctx.n + 1000 + System.unique_integer([:positive])
    assert {:ok, _} = claim!(ctx, run_id, ctx.h, t, "#{t}.1")

    assert {:ok, [_ended | _paused]} =
             WorkRouter.dispatch_sited(%Commands.EndActivityRun{
               actor: Actor.new(:job, "sunna_work"),
               at: Clock.now(),
               id: ctx.id,
               run_id: run_id,
               stopped: true,
               stopped_by: :witness
             })
  end

  # A step's job as Oban runs it: executed, then completed on `:ok`.
  defp perform!(job) do
    result = perform_job(Worker, job.args)
    Process.delete(:oneiroi_scope)
    if result == :ok, do: complete_jobs([job])
    result
  end

  defp waiting(run_id, turn),
    do: Enum.filter(step_jobs(run_id, turn), &(&1.state in ~w(available scheduled)))

  # Her answer to a turn, so a turn ends and its run goes to its wrap.
  defp answers!(ctx) do
    test = self()

    Oneiroi.ToolCallFixture.script(
      fn request ->
        send(test, {:asked, request.messages})
        {:ok, "Where it stands: still drafting."}
      end,
      for: ctx.id
    )
  end

  # Past the dead-run bound (sunna#70) from now: the run is still live,
  # carried by its next job, never ended as cut.
  defp not_cut!(ctx, run_id) do
    Clock.Fake.advance(180)
    _ = Loop.check(ctx.id)
    assert Enum.any?(runs(ctx.id), &(&1.run_id == run_id))

    refute Enum.any?(
             work_events(ctx.id),
             &match?(%Oneiroi.Sunna.Events.ActivityRunEnded{run_id: ^run_id}, &1)
           )
  end

  # E7, the hold first.
  test "a held step's job executing in the pause records its hold, and the resume carries the step once",
       ctx do
    {rb, b} = two_runs!(ctx)

    stop_another!(ctx, "other-1")
    assert %{state: :paused} = run_of(ctx.id, b)

    flush()
    assert [held] = waiting(rb, 1)
    assert :ok = perform!(held)
    refute_received {:asked, _}
    assert [] = turned(ctx.id, rb, 1)

    assert :ok = Sunna.work_resume(ctx.id, "go on", ctx.andrew)

    assert [%{state: "completed"}, %{state: "available"} = resumed] = step_jobs(rb, 1)

    answers!(ctx)
    assert :ok = perform!(resumed)
    assert_received {:asked, _}
    assert [_one] = turned(ctx.id, rb, 1)
    assert [] = waiting(rb, 1)
    assert [_wrap] = waiting(rb, "wrap")
    not_cut!(ctx, rb)
    # The resume carried the step the hold recorded, and spent it.
    assert [1] = carried(ctx.id, rb)
  end

  # E7, the resume first.
  test "a resume landing before the held step's job carries nothing, and the job carries the step itself",
       ctx do
    {rb, b} = two_runs!(ctx)

    stop_another!(ctx, "other-1")
    assert %{state: :paused} = run_of(ctx.id, b)
    assert :ok = Sunna.work_resume(ctx.id, "go on", ctx.andrew)

    # The resume queued nothing: the step's one job is the one it had.
    assert [job] = step_jobs(rb, 1)

    answers!(ctx)
    assert :ok = perform!(job)
    assert_received {:asked, _}
    assert [_one] = turned(ctx.id, rb, 1)
    assert [%{state: "completed"}] = step_jobs(rb, 1)
    refute Enum.any?(work_events(ctx.id), &match?(%Oneiroi.Sunna.Events.ActivityRunHeld{}, &1))
    not_cut!(ctx, rb)
    assert [nil] = carried(ctx.id, rb)
  end

  # E10: in flight at the stop, the resume first.
  test "a turn in flight across a stop and its resume carries its next step itself, once",
       ctx do
    {rb, b} = two_runs!(ctx)

    test = self()

    in_flight!(fn ->
      stop_another!(ctx, "other-1")
      send(test, {:paused, run_of(ctx.id, b).state})
      :ok = Sunna.work_resume(ctx.id, "go on", ctx.andrew)
    end)

    assert [job] = waiting(rb, 1)
    assert :ok = perform!(job)
    assert_received {:paused, :paused}
    assert_received {:woke, _key, :work}

    # Nothing was held, so the resume queued nothing; the carry-on, its
    # hold not recorded, queued turn 2 as a running run's.
    refute Enum.any?(work_events(ctx.id), &match?(%Oneiroi.Sunna.Events.ActivityRunHeld{}, &1))
    assert [turn2] = step_jobs(rb, 2)
    assert turn2.state == "available"

    assert :ok = perform!(turn2)
    assert [_one] = turned(ctx.id, rb, 2)
    assert [%{state: "completed"}] = step_jobs(rb, 2)
    not_cut!(ctx, rb)
  end

  # E11: a hold an earlier resume took up is spent with it. The job that
  # resume queued is executing (Oban has it) when a second stop and a
  # second resume land, so the second resume carries nothing; the job,
  # its hold not recorded, carries the step, and the turn begins once.
  test "a stale hold is not taken up twice: a second stop and resume carry only what was held since",
       ctx do
    {rb, b} = two_runs!(ctx)

    stop_another!(ctx, "other-1")
    assert [held] = waiting(rb, 1)
    assert :ok = perform!(held)
    assert :ok = Sunna.work_resume(ctx.id, "go on", ctx.andrew)
    assert [%{state: "completed"}, %{state: "available"} = resumed] = step_jobs(rb, 1)

    # Oban takes the job up; before its hold, a second stop and resume.
    Oneiroi.Scope.platform(fn ->
      Oneiroi.Repo.update_all(from(j in Oban.Job, where: j.id == ^resumed.id),
        set: [state: "executing", attempted_at: DateTime.utc_now()]
      )
    end)

    stop_another!(ctx, "other-2")
    assert %{state: :paused} = run_of(ctx.id, b)
    assert %{held_turn: "1"} = held_row(ctx, rb)
    assert :ok = Sunna.work_resume(ctx.id, "go on again", ctx.andrew)

    # The shown held turn stays, and decides nothing: no second job.
    assert [%{state: "completed"}, %{state: "executing"}] = step_jobs(rb, 1)

    answers!(ctx)
    assert :ok = perform!(resumed)
    assert [_one] = turned(ctx.id, rb, 1)
    assert [] = waiting(rb, 1)
    not_cut!(ctx, rb)
    assert [1, nil] = carried(ctx.id, rb)
  end

  defp held_row(ctx, run_id) do
    Oneiroi.Scope.resident(ctx.id, fn ->
      %{held_turn: held} = Oneiroi.Repo.get_by(Oneiroi.Sunna.Store.WorkRun, run_id: run_id)
      %{held_turn: held}
    end)
  end

  # A job's state as Oban would leave it: snoozed (`scheduled`, later),
  # taken up (`executing`), or finished (`completed`).
  defp set_state!(job, state, set \\ []) do
    Oneiroi.Scope.platform(fn ->
      Oneiroi.Repo.update_all(from(j in Oban.Job, where: j.id == ^job.id),
        set: [state: state] ++ set
      )
    end)
  end

  # The wake port's turn in flight, with `fun` landing mid-call.
  defp in_flight!(fun) do
    values = :persistent_term.get({Oneiroi.Config, :values})
    configure_values(Map.put(values, {:sunna, :wake}, InFlight))
    Process.put(:in_flight, fun)
  end

  # E4.
  test "a step whose job never ran in the pause is carried by that job after the resume, which queues nothing",
       ctx do
    {rb, b} = two_runs!(ctx)
    assert [job] = waiting(rb, 1)
    # A care snooze still pending at the stop: the job waits, scheduled.
    set_state!(job, "scheduled", scheduled_at: DateTime.add(DateTime.utc_now(), 600))

    stop_another!(ctx, "other-1")
    assert %{state: :paused} = run_of(ctx.id, b)
    assert :ok = Sunna.work_resume(ctx.id, "go on", ctx.andrew)
    assert [nil] = carried(ctx.id, rb)
    assert [%{state: "scheduled"}] = step_jobs(rb, 1)

    answers!(ctx)
    assert :ok = perform!(job)
    assert [_one] = turned(ctx.id, rb, 1)
    assert [%{state: "completed"}] = step_jobs(rb, 1)
    not_cut!(ctx, rb)
  end

  # E5 and E6: in flight at the stop, the hold first; then the step the
  # resume carried in flight at a second stop.
  test "a turn in flight at a stop holds its next step for the resume; a second stop holds only the step after",
       ctx do
    {rb, b} = two_runs!(ctx)
    test = self()

    in_flight!(fn ->
      stop_another!(ctx, "other-1")
      send(test, {:paused, run_of(ctx.id, b).state})
    end)

    assert [job] = waiting(rb, 1)
    assert :ok = perform!(job)
    assert_received {:paused, :paused}
    assert %{held_turn: "2"} = held_row(ctx, rb)
    assert [] = step_jobs(rb, 2)

    assert :ok = Sunna.work_resume(ctx.id, "go on", ctx.andrew)
    assert [2] = carried(ctx.id, rb)
    assert [%{state: "available"} = two] = step_jobs(rb, 2)

    in_flight!(fn ->
      stop_another!(ctx, "other-2")
      send(test, {:paused, run_of(ctx.id, b).state})
    end)

    assert :ok = perform!(two)
    assert_received {:paused, :paused}
    assert %{held_turn: "3"} = held_row(ctx, rb)

    assert :ok = Sunna.work_resume(ctx.id, "go on again", ctx.andrew)
    assert [2, 3] = carried(ctx.id, rb)
    # Turn 2 is never queued again; turn 3 once.
    assert [%{state: "completed"}] = step_jobs(rb, 2)
    assert [%{state: "available"}] = step_jobs(rb, 3)
    assert [_one] = turned(ctx.id, rb, 2)
  end

  # E8.
  test "any enqueue of a step but the resume's counts a completed job of it",
       ctx do
    {rb, b} = two_runs!(ctx)
    assert [job] = waiting(rb, 1)
    answers!(ctx)
    assert :ok = perform!(job)
    assert [%{state: "completed"}] = step_jobs(rb, 1)

    assert {:ok, %{conflict?: true}} =
             Worker.enqueue_activity(ctx.id, rb, run_of(ctx.id, b), 1)

    assert [%{state: "completed"}] = step_jobs(rb, 1)
  end

  # E9.
  test "a held step's job still executing as the resume lands: the resume queues the step, the old job carries nothing",
       ctx do
    {rb, b} = two_runs!(ctx)
    stop_another!(ctx, "other-1")
    assert %{state: :paused} = run_of(ctx.id, b)

    assert [held] = waiting(rb, 1)
    set_state!(held, "executing", attempted_at: DateTime.utc_now())
    flush()
    assert :ok = perform_job(Worker, held.args)
    Process.delete(:oneiroi_scope)
    refute_received {:asked, _}

    # Oban has not yet marked it completed when the resume inserts.
    assert :ok = Sunna.work_resume(ctx.id, "go on", ctx.andrew)
    assert [1] = carried(ctx.id, rb)
    assert [%{state: "executing"}, %{state: "available"} = resumed] = step_jobs(rb, 1)
    complete_jobs([held])

    answers!(ctx)
    assert :ok = perform!(resumed)
    assert [_one] = turned(ctx.id, rb, 1)
    assert [] = waiting(rb, 1)
    not_cut!(ctx, rb)
  end

  # Example 26, with brain#167's entry and its pushes.
  test "a stop on one of three: one entry lists the paused, a stop on a paused one joins it, each pushed once",
       ctx do
    parallel!(ctx, 3)
    m = task!(ctx, "second")
    o = task!(ctx, "third")
    a = ctx.act
    b = "#{m}.1"
    c = "#{o}.1"
    assert {:started, [^a, ^b, ^c]} = Loop.check(ctx.id)
    %{key: ka, run_id: ra} = run_of(ctx.id, a)
    %{key: kb, run_id: rb, title: tb} = run_of(ctx.id, b)
    %{key: kc, title: tc} = run_of(ctx.id, c)
    apple = "https://web.push.apple.com/work-#{System.unique_integer([:positive])}"
    :ok = Oneiroi.Gaia.subscribe_push(ctx.h, apple, ctx.andrew)

    Oneiroi.ToolCallFixture.script(fn _ -> {:ok, "Stop. OUROBOROS"} end, for: ctx.id)
    assert :ok = Loop.activity_turn(ctx.id, ka, ctx.h, ctx.n, a, 1)

    assert [%{kind: "work_stopped", ref: ref1, about: about}] =
             WorkStopped.entries(ctx.id)

    assert ref1 == ra
    assert %{act: ^a, runs: [%{act: ^b, title: ^tb}, %{act: ^c, title: ^tc}]} = about
    assert [%{act: ^a, by: "safe_word"}] = about.stopped

    pushed = fn ->
      {:ok, entries} = NeedsYouPushWorker.push(ctx.id, ctx.h)
      for %{"kind" => "work_stopped"} = e <- entries, do: e["ref"]
    end

    assert [^ra] = pushed.()
    assert [] = pushed.()

    # The second stop, inside her quiet hours: on a paused run, it fails it
    # and joins the one entry; its push waits for their end.
    now = Clock.now()
    hhmm = &(&1 |> DateTime.to_time() |> Time.to_string() |> String.slice(0, 5))

    :ok =
      Sunna.set_quiet_hours(ctx.id, hhmm.(now), hhmm.(DateTime.add(now, 2, :hour)), ctx.andrew)

    assert :ok = Sunna.work_stop_paused(ctx.id, kb, :witness)

    assert %{view: "failed"} =
             Enum.find(List.flatten(Sunna.queue_task(ctx.h, m).layers), &(&1.act_id == b))

    assert [%{ref: ^rb, about: %{runs: [%{act: ^c}], stopped: [%{act: ^a}, %{act: ^b}]}}] =
             WorkStopped.entries(ctx.id)

    assert [] = pushed.()
    Clock.Fake.advance(2 * 3600 + 60)
    assert [^rb] = pushed.()
    assert [] = pushed.()

    # C's turn waits paused; the one Resume queues it, counting nothing.
    assert :ok = Loop.activity_turn(ctx.id, kc, ctx.h, o, c, 1)
    clear_jobs()

    assert {:error, %{kind: :sunna_work_not_paused}} =
             Sunna.work_stop_paused(ctx.id, ka, :witness)

    assert :ok = Sunna.work_resume(ctx.id, "go on", ctx.andrew)
    assert [] = WorkStopped.entries(ctx.id)
    assert [%{key: ^kc, state: :running}] = runs(ctx.id)
    assert Enum.any?(jobs(ctx.id), &(&1.args["session_key"] == kc and &1.args["turn"] == 1))
    assert %{runs_today: 3} = Sunna.work_line(ctx.id)
  end

  # Example 6.
  test "the money's edge: two turns read money left together and overrun it; each run then wraps on planning, and nothing is claimed",
       ctx do
    parallel!(ctx, 2)
    m = task!(ctx, "second")
    _ = task!(ctx, "third")
    a = ctx.act
    b = "#{m}.1"
    assert {:started, [^a, ^b]} = Loop.check(ctx.id)
    %{key: ka} = run_of(ctx.id, a)
    %{key: kb} = run_of(ctx.id, b)
    test = self()

    # Each turn's call waits until both have read the line. A call waits
    # longer for the go than the test waits for both calls: a turn that left
    # alone first would spend the money, and the other, arriving late on a
    # loaded runner, would read none left and never call.
    Oneiroi.ToolCallFixture.script(
      fn _ ->
        send(test, {:in, self()})

        receive do
          :go -> {:ok, "Where it stands."}
        after
          45_000 -> {:ok, "Where it stands."}
        end
      end,
      for: ctx.id
    )

    :ok = Nisaba.set_budget(ctx.id, :work, 1, :day, ctx.andrew)

    turns = [
      Task.async(fn -> Loop.activity_turn(ctx.id, ka, ctx.h, ctx.n, a, 1) end),
      Task.async(fn -> Loop.activity_turn(ctx.id, kb, ctx.h, m, b, 1) end)
    ]

    pids =
      for _ <- 1..2,
          do:
            (receive do
               {:in, pid} -> pid
             after
               30_000 -> flunk("a turn never called")
             end)

    Enum.each(pids, &send(&1, :go))
    _ = Task.await_many(turns, 30_000)

    %{budget: %{cap: 1, spent: spent}, money: %{overrun_nanos: over}} = Sunna.work_line(ctx.id)
    assert spent > 1
    assert over == spent - 1

    # The next turn of each reads nothing left: its closing turn, no call.
    clear_jobs()
    flush()
    assert {:ok, _wrap} = Loop.activity_turn(ctx.id, ka, ctx.h, ctx.n, a, 2)
    assert {:ok, _wrap} = Loop.activity_turn(ctx.id, kb, ctx.h, m, b, 2)
    refute_received {:in, _}
    assert Enum.count(jobs(ctx.id), &(&1.args["turn"] == "wrap")) == 2

    # Each wraps on the planning line: the work line's spend stays.
    Oneiroi.ToolCallFixture.script(fn _ -> {:ok, "Left it active."} end, for: ctx.id)
    assert :ok = Loop.activity_wrap(ctx.id, ka, ctx.h, ctx.n, a)
    assert :ok = Loop.activity_wrap(ctx.id, kb, ctx.h, m, b)
    assert %{budget: %{spent: ^spent}, runs: []} = Sunna.work_line(ctx.id)
    assert {:rested, "holding: the work line is spent" <> _} = Loop.check(ctx.id)
  end

  # Examples 11 and 15 (sunna#268): the platform writes no letter when a
  # run's activity moves, and the prompt forbids a finished-style one.
  test "runs that finish, block, fail and skip write no letter, and the prompt forbids one",
       ctx do
    parallel!(ctx, 4)
    b = task!(ctx, "block-me")
    f = task!(ctx, "fail-me")
    k = task!(ctx, "skip-me")
    assert {:started, [_, _, _, _]} = Loop.check(ctx.id)
    before = letters(ctx.id)

    :ok = Sunna.queue_finish(ctx.h, ctx.n, ctx.act, %{note: "drafted"}, ctx.me)
    :ok = Sunna.queue_block(ctx.h, b, "#{b}.1", "stuck on the brief", nil, ctx.me)
    :ok = Sunna.queue_fail(ctx.h, f, "#{f}.1", "it broke", ctx.me)
    :ok = Sunna.queue_skip(ctx.h, k, "#{k}.1", "not needed", ctx.andrew)

    for r <- runs(ctx.id),
        do: assert(:ok = Loop.activity_turn(ctx.id, r.key, ctx.h, r.task, r.act, 2))

    assert [] = runs(ctx.id)
    assert letters(ctx.id) == before

    page = Prompt.render!("queue_work", prompt_fields())

    assert page =~
             "Send no letter to say you finished, blocked, failed, skipped, decided or promoted"

    for name <- ["queue_work_wrap", "queue_work_continue"],
        do: assert(Prompt.render!(name, prompt_fields()) =~ "send no letter")
  end

  defp letters(id), do: Kumbukumbu.letters(id) |> length()

  defp prompt_fields,
    do: %{
      brief: "",
      authority: "",
      name: "Lily",
      act: "1.1",
      type: "draft",
      task: 1,
      title: "T",
      project: "p",
      outcome: "o",
      artifact: "none named",
      note: "none",
      layers: "",
      before: "",
      waiting: "",
      guidance: "",
      questions: "",
      asking: "",
      reads: ", which your witness can read",
      resting: "",
      turns: 3,
      turn: 2,
      left: "plenty",
      cause: "",
      gap: ""
    }

  # The work fixture's lines frozen at an older version (sima-qian#50): its
  # type and version, and the version and data fields its upcaster gives
  # it. A quiet hold recorded before sunna#186 reads as a hold of quiet
  # hours alone; a resume recorded before sunna#165's handoff carries no
  # held step.
  @upcast %{
    {"Oneiroi.Sunna.Events.QuietHoldOpened", 1} => {2, %{holds: ["quiet"]}},
    {"Oneiroi.Sunna.Events.QuietHoldMoved", 1} => {2, %{holds: ["quiet"]}},
    {"Oneiroi.Sunna.Events.ActivityRunResumed", 1} => {2, %{held_turn: nil}}
  }

  # sunna#169: a stream written before run ids replays as the one run of
  # N = 1, its run id its key, nothing parked. sunna#186: its version 1
  # quiet holds fold as they did, the hold's numbers unchanged.
  test "a work stream written before run ids replays as one run whose id is its key", ctx do
    test_pid = self()
    handler = "work-replay-parked-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler,
      [:oneiroi, :projection, :parked],
      fn _event, _measure, facts, _config -> send(test_pid, {:parked, facts}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)

    fixture = Path.expand("../../fixtures/sima_qian/work/events.jsonl", __DIR__)
    other = Fixtures.resident!(%{id: ctx.h})

    lines =
      fixture
      |> File.read!()
      |> String.split("\n", trim: true)
      |> Enum.map(fn line ->
        line
        |> String.replace("$self", other.id)
        |> String.replace("$household", ctx.h)
        |> Jason.decode!()
      end)

    # Written at the shapes of before: a start of version 1, an end of 3,
    # and a quiet hold's opening and move of version 1 (sunna#186).
    assert Enum.any?(lines, &(&1["type"] =~ "ActivityRunStarted" and &1["version"] == 1))
    assert Enum.any?(lines, &(&1["type"] =~ "ActivityRunEnded" and &1["version"] == 3))

    for {type, version} <- Map.keys(@upcast) do
      assert Enum.any?(lines, &(&1["type"] == type and &1["version"] == version)),
             "the work fixture carries no #{type} v#{version}"
    end

    # Each decoded as the store decodes it, and upcast to today's version.
    events =
      for %{"type" => type, "version" => version, "data" => data} <- lines do
        module = String.to_existing_atom("Elixir." <> type)
        fields = Map.new(data, fn {k, v} -> {String.to_existing_atom(k), v} end)

        upcast =
          module
          |> struct(fields)
          |> JsonDecoder.decode()
          |> Upcaster.upcast(%{})

        # An older line has an upcaster of its own, and reads as its table says.
        case @upcast[{type, version}] do
          nil ->
            :ok

          {now, values} ->
            assert Upcaster.impl_for(struct(module)) != Upcaster.Any
            assert module.__version__() == now
            assert Map.take(upcast, Map.keys(values)) == values
        end

        upcast
      end

    name = "sunna_work_replay_#{System.unique_integer([:positive])}"

    for {e, i} <- Enum.with_index(events, 1) do
      assert :ok =
               Projector.handle(e, %{
                 handler_name: name,
                 event_number: i,
                 stream_id: "work-" <> other.id
               })
    end

    [last_start | _] =
      for %Oneiroi.Sunna.Events.ActivityRunStarted{} = e <- Enum.reverse(events), do: e

    key = last_start.session_key
    assert [%{run_id: ^key, key: ^key, act: "1.1", state: :running}] = Sunna.work_runs(other.id)

    # Its quiet holds fold as they did: one closed with 6,600 s, one open
    # from 14:30 to 15:00, a hold of quiet hours alone.
    run =
      Oneiroi.Scope.resident(other.id, fn ->
        Oneiroi.Repo.get_by(Oneiroi.Sunna.Store.WorkRun, run_id: key)
      end)

    assert %{held_seconds: 6600, holds: ["quiet"]} = run
    assert DateTime.compare(run.held_since, ~U[2026-10-26 14:30:00Z]) == :eq
    assert DateTime.compare(run.held_until, ~U[2026-10-26 15:00:00Z]) == :eq
    assert %{running_key: ^key, runs_today: 4} = Sunna.work_line(other.id)
    refute_received {:parked, _}

    # The aggregate folds it the same way.
    state =
      Enum.reduce(events, %Line{}, &Line.apply(&2, &1))

    # A hold its version 1 resume took up is spent with it (sunna#165).
    assert %{
             runs: %{^key => %{act: "1.1", state: :running, holds: ["quiet"], held: nil} = held},
             rested: nil
           } =
             state

    assert DateTime.compare(held.held_since, ~U[2026-10-26 14:30:00Z]) == :eq
  end
end

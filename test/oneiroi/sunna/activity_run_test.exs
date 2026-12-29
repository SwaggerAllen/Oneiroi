defmodule Oneiroi.Sunna.ActivityRunTest do
  @moduledoc """
  The work loop on the house queue (sunna#86, #102): her line runs her
  ready activities a turn at a time, under its care and caps; the run
  ends as soon as she records the activity with her queue tools, and the
  next check starts the next of hers or rests saying why.
  """
  use Oneiroi.DataCase, async: false

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.NeedsYou.WorkStopped
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Commands.WorkRouter
  alias Oneiroi.Sunna.Work.Loop
  alias Oneiroi.Sunna.Work.Worker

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

    # She drafts, then records it done with her queue tool.
    Oneiroi.ToolCallFixture.script(
      fn request ->
        send(test, {:asked, request.messages})
        last = List.last(request.messages)[:content] || ""

        # The tool's answer, never the prompt's words about recording an
        # answer (sunna#158's copy-back mark).
        if request.tool_choice == "none" or last =~ "finish recorded" do
          {:ok, "Drafted and recorded."}
        else
          {:calls,
           [
             %{
               name: "queue_move",
               arguments: %{task: n, act: "#{n}.1", move: "finish", note: "drafted"}
             }
           ]}
        end
      end,
      for: resident.id
    )

    %{id: resident.id, h: h, n: n, me: me, andrew: andrew}
  end

  defp jobs(id) do
    Oneiroi.Scope.platform(fn ->
      Oneiroi.Repo.all(
        from(j in Oban.Job, where: j.worker == "Oneiroi.Sunna.Work.Worker", select: j.args)
      )
    end)
    |> Enum.filter(&(&1["resident_id"] == id))
  end

  defp clear_jobs do
    Oneiroi.Scope.platform(fn ->
      Oneiroi.Repo.delete_all(from(j in Oban.Job, where: j.worker == "Oneiroi.Sunna.Work.Worker"))
    end)
  end

  test "the line runs her ready activity, and her recording it ends the run",
       ctx do
    n = ctx.n

    # The house queue runs unless paused, with no arm of hers (sunna#94):
    # paused, nothing starts; resumed, it does.
    assert Loop.due?(ctx.id)

    assert {:error, %{kind: :sunna_queue_not_yours}} =
             Sunna.queue_pause(ctx.h, "mine to stop", Oneiroi.Actor.new(:resident, ctx.id))

    :ok = Sunna.queue_pause(ctx.h, "a quiet evening", ctx.andrew)
    refute Loop.due?(ctx.id)
    assert {:rested, "paused: the house queue is paused"} = Loop.check(ctx.id)
    :ok = Sunna.queue_resume(ctx.h, "back to it", ctx.andrew)
    assert Loop.due?(ctx.id)
    clear_jobs()

    act = "#{n}.1"
    assert {:started, ^act} = Loop.check(ctx.id)
    assert :running = Loop.check(ctx.id)

    # Its card says her line is working it (2026-11-23).
    assert %{line: %{state: "running"}} =
             Enum.find(Sunna.queue_activities(ctx.h, %{}), &(&1.act == act))

    # Taken at the run's start: hers, active.
    assert %{view: "active"} =
             Enum.find(List.flatten(Sunna.queue_task(ctx.h, n).layers), &(&1.act_id == act))

    [%{"session_key" => key, "act" => ^act, "turn" => 1, "household" => h}] = jobs(ctx.id)
    assert h == ctx.h
    clear_jobs()

    # Turn 1: the note names the activity and its task; she finishes it,
    # and the run ends there, with no closing turn, asking for a check.
    assert :ok = Loop.activity_turn(ctx.id, key, ctx.h, n, act, 1)
    assert_received {:asked, first}

    note =
      Enum.find(first, &(is_binary(&1[:content]) and &1.content =~ "a run of your work line"))

    assert note.content =~ "activity #{act}"
    assert note.content =~ "drafted for his read"

    assert %{status: "done"} =
             Enum.find(List.flatten(Sunna.queue_task(ctx.h, n).layers), &(&1.act_id == act))

    assert [%{"turn" => "check"}] = jobs(ctx.id)

    # Nothing else is hers (the review is his): the queue still runs and
    # her line holds, saying why (sunna#92, #94), not due until something is.
    assert {:rested, "running, holding: nothing of yours is ready in what is open"} =
             Loop.check(ctx.id)

    refute Loop.due?(ctx.id)
  end

  # kumbukumbu#249: a work turn's recall reads the task's title and
  # outcome and the step's type, artifact and note, never the prompt's
  # stock wording, and a later turn of the run recalls by the same text.
  test "a work run's turns recall by the task and the step alone", ctx do
    n = ctx.n
    act = "#{n}.1"
    Oneiroi.ToolCallFixture.script(fn _ -> {:ok, "Still drafting."} end, for: ctx.id)
    clear_jobs()

    assert {:started, ^act} = Loop.check(ctx.id)
    [%{"session_key" => key}] = jobs(ctx.id)
    clear_jobs()

    assert Loop.activity_recall(ctx.h, n, act) == [
             "The brief\n\ndrafted for his read\n\ndraft"
           ]

    _ = Loop.activity_turn(ctx.id, key, ctx.h, n, act, 1)
    _ = Loop.activity_turn(ctx.id, key, ctx.h, n, act, 2)

    {:ok, _session, messages} = Kumbukumbu.transcript({:resident, ctx.id}, key)
    refs = messages |> Enum.map(& &1.turn_ref) |> Enum.uniq()
    assert length(refs) == 2

    for ref <- refs do
      assert {:ok, %{retrieval_run: run}} =
               Kumbukumbu.turn_learning({:resident, ctx.id}, ctx.id, ref)

      assert run["query_count"] == 3

      assert Enum.map(run["paragraphs"], & &1["text"]) ==
               ["The brief", "drafted for his read", "draft"]
    end
  end

  # kumbukumbu#251: each review's round that sent the work back is a part
  # of its own, oldest first, and the step's note that is the newest
  # round's is that round alone.
  test "a work run recalls by the task and step, then each review's round", ctx do
    n = ctx.n
    act = "#{n}.1"

    for note <- ["Tighten the opening.", "Cut the second section."] do
      :ok = Sunna.queue_finish(ctx.h, n, act, %{note: "drafted"}, ctx.me)

      :ok =
        Sunna.queue_decide(
          ctx.h,
          n,
          "#{n}.2",
          %{outcome: "changes", note: note, return_to: act},
          ctx.andrew
        )
    end

    assert Loop.activity_recall(ctx.h, n, act) == [
             "The brief\n\ndrafted for his read\n\ndraft",
             "Tighten the opening.",
             "Cut the second section."
           ]
  end

  # sunna#109 (the witness, 2026-11-26: the line stalled after a stop
  # with nothing on the task, its thread or the bell): a stopped run
  # fails its activity, rests the line, names who on his bell, and only
  # a resume takes the line up again.
  test "a stopped run fails its activity, rests the line on his bell, and a resume takes it up",
       ctx do
    n = ctx.n
    act = "#{n}.1"
    Oneiroi.ToolCallFixture.script(fn _ -> {:ok, "Too much. OUROBOROS"} end, for: ctx.id)
    clear_jobs()

    assert {:started, ^act} = Loop.check(ctx.id)
    [%{"session_key" => key}] = jobs(ctx.id)
    clear_jobs()

    # The session is named for what proc'd it.
    assert %{label: label} =
             Enum.find(Kumbukumbu.sessions({:resident, ctx.id}), &(&1.key == key))

    assert label =~ "##{n} The brief · "

    assert :ok = Loop.activity_turn(ctx.id, key, ctx.h, n, act, 1)

    # Failed where the house reads it, its words not saying who.
    assert %{view: "failed", reason: what} =
             Enum.find(List.flatten(Sunna.queue_task(ctx.h, n).layers), &(&1.act_id == act))

    assert what =~ "Stopped mid-run"
    refute what =~ "safe word"

    # The line rests, and his bell says why and who, with the run's place.
    assert :stopped = Loop.check(ctx.id)
    refute Loop.due?(ctx.id)

    assert %{act: ^act, task: ^n, by: "safe_word", session_key: ^key} =
             Sunna.work_stopped(ctx.id)

    assert [%{kind: "work_stopped", about: %{words: words, task: ^n}}] =
             WorkStopped.entries(ctx.id)

    assert words =~ "safe word"

    # Only a party resumes it; then it checks again, and the bell clears.
    assert {:error, %{kind: :sunna_work_not_a_party}} =
             Sunna.work_resume(ctx.id, "go", Actor.new(:job, "x"))

    assert :ok = Sunna.work_resume(ctx.id, "taken up again", ctx.andrew)
    assert nil == Sunna.work_stopped(ctx.id)
    assert [] = WorkStopped.entries(ctx.id)
    refute Loop.check(ctx.id) == :stopped
  end

  # sunna#111 (the witness, 2026-11-27: "the line is still stopped after
  # unpausing and doing a few moves"): a line a stop rested under the
  # rest's earlier words resumes too, and the house queue running again
  # takes up a stopped line for its witness.
  test "a line stopped under earlier words resumes, and the house queue's resume takes it up",
       ctx do
    old = "stopped: the last run was stopped; the loop waits for the queue to be touched"

    rest = fn ->
      {:ok, _} =
        WorkRouter.dispatch(%Commands.RestWork{
          actor: Actor.platform(),
          at: Clock.now(),
          id: ctx.id,
          reason: old
        })
    end

    rest.()
    assert :stopped = Loop.check(ctx.id)
    assert :ok = Sunna.work_resume(ctx.id, "taken up again", ctx.andrew)
    assert nil == Sunna.work_stopped(ctx.id)

    rest.()
    assert %{} = Sunna.work_stopped(ctx.id)
    :ok = Sunna.queue_pause(ctx.h, "a breath", ctx.andrew)
    assert :ok = Sunna.queue_resume(ctx.h, "run again", ctx.andrew)
    assert nil == Sunna.work_stopped(ctx.id)
    refute Loop.check(ctx.id) == :stopped
  end

  # sunna#100 (the witness, 2026-11-24: "if the server restarts during a
  # work item run, have we handled restarting the work?"): a crash leaves
  # the turn's job executing; past any turn's length it is taken for
  # orphaned, the run is ended as cut, and the activity runs again, a new
  # run in her task session (sunna#188), told where the cut-off run was.
  test "a run whose job a crash left executing is ended as cut, and the next run is told", ctx do
    n = ctx.n
    act = "#{n}.1"
    clear_jobs()
    assert {:started, ^act} = Loop.check(ctx.id)
    [%{"session_key" => first, "run_id" => first_run}] = jobs(ctx.id)

    # The crash: its turn's job says executing, and stays so.
    executing(first, Clock.now())
    Clock.Fake.advance(5 * 60)
    assert :running = Loop.check(ctx.id)
    refute Loop.due?(ctx.id)

    # Executing longer than any turn: orphaned, so the run is ended.
    executing(first, DateTime.add(Clock.now(), -20 * 60, :second))
    assert Loop.due?(ctx.id)
    assert :stalled = Loop.check(ctx.id)
    assert %{cut: %{act: ^act, key: ^first}} = Sunna.work_line(ctx.id)

    # Still hers and active: the next check runs it again, in a new
    # conversation, whose first turn names the cut-off one.
    clear_jobs()
    assert {:started, ^act} = Loop.check(ctx.id)
    # In the same task session (sunna#188), a new run of its own.
    [%{"session_key" => second, "run_id" => second_run}] = jobs(ctx.id)
    assert second == first
    assert second_run != first_run
    assert :ok = Loop.activity_turn(ctx.id, second, ctx.h, n, act, 1)
    assert_received {:asked, messages}

    note =
      Enum.find(messages, &(is_binary(&1[:content]) and &1.content =~ "a run of your work line"))

    assert note.content =~ "Your last run of this activity was cut off"
    assert note.content =~ first

    # She finished it this time: a run that ends on its own clears the cut.
    assert %{cut: nil} = Sunna.work_line(ctx.id)
  end

  # sunna#101 (the witness, 2026-11-24: "20 per work item to stop
  # runaway loops"), sunna#106 (2026-11-25: "A task that's out of runs
  # should be blocked", the give-back on its task): an activity run twenty
  # times with nothing moving is blocked on the queue, said why, and the
  # line goes on; the witness gives its runs back on its task, which opens
  # it again; a run that moves it starts its count over.
  test "an activity out of runs is blocked, and its runs given back on its task open it again",
       ctx do
    n = ctx.n
    act = "#{n}.1"

    for _ <- 1..20 do
      assert {:started, ^act} = Loop.check(ctx.id)
      end_run(ctx.id, act, false)
    end

    assert %{activity_runs: [%{act: ^act, runs: 20}], runs_an_activity: 20, runs_a_day: 1000} =
             Sunna.work_line(ctx.id)

    assert :blocked_spent = Loop.check(ctx.id)
    %{layers: layers} = Sunna.queue_task(ctx.h, n)
    blocked = layers |> List.flatten() |> Enum.find(&(&1.act_id == act))
    assert blocked.status == "blocked"
    assert blocked.reason =~ "out of runs: 20 runs with nothing moving"

    # Nothing else of hers is ready: the line says so, and is not held.
    assert {:rested, "running, holding: nothing of yours is ready" <> _} = Loop.check(ctx.id)

    # Hers alone to refuse; his, on the task, opens it again.
    assert {:error, _} =
             Sunna.queue_runs_back(ctx.h, n, act, "mine", Actor.new(:resident, ctx.id))

    :ok = Sunna.queue_runs_back(ctx.h, n, act, "go again", ctx.andrew)
    assert %{activity_runs: []} = Sunna.work_line(ctx.id)
    assert {:started, ^act} = Loop.check(ctx.id)

    # A run that ends with the activity moved starts its count over.
    end_run(ctx.id, act, true)
    assert %{activity_runs: []} = Sunna.work_line(ctx.id)
  end

  # screen:next-house's task page, example 10 (sunna/work#7, #8): out of
  # runs, her Reopen is held saying a witness gives them back; the reopen
  # her tool sends is refused with the same words and writes nothing; the
  # witness alone has the give-back, and it reopens the step; once given
  # back there are no runs to give back.
  test "task page example 10: out of runs, only the witness's give-back reopens it", ctx do
    n = ctx.n
    act = "#{n}.1"
    spend(ctx, act)
    assert :blocked_spent = Loop.check(ctx.id)
    list = fn actor -> Map.get(Sunna.queue_actions(ctx.h, n, actor).steps, act, []) end
    reopen = Enum.find(list.(ctx.me), &(&1.action == "reopen"))
    refute reopen.enabled
    [%{words: words}] = reopen.reasons
    assert words =~ "a witness gives the runs back"
    refute Enum.find(list.(ctx.me), &(&1.action == "runs_back"))

    history = length(Sunna.queue_task(ctx.h, n).history)
    {:ok, key} = Kumbukumbu.main_session(ctx.id, ctx.h, ctx.andrew)

    turn = %{
      resident_id: ctx.id,
      session_key: key,
      turn_ref: "t-out-of-runs",
      started_at: Clock.now(),
      resident: ctx.me
    }

    said =
      Tools.run(
        "queue_move",
        Jason.encode!(%{task: n, act: act, move: "reopen", note: "again"}),
        turn
      )

    # The tool says the same check by name, in its own frame.
    [named | _] = String.split(words, ": an activity blocked for running out")
    assert said =~ named
    assert length(Sunna.queue_task(ctx.h, n).history) == history
    assert status(ctx, act) == "blocked"

    # Not even a witness reopens it; his give-back does.
    assert {:error, %{site: :sunna_queue_reopen_out_of_runs}} =
             Sunna.queue_reopen(ctx.h, n, act, "again", ctx.andrew)

    assert %{enabled: true} = Enum.find(list.(ctx.andrew), &(&1.action == "runs_back"))
    :ok = Sunna.queue_runs_back(ctx.h, n, act, "go again", ctx.andrew)
    refute status(ctx, act) == "blocked"
    refute Enum.find(list.(ctx.andrew), &(&1.action == "runs_back"))

    assert {:error, %{site: :sunna_work_runs_back_none}} =
             Sunna.queue_runs_back(ctx.h, n, act, "again", ctx.andrew)
  end

  # sunna#172 (the witness, 2026-12-06: "up to three retries before
  # blocking and don't consume a run unless the resident actually touches
  # it"; 25.9 spent its twenty runs twice on a prompt that raised before
  # any turn reached her): a run that never reached her costs nothing,
  # and the platform's fourth failure blocks the activity, naming it.
  test "a run that never reached her costs no run; past three retries its failure blocks it",
       ctx do
    n = ctx.n
    act = "#{n}.1"
    clear_jobs()

    for i <- 1..4 do
      assert {:started, ^act} = Loop.check(ctx.id)
      [%{"session_key" => key}] = jobs(ctx.id)
      clear_jobs()
      refute Kumbukumbu.session_started?(ctx.id, key)

      # The guard's end of a turn that raised: the run ends at once, a
      # check waits the retry delay, and the run is given back.
      assert :ok = Loop.turn_crashed(ctx.id, key, act, "boom #{i}")
      assert [%{"turn" => "check"}] = jobs(ctx.id)
      clear_jobs()

      assert %{running_act: nil, activity_runs: runs, runs_today: 0} = Sunna.work_line(ctx.id)
      assert Enum.all?(runs, &(&1.runs == 0))
    end

    # The fourth failure is past the three retries: blocked, said why.
    assert :blocked_spent = Loop.check(ctx.id)
    blocked = Enum.find(List.flatten(Sunna.queue_task(ctx.h, n).layers), &(&1.act_id == act))
    assert blocked.status == "blocked"
    assert blocked.reason =~ "failed 4 runs"
    assert blocked.reason =~ "3 retries"
    assert blocked.reason =~ "boom 4"

    # A reopen starts its count over, and the line takes it again.
    :ok = Sunna.queue_reopen(ctx.h, n, act, "fixed", ctx.andrew)
    clear_jobs()
    assert {:started, ^act} = Loop.check(ctx.id)

    # A run that reaches her is hers: her turn began in its conversation.
    [%{"session_key" => key}] = jobs(ctx.id)
    assert :ok = Loop.activity_turn(ctx.id, key, ctx.h, n, act, 1)
    assert Kumbukumbu.session_started?(ctx.id, key)
  end

  # A turn that raises, through its job (sunna#172): the run is ended by
  # the guard, with the exception's words, and the job still fails.
  test "a work turn that raises ends its run through the guard", ctx do
    n = ctx.n
    act = "#{n}.1"
    clear_jobs()
    assert {:started, ^act} = Loop.check(ctx.id)
    [%{"session_key" => key} = args] = jobs(ctx.id)

    assert_raise Ecto.Query.CastError, fn ->
      Worker.run(Map.put(args, "household", "not a household"))
    end

    assert %{running_act: nil, activity_runs: [%{act: ^act, runs: 0}]} = Sunna.work_line(ctx.id)
    refute Kumbukumbu.session_started?(ctx.id, key)
  end

  # sunna#135 (task #21, 2026-12-01: 21.1, thrown back by a review's
  # changes, blocked out of runs a minute after it was taken).
  describe "a new round of an activity starts its count over" do
    test "thrown back by a review, its count starts over and the line takes it", ctx do
      n = ctx.n
      act = "#{n}.1"
      spend(ctx, act)

      :ok = Sunna.queue_finish(ctx.h, n, act, %{note: "drafted"}, ctx.me)

      :ok =
        Sunna.queue_decide(
          ctx.h,
          n,
          "#{n}.2",
          %{outcome: "changes", note: "rescope", return_to: act},
          ctx.andrew
        )

      assert %{activity_runs: []} = Sunna.work_line(ctx.id)
      assert {:started, ^act} = Loop.check(ctx.id)
      refute status(ctx, act) == "blocked"
    end

    test "blocked by her outside a run, then reopened and taken, it is not out of runs", ctx do
      act = "#{ctx.n}.1"
      spend(ctx, act)

      :ok = Sunna.queue_block(ctx.h, ctx.n, act, "waiting on a source", nil, ctx.me)
      assert %{activity_runs: []} = Sunna.work_line(ctx.id)

      :ok = Sunna.queue_reopen(ctx.h, ctx.n, act, "the source came", ctx.me)
      assert {:started, ^act} = Loop.check(ctx.id)
      assert status(ctx, act) == "active"
    end

    test "blocked inside a run, its count starts over as before", ctx do
      act = "#{ctx.n}.1"

      for _ <- 1..3 do
        assert {:started, ^act} = Loop.check(ctx.id)
        end_run(ctx.id, act, false)
      end

      assert {:started, ^act} = Loop.check(ctx.id)
      :ok = Sunna.queue_block(ctx.h, ctx.n, act, "stuck on it", nil, ctx.me)
      end_run(ctx.id, act, true)
      assert %{activity_runs: []} = Sunna.work_line(ctx.id)
    end

    test "failed or skipped, its count starts over; the line's own spent block keeps it", ctx do
      act = "#{ctx.n}.1"
      spend(ctx, act)

      # Running out is what the count reports: the line's block keeps it.
      assert :blocked_spent = Loop.check(ctx.id)
      assert %{activity_runs: [%{runs: 20}]} = Sunna.work_line(ctx.id)

      :ok = Sunna.queue_runs_back(ctx.h, ctx.n, act, "go again", ctx.andrew)
      spend(ctx, act)
      :ok = Sunna.queue_fail(ctx.h, ctx.n, act, "the draft broke", ctx.me)
      assert %{activity_runs: []} = Sunna.work_line(ctx.id)
    end
  end

  # Task #22's shape (sunna#131, #134): her review blocked out of runs
  # behind a skipped step; the step moved to its own layer, the review
  # waits with its count started over, and runs when its layer opens.
  test "later work a move returns to waiting starts its count over", ctx do
    her = "resident:#{ctx.id}"
    his = "witness:#{ctx.andrew.id}"

    # The setup's own draft out of the way.
    :ok = Sunna.queue_block(ctx.h, ctx.n, "#{ctx.n}.1", "not this one", nil, ctx.me)

    {:ok, m} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: "shape-22",
          title: "Task 22",
          outcome: "reviewed",
          layers: [
            [%{type: "draft", assignee: his}, %{type: "notes", assignee: his}],
            [%{type: "notes", assignee: her}]
          ]
        },
        ctx.me
      )

    act = "#{m}.3"
    :ok = Sunna.queue_arrange(ctx.h, [%{"task" => m, "open" => true}], ctx.andrew)
    :ok = Sunna.queue_finish(ctx.h, m, "#{m}.1", %{}, ctx.andrew)
    :ok = Sunna.queue_skip(ctx.h, m, "#{m}.2", "done by hand", ctx.andrew)

    for _ <- 1..20 do
      assert {:started, ^act} = Loop.check(ctx.id)
      end_run(ctx.id, act, false)
    end

    assert :blocked_spent = Loop.check(ctx.id)
    assert %{activity_runs: [%{act: ^act, runs: 20}]} = Sunna.work_line(ctx.id)

    :ok = Sunna.queue_own_layer(ctx.h, m, "#{m}.2", "after the draft", ctx.andrew)
    assert %{activity_runs: []} = Sunna.work_line(ctx.id)

    :ok = Sunna.queue_finish(ctx.h, m, "#{m}.2", %{}, ctx.andrew)
    assert {:started, ^act} = Loop.check(ctx.id)
  end

  # 198.10 (sunna/work#7): the other ways a spent step ran again, through
  # the line itself. Skipped while out of runs, its count starts over, so
  # her reopen of it is refused (198.8/q3's lean) and a witness's opens it.
  test "skipped while out of runs, only a witness reopens it, and the line takes it again", ctx do
    act = "#{ctx.n}.1"
    spend(ctx, act)
    assert :blocked_spent = Loop.check(ctx.id)

    :ok = Sunna.queue_skip(ctx.h, ctx.n, act, "not this one", ctx.me)
    assert %{activity_runs: []} = Sunna.work_line(ctx.id)

    assert {:error, %{site: :sunna_queue_reopen_skipped_out_of_runs}} =
             Sunna.queue_reopen(ctx.h, ctx.n, act, "again", ctx.me)

    assert status(ctx, act) == "skipped"
    :ok = Sunna.queue_reopen(ctx.h, ctx.n, act, "again", ctx.andrew)
    assert {:started, ^act} = Loop.check(ctx.id)
  end

  # Sharing its layer, her spent step is not moved to a layer of its own
  # by her, the owner, keeping its count; the give-back lets the move.
  test "out of runs beside another step, her move to its own layer is refused", ctx do
    her = "resident:#{ctx.id}"
    his = "witness:#{ctx.andrew.id}"
    :ok = Sunna.queue_block(ctx.h, ctx.n, "#{ctx.n}.1", "not this one", nil, ctx.me)

    {:ok, m} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: "own-layer-spent",
          title: "Beside",
          outcome: "moved",
          layers: [
            [%{type: "draft", assignee: her}, %{type: "notes", assignee: his}],
            [%{type: "review", assignee: his}]
          ]
        },
        ctx.me
      )

    act = "#{m}.1"
    :ok = Sunna.queue_arrange(ctx.h, [%{"task" => m, "open" => true}], ctx.andrew)

    for _ <- 1..20 do
      assert {:started, ^act} = Loop.check(ctx.id)
      end_run(ctx.id, act, false)
    end

    assert :blocked_spent = Loop.check(ctx.id)

    assert {:error, %{site: :sunna_queue_own_layer_out_of_runs}} =
             Sunna.queue_own_layer(ctx.h, m, act, "alone", ctx.me)

    assert %{activity_runs: [%{act: ^act, runs: 20}]} = Sunna.work_line(ctx.id)
    :ok = Sunna.queue_runs_back(ctx.h, m, act, "go again", ctx.andrew)
    :ok = Sunna.queue_own_layer(ctx.h, m, act, "alone", ctx.me)
  end

  defp spend(ctx, act) do
    for _ <- 1..20 do
      assert {:started, ^act} = Loop.check(ctx.id)
      end_run(ctx.id, act, false)
    end

    assert %{activity_runs: [%{runs: 20}]} = Sunna.work_line(ctx.id)
  end

  defp status(ctx, act) do
    %{layers: layers} = Sunna.queue_task(ctx.h, ctx.n)
    Enum.find(List.flatten(layers), &(&1.act_id == act)).status
  end

  defp end_run(id, act, moved) do
    {:ok, [_]} =
      WorkRouter.dispatch(%Commands.EndActivityRun{
        actor: Actor.platform(),
        at: Clock.now(),
        id: id,
        act: act,
        moved: moved
      })
  end

  defp executing(key, at) do
    Oneiroi.Scope.platform(fn ->
      Oneiroi.Repo.update_all(
        from(j in Oban.Job,
          where:
            j.worker == "Oneiroi.Sunna.Work.Worker" and
              fragment("? ->> 'session_key' = ?", j.args, ^key)
        ),
        set: [state: "executing", attempted_at: at]
      )
    end)
  end

  # brain#115 (the witness, 2026-11-24: three house check-ins in a row
  # reached neither resident): the check-in note names a house queue step
  # of his on her bell, rather than raising on it before any wake is sent.
  test "the check-in's waiting part names a house queue step ready for the witness", ctx do
    :ok = Sunna.queue_finish(ctx.h, ctx.n, "#{ctx.n}.1", %{}, ctx.me)
    part = Oneiroi.Brain.checkin_part(ctx.id, "needs_you")
    assert part =~ "- 1 house queue step(s) of his ready"
  end

  # A document that starts in the house (the witness, 2026-11-23): her
  # share step on it passes itself, said so, and the line looks again.
  test "her share step on a document already in the house passes itself", ctx do
    :ok = Sunna.queue_drop(ctx.h, ctx.n, "not this one", ctx.andrew)
    doc = "house/nest:doc/design/db-access-consent.md"

    {:ok, m} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: "consent",
          title: "Consent",
          outcome: "built",
          layers: [
            [
              %{
                type: "review",
                assignee: "witness:#{ctx.andrew.id}",
                artifact: doc,
                destination: "house",
                action: "promote-to-house"
              }
            ],
            [
              %{
                type: "promote-to-house",
                assignee: "resident:#{ctx.id}",
                artifact: doc,
                destination: "house",
                optional: true
              }
            ]
          ]
        },
        ctx.me
      )

    :ok =
      Sunna.queue_decide(
        ctx.h,
        m,
        "#{m}.1",
        %{outcome: "approved", pin: "abc1234", note: "fine"},
        ctx.andrew
      )

    clear_jobs()
    share = "#{m}.2"
    # A mechanical step (sunna#104): passed inside the check, with no run.
    assert {:rested, _} = Loop.check(ctx.id)

    assert %{status: "skipped"} =
             Enum.find(List.flatten(Sunna.queue_task(ctx.h, m).layers), &(&1.act_id == share))

    assert [] = jobs(ctx.id)
  end
end

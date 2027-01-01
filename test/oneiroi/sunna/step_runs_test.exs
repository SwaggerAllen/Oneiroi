defmodule Oneiroi.Sunna.StepRunsTest do
  @moduledoc """
  Steps started by who holds them and every run's one order (sunna/work#9,
  #10; sunna/coder#4; sunna/queue#35 to #40; seshat/kinds#2,
  seshat/citations#2), run against the suite's plugin
  (`Oneiroi.Test.RunsPlugin`).
  """
  use Oneiroi.DataCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Nisaba
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Seshat
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Queue
  alias Oneiroi.Sunna.Rules
  alias Oneiroi.Sunna.Work.Loop
  alias Oneiroi.Sunna.Work.PluginSources, as: Sources
  alias Oneiroi.Sunna.Work.StepRuns
  alias Oneiroi.Sunna.Work.Worker
  alias Oneiroi.Test.RunsPlugin

  setup do
    Clock.Fake.put(~U[2026-12-10 06:00:00.000000Z])
    w = Fixtures.account!()
    a = Actor.new(:witness, w.id)
    :ok = Gaia.store_key(w.id, "sk-or-test", a)
    r = Fixtures.resident!(w)
    Fixtures.agreed!(r.id, w.id)
    pid = self()

    Fake.script(
      fn request ->
        send(pid, {:prompt, request})
        {:ok, "Done for now."}
      end,
      for: r.id
    )

    :ok = Queue.restream_ensure(w.id)

    {:ok, _} =
      Commands.queue_dispatch(%C.OpenProject{
        id: w.id,
        actor: a,
        at: Clock.now(),
        slug: "runs",
        name: "Runs",
        owner: "witness:" <> w.id
      })

    {:ok, id: r.id, slug: r.slug, h: w.id, a: a}
  end

  # A task with no backlog place: one a schedule opened, as its
  # `opened_by` records (sunna/queue#36, sunna/work#9).
  defp open(c, title, layers, opts \\ []) do
    cmd = %C.OpenTask{
      id: c.h,
      at: Clock.now(),
      actor: c.a,
      project: "runs",
      slug: "t-#{System.unique_integer([:positive])}",
      title: title,
      outcome: "The test's outcome",
      owner: "witness:" <> c.h,
      layers: layers,
      opened_by:
        if(Keyword.get(opts, :backlog, false),
          do: nil,
          else: %{"kind" => "schedule", "schedule" => "test", "occurrence" => "2026-12-10"}
        ),
      start_layer: 0,
      builders: Keyword.get(opts, :builders, [])
    }

    {:ok, [%{number: n}]} = Commands.queue_dispatch(cmd)
    {:ok, _} = Queue.dispatch_move(%{cmd | task: n})
    n
  end

  defp pass(c, type \\ "test-run"), do: %{name: "Pass", type: type, assignee: "resident:" <> c.id}

  defp act(c, n, i \\ 0), do: Enum.at(List.flatten(Queue.task(c.h, n).layers), i)

  defp run(c, n, i \\ 0), do: StepRuns.latest(c.id, c.h, act(c, n, i).act_id)

  defp jobs(c, r), do: all_enqueued(worker: Worker, args: %{step_run: c.id, run_id: r.run_id})

  defp perform(c, r, turn, extra \\ %{}),
    do:
      StepRuns.perform(
        Map.merge(%{"step_run" => c.id, "run_id" => r.run_id, "turn" => turn}, extra)
      )

  defp manifest(key), do: Rules.plugins_manifest(key)
  defp folder(n), do: "work/test.runs/task-#{n}/"
  defp repo_text(c, path), do: Oneiroi.SimaQian.repo_text({:resident, c.id}, path)

  defp write(c, path, text, r, opts \\ []) do
    m = manifest("test.runs")

    run = %{
      run_id: r.run_id,
      root: Sources.root(m),
      task_folder: Sources.task_folder(m, r.task),
      files: Sources.declared(m, r.task)
    }

    Seshat.write(c.id, path, text, Actor.new(:resident, c.id), [plugin_run: run] ++ opts)
  end

  # Turn 1 delivered for real: claim, setup, opening, render, fence, the turn.
  defp first_turn(c, n) do
    :ok = Sunna.start_step(c.h, n, act(c, n).act_id)
    r = run(c, n)
    :ok = perform(c, r, 1)
    run(c, n)
  end

  defp after_turn(c, r, k, failure \\ nil),
    do: perform(c, r, "after", %{"k" => k, "failure" => failure})

  test "work#9: a resident's step of a task with no backlog place is started by who holds it",
       c do
    n =
      open(c, "A day", [[pass(c)], [%{name: "Look", type: "review", assignee: "witness:" <> c.h}]])

    a = act(c, n)
    assert :ok = Sunna.start_step(c.h, n, a.act_id)
    r = run(c, n)
    assert r.state == "claimed"
    assert r.plugin == "test.runs@1"
    assert r.bound == 3
    assert r.folder == folder(n)
    assert act(c, n).status == "active"
    assert [_] = jobs(c, r)
    # Started once: a second start finds the claim.
    assert :ok = Sunna.start_step(c.h, n, a.act_id)
    assert run(c, n).run_id == r.run_id
    # A task with a backlog place is its lines': nothing is started.
    m = open(c, "By hand", [[pass(c)]], backlog: true)
    assert :ok = Sunna.start_step(c.h, m, act(c, m).act_id)
    assert run(c, m) == nil
  end

  test "work#9: a witness's step is not started and the platform's runs by its own job", c do
    n = open(c, "Platform", [[%{name: "Tidy", type: "test-platform", assignee: "unknown"}]])
    assert :ok = Sunna.start_step(c.h, n, act(c, n).act_id)
    r = StepRuns.latest(c.h, c.h, act(c, n).act_id)
    assert r.state == "claimed"
    # It has no turn: it is finished by the platform at its opening's close.
    assert :ok = StepRuns.perform(%{"step_run" => c.h, "run_id" => r.run_id, "turn" => 1})

    # In any task: one with a backlog place too, by the tick.
    b =
      open(c, "Backlog", [[%{name: "Tidy", type: "test-platform", assignee: "unknown"}]],
        backlog: true
      )

    :ok = StepRuns.tick(c.id)
    assert %{state: "claimed"} = StepRuns.latest(c.h, c.h, act(c, b).act_id)

    w = open(c, "His", [[%{name: "Look", type: "review", assignee: "witness:" <> c.h}]])
    assert :ok = Sunna.start_step(c.h, w, act(c, w).act_id)
    assert StepRuns.latest(c.h, c.h, act(c, w).act_id) == nil
    assert StepRuns.latest(c.id, c.h, act(c, w).act_id) == nil
  end

  test "A61: setup writes the missing files in one commit naming the run, the opening's fields, then the render, then turn 1",
       c do
    n = open(c, "Tuesday", [[pass(c)]])
    r = first_turn(c, n)
    assert %{"written" => written, "commit" => commit} = r.setup
    assert Enum.sort(written) == Enum.sort([folder(n) <> "state.md", "work/test.runs/notes.md"])
    assert {:ok, log} = Oneiroi.SimaQian.repo_log({:resident, c.id}, folder(n) <> "state.md", 5)
    assert [%{subject: "Setup: " <> run_id} | _] = Enum.reverse(log)
    assert run_id == r.run_id
    assert is_binary(commit)
    assert r.opened == %{"opened_at" => "2026-12-10T06:00"}
    assert repo_text(c, folder(n) <> "state.md") =~ "opened_at: 2026-12-10T06:00"
    assert %{"hash" => hash, "pins" => pins} = r.rendered
    assert hash == Nisaba.prompt_hash("plugin_example")
    assert is_binary(pins["state"])
    assert %{1 => %{started: _}} = r.turns
    assert_received {:prompt, _request}

    # Wednesday's setup writes only the new task's file.
    m = open(c, "Wednesday", [[pass(c)]])
    r2 = first_turn(c, m)
    assert r2.setup["written"] == [folder(m) <> "state.md"]
  end

  # The latest turn's end job: what the brain's turn end queued.
  defp after_job(c, r) do
    k = Enum.max(Map.keys(r.turns))

    [job] =
      all_enqueued(worker: Worker, args: %{step_run: c.id, run_id: r.run_id, turn: "after", k: k})

    StepRuns.perform(job.args)
  end

  defp base(c, path), do: hd(elem(Oneiroi.SimaQian.repo_log({:resident, c.id}, path, 1), 1)).sha

  test "A39: a pass that outlasts its first turn runs three turns under one run, each start fenced",
       c do
    n = open(c, "Long", [[pass(c)]])
    :ok = Sunna.start_step(c.h, n, act(c, n).act_id)
    r = run(c, n)
    assert :ok = StepRuns.turn_started(c.id, r.run_id, 1, "ref-1")
    # A replayed wake of turn 1 starts nothing, nor turn 2 before 1 ends.
    assert {:error, %{site: :sunna_step_run_fence}} =
             StepRuns.turn_started(c.id, r.run_id, 1, "again")

    assert {:error, %{site: :sunna_step_run_fence}} =
             StepRuns.turn_started(c.id, r.run_id, 2, "early")

    for k <- 1..2 do
      :ok = StepRuns.turn_ended(c.id, r.run_id, k, {:ok, %{rounds_spent: true}})
      :ok = after_job(c, run(c, n))

      assert [_] =
               all_enqueued(
                 worker: Worker,
                 args: %{step_run: c.id, run_id: r.run_id, turn: k + 1}
               )

      assert :ok = StepRuns.turn_started(c.id, r.run_id, k + 1, "ref-#{k + 1}")

      assert {:error, %{site: :sunna_step_run_fence}} =
               StepRuns.turn_started(c.id, r.run_id, k + 1, "replayed")
    end

    {:ok, _} = write(c, folder(n) <> "read-1.md", "# Read one\n", run(c, n))
    :ok = StepRuns.turn_ended(c.id, r.run_id, 3, {:ok, %{rounds_spent: true}})
    # At the bound the run ends and the platform finishes the step.
    assert {:error, %{site: :sunna_step_run_fence}} =
             StepRuns.turn_started(c.id, r.run_id, 4, "past")

    :ok = after_job(c, run(c, n))
    assert run(c, n).run_id == r.run_id
    assert run(c, n).state == "completed"
    assert act(c, n).status == "done"
  end

  test "A48: after a crash between turns the tick queues turn 2, which starts once under the same run",
       c do
    n = open(c, "Crash", [[pass(c)]])
    :ok = Sunna.start_step(c.h, n, act(c, n).act_id)
    r = run(c, n)
    :ok = StepRuns.turn_started(c.id, r.run_id, 1, "ref-1")
    :ok = StepRuns.turn_ended(c.id, r.run_id, 1, {:ok, %{rounds_spent: true}})
    # The platform goes down: the job that would queue turn 2 is lost.
    Oneiroi.Scope.platform(fn -> Oneiroi.Repo.delete_all(Oban.Job) end)
    :ok = StepRuns.tick(c.id)
    :ok = StepRuns.tick(c.id)
    assert [_] = all_enqueued(worker: Worker, args: %{step_run: c.id, run_id: r.run_id, turn: 2})
    assert :ok = StepRuns.turn_started(c.id, r.run_id, 2, "ref-2")

    assert {:error, %{site: :sunna_step_run_fence}} =
             StepRuns.turn_started(c.id, r.run_id, 2, "ref-2b")

    assert run(c, n).run_id == r.run_id
    assert Map.keys(StepRuns.work(c.id).step_runs) == [r.run_id]
  end

  test "A41: the first run's prompt shows the state file setup just wrote, in a block naming its citation and pin",
       c do
    n = open(c, "First", [[pass(c)]])
    r = first_turn(c, n)
    pin = r.rendered["pins"]["state"]
    assert_received {:prompt, request}
    words = inspect(request, limit: :infinity, printable_limit: :infinity)
    assert words =~ "[state: #{c.slug}:work/test.runs/task-#{n}/state.md@#{pin}]"
    assert words =~ "The task's state."
    assert words =~ "a hint from the plugin"
    assert words =~ "not scheduled"
    assert r.rendered["hash"] == Nisaba.prompt_hash("plugin_example")
  end

  test "A42: an undeclared variable fails the checks; one that cannot be read fails the run before any turn, naming it",
       c do
    m = manifest("test.runs")
    problems = Rules.plugins_problems(m, "{{cursor}} and {{task_number}}")
    assert Enum.any?(problems, &(&1.check == :undeclared_variable and &1.name == "cursor"))

    n = open(c, "Unread", [[pass(c)]])
    RunsPlugin.hold_reads(c.h, n, true)
    on_exit(fn -> RunsPlugin.hold_reads(c.h, n, false) end)
    :ok = Sunna.start_step(c.h, n, act(c, n).act_id)
    r = run(c, n)
    :ok = perform(c, r, 1)
    r = run(c, n)
    assert r.state == "cut"
    assert r.reason =~ "{{hint}} could not be read"
    assert r.turns == %{}
    refute_received {:prompt, _}
    # The step can be retried: a new claim.
    RunsPlugin.hold_reads(c.h, n, false)
    :ok = Sunna.start_step(c.h, n, act(c, n).act_id)
    assert run(c, n).number == 2
  end

  test "A43: a value holding placeholder words is carried as written and never filled again" do
    assert {:ok, "x {{approve}} y"} =
             Rules.plugins_fill("x {{state}} y", %{"state" => "{{approve}}"})
  end

  test "A62: a run cut after setup and the opening is retried, writing no starting file again; her notes stay",
       c do
    n = open(c, "Cut", [[pass(c)]])
    RunsPlugin.hold_reads(c.h, n, true)
    on_exit(fn -> RunsPlugin.hold_reads(c.h, n, false) end)
    :ok = Sunna.start_step(c.h, n, act(c, n).act_id)
    :ok = perform(c, run(c, n), 1)
    r1 = run(c, n)
    assert r1.state == "cut"
    assert length(r1.setup["written"]) == 2
    path = folder(n) <> "state.md"
    notes = String.replace(repo_text(c, path), "The task's state.", "My notes: {{approve}}")
    # Her notes, written from a live run of the plugin (sunna/queue#39).
    {:ok, _} = write(c, path, notes, %{r1 | state: "running"}, base: base(c, path))

    RunsPlugin.hold_reads(c.h, n, false)
    :ok = Sunna.start_step(c.h, n, act(c, n).act_id)
    r2 = run(c, n)
    assert r2.number == 2
    :ok = perform(c, r2, 1)
    r2 = run(c, n)
    assert r2.setup["written"] == []
    assert %{1 => _} = r2.turns
    assert repo_text(c, path) =~ "My notes: {{approve}}"
    assert_received {:prompt, request}

    assert inspect(request, limit: :infinity, printable_limit: :infinity) =~
             "My notes: {{approve}}"
  end

  test "A44: a second write over the same base is refused, naming the newer commit", c do
    n = open(c, "Two", [[pass(c)]])
    r = first_turn(c, n)
    path = folder(n) <> "state.md"
    b = base(c, path)
    text = repo_text(c, path)

    assert {:ok, _} =
             write(c, path, String.replace(text, "progress: none", "progress: one"), r, base: b)

    assert {:error, %{kind: :seshat_work_base_moved} = e} =
             write(c, path, String.replace(text, "progress: none", "progress: two"), r, base: b)

    assert inspect(e) =~ base(c, path)
  end

  test "A46: from a run, writes outside the plugin's root are refused, naming it; her ordinary writes are not",
       c do
    n = open(c, "Root", [[pass(c)]])
    r = first_turn(c, n)

    assert {:error, %{kind: :seshat_work_outside_root} = e} =
             write(c, "work/other-plugin/state.md", "x", r)

    assert inspect(e) =~ "work/test.runs/"

    assert {:error, %{kind: :seshat_work_outside_root}} =
             write(c, "writing/x.md", "# X\n", r, base: "abc1234")

    assert {:error, %{kind: :seshat_work_not_from_run}} =
             Seshat.write(c.id, "work/test.runs/notes.md", "# Mine\n", Actor.new(:resident, c.id))

    assert {:ok, _} = Seshat.write(c.id, "writing/x.md", "# X\n", Actor.new(:resident, c.id))
  end

  test "A55: a guarded state field fails the checks; an undeclared frontmatter field is refused, naming it",
       c do
    m = manifest("test.runs")
    [state | rest] = m.state_files
    guarded = %{m | state_files: [%{state | fields: ["cursor" | state.fields]} | rest]}

    assert Enum.any?(
             Rules.plugins_problems(guarded, "{{task_number}}"),
             &(&1.check == :state_field_guarded and &1.name =~ "cursor")
           )

    n = open(c, "Field", [[pass(c)]])
    r = first_turn(c, n)
    path = folder(n) <> "state.md"
    text = String.replace(repo_text(c, path), "progress: none", "progress: none\napproved: yes")

    assert {:error, %{kind: :seshat_work_field_undeclared} = e} =
             write(c, path, text, r, base: base(c, path))

    assert inspect(e) =~ "approved"
  end

  test "A45: the platform finishes the step naming the folder at its pin, whose listing has the files",
       c do
    n = open(c, "Folder", [[pass(c)]])
    r = first_turn(c, n)
    {:ok, _} = write(c, folder(n) <> "read-p-123.md", "# Read p 123\nwords\n", r)
    {:ok, _} = write(c, folder(n) <> "read-c-456.md", "# Read c 456\nwords\n", r)
    pin = elem(Sources.pin(c.id, manifest("test.runs"), n), 1)
    :ok = after_job(c, r)
    a = act(c, n)
    assert a.status == "done"
    assert a.result == "#{c.slug}:folder/work/test.runs/task-#{n}/@#{pin}"
    assert a.note =~ "read-p-123.md"
    assert a.note =~ "read-c-456.md"
    refute a.note =~ "state.md"

    # A later step naming it by its slot gets the listing, never the words.
    later = %{
      task: %{number: n, title: "Folder", timing: nil, owner: nil},
      act: %{settings: %{}},
      state: %{},
      slots: %{"pass" => %{status: "done", result: a.result, note: a.note, act: a.act_id}},
      resident_id: c.id
    }

    v = %{name: "pass", source: {:slot, "pass"}, budget: 2000}

    assert {:ok, %{"pass" => given}, %{"pass" => ^pin}} =
             Sources.values(%{manifest("test.runs") | variables: [v]}, later, nil, nil)

    assert given =~ "read-p-123.md · Read p 123"
    refute given =~ "words"

    listing =
      inspect(Seshat.follow(Actor.new(:resident, c.id), a.result, []),
        limit: :infinity,
        printable_limit: :infinity
      )

    assert listing =~ "read-p-123.md"
    assert listing =~ "Read c 456"
    refute listing =~ "words"
  end

  test "A65: a run that writes nothing finishes at the opening's commit, the state file the platform's",
       c do
    n = open(c, "Empty", [[pass(c)]])
    r = first_turn(c, n)
    pin = elem(Sources.pin(c.id, manifest("test.runs"), n), 1)
    :ok = after_job(c, r)
    a = act(c, n)
    assert a.result == "#{c.slug}:folder/work/test.runs/task-#{n}/@#{pin}"
    assert a.note =~ "no files written"
    {:ok, rows} = Sources.listing(c.id, manifest("test.runs"), n, pin)
    assert [%{path: path, this_step: false}] = rows
    assert path == folder(n) <> "state.md"
  end

  test "A66: a failed run's files and the next run's are one result at one pin, both the step's",
       c do
    n = open(c, "Twice", [[pass(c)]])
    r1 = first_turn(c, n)
    {:ok, _} = write(c, folder(n) <> "read-p-1.md", "# One\n", r1)
    :ok = after_turn(c, r1, 1, "the provider failed")
    assert run(c, n).state == "failed"
    assert act(c, n).result == nil
    :ok = Sunna.queue_reopen(c.h, n, act(c, n).act_id, "Again", c.a)
    r2 = first_turn(c, n)
    assert r2.number == 2
    {:ok, _} = write(c, folder(n) <> "read-p-2.md", "# Two\n", r2)
    :ok = after_job(c, r2)
    a = act(c, n)
    assert a.status == "done"
    pin = elem(Sources.pin(c.id, manifest("test.runs"), n), 1)
    assert a.result =~ "@#{pin}"
    {:ok, rows} = Sources.listing(c.id, manifest("test.runs"), n, pin)
    assert %{this_step: true} = Enum.find(rows, &(&1.path =~ "read-p-1.md"))
    assert %{this_step: true} = Enum.find(rows, &(&1.path =~ "read-p-2.md"))
    assert StepRuns.run(c.id, r1.run_id).pin == nil
  end

  test "A64: a crash after the pin is recorded is finished by the tick, naming that pin", c do
    n = open(c, "Pinned", [[pass(c)]])
    r = first_turn(c, n)
    {:ok, _} = write(c, folder(n) <> "read-1.md", "# One\n", r)
    {:ok, pin} = Sources.pin(c.id, manifest("test.runs"), n)

    change =
      &struct!(
        Oneiroi.Sunna.Commands.ChangeStepRun,
        [
          actor: StepRuns.actor(),
          at: Clock.now(),
          id: c.id,
          household: c.h,
          task: n,
          act: r.act,
          run_id: r.run_id
        ] ++ &1
      )

    {:ok, _} = Commands.work_dispatch(change.(action: "close", reason: "Its run ended"))

    {:ok, _} =
      Commands.work_dispatch(
        change.(action: "pinned", data: %{"pin" => pin, "files" => [folder(n) <> "read-1.md"]})
      )

    # Meanwhile she writes a poem, outside the folder.
    {:ok, _} = Seshat.write(c.id, "writing/poem.md", "# Poem\n", Actor.new(:resident, c.id))
    Oneiroi.Scope.platform(fn -> Oneiroi.Repo.delete_all(Oban.Job) end)
    :ok = StepRuns.tick(c.id)
    [job] = all_enqueued(worker: Worker, args: %{step_run: c.id, run_id: r.run_id, turn: "close"})
    :ok = StepRuns.perform(job.args)
    assert act(c, n).result == "#{c.slug}:folder/work/test.runs/task-#{n}/@#{pin}"
    assert run(c, n).state == "completed"
  end

  test "A60: a review a resident holds in a task with no backlog place is started by its holder, with the ordinary guidance",
       c do
    n =
      open(c, "Review", [
        [%{name: "Look", type: "review", assignee: "resident:" <> c.id, artifact: "writing/x.md"}]
      ])

    :ok = Sunna.start_step(c.h, n, act(c, n).act_id)
    r = run(c, n)
    assert r.state == "claimed"
    assert r.plugin == "queue.review@1"
    :ok = perform(c, r, 1)
    assert_received {:prompt, request}
    words = inspect(request, limit: :infinity, printable_limit: :infinity)
    assert words =~ "writing/x.md"
    # It runs in her task session for the task, as a step her line starts
    # does (sunna/work#3, 150.8/q2): opened at this step, its first note
    # leading with the task's brief.
    session = Loop.open_session(c.id, c.h, n)
    assert session, "no task session was opened for her step"
    assert run(c, n).session_key == session.session_key
    assert words =~ "Talk decides nothing"
    # Her decision ends the step, not the turn's end.
    :ok = after_job(c, run(c, n))
    assert run(c, n).state == "completed"
    assert act(c, n).status == "active"
  end

  test "A75: a timing variable shows the time, or the manifest's words for its absence", c do
    m = manifest("test.runs")

    v = %{
      name: "closes_at",
      source: {:timing, :closes_at},
      budget: 100,
      absent: "no end time was given"
    }

    m = %{m | variables: [v]}

    ctx = fn timing ->
      %{
        task: %{number: 1, title: "T", timing: timing, owner: nil},
        act: %{settings: %{}},
        state: %{},
        slots: %{},
        resident_id: c.id
      }
    end

    assert {:ok, %{"closes_at" => "no end time was given"}, _} =
             Sources.values(m, ctx.(nil), nil, nil)

    assert {:ok, %{"closes_at" => "2026-12-11T10:00"}, _} =
             Sources.values(m, ctx.(%{"closes_at" => "2026-12-11T10:00"}), nil, nil)

    bare = %{m | variables: [Map.delete(v, :absent)]}

    assert Enum.any?(
             Rules.plugins_problems(bare, "{{closes_at}}"),
             &(&1.check == :timing_without_absence)
           )
  end

  test "A72: the step's context and values never say how its task was opened", c do
    m = manifest("test.runs")
    one = open(c, "Same", [[pass(c)]])
    two = open(c, "Same", [[pass(c)]], backlog: true)
    ctx1 = Sources.ctx(Queue.task(c.h, one), act(c, one), m, nil, c.id)
    ctx2 = Sources.ctx(Queue.task(c.h, two), act(c, two), m, nil, c.id)
    strip = &(&1 |> Map.delete(:task) |> Map.update!(:act, fn a -> Map.delete(a, :id) end))
    assert strip.(ctx1) == strip.(ctx2)
    assert Enum.sort(Map.keys(ctx1.task)) == [:number, :owner, :timing, :title]
  end

  test "queue#35: steps with nothing to do are skipped by the platform in one act, never approved",
       c do
    n =
      open(c, "[nothing]", [
        [pass(c), %{name: "Other", type: "draft", assignee: "resident:" <> c.id}]
      ])

    :ok = StepRuns.advance(c.h, n)
    [a, b] = List.flatten(Queue.task(c.h, n).layers)
    assert a.status == "skipped"
    assert a.note =~ "Nothing to do: the test says so"
    assert b.status != "skipped"
  end

  # sunna/queue#61 example 9 (sunna/queue#56, #59): the layer opening
  # while the task waits starts and skips nothing; once the last wait
  # clears, the step runs' next pass skips the step with nothing to do and
  # starts the platform's, as an opening layer does.
  test "61 example 9: a platform step and one with nothing to do wait with the task, and run when the wait clears",
       c do
    other = open(c, "Other", [[%{name: "Do", type: "draft", assignee: "witness:" <> c.h}]])
    draft = %{name: "Draft", type: "draft", assignee: "witness:" <> c.h}
    # The suite's plugin has nothing to do in a task so titled.
    skips = open(c, "[nothing]", [[draft], [pass(c)]])

    starts =
      open(c, "Platform", [[draft], [%{name: "Tidy", type: "test-platform", assignee: "unknown"}]])

    for n <- [skips, starts] do
      :ok = Sunna.queue_task_wait(c.h, n, other, "needs it", c.a)
      first = act(c, n, 0).act_id
      :ok = Sunna.queue_take(c.h, n, first, c.a)
      :ok = Sunna.queue_finish(c.h, n, first, %{}, c.a)
      :ok = StepRuns.advance(c.h, n)
    end

    :ok = StepRuns.tick(c.id)
    assert %{status: "pending", view: "ready"} = act(c, skips, 1)
    tidy = act(c, starts, 1)
    assert %{status: "pending", view: "ready"} = tidy
    assert StepRuns.latest(c.h, c.h, tidy.act_id) == nil

    :ok = Sunna.queue_take(c.h, other, act(c, other).act_id, c.a)
    :ok = Sunna.queue_finish(c.h, other, act(c, other).act_id, %{}, c.a)

    for n <- [skips, starts],
        do: assert([] = eventually(fn -> Queue.task(c.h, n).waits_on end, &(&1 == [])))

    :ok = StepRuns.tick(c.id)
    assert %{status: "skipped"} = act(c, skips, 1)
    assert %{state: "claimed"} = StepRuns.latest(c.h, c.h, tidy.act_id)
  end

  test "queue#37: a drop waits for every settlement, and runs it again safely", c do
    n = open(c, "Settle", [[pass(c)]])
    RunsPlugin.settle_fails(c.h, n, true)
    on_exit(fn -> RunsPlugin.settle_fails(c.h, n, false) end)

    assert {:error, %{site: :sunna_settlement_failed}} =
             Sunna.drop_settled(c.h, n, c.a, "Done with it")

    assert Queue.task(c.h, n).task.status == "open"
    RunsPlugin.settle_fails(c.h, n, false)
    assert :ok = Sunna.drop_settled(c.h, n, c.a, "Done with it")
    assert Queue.task(c.h, n).task.status != "open"
    assert length(RunsPlugin.settled(c.h, n)) == 2
    assert :ok = Sunna.drop_settled(c.h, n, c.a, "Again")
  end

  test "coder#4: her coder's step in a task with no backlog place is offered to her line for hand-off",
       c do
    n =
      open(c, "Code", [[%{name: "Build", type: "implement", assignee: "coder:" <> c.id}]],
        builders: [c.id]
      )

    card = Loop.next_card(c.id)
    assert card.task == n
    assert card.act == act(c, n).act_id
  end
end

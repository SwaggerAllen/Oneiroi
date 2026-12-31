defmodule OneiroiWeb.TaskProjectTest do
  @moduledoc "The project picker, the two tool grammars and the task reads (sunna/queue#105)."
  use OneiroiWeb.ConnCase, async: true
  use ExUnitProperties

  import OpenApiSpex.TestAssertions

  alias Commanded.Aggregates.Aggregate
  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Queue.Household
  alias Oneiroi.Sunna.Queue.ProjectMoveWorker

  setup do
    configure(%{{:sunna, :task_move_wait_ms} => 0})
    account = Fixtures.account!()
    h = account.id
    witness = Actor.new(:witness, h)
    owner = turn(account, witness)
    peer = turn(account, witness)
    slug = "house-#{System.unique_integer([:positive])}"
    :ok = Gaia.name_household(h, slug, witness)
    n = open_task(h, owner.resident)
    :ok = Sunna.queue_open_project(h, %{slug: "closed", name: "Closed"}, witness)
    :ok = Sunna.queue_close_project(h, "closed", "finished", witness)

    %{
      h: h,
      n: n,
      owner: owner,
      peer: peer,
      conn: login(account),
      slug: slug,
      path: "/v1/household/queue/tasks/#{n}"
    }
  end

  defp turn(account, witness) do
    resident = Fixtures.resident!(account)
    Fixtures.agreed!(resident.id, account.id)
    {:ok, key} = Kumbukumbu.main_session(resident.id, account.id, witness)

    %{
      resident_id: resident.id,
      session_key: key,
      turn_ref: "t-#{resident.slug}",
      started_at: Clock.now(),
      resident: Actor.new(:resident, resident.id, "fake/model")
    }
  end

  defp open_task(h, actor) do
    for project <- ~w(ui oneiroi) do
      :ok = Sunna.queue_open_project(h, %{slug: project, name: project}, actor)
    end

    {:ok, n} =
      Fixtures.queue_open_task(
        h,
        %{
          project: "ui",
          slug: "change-task-project",
          title: "Change project",
          outcome: "filed",
          layers: [[%{type: "draft", name: "Draft", assignee: "resident:#{actor.id}"}]]
        },
        actor
      )

    on_exit(fn -> File.rm_rf!(Oneiroi.SimaQian.Household.dir(h)) end)
    n
  end

  defp page(ctx), do: ctx.conn |> get(ctx.path) |> json_response(200)

  defp execute(turn, tool, args), do: elem(Tools.execute(tool, Jason.encode!(args), turn), 0)

  defp move(turn, n, project, grammar) do
    configure(%{{:brain, :tool_grammar} => grammar})

    case grammar do
      :nouns ->
        execute(turn, "queue", %{
          action: "task_project",
          task: n,
          project: project,
          note: "file here"
        })

      :verbs ->
        execute(turn, "set_project", %{target: "task/#{n}", project: project, note: "file here"})
    end
  end

  defp read(turn, n), do: execute(turn, "queue", %{action: "task", task: n})

  test "1: an owner moves with a note and the filter and history follow", ctx do
    assert %{"old_project" => "ui", "new_project" => "oneiroi"} =
             ctx.owner |> move(ctx.n, "oneiroi", :nouns) |> Jason.decode!()

    assert %{"task" => %{"project" => "oneiroi"}, "history" => history} = page(ctx)
    assert [line] = Enum.filter(history, &String.starts_with?(&1["what"], "moved from project"))
    assert line["what"] == "moved from project ui to oneiroi"
    assert line["actor_id"] == ctx.owner.resident_id
    assert line["note"] == "file here"

    filtered = fn p ->
      ctx.owner |> execute("queue", %{action: "task_list", project: p}) |> Jason.decode!()
    end

    assert %{"tasks" => [%{"project" => "oneiroi"}]} = filtered.("oneiroi")
    assert %{"tasks" => []} = filtered.("ui")
  end

  test "3: a peer is refused in both grammars and offered no projects", ctx do
    task = Sunna.queue_task(ctx.h, ctx.n).task
    assert is_nil(Sunna.task_move_projects(ctx.h, task, ctx.peer.resident))

    for grammar <- [:nouns, :verbs] do
      assert move(ctx.peer, ctx.n, "oneiroi", grammar) =~ ~r/Not done: .*owner/i
    end

    assert Sunna.queue_task(ctx.h, ctx.n).task == task
  end

  test "4: each unavailable destination is refused by name and omitted from the picker", ctx do
    before = page(ctx)
    assert before["move_projects"] == ["oneiroi"]

    for project <- ~w(ui nope closed sessions) do
      for grammar <- [:nouns, :verbs] do
        words = move(ctx.owner, ctx.n, project, grammar)
        assert words =~ "Not done:"
        assert words =~ project
      end

      assert %{"error" => %{"meaning" => reason}} =
               ctx.conn |> post(ctx.path <> "/project", %{project: project}) |> json_response(422)

      assert reason =~ project
    end

    assert page(ctx)["history"] == before["history"]
  end

  test "21: the household read follows an unpinned task citation and preserves a pinned read",
       ctx do
    {:ok, pin} = Seshat.household_queue_index(ctx.h, ctx.n)
    cite = page(ctx)["index_citation"]
    assert move(ctx.owner, ctx.n, "oneiroi", :nouns) =~ "unfinished_move"
    [m] = Sunna.unfinished_task_moves(ctx.h)

    get_index = fn path, pinned ->
      execute(ctx.owner, "household", %{action: "read", path: path, pinned: pinned})
    end

    assert get_index.(cite, false) =~ "being moved"
    assert :ok = Seshat.advance_task_move(ctx.h, m)
    words = get_index.(cite, false)
    assert words =~ m.new_path
    assert words =~ "being moved"
    assert :ok = ProjectMoveWorker.run(%{"household_id" => ctx.h, "move_id" => m.id})
    assert get_index.(cite, false) =~ "followed from #{m.old_path}"
    assert get_index.(cite <> "@" <> pin, false) =~ "project: oneiroi"
    assert get_index.(cite <> "@" <> pin, true) =~ "project: ui"
  end

  test "31: the page and tool point at the new file before completion", ctx do
    answer =
      ctx.conn |> post(ctx.path <> "/project", %{project: "oneiroi"}) |> json_response(200)

    assert_schema(answer, "QueueProjectChanged", OneiroiWeb.ApiSpec.spec())
    assert %{"phase" => "index"} = answer["unfinished_move"]
    [m] = Sunna.unfinished_task_moves(ctx.h)
    assert page(ctx)["task"]["index_doc"] == m.old_path

    for phase <- ~w(record finish) do
      assert :ok = Seshat.advance_task_move(ctx.h, m)
      assert Sunna.queue_task(ctx.h, ctx.n).task.index_doc == m.old_path
      view = page(ctx)
      assert_schema(view, "QueueTaskPage", OneiroiWeb.ApiSpec.spec())
      assert view["unfinished_move"]["phase"] == phase
      assert view["task"]["index_doc"] == m.new_path
      assert view["index_citation"] == "house/#{ctx.slug}:doc/#{m.new_path}"
      assert read(ctx.owner, ctx.n) =~ "Index: #{m.new_path}"
      assert_list_indexes(ctx, m.new_path)
    end
  end

  defp assert_list_indexes(ctx, path) do
    queue = "/v1/household/queue"
    assert %{"tasks" => [%{"index_doc" => ^path}]} = ctx.conn |> get(queue) |> json_response(200)

    who = "resident:#{ctx.owner.resident_id}"

    assert %{"owned" => [%{"task" => %{"index_doc" => ^path}}]} =
             ctx.conn |> get(queue <> "/waiting", %{who: who}) |> json_response(200)
  end

  test "33: a fresh read the next day after two restarts shows the same unfinished move", ctx do
    answer = ctx.owner |> move(ctx.n, "oneiroi", :verbs) |> Jason.decode!()
    configure(%{{:brain, :tool_grammar} => :nouns})
    move = answer["unfinished_move"]
    Clock.Fake.advance(86_400)

    stream = "queue-#{ctx.h}"

    for _ <- 1..2 do
      :ok = Aggregate.shutdown(Oneiroi.Commanded, Household, stream)

      {:ok, ^stream} =
        Commanded.Aggregates.Supervisor.open_aggregate(Oneiroi.Commanded, Household, stream)

      state = Aggregate.aggregate_state(Oneiroi.Commanded, Household, stream)
      assert state.project_moves[ctx.n].move_id == move["id"]
    end

    assert page(ctx)["unfinished_move"] == move

    for reader <- [ctx.owner, ctx.peer] do
      words = read(reader, ctx.n)
      assert [_, line] = Regex.run(~r/Unfinished move: (.+)/, words)
      assert Jason.decode!(line) == move
    end

    assert :ok = ProjectMoveWorker.run(%{"household_id" => ctx.h, "move_id" => move["id"]})
    assert is_nil(page(ctx)["unfinished_move"])
    refute read(ctx.owner, ctx.n) =~ "Unfinished move"
  end

  property "other houses' changes never alter a page or a tool read for the same task number",
           ctx do
    assert move(ctx.owner, ctx.n, "oneiroi", :nouns) =~ "unfinished_move"
    [move] = Sunna.unfinished_task_moves(ctx.h)
    view = fn -> {page(ctx), read(ctx.owner, ctx.n)} end
    visible = view.()

    check all(
            acts <- list_of(member_of([:read, :hidden]), min_length: 2, max_length: 5),
            max_runs: 4
          ) do
      for action <- [:hidden, :read | acts] do
        case action do
          :read ->
            assert view.() == visible

          :hidden ->
            account = Fixtures.account!()
            other = turn(account, Actor.new(:witness, account.id))

            for path <- [move.old_path, move.new_path] do
              citation = Oneiroi.Ref.house(ctx.slug, "doc", path)
              assert {:unresolved, _} = Seshat.follow(other.resident, citation, [])
              words = execute(other, "household", %{action: "read", path: citation})
              refute words =~ "being moved"
              refute words =~ "file here"
              refute words =~ move.id
            end

            assert open_task(account.id, other.resident) == ctx.n
            assert move(other, ctx.n, "oneiroi", :nouns) =~ "unfinished_move"
            assert view.() == visible
        end
      end
    end
  end
end

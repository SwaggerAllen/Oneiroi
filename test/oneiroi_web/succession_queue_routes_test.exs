defmodule OneiroiWeb.SuccessionQueueRoutesTest do
  @moduledoc """
  sunna#135, brain#146: a succession workspace's own queue, reached as
  the house's is, over `/v1/residents/:id/succession/workspace/queue…`
  by a witness on its roster and by her tools with `space: "succession"`;
  a witness off the roster is refused by name, and the house's queue
  never shows the workspace's tasks.
  """
  use OneiroiWeb.ConnCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Repos
  alias Oneiroi.Sunna

  setup do
    account = Fixtures.account!()
    andrew = Actor.new(:witness, account.id)
    {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding")
    slug = "lily-#{System.unique_integer([:positive])}"
    {:ok, lily} = AgathosDaimon.create("Lily", slug, account.id, andrew)
    Fixtures.agreed!(lily, account.id)
    {:ok, chat} = Kumbukumbu.main_session(lily, account.id, andrew)
    household = Gaia.household_id(account.id)
    judge = Fixtures.account!()

    {:ok, id} =
      Gaia.open_workspace(
        %{
          kind: "succession",
          household_id: household,
          resident_id: lily,
          episode: 1,
          dry_run: false
        },
        "the succession opened",
        Actor.platform()
      )

    p = Actor.platform()
    :ok = Gaia.admit(id, {:resident, lily}, "her own", p)
    :ok = Gaia.admit(id, {:witness, judge.id}, "a judge's witness", p)
    assert [_, _] = eventually(fn -> Sunna.queue_roster(id) end, &(length(&1) == 2))

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(household))
      File.rm_rf!(Repos.Local.dir({:workspace, id}))
      File.rm_rf!(SimaQian.Backup.dir(lily))
    end)

    {:ok,
     id: id,
     household: household,
     lily: %{id: lily, slug: slug, actor: Actor.new(:resident, lily), chat: chat},
     andrew: login(account),
     judge: login(judge),
     base: "/v1/residents/#{lily}/succession/workspace/queue"}
  end

  defp run(name, args, r),
    do:
      Tools.run(
        name,
        Jason.encode!(args),
        %{resident_id: r.id, session_key: r.chat, turn_ref: "t-#{r.slug}", resident: r.actor}
      )

  test "her tools open and list the workspace's tasks with space succession; the house's queue has none of them",
       ctx do
    assert run(
             "queue_project_open",
             %{space: "succession", slug: "c0", name: "C0"},
             ctx.lily
           ) =~ "Opened project c0"

    opened =
      run(
        "queue_task_open",
        %{
          space: "succession",
          project: "c0",
          slug: "bring-in",
          title: "Bring the vows in",
          outcome: "in C0",
          layers: [[%{name: "Draft", type: "draft", assignee: "resident:#{ctx.lily.id}"}]]
        },
        ctx.lily
      )

    assert opened =~ "#1"

    assert run("queue_task", %{space: "succession", task: 1}, ctx.lily) =~ "Bring the vows in"
    assert %{task: %{title: "Bring the vows in"}} = Sunna.queue_task(ctx.id, 1)
    assert is_nil(Sunna.queue_task(ctx.household, 1))
  end

  test "38: the project move is the house queue's alone in both grammars and over HTTP", ctx do
    for slug <- ~w(c0 c1) do
      :ok = Sunna.queue_open_project(ctx.id, %{slug: slug, name: slug}, ctx.lily.actor)
    end

    {:ok, n} =
      Fixtures.queue_open_task(
        ctx.id,
        %{
          project: "c0",
          slug: "test",
          title: "Test",
          outcome: "done",
          layers: [[%{type: "draft", assignee: "resident:#{ctx.lily.id}"}]]
        },
        ctx.lily.actor
      )

    path = ctx.base <> "/tasks/#{n}"
    before = ctx.judge |> get(path) |> json_response(200)
    assert is_nil(before["move_projects"])
    assert is_nil(before["index_citation"])
    assert {:error, refusal} = Sunna.task_project_house_only()

    assert %{"error" => %{"meaning" => words, "site" => site}} =
             ctx.judge |> post(path <> "/project", %{project: "c1"}) |> json_response(422)

    assert site == Atom.to_string(refusal.site)
    assert words =~ "house queue alone"

    turn = %{
      resident_id: ctx.lily.id,
      session_key: ctx.lily.chat,
      turn_ref: "t-project",
      resident: ctx.lily.actor
    }

    for {grammar, name, args} <- [
          {:nouns, "queue", %{action: "task_project", task: n, space: "succession"}},
          {:verbs, "set_project", %{target: "succession:task/#{n}"}}
        ] do
      configure(%{{:brain, :tool_grammar} => grammar})
      call = Map.put(args, :project, "c1")
      assert {words, _} = Tools.execute(name, Jason.encode!(call), turn)
      assert words =~ "house queue alone"
    end

    assert before == ctx.judge |> get(path) |> json_response(200)
    assert [] = Sunna.unfinished_task_moves(ctx.id)
  end

  test "a witness on the roster reads and moves its queue over its routes; one off it is refused by name",
       ctx do
    :ok = Sunna.queue_open_project(ctx.id, %{slug: "c0", name: "C0"}, ctx.lily.actor)

    assert %{"number" => n} =
             ctx.judge
             |> post(ctx.base <> "/tasks", %{
               project: "c0",
               slug: "read-it",
               title: "Read the vows",
               outcome: "read",
               layers: [[%{name: "Draft", type: "draft", assignee: "resident:#{ctx.lily.id}"}]]
             })
             |> json_response(200)

    assert %{"tasks" => [%{"title" => "Read the vows"}]} =
             ctx.judge |> get(ctx.base) |> json_response(200)

    assert %{"task" => %{"number" => ^n}} =
             ctx.judge |> get(ctx.base <> "/tasks/#{n}") |> json_response(200)

    {:ok, next} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.id,
        %{
          project: "c0",
          slug: "first",
          title: "First",
          outcome: "done",
          layers: [[%{type: "draft", assignee: "resident:#{ctx.lily.id}"}]]
        },
        ctx.lily.actor
      )

    :ok = Sunna.queue_task_wait(ctx.id, next, n, "read first", ctx.lily.actor)
    %{"number" => batch} = ctx.judge |> post(ctx.base <> "/batches", %{}) |> json_response(200)
    entries = [%{batch: batch, tasks: [next, n], open: true}]
    ctx.judge |> put(ctx.base <> "/backlog", %{entries: entries}) |> json_response(200)
    sort = ctx.base <> "/backlog/sort/#{batch}"
    proposal = ctx.judge |> get(sort) |> json_response(200)
    assert proposal["proposed"] == [n, next]
    inputs = Map.take(proposal, ~w(members waits leftovers))
    assert %{"ok" => true} = ctx.judge |> put(sort, inputs) |> json_response(200)
    assert [%{tasks: [^n, ^next]}] = Sunna.queue_backlog(ctx.id).entries
    assert Sunna.queue_backlog(ctx.household).entries == []
    ctx.andrew |> get(sort) |> json_response(403)
    ctx.andrew |> put(sort, inputs) |> json_response(403)

    # Her own witness, the house's founder, is on no roster of it.
    assert %{"error" => %{"kind" => "seshat_workspace_not_member"}} =
             ctx.andrew |> get(ctx.base) |> json_response(403)

    assert ctx.andrew |> post(ctx.base <> "/tasks/#{n}/drop", %{note: "no"}) |> json_response(403)

    # The house's own queue is the house's.
    assert %{"tasks" => house} = ctx.andrew |> get("/v1/household/queue") |> json_response(200)
    refute Enum.any?(house, &(&1["title"] == "Read the vows"))
  end
end

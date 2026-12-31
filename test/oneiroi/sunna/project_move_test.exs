defmodule Oneiroi.Sunna.ProjectMoveTest do
  @moduledoc "Household project changes and their board and recovery boundaries (sunna/queue#105)."
  use Oneiroi.DataCase, async: true
  use Oban.Testing, repo: Oneiroi.Repo
  alias Commanded.Aggregates.Aggregate
  alias Commanded.Event.Upcaster
  alias Commanded.Serialization.JsonSerializer
  alias Oneiroi.Actor
  alias Oneiroi.Brain.NeedsYou.Queue, as: Bell
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Queue.Household
  alias Oneiroi.Sunna.Queue.ProjectMoveWorker

  test "the frozen household events replay one move and its completion" do
    events =
      for line <-
            File.stream!(
              Path.expand("../../fixtures/sima_qian/queue/project_move.jsonl", __DIR__)
            ) do
        row = Jason.decode!(line)
        e = JsonSerializer.deserialize(Jason.encode!(row["data"]), type: "Elixir." <> row["type"])
        assert e.__struct__.__version__() >= row["version"]
        Upcaster.upcast(e, %{})
      end

    assert [%E.TaskProjectChanged{task: n} = move, %E.TaskProjectMoveCompleted{} = done] = events

    state =
      Household.apply(%Household{}, %E.TaskNumbered{
        actor: move.actor,
        at: move.at,
        number: n,
        project: "ui",
        slug: "desktop"
      })

    pending = Household.apply(state, move)
    assert pending.tasks[n].project == "oneiroi"
    assert pending.project_moves[n].move_id == done.move_id
    refute Map.has_key?(pending.project_moves[n], :phase)
    assert Household.apply(pending, done).project_moves == %{}
  end

  setup do
    configure(%{{:sunna, :task_move_wait_ms} => 0})
    account = Fixtures.account!()
    r = Fixtures.resident!(account)
    h = account.id
    Fixtures.agreed!(r.id, h)
    w = Actor.new(:witness, h)
    me = Actor.new(:resident, r.id, "fake/model")
    for p <- ~w(ui oneiroi other), do: :ok = Sunna.queue_open_project(h, %{slug: p, name: p}, w)
    on_exit(fn -> File.rm_rf!(Oneiroi.SimaQian.Household.dir(h)) end)
    %{h: h, w: w, me: me, id: r.id}
  end

  defp open(c, slug, project \\ "ui", layers \\ nil) do
    {:ok, n} =
      Fixtures.queue_open_task(
        c.h,
        %{
          project: project,
          slug: slug,
          title: slug,
          outcome: "done",
          layers: layers || [[%{type: "draft", assignee: "resident:#{c.id}"}]]
        },
        c.me
      )

    n
  end

  defp move(c, n, actor \\ nil),
    do: Sunna.move_task_project(c.h, n, "oneiroi", "file here", actor || c.me)

  defp page(c, n), do: Sunna.queue_task(c.h, n)

  defp rule(c, p, options \\ %{}) do
    args = Map.put(options, "rule", "project = #{p}")

    {:ok, preview} =
      Sunna.queue_action(c.h, "batch_preview", Map.take(args, ~w(rule position)), c.w)

    {:ok, %{batch: b}} =
      Sunna.queue_action(c.h, "batch_make", Map.put(args, "preview", preview.preview), c.w)

    b
  end

  defp batches(c, a, b) do
    open(c, "top", "other")
    n = open(c, "move")
    x = rule(c, "ui", %{"open" => a})
    y = rule(c, "oneiroi", %{"open" => b})
    {n, x, y}
  end

  test "5 archived slugs remain taken", c do
    n = open(c, "same")
    other = open(c, "same", "oneiroi")
    :ok = Sunna.queue_drop(c.h, other, "done", c.w)
    :ok = Sunna.queue_archive(c.h, other, "filed", c.w)
    assert {:error, e} = move(c, n)
    assert e.details[:named] =~ "##{other} (archived)"
  end

  test "6 complete and dropped tasks move, archived tasks stay", c do
    n = open(c, "complete")
    :ok = Sunna.queue_take(c.h, n, "#{n}.1", c.me)
    :ok = Sunna.queue_finish(c.h, n, "#{n}.1", %{note: "ready"}, c.me)
    d = open(c, "drop")
    a = open(c, "archive")
    for i <- [a, d], do: :ok = Sunna.queue_drop(c.h, i, "done", c.w)
    :ok = Sunna.queue_archive(c.h, a, "filed", c.w)
    assert {:error, e} = move(c, a)
    assert e.details[:named] =~ "archived"

    for {i, status} <- [{n, "complete"}, {d, "dropped"}] do
      assert {:ok, _} = move(c, i)
      assert %{project: "oneiroi", status: ^status} = page(c, i).task
    end
  end

  test "7 approval at a pin, question, layers and wait stand", c do
    on = open(c, "on")

    n =
      open(c, "review", "ui", [
        [
          %{type: "review", assignee: "witness:#{c.h}"},
          %{type: "draft", assignee: "resident:#{c.id}"}
        ]
      ])

    :ok = Sunna.queue_take(c.h, n, "#{n}.1", c.w)

    :ok =
      Sunna.queue_decide(
        c.h,
        n,
        "#{n}.1",
        %{outcome: "approved", pin: "p1", head: "p1", note: "looks good"},
        c.w
      )

    {:ok, q} =
      Sunna.queue_add_question(
        c.h,
        n,
        %{asks: "#{n}.2", answerer: "witness:#{c.h}", decision: "Which?", lean: "This."},
        c.me
      )

    :ok = Sunna.queue_task_wait(c.h, n, on, "needs it", c.w)
    before = page(c, n)
    assert {:ok, _} = move(c, n)
    later = page(c, n)
    assert later.layers == before.layers
    assert hd(hd(later.layers)).pin == "p1"
    assert Sunna.queue_question(c.h, n, q).status == "open"
    assert later.waits_on == before.waits_on and later.waits_on != []
  end

  test "13 third in a hand batch stays third", c do
    ns = for s <- ~w(first second third), do: open(c, s)
    {:ok, b} = Sunna.queue_make_batch(c.h, "hand", c.w)
    :ok = Sunna.queue_arrange(c.h, [%{"batch" => b, "tasks" => ns, "open" => false}], c.w)
    rule(c, "oneiroi")
    assert {:ok, %{left: nil, joined: nil}} = move(c, List.last(ns))
    assert %{tasks: ^ns} = Enum.find(Sunna.queue_backlog(c.h).entries, &(&1.number == b))
  end

  test "14 a closed member joins last or becomes loose and closed", c do
    open(c, "top", "other")
    n = open(c, "move")
    loose = open(c, "loose")
    existing = open(c, "existing", "oneiroi")
    a = rule(c, "ui")

    assert {:ok, %{left: ^a, joined: nil, opened: []}} =
             Sunna.move_task_project(c.h, loose, "other", nil, c.me)

    assert %{batch: nil, open: false} = page(c, loose).task
    b = rule(c, "oneiroi")
    assert {:ok, %{left: ^a, joined: ^b, opened: []}} = move(c, n)

    assert %{tasks: [^existing, ^n]} =
             Enum.find(Sunna.queue_backlog(c.h).entries, &(&1.kind == "batch" and &1.number == b))

    words = Enum.map(page(c, n).history, & &1.what)
    assert "left batch #{a}" in words and "joined batch #{b}" in words
  end

  test "15 only a witness may close a task by moving it", c do
    {n, _, _} = batches(c, true, false)
    assert {:error, e} = move(c, n)
    assert e.details[:named] =~ "close task ##{n}"
    assert {:ok, %{closed: [^n]}} = move(c, n, c.w)
  end

  test "16 closed to open schedules the task", c do
    {n, _, b} = batches(c, false, true)
    assert {:ok, %{opened: [^n], joined: ^b}} = move(c, n)
  end

  test "17 open to open keeps the task scheduled", c do
    {n, _, b} = batches(c, true, true)
    assert {:ok, %{opened: [], closed: [], joined: ^b}} = move(c, n)
  end

  test "18 a loose open entry must stay open", c do
    open(c, "top", "other")
    n = open(c, "session")

    :ok =
      Sunna.queue_arrange(
        c.h,
        [%{"task" => 1, "open" => true}, %{"task" => n, "open" => true}],
        c.w
      )

    rule(c, "oneiroi")
    assert {:error, e} = move(c, n)
    assert e.details[:named] =~ "close task ##{n}"
    assert {:ok, %{closed: []}} = Sunna.move_task_project(c.h, n, "other", nil, c.me)
    assert %{batch: nil, open: true} = page(c, n).task
  end

  test "19 an empty higher rule would unschedule another task", c do
    top = open(c, "top", "other")
    n = open(c, "lower")
    rule(c, "oneiroi", %{"position" => "top"})
    assert {:error, e} = move(c, n)
    assert e.details[:named] =~ "close task ##{top}"
    assert page(c, n).task.project == "ui"
    assert {:ok, %{closed: [^top], opened: [^n]}} = move(c, n, c.w)
  end

  test "32 the durable job finishes after restart without a second request", c do
    n = open(c, "unattended")
    assert {:ok, %{unfinished_move: %{id: id}}} = move(c, n)
    Aggregate.shutdown(Oneiroi.Commanded, Household, "queue-#{c.h}")
    assert_enqueued([worker: ProjectMoveWorker, args: %{move_id: id}], 2000)
    assert [job] = all_enqueued(worker: ProjectMoveWorker, args: %{move_id: id})
    assert :ok = ProjectMoveWorker.perform(%{job | attempt: 1})
    assert Sunna.unfinished_task_moves(c.h) == []
    assert page(c, n).task.index_doc == "tasks/oneiroi/unattended.md"
  end

  test "32 restart after just the household event resumes the queued job", c do
    n = open(c, "restart")
    assert {:ok, %{unfinished_move: %{id: id}}} = move(c, n)
    assert_enqueued([worker: ProjectMoveWorker, args: %{move_id: id}], 2000)
    Aggregate.shutdown(Oneiroi.Commanded, Household, "queue-#{c.h}")
    assert {:ok, %{unfinished_move: %{id: ^id}}} = move(c, n)
    assert {:error, _} = Sunna.move_task_project(c.h, n, "other", nil, c.me)
    assert :ok = ProjectMoveWorker.run(%{"household_id" => c.h, "move_id" => id})
    assert Sunna.unfinished_task_moves(c.h) == []

    assert Enum.count(page(c, n).history, &String.starts_with?(&1.what, "moved from project")) ==
             1
  end

  test "36 exhausted recovery tells owner and witness once and resumes", c do
    n = open(c, "retry")
    {:ok, %{unfinished_move: %{id: id}}} = move(c, n)
    args = %{"household_id" => c.h, "move_id" => id}
    configure(%{{:seshat, :house_file_bytes} => 1})
    assert {:error, _} = ProjectMoveWorker.run(args, %Oban.Job{attempt: 10, max_attempts: 10})
    assert :ok = ProjectMoveWorker.run(args)
    assert [%{stopped: true, last_failure: failure}] = Sunna.unfinished_task_moves(c.h)
    assert is_binary(failure)
    assert [_] = Enum.filter(Bell.entries(c.id), &(&1.ref == "project-move/#{id}"))
    assert [_] = Kumbukumbu.letter_envelopes(c.id)
    configure(%{{:seshat, :house_file_bytes} => 1_000_000})
    assert {:ok, %{unfinished_move: %{id: ^id, stopped: false}}} = move(c, n)
    assert :ok = ProjectMoveWorker.run(args)
    refute Enum.any?(Bell.entries(c.id), &(&1.ref == "project-move/#{id}"))
  end

  test "37 concurrent destinations yield a single coherent pending move", c do
    n = open(c, "race")

    results =
      Task.async_stream([{"oneiroi", c.me}, {"other", c.w}], fn {p, actor} ->
        Sunna.move_task_project(c.h, n, p, nil, actor)
      end)
      |> Enum.to_list()

    assert [{:ok, %{unfinished_move: m}}] = for({:ok, {:ok, _} = ok} <- results, do: ok)
    assert [{:error, e}] = for({:ok, {:error, _} = err} <- results, do: err)
    assert e.details[:named] =~ m.id
    assert page(c, n).task.project == m.new_project
    assert m.new_path == "tasks/#{m.new_project}/race.md"
  end
end

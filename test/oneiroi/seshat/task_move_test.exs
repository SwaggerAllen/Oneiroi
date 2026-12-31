defmodule Oneiroi.Seshat.TaskMoveTest do
  @moduledoc "A house task index across commits, process deaths and reuse (sunna/queue#105)."
  # Real house import and recovery projection.
  use Oneiroi.DataCase, async: false
  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.Scope
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Citations.IdentityRebuild
  alias Oneiroi.Seshat.Citations.PathHistory
  alias Oneiroi.Seshat.Store
  alias Oneiroi.Seshat.Tables
  alias Oneiroi.Seshat.Workspace
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Error
  alias Oneiroi.SimaQian.Repos.Local
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Queue.ProjectMoveWorker

  defmodule NoHistory do
    @moduledoc false
    defdelegate tree(repo), to: Local

    def history(_, _, _),
      do: {:error, Error.new(:sima_qian_repos_absent, :sima_qian_test_no_index_history)}
  end

  defmodule RefusedWrite do
    @moduledoc false
    defdelegate tree(repo), to: Local
    defdelegate history(repo, path, limit), to: Local

    def write(_, _, _, _),
      do: {:error, Error.new(:sima_qian_repos_conflict, :sima_qian_test_refused_index)}
  end

  defmodule LostReply do
    @moduledoc "Drops the repository's successful reply before any commit events can land."
    defdelegate tree(repo), to: Local
    defdelegate history(repo, path, limit), to: Local

    def write(repo, changes, message, by) do
      {:ok, _} = Local.write(repo, changes, message, by)

      {:error, Error.new(:sima_qian_repos_conflict, :sima_qian_test_lost_index_reply)}
    end
  end

  @old "tasks/ui/change.md"
  @new "tasks/oneiroi/change.md"

  setup do
    household()
  end

  defp household do
    configure(%{{:sunna, :task_move_wait_ms} => 0})
    witness = Fixtures.account!()
    h = witness.id
    actor = Actor.new(:witness, h)
    {:ok, _} = Seshat.household_propose_contract(actor, "We share this house.", "founding")
    lily = Fixtures.resident!(witness)
    Fixtures.agreed!(lily.id, h)
    name = "rook-#{System.unique_integer([:positive])}"
    {:ok, _} = Seshat.household_name(actor, name)

    for slug <- ["ui", "oneiroi"] do
      :ok = Sunna.queue_open_project(h, %{slug: slug, name: slug}, actor)
    end

    ctx = %{h: h, actor: actor, repo: {:household, h}, house: name, resident: lily.id}
    {:ok, n} = open(ctx)
    on_exit(fn -> File.rm_rf!(SimaQian.Household.dir(h)) end)
    Map.put(ctx, :n, n)
  end

  defp open(c, slug \\ "change") do
    Fixtures.queue_open_task(
      c.h,
      %{
        project: "ui",
        slug: slug,
        title: "Change",
        outcome: "built",
        layers: [[%{type: "draft", assignee: "resident:#{c.resident}"}]]
      },
      c.actor
    )
  end

  defp start(c, project \\ "oneiroi") do
    assert {:ok, %{unfinished_move: %{id: id, phase: "index"}}} =
             Sunna.move_task_project(c.h, c.n, project, "Move this", c.actor)

    assert [%{id: ^id} = move] = Sunna.unfinished_task_moves(c.h)
    move
  end

  defp finish(c, move) do
    assert :ok = ProjectMoveWorker.run(%{"household_id" => c.h, "move_id" => move.id})
    assert [] = Sunna.unfinished_task_moves(c.h)
  end

  defp cite(c, path), do: "house/#{c.house}:doc/#{path}"

  defp post(c, path) do
    target = cite(c, path)

    {:ok, _} =
      Seshat.household_post(c.actor, %{
        "title" => "Index #{System.unique_integer([:positive])}",
        "content" => "Read #{target} please."
      })

    {:ok, commit} = SimaQian.repo_head(c.repo)

    [row] =
      Scope.platform(fn -> Tables.house_scope_references(PathHistory.key(c.repo)) end)
      |> Enum.filter(&(&1.target == target and &1.commit == commit))

    row
  end

  defp follow(c, row) do
    assert {:ok, result} = Seshat.follow(c.actor, row.target, from: {c.repo, row.from_path})
    result
  end

  defp history(c, m) do
    assert [
             %{event: "written"},
             %{event: "moved_out", path: @old, commit: sha, at: date},
             %{event: "moved_in", path: @new, commit: sha, at: date}
           ] = PathHistory.house_history(c.repo, m.lineage)

    assert {:ok, [%{commit: ^sha, at: instant}]} = SimaQian.repo_history(c.repo, @new, 10)
    {:ok, at, _} = DateTime.from_iso8601(instant)
    assert DateTime.compare(date, at) == :eq
  end

  test "20 one commit changes both ends of one lineage", c do
    m = start(c)
    finish(c, m)
    history(c, m)
    assert {:ok, files} = SimaQian.repo_snapshot(c.repo)
    refute files[@old]
    assert SimaQian.repo_at(c.repo, files, @new) =~ "project: oneiroi"
    assert SimaQian.repo_at(c.repo, files, @new) =~ "moved from project ui to oneiroi"
  end

  test "21 the post follows, the pinned read keeps its bytes", c do
    {:ok, sha} = Seshat.household_queue_index(c.h, c.n)
    row = post(c, @old)
    finish(c, start(c))
    assert %{opens: %{path: @new}, notices: [%{words: "followed from " <> @old}]} = follow(c, row)

    assert {:ok, %{content: bytes}} =
             Seshat.follow(c.actor, cite(c, @old) <> "@" <> sha, pinned: true)

    assert bytes =~ "project: ui"
  end

  test "22 the same lineage returns to its first path", c do
    {:ok, _} = Seshat.household_queue_index(c.h, c.n)
    first = post(c, @old)
    finish(c, start(c))
    second = post(c, @new)
    finish(c, start(c, "ui"))
    third = post(c, @old)

    for row <- [first, second, third] do
      assert row.binding == first.binding
      assert follow(c, row).opens.path == @old
    end

    assert length(PathHistory.house_intervals(c.repo, @old)) == 2
  end

  test "23 reuse gives a new post a new lineage and prevents returning", c do
    {:ok, sha} = Seshat.household_queue_index(c.h, c.n)
    first = post(c, @old)
    finish(c, start(c))
    {:ok, n} = open(c)
    {:ok, _} = Seshat.household_queue_index(c.h, n)
    second = post(c, @old)
    refute first.binding == second.binding
    assert follow(c, first).opens.path == @new
    assert follow(c, second).opens.path == @old
    pinned = cite(c, @old) <> "@" <> sha
    assert {:ok, %{opens: %{path: @new}}} = Seshat.follow(c.actor, pinned, [])

    assert {:ok, %{opens: %{path: @old}, content: bytes}} =
             Seshat.follow(c.actor, pinned, pinned: true)

    assert bytes =~ "task: #{c.n}"
    assert {:error, error} = Sunna.move_task_project(c.h, c.n, "ui", nil, c.actor)
    assert error.details[:named] =~ "##{n}"
  end

  defp custom(c, n, path) do
    Scope.platform(fn ->
      Repo.update_all(
        from(t in Sunna.Store.Queue.Task, where: t.household_id == ^c.h and t.number == ^n),
        set: [index_doc: path]
      )
    end)
  end

  test "24 a custom index reserves its path before and after rendering", c do
    {:ok, n} = open(c, "other")
    custom(c, n, @new)

    for rendered <- [false, true] do
      if rendered, do: Seshat.household_queue_index(c.h, n)
      before = SimaQian.repo_snapshot(c.repo)
      assert {:error, error} = Sunna.move_task_project(c.h, c.n, "oneiroi", nil, c.actor)
      assert error.details[:named] =~ "##{n}"
      assert SimaQian.repo_snapshot(c.repo) == before
    end
  end

  test "25 a custom path changes words without an unfinished move", c do
    path = "tasks/ui/special.md"
    custom(c, c.n, path)

    assert {:ok, %{unfinished_move: nil}} =
             Sunna.move_task_project(c.h, c.n, "oneiroi", nil, c.actor)

    {:ok, _} = Seshat.household_queue_index(c.h, c.n)
    assert {:ok, %{content: words}} = Seshat.household_read(c.actor, path)
    assert words =~ "project: oneiroi"
  end

  test "26 an unrecorded index gains its lineage from history before moving", c do
    {:ok, sha} = Seshat.household_queue_index(c.h, c.n)

    Scope.platform(fn ->
      Repo.delete_all(
        from(r in Store.HousePathHistory, where: r.scope_id == ^c.h and r.path == @old)
      )
    end)

    row = post(c, @old)

    configure(%{{:sima_qian, :repos_client} => NoHistory})
    assert {:error, repair} = Sunna.move_task_project(c.h, c.n, "oneiroi", nil, c.actor)
    assert repair.details[:named] =~ "identity rebuild"
    assert Sunna.queue_task(c.h, c.n).task.project == "ui"
    configure(%{{:sima_qian, :repos_client} => SimaQian.Repos.Local})
    m = start(c)
    assert [%{commit: ^sha}] = PathHistory.house_rows(c.repo, @old)
    finish(c, m)
    assert follow(c, row).opens.path == @new
  end

  test "27 moving before the first render readies the old index once", c do
    assert PathHistory.house_rows(c.repo, @old) == []
    m = start(c)
    assert PathHistory.house_lineage(c.repo, @old) == m.lineage
    finish(c, m)
    history(c, m)
  end

  test "28 rebuilding after the move keeps the lineage and its bindings", c do
    {:ok, _} = Seshat.household_queue_index(c.h, c.n)
    row = post(c, @old)
    m = start(c)
    finish(c, m)
    before = bindings(c, [row])

    Scope.platform(fn ->
      Repo.delete_all(
        from(r in Store.HousePathHistory, where: r.scope_id == ^c.h and r.lineage == ^m.lineage)
      )
    end)

    assert {:ok, _} = IdentityRebuild.run_house(c.repo, rebind: true)
    assert before == bindings(c, [row])
    history(c, m)
    assert follow(c, row).opens.path == @new
    assert PathHistory.house_lineage(c.repo, @new) == row.binding
  end

  test "an unreadable repository keeps the move unfinished and names both paths", c do
    m = start(c)
    configure(%{{:sima_qian, :repos_client} => NoHistory})
    assert Seshat.task_move_phase(c.h, m) == "unknown"

    for path <- [@old, @new] do
      assert {:unresolved, %{reason: :index_moving, words: words}} =
               Seshat.follow(c.actor, cite(c, path), [])

      assert words =~ @old
      assert words =~ @new
    end
  end

  test "29 a refused commit leaves the old path readable and reserved", c do
    m = start(c)
    configure(%{{:sima_qian, :repos_client} => RefusedWrite})
    assert {:error, _} = ProjectMoveWorker.run(%{"household_id" => c.h, "move_id" => m.id})
    configure(%{{:sima_qian, :repos_client} => SimaQian.Repos.Local})
    assert Seshat.task_move_phase(c.h, m) == "index"
    assert Sunna.queue_task(c.h, c.n).task.project == "oneiroi"

    for path <- [@old, @new] do
      assert {:ok, %{opens: %{path: @old}, notices: [%{reason: :index_moving}]}} =
               Seshat.follow(c.actor, cite(c, path), [])
    end

    assert {:error, _} = open(c)
    finish(c, m)
    history(c, m)

    assert 1 ==
             Enum.count(
               Sunna.queue_task(c.h, c.n).history,
               &String.contains?(&1.what, "moved from project")
             )
  end

  # Kill the real worker between two committed operations. Only the
  # calling worker receives the stop signal, after the export returned.
  defp interrupt(c, m, steps) do
    parent = self()
    key = make_ref()

    task =
      Task.async(fn ->
        receive do
          :begin -> ProjectMoveWorker.run(%{"household_id" => c.h, "move_id" => m.id})
        end
      end)

    pid = task.pid

    :ok =
      :telemetry.attach(
        key,
        [:oneiroi, :seshat, :advance_task_move, :stop],
        &__MODULE__.after_advance/4,
        {parent, pid}
      )

    try do
      send(pid, :begin)

      for step <- 1..steps do
        assert_receive {:advanced, ^pid}, 15_000
        if step < steps, do: send(pid, :next)
      end
    after
      Task.shutdown(task, :brutal_kill)
      :telemetry.detach(key)
    end
  end

  def after_advance(_, _, _, {parent, pid}) when pid == self() do
    send(parent, {:advanced, pid})

    receive do
      :next -> :ok
    end
  end

  def after_advance(_, _, _, _), do: :ok

  defp bindings(c, rows) do
    Scope.platform(fn ->
      for row <- rows do
        [actual] = Tables.house_references(PathHistory.key(c.repo), row.from_path)
        Map.take(actual, [:binding, :identity, :moment, :target, :ordinal, :commit])
      end
    end)
  end

  # The two houses have distinct ids, timestamps and commits. Compare
  # roles within each history after checking its actual commit instants.
  defp normalized(c, move, post) do
    history(c, move)
    [binding] = bindings(c, [post])
    assert binding.identity == move.lineage
    assert binding.binding == move.lineage
    assert binding.moment == "commit:" <> post.commit
    rows = PathHistory.house_history(c.repo, move.lineage)

    {Enum.map(rows, &Map.take(&1, [:event, :path, :other_path, :author])), binding.ordinal,
     follow(c, post).opens.path}
  end

  test "30 death after the commit resumes from that commit and records it once", c do
    {:ok, _} = Seshat.household_queue_index(c.h, c.n)
    row = post(c, @old)
    m = start(c)
    interrupt(c, m, 1)
    assert Seshat.task_move_phase(c.h, m) == "record"
    assert PathHistory.house_lineage(c.repo, @old) == m.lineage

    assert {:ok, %{opens: %{path: @new}, notices: [%{reason: :index_moving}]}} =
             Seshat.follow(c.actor, cite(c, @old), [])

    assert follow(c, row).opens.path == @new
    assert {:ok, old_cite} = Seshat.house_citation(cite(c, @old))
    assert {:ok, %{path: @new}} = Seshat.household_read_cited(c.actor, old_cite)
    head = SimaQian.repo_head(c.repo)
    finish(c, m)
    assert SimaQian.repo_head(c.repo) == head
    assert follow(c, row).opens.path == @new

    clean = household()
    {:ok, _} = Seshat.household_queue_index(clean.h, clean.n)
    before = post(clean, @old)
    clean_move = start(clean)
    finish(clean, clean_move)
    assert normalized(c, m, row) == normalized(clean, clean_move, before)
  end

  test "a lost reply from git also repairs the house read model", c do
    m = start(c)
    w = Workspace.house(c.h)
    :ok = Workspace.ModelImport.import_space(w)
    assert eventually(fn -> Workspace.imported?(w) end)
    configure(%{{:sima_qian, :repos_client} => LostReply})
    assert {:error, %{site: :sima_qian_test_lost_index_reply}} = Seshat.advance_task_move(c.h, m)
    configure(%{{:sima_qian, :repos_client} => SimaQian.Repos.Local})
    assert Seshat.task_move_phase(c.h, m) == "record"
    assert {:ok, %{opens: %{path: @new}}} = Seshat.follow(c.actor, cite(c, @old), [])
    finish(c, m)
    assert eventually(fn -> is_binary(Workspace.projected_file(w, @new)) end)
    assert {:ok, %{content: words}} = Seshat.household_read(c.actor, @new)
    assert words =~ "project: oneiroi"
    assert {:error, _} = Seshat.household_read(c.actor, @old)
    history(c, m)
  end

  test "31 death after the record leaves only completion", c do
    m = start(c)
    interrupt(c, m, 2)
    assert Seshat.task_move_phase(c.h, m) == "finish"
    task = Sunna.queue_task(c.h, c.n).task
    assert task.index_doc == @old
    assert Sunna.task_move_view(c.h, task).index_doc == @new

    assert {:ok, %{opens: %{path: @new}, notices: [%{reason: :followed_from}]}} =
             Seshat.follow(c.actor, cite(c, @old), [])

    before = PathHistory.house_history(c.repo, m.lineage)
    finish(c, m)
    assert before == PathHistory.house_history(c.repo, m.lineage)
    history(c, m)
  end

  test "34 a render already waiting for the repository lock cannot restore the old path", c do
    {:ok, _} = Seshat.household_queue_index(c.h, c.n)

    {task, m} =
      Workspace.under_lock(Workspace.house(c.h), fn _ ->
        task = Task.async(fn -> Seshat.household_queue_index(c.h, c.n) end)

        assert eventually(fn ->
                 {:current_stacktrace, frames} = Process.info(task.pid, :current_stacktrace)
                 Enum.any?(frames, &match?({:global, _, _, _}, &1))
               end)

        m = start(c)
        :ok = Seshat.advance_task_move(c.h, m)
        {task, m}
      end)

    assert {:ok, :nothing} = Task.await(task)
    assert {:ok, files} = SimaQian.repo_snapshot(c.repo)
    refute files[@old]
    finish(c, m)
    history(c, m)
  end

  test "35 both spellings written before recording survive reuse and rebuild", c do
    m = start(c)
    interrupt(c, m, 1)
    rows = for path <- [@old, @new], do: post(c, path)

    for row <- rows do
      assert row.binding == m.lineage
      assert follow(c, row).opens.path == @new
    end

    finish(c, m)
    {:ok, n} = open(c)
    {:ok, _} = Seshat.household_queue_index(c.h, n)
    before = bindings(c, rows)

    for opts <- [[], [rebind: true]] do
      assert {:ok, _} = IdentityRebuild.run_house(c.repo, opts)
      assert bindings(c, rows) == before
      for row <- rows, do: assert(follow(c, row).opens.path == @new)
    end
  end

  test "an outsider learns nothing about either path in any phase", c do
    outsider = Actor.new(:witness, Fixtures.account!().id)
    m = start(c)

    for phase <- ["index", "record", "finish"] do
      assert Seshat.task_move_phase(c.h, m) == phase
      assert {:ok, old_cite} = Seshat.house_citation(cite(c, @old))
      assert {:error, error} = Seshat.household_read_cited(outsider, old_cite)
      refute inspect(error) =~ @new
      absent = Seshat.follow(outsider, cite(c, "tasks/ui/never.md"), [])
      assert {:unresolved, _} = absent
      for path <- [@old, @new], do: assert(Seshat.follow(outsider, cite(c, path), []) == absent)
      :ok = Seshat.advance_task_move(c.h, m)
    end
  end
end

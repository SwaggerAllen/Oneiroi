defmodule Oneiroi.Seshat.HouseTurnsGateModelTest do
  @moduledoc """
  The turns, the sheet's issue, the gate and the change sets of an
  imported house (seshat#162, #154): the members' writes read off the
  read model's rows, no file read whole, and a change set's items read
  from the rows by their blob, Gitea asked only for a blob the rows do
  not hold. Each answers as the repository's files did, with no
  repository call, in a bounded number of statements.
  """
  # The blob cache is one table for the node, emptied here so a blob the
  # rows did not answer is seen as a repository call.
  # the node's blob cache is emptied
  use Oneiroi.DataCase, async: false

  import Ecto.Query, only: [from: 2]
  import Oneiroi.StatementBudget, only: [count_statements: 1, statements: 1]

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Repo
  alias Oneiroi.SandboxCallers
  alias Oneiroi.Scope
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Household.Changes
  alias Oneiroi.Seshat.Household.Files
  alias Oneiroi.Seshat.Household.Gate
  alias Oneiroi.Seshat.Household.Model
  alias Oneiroi.Seshat.Household.ModelImport
  alias Oneiroi.Seshat.Household.SheetTurns
  alias Oneiroi.Seshat.Household.Writes
  alias Oneiroi.Seshat.Store.HouseSpace
  alias Oneiroi.Seshat.Workspace
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Repos.Cache

  @platform %{name: "Oneiroi", email: "oneiroi@records.invalid"}
  @doc_path "human/andrew/plan.md"

  defmodule Counted do
    @moduledoc "The local repositories, each call told to the test that made it, as a fake Gitea counts them."
    alias Oneiroi.SimaQian.Repos.Adapter
    alias Oneiroi.SimaQian.Repos.Local

    @behaviour Adapter

    for {name, arity} <- Adapter.behaviour_info(:callbacks) do
      args = Macro.generate_arguments(arity, __MODULE__)

      @impl true
      def unquote(name)(unquote_splicing(args)) do
        send(List.last(Process.get(:"$callers", [self()])), {:repos_call, unquote(name)})
        Local.unquote(name)(unquote_splicing(args))
      end
    end
  end

  setup do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)
    {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding")
    slug = "wren-#{System.unique_integer([:positive])}"
    {:ok, id} = AgathosDaimon.create("Wren", slug, witness.id, andrew)
    Fixtures.agreed!(id, witness.id)
    :ok = Gaia.name_witness(witness.id, "Andrew", andrew)
    {:ok, dir} = SimaQian.repository_dir(id)
    household = Gaia.household_of(andrew)

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      File.rm_rf!(SimaQian.Backup.dir(id))
      File.rm_rf!(dir)
    end)

    ctx = %{
      andrew: andrew,
      wren: Actor.new(:resident, id),
      wren_id: id,
      household: household,
      w: Workspace.house(household, [], nil, %{}),
      repo: {:household, household}
    }

    seed(ctx)
    {:ok, ctx}
  end

  defp later, do: Clock.Fake.advance(3_600)

  defp step(fun), do: assert({:ok, _} = fun.())

  # Threads, replies, a vote's absence, a document posted and edited, a
  # thread on it, and a task's thread with a member's reply (Work's).
  defp seed(ctx) do
    step(fn ->
      Seshat.household_post(ctx.andrew, %{"title" => "The garden", "content" => "What grows."})
    end)

    [%{path: garden}] = Model.threads(ctx.w, :house)
    later()
    step(fn -> Seshat.household_reply(ctx.andrew, garden, %{"content" => "Moss."}) end)
    later()

    step(fn ->
      Seshat.household_post(ctx.andrew, %{
        "kind" => "human",
        "path" => @doc_path,
        "content" => "First draft."
      })
    end)

    later()
    step(fn -> Seshat.household_edit(ctx.andrew, @doc_path, %{"content" => "Second draft."}) end)
    later()

    step(fn ->
      Seshat.household_post(ctx.andrew, %{"doc" => @doc_path, "content" => "Thoughts?"})
    end)

    step(fn ->
      Files.locked(
        ctx.w,
        &Files.commit(
          &1,
          [
            {:create, "threads/task-1/trunk.md",
             "---\ntitle: Task 1\nby: Oneiroi\nby_kind: platform\nposted_at: 2026-12-13T10:00:00Z\nthread_kind: task\ntask: 1\n---\n\nThe task.\n"},
            {:create, "threads/task-1/replies/0001-andrew.md",
             "---\nby: Andrew\nby_id: #{ctx.andrew.id}\nat: 2026-12-13T11:00:00Z\nreply: 1\n---\n\nOn it.\n"}
          ],
          "A task",
          @platform
        )
      )
    end)
  end

  # The import as its job runs it, its events folded as the projection's
  # own process folds them once it reaches them.
  defp import!(ctx) do
    stream = "house-files-household-" <> ctx.household
    before = version(stream)
    assert :ok = ModelImport.import_space(ctx.w)
    now = version(stream)

    SandboxCallers.fold_inline(
      Oneiroi.Commanded,
      stream,
      now,
      now - before,
      %{SandboxCallers.key() => SandboxCallers.callers()},
      ["seshat_house_model"]
    )

    assert Model.imported?(ctx.w)
  end

  defp version(stream) do
    case Commanded.EventStore.stream_forward(Oneiroi.Commanded, stream) do
      {:error, :stream_not_found} -> 0
      events -> Enum.count(events)
    end
  end

  # Read the old way (from the repository) or the rows', by the space's
  # import mark.
  defp imported_at(ctx, at) do
    {kind, id} = Model.space(ctx.w)

    Scope.platform(fn ->
      Repo.update_all(
        from(s in HouseSpace, where: s.space_kind == ^kind and s.space_id == ^id),
        set: [imported_at: at]
      )
    end)
  end

  defp flush_calls(calls \\ []) do
    receive do
      {:repos_call, name} -> flush_calls([name | calls])
    after
      0 -> Enum.reverse(calls)
    end
  end

  # Cold, as after a deploy: what the rows do not answer is a call.
  defp cold do
    Cache.clear()
    flush_calls()
  end

  # A write as a comparison reads it: its instant to the second, whatever
  # precision it was read at; order aside.
  defp plain(writes),
    do:
      writes |> Enum.map(&Map.update!(&1, :at, fn at -> DateTime.to_unix(at) end)) |> Enum.sort()

  # The statements reading the house's rows, and whether one reads a
  # file's or a post's whole text.
  defp house_reads(qs), do: Enum.filter(qs, &(&1 =~ ~r/FROM "seshat_house_/))
  defp texts?(q), do: q =~ ~r/\."text"/

  # The figures: the writes, Work's writes, the sheet's issue, and the
  # turns as each member reads them (her quota used, "posted").
  defp figures(ctx) do
    cold()
    {:ok, view} = Files.view(ctx.w)

    figures = %{
      writes: plain(Writes.writes(view)),
      work_writes: plain(Writes.work_writes(view)),
      gate_writes: plain(Gate.writes(view)),
      issue: SheetTurns.issue(ctx.household),
      issue_at_view: SheetTurns.issue(ctx.household, view),
      turns_andrew: Seshat.household_turns(ctx.andrew),
      turns_wren: Seshat.household_turns(ctx.wren)
    }

    {figures, flush_calls()}
  end

  test "the turns, the sheet's issue and the quota answer as the repository's files did, with no repository call",
       ctx do
    import!(ctx)
    configure(%{{:sima_qian, :repos_client} => Counted})

    {from_rows, calls} = figures(ctx)
    assert calls == [], "the rows' figures called the repository: #{inspect(calls)}"

    imported_at(ctx, nil)
    {from_repository, calls} = figures(ctx)
    assert calls != [], "unimported, the figures read no repository"
    imported_at(ctx, Clock.now())

    assert from_rows == from_repository

    # The writes counted: the trunk, the reply, the document's posting
    # and its edit, the thread on it; Work's, the task's reply alone.
    assert length(from_rows.writes) == 5
    assert [%{kind: "reply", target: "threads/task-1"}] = from_rows.work_writes
    assert {:ok, %{you: %{quota: _}}} = from_rows.turns_andrew
    assert map_size(from_rows.issue.posted) == 1

    # The turns read the members' writes once, off the rows: two reads,
    # no file's text, however many posts there are. (Its view's own
    # reads, provisioning's, are the rest of the house's rows read.)
    {:ok, view} = Files.view(ctx.w)
    {_writes, qs} = statements(fn -> Writes.writes(view) end)
    assert length(qs) == 2 and Enum.filter(qs, &texts?/1) == [], inspect(qs)

    {{:ok, _}, qs} = statements(fn -> Seshat.household_turns(ctx.andrew) end)
    house = house_reads(qs)

    writes =
      Enum.filter(house, &(&1 =~ ~r/"posted_at", s0."edited_at"|"vote", s0."meta"->>'reply'/))

    assert length(writes) == 2, "turns read the writes #{length(writes) / 2} times"
    assert length(house) <= 5, "turns: #{length(house)} reads of the house's rows"

    # The whole read one transaction, the roster read once (seshat#166):
    # 19 measured, 145 while each read was its own.
    {{:ok, _}, total} = count_statements(fn -> Seshat.household_turns(ctx.andrew) end)
    assert total <= 20, "turns: #{total} statements"
  end

  test "the gate inside the lock reads the rows: no repository call, a bounded number of statements",
       ctx do
    import!(ctx)
    configure(%{{:sima_qian, :repos_client} => Counted})
    cold()

    {result, qs} =
      Files.locked(ctx.w, fn view ->
        cold()
        statements(fn -> Gate.gate(ctx.andrew, ctx.w, view, "threads/new", :post) end)
      end)

    assert result == :ok
    assert flush_calls() == []
    house = house_reads(qs)
    assert length(qs) <= 4, "the gate: #{length(qs)} statements"
    assert Enum.filter(house, &texts?/1) == [], "the gate read the files' texts"

    # A resident with no live turn is refused before the quota, with no
    # repository call either.
    refused =
      Files.locked(ctx.w, fn view ->
        Gate.gate(ctx.wren, ctx.w, view, "threads/new", :post, %{kind: "new_thread"})
      end)

    assert {:error, _} = refused
    assert flush_calls() == []
  end

  test "a change set's items read their text from the rows by blob, Gitea only for a blob the rows do not hold",
       ctx do
    {:ok, old_view} = Files.view(ctx.w)
    second_draft = Map.fetch!(old_view.files, @doc_path)

    later()
    step(fn -> Seshat.household_edit(ctx.andrew, @doc_path, %{"content" => "Third draft."}) end)

    import!(ctx)
    configure(%{{:sima_qian, :repos_client} => Counted})

    {:ok, view} = Files.view(ctx.w)
    items = Changes.items(view, ctx.household, ctx.wren_id)
    assert Enum.any?(items, &(&1["k"] == "doc"))
    assert Enum.any?(items, &(&1["k"] == "reply"))

    cold()
    rendered = Changes.render_items(view, items)
    assert flush_calls() == [], "rendering the set called the repository"
    assert rendered =~ "Third draft."
    assert rendered =~ "Moss."
    refute rendered =~ "not found at its revision"

    # The same set rendered the old way: the same text.
    imported_at(ctx, nil)
    {:ok, repo_view} = Files.view(ctx.w)
    cold()
    assert Changes.render_items(repo_view, items) == rendered
    assert flush_calls() != []
    imported_at(ctx, Clock.now())

    # A revision the rows no longer hold (the document's second draft):
    # one blob read from the repository.
    {:ok, view} = Files.view(ctx.w)
    old = [%{"k" => "doc", "p" => @doc_path, "s" => second_draft, "x" => "Plan", "b" => "Andrew"}]
    cold()
    assert Changes.render_items(view, old) =~ "Second draft."
    assert flush_calls() == [:blob]

    # The rows' render takes a few statements, not one an item.
    cold()

    {:ok, view} = Files.view(ctx.w)
    {_text, qs} = statements(fn -> Changes.render_items(view, items) end)
    assert length(qs) == 1, "render: #{length(qs)} statements"
  end
end

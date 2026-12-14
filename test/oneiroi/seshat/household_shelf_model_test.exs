defmodule Oneiroi.Seshat.HouseholdShelfModelTest do
  @moduledoc """
  The shelf and the files list from the house's read model (seshat#162):
  once a house is imported they answer from its rows (`Model.threads`,
  `Model.documents`), a few statements however many threads and
  documents it holds, never a file parsed and never a Gitea read; before,
  from the repository as they did. The same answers either way, a page
  at a time, and a witness reading `own` sees only what its posters allow
  (seshat#64).
  """
  use Oneiroi.DataCase, async: true

  import Oneiroi.StatementBudget

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.SandboxCallers
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Household.Core
  alias Oneiroi.Seshat.Household.Model
  alias Oneiroi.Seshat.Household.ModelImport
  alias Oneiroi.SimaQian.Repos

  @threads 40
  @replies 3
  @documents 20
  @platform %{name: "Oneiroi", email: "o@records.invalid"}

  defmodule Counted do
    @moduledoc "The local repositories, each call told to the test that made it."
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
    account = Fixtures.account!()
    witness = Actor.new(:witness, account.id)
    {:ok, _} = Seshat.household_propose_contract(witness, "We share this house.", "founding")
    resident = Fixtures.resident!(account)
    Fixtures.agreed!(resident.id, account.id)
    {:ok, w} = Core.workspace(witness)
    on_exit(fn -> File.rm_rf!(Repos.Local.dir(w.repo)) end)
    {:ok, _view} = Core.read_view(w)
    seed(w.repo, resident.id)
    {:ok, witness: witness, w: w, resident: resident.id}
  end

  # Threads by her, one a stranger's with her reply in it and one a
  # stranger's alone; a task's thread (Work's, never the shelf's); her
  # documents and a stranger's.
  defp seed(repo, her) do
    at = ~U[2026-12-01 00:00:00Z]

    threads =
      for t <- 1..@threads,
          id = "2026-12-01-thread-#{String.pad_leading("#{t}", 2, "0")}",
          change <- thread(id, t, at, her),
          do: change

    task =
      [
        {:create, "threads/2026-12-02-task-1/trunk.md",
         page(%{
           "title" => "Task one",
           "by" => "Lily",
           "by_id" => her,
           "posted_at" => iso(at),
           "thread_kind" => "task",
           "task" => "1"
         })}
      ]

    docs =
      for d <- 1..@documents,
          do:
            {:create, "design/doc-#{String.pad_leading("#{d}", 2, "0")}.md",
             page(%{
               "title" => "Doc #{d}",
               "by" => "Lily",
               "by_id" => if(d == 3, do: "stranger", else: her),
               "posted_at" => iso(DateTime.add(at, d))
             })}

    {:ok, _} = Repos.write(repo, threads ++ task ++ docs, "seed", @platform)
  end

  # Thread 2 is a stranger's with her reply; thread 4 a stranger's alone.
  defp thread(id, t, at, her) do
    trunk_by = if t in [2, 4], do: "stranger", else: her
    reply_by = fn r -> if t == 4 or (t == 2 and r != @replies), do: "stranger", else: her end

    [
      {:create, "threads/#{id}/trunk.md",
       page(%{
         "title" => "Thread #{t}",
         "by" => "Lily",
         "by_id" => trunk_by,
         "posted_at" => iso(at)
       })}
      | for(
          r <- 1..@replies,
          do:
            {:create, "threads/#{id}/replies/#{String.pad_leading("#{r}", 4, "0")}-lily.md",
             page(%{
               "reply" => "#{r}",
               "by" => "Lily",
               "by_id" => reply_by.(r),
               # Some threads share their last instant, so the order's
               # tie on the path is read too.
               "at" => iso(DateTime.add(at, div(t, 2) * 100 + r))
             })}
        )
    ]
  end

  defp iso(at), do: DateTime.to_iso8601(at)

  defp page(meta),
    do:
      "---\n" <>
        Enum.map_join(meta, "\n", fn {k, v} -> "#{k}: #{v}" end) <> "\n---\n\nSome words.\n"

  # The import as its job runs it, its events folded as the projection's
  # process folds them (under an async test nothing else does).
  defp import!(w) do
    {kind, id} = Model.space(w)
    stream = "house-files-#{kind}-#{id}"
    before = version(stream)
    assert :ok = ModelImport.import_space(w)
    now = version(stream)

    SandboxCallers.fold_inline(
      Oneiroi.Commanded,
      stream,
      now,
      now - before,
      %{SandboxCallers.key() => SandboxCallers.callers()},
      ["seshat_house_model"]
    )

    assert Model.imported?(w)
  end

  defp version(stream) do
    case Commanded.EventStore.stream_forward(Oneiroi.Commanded, stream) do
      {:error, :stream_not_found} -> 0
      events -> Enum.count(events)
    end
  end

  defp flush_calls(calls \\ []) do
    receive do
      {:repos_call, name} -> flush_calls([name | calls])
    after
      0 -> Enum.reverse(calls)
    end
  end

  # Every page of the shelf, and the files list.
  defp reads(witness) do
    {:ok, first} = Seshat.household_shelf(witness, 0)
    {:ok, second} = Seshat.household_shelf(witness, first.next)
    {:ok, files} = Seshat.household_files(witness)
    %{first: first, second: second, files: files}
  end

  test "the shelf and the files list answer from the rows as from the repository", ctx do
    before = reads(ctx.witness)

    # Paged: the house's threads last updated first, then the documents.
    assert before.first.total == @threads + @documents
    assert before.first.next == 50
    assert length(before.first.threads) == @threads
    assert before.second.from == 50
    assert before.second.next == nil
    assert length(before.second.documents) == @threads + @documents - 50
    refute Enum.any?(before.first.threads, &(&1.path =~ "task"))

    assert Enum.take(Enum.map(before.first.threads, & &1.path), 3) == [
             "threads/2026-12-01-thread-40",
             "threads/2026-12-01-thread-39",
             "threads/2026-12-01-thread-38"
           ]

    # The files list: the task's thread among them, as before.
    assert Enum.any?(before.files.documents, &(&1.path == "threads/2026-12-02-task-1"))

    import!(ctx.w)
    configure(%{{:sima_qian, :repos_client} => Counted})
    flush_calls()

    assert reads(ctx.witness) == before
    assert flush_calls() == [], "the repository read once imported"
  end

  test "an imported shelf and files list are a few statements, however large the house", ctx do
    import!(ctx.w)
    shelf = fn -> Seshat.household_shelf(ctx.witness, 0) end
    files = fn -> Seshat.household_files(ctx.witness) end
    counts = fn -> {elem(count_statements(shelf), 1), elem(count_statements(files), 1)} end
    {shelf_count, files_count} = counts.()

    # Read file by file from the rows they were 95 and 91 here (about 120
    # from Gitea cold), and 91 and 68 while a read still provisioned, then
    # 68 and 45 with every read in its own scope; one transaction a
    # request, its roster read once, 12 and 12 (seshat#166).
    assert shelf_count <= 13, "shelf: #{shelf_count} statements"
    assert files_count <= 13, "files: #{files_count} statements"

    # The house's rows asked once a table, and no text read: a read never
    # renders the contract (seshat#165). Whether it is imported, its
    # threads and its documents; never the whole house's path map
    # (seshat#166).
    {_, read} = statements(shelf)
    house = Enum.filter(read, &(&1 =~ ~r/FROM "seshat_house_/))
    assert length(house) == 3, Enum.join(house, "\n")
    refute Enum.any?(house, &(&1 =~ ~s("blob_sha")))
    refute Enum.any?(house, &(&1 =~ ~s("text")))

    # A larger house, the same count.
    for t <- 1..3 do
      {:ok, _} =
        Seshat.household_post(ctx.witness, %{"title" => "More #{t}", "content" => "Words."})
    end

    assert counts.() == {shelf_count, files_count}
  end

  # One transaction for the whole read, each scope set once (apsu#69):
  # the witness's household under its account, then the roster, the
  # space, the ballots, the threads and the documents under the platform.
  test "an imported shelf is twelve statements in all, however many threads", ctx do
    import!(ctx.w)
    shelf = fn -> Seshat.household_shelf(ctx.witness, 0) end
    {{:ok, _}, count} = count_statements(shelf)
    assert count <= 12, "shelf: #{count} statements"

    {_, read} = statements(shelf)
    # Besides its eight reads: begin, commit, and the two scopes set.
    assert length(read) == count - 4, inspect(read)

    for t <- 1..5 do
      {:ok, _} =
        Seshat.household_post(ctx.witness, %{"title" => "Also #{t}", "content" => "Words."})
    end

    {{:ok, more}, ^count} = count_statements(shelf)
    assert more.total == @threads + @documents + 5
  end

  describe "a witness reading own (seshat#64)" do
    setup do
      configure(%{{:seshat, :household_witness_reads} => :own})
      :ok
    end

    test "sees the threads and documents its resident posted in, and no other", ctx do
      before = reads(ctx.witness)
      shelf = before.first.threads ++ before.second.threads
      paths = Enum.map(shelf, & &1.path)

      # Thread 2 a stranger's, her reply in it; thread 4 hers in nothing.
      assert "threads/2026-12-01-thread-02" in paths
      refute "threads/2026-12-01-thread-04" in paths
      assert before.first.total == @threads - 1 + @documents - 1

      documents = Enum.map(before.first.documents ++ before.second.documents, & &1.path)
      refute "design/doc-03.md" in documents

      files = Enum.map(before.files.documents, & &1.path)
      refute "threads/2026-12-01-thread-04" in files
      refute "design/doc-03.md" in files
      assert "threads/2026-12-01-thread-02" in files

      import!(ctx.w)
      assert reads(ctx.witness) == before
    end

    # Who the witness reads for, resolved once a request, not once a row.
    test "reads in a few statements however many threads", ctx do
      import!(ctx.w)

      reads = [
        shelf: fn -> Seshat.household_shelf(ctx.witness, 0) end,
        files: fn -> Seshat.household_files(ctx.witness) end,
        search: fn -> Seshat.household_search(ctx.witness, "words", "everything") end,
        work: fn -> Seshat.household_work_threads(ctx.witness) end
      ]

      counts = fn -> for {name, read} <- reads, do: {name, elem(count_statements(read), 1)} end
      # Work's first read takes the witness's first look (its baseline).
      _first = counts.()
      was = counts.()

      # Asked once a row they were 328, 309 and 318 here, four statements
      # more with every thread; once a request, 68, 45 and 58; in one
      # transaction, 15, 15, 17 and 16 (seshat#166).
      assert was[:shelf] <= 16 and was[:files] <= 16 and was[:search] <= 18 and
               was[:work] <= 17,
             inspect(was)

      for t <- 1..5 do
        {:ok, _} =
          Seshat.household_post(ctx.witness, %{"title" => "More #{t}", "content" => "Words."})
      end

      assert counts.() == was
    end
  end
end

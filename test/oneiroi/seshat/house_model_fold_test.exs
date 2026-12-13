defmodule Oneiroi.Seshat.HouseModelFoldTest do
  @moduledoc """
  The house's read model's folds and its one-time import (seshat#162,
  #163). A script of real writes (posts, replies, a document, its edit, a
  document post, a react, a contract signature, the sheet's render, a
  promotion, a task's thread and a removal) is recorded commit by commit
  as the write side records it, one event per file and one closing the
  commit, and folded; the same repository then imported whole into the
  emptied space folds to the same rows and the same reads, which are the
  repository's files. The write side's command is not in this slice:
  its events are built here and folded through the projection, and the
  import's dispatch is a recorder of the same shape (task #162, C2).
  """
  use Oneiroi.DataCase, async: true
  use Oban.Testing, repo: Oneiroi.Repo

  import Ecto.Query, only: [from: 2]
  import ExUnit.CaptureLog

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Events
  alias Oneiroi.Seshat.Household.Model
  alias Oneiroi.Seshat.Household.ModelImport
  alias Oneiroi.Seshat.Household.ModelImportWorker
  alias Oneiroi.Seshat.Household.SheetTurns
  alias Oneiroi.Seshat.Projectors.HouseModel
  alias Oneiroi.Seshat.Store.HouseCommit
  alias Oneiroi.Seshat.Store.HouseFile
  alias Oneiroi.Seshat.Store.HousePost
  alias Oneiroi.Seshat.Store.HouseReactsRev
  alias Oneiroi.Seshat.Store.HouseSpace
  alias Oneiroi.Seshat.Store.HouseThread
  alias Oneiroi.Seshat.Workspace
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Repos

  @platform %{name: "Oneiroi", email: "oneiroi@records.invalid"}
  @tables [HousePost, HouseFile, HouseThread, HouseReactsRev, HouseCommit, HouseSpace]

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

    # The events' log, as the projection is handed it: its own handler
    # name, so this test's folds are counted apart from every other's.
    log = :counters.new(2, [])

    {:ok,
     andrew: andrew,
     wren: Actor.new(:resident, id),
     wren_id: id,
     slug: slug,
     household: household,
     w: Workspace.house(household, [], nil, %{}),
     repo: {:household, household},
     log: log,
     handler: "seshat_house_model_test_#{System.unique_integer([:positive])}"}
  end

  # ---- the events, as the write side records them ----

  defp fold(ctx, event) do
    :counters.add(ctx.log, 1, 1)

    assert :ok =
             HouseModel.handle(event, %{
               handler_name: ctx.handler,
               event_number: :counters.get(ctx.log, 1),
               stream_id: "house-files-household-" <> ctx.household
             })
  end

  defp next_seq(ctx) do
    :counters.add(ctx.log, 2, 1)
    :counters.get(ctx.log, 2)
  end

  defp base(ctx, seq, sha),
    do: [
      actor: Actor.platform(),
      at: Clock.now(),
      id: "household-" <> ctx.household,
      space_kind: "household",
      space_id: ctx.household,
      seq: seq,
      sha: sha
    ]

  defp snapshot(ctx) do
    {:ok, files} = Repos.snapshot(ctx.repo)
    files
  end

  defp head(ctx) do
    {:ok, head} = Repos.head(ctx.repo)
    head
  end

  # One step of the script: what it changed in the repository recorded as
  # one commit's events (`RecordHouseCommit`'s), and folded.
  defp step(ctx, fun) do
    before = snapshot(ctx)
    assert {:ok, _} = fun.()
    record_diff(ctx, before, snapshot(ctx))
  end

  defp record_diff(ctx, before, after_files) do
    written = for {path, sha} <- Enum.sort(after_files), before[path] != sha, do: {path, sha}

    removed =
      for path <- Enum.sort(Map.keys(before)), not Map.has_key?(after_files, path), do: path

    seq = next_seq(ctx)
    sha = head(ctx)
    b = base(ctx, seq, sha)

    for {path, blob} <- written do
      {:ok, text} = Repos.blob(ctx.repo, blob)
      fold(ctx, struct!(Events.HouseFileWritten, b ++ [path: path, blob_sha: blob, text: text]))
    end

    for path <- removed, do: fold(ctx, struct!(Events.HouseFileRemoved, b ++ [path: path]))

    paths = Enum.map(written, &elem(&1, 0)) ++ removed

    fold(
      ctx,
      struct!(Events.HouseCommitRecorded, b ++ [paths: paths, message: "a step"])
    )
  end

  # The import's dispatch, as `ImportHouse` records it: each file found,
  # then the close.
  defp recorder(ctx) do
    fn %Workspace{} = w, sha, files ->
      assert w.repo == ctx.repo
      seq = next_seq(ctx)
      b = base(ctx, seq, sha)

      for f <- files,
          do:
            fold(
              ctx,
              struct!(
                Events.HouseFileWritten,
                b ++ [path: f.path, blob_sha: f.blob_sha, text: f.text]
              )
            )

      fold(ctx, struct!(Events.HouseImported, b ++ [files: length(files)]))
      :ok
    end
  end

  defp never_called(_w, _sha, _files), do: flunk("the import recorded twice")

  # ---- the script ----

  defp later, do: Clock.Fake.advance(86_400)

  defp script(ctx) do
    step(ctx, fn ->
      Seshat.household_post(ctx.andrew, %{"title" => "The garden", "content" => "What grows."})
    end)

    {:ok, %{path: garden}} =
      Model.threads(ctx.w, :house) |> hd() |> then(&{:ok, &1})

    later()

    step(ctx, fn -> Seshat.household_reply(ctx.andrew, garden, %{"content" => "Moss."}) end)
    step(ctx, fn -> Seshat.household_reply(ctx.andrew, garden, %{"content" => "Fern."}) end)

    later()

    step(ctx, fn ->
      Seshat.household_post(ctx.andrew, %{
        "kind" => "human",
        "path" => "human/andrew/plan.md",
        "content" => "First draft."
      })
    end)

    later()

    step(ctx, fn ->
      Seshat.household_edit(ctx.andrew, "human/andrew/plan.md", %{"content" => "Second draft."})
    end)

    later()

    step(ctx, fn ->
      Seshat.household_post(ctx.andrew, %{
        "doc" => "human/andrew/plan.md",
        "content" => "Thoughts?"
      })
    end)

    step(ctx, fn -> Seshat.household_react(ctx.wren, garden, 1, "🌿") end)
    step(ctx, fn -> Seshat.household_react(ctx.wren, garden, "trunk", "🌱") end)
    step(ctx, fn -> Seshat.household_sign_contract(ctx.wren) end)
    step(ctx, fn -> SheetTurns.render(ctx.household) end)

    {:ok, _} =
      Seshat.write(
        ctx.wren_id,
        "design/note.md",
        "---\ntitle: A note\n---\n\nHer words.\n",
        ctx.wren
      )

    step(ctx, fn -> Seshat.household_promote(ctx.wren, "design/note.md", %{}) end)

    # A task's thread, a stray file and its removal, as one platform commit
    # and then another: the files the house's code writes besides the shelf.
    step(ctx, fn ->
      Repos.write(
        ctx.repo,
        [
          {:create, "threads/task-1/trunk.md",
           "---\ntitle: Task 1\nby: Oneiroi\nby_kind: platform\nposted_at: 2026-12-13T10:00:00Z\nthread_kind: task\ntask: 1\n---\n\nThe task.\n"},
          {:create, "threads/task-1/replies/0001-andrew.md",
           "---\nby: Andrew\nby_id: #{ctx.andrew.id}\nat: 2026-12-13T11:00:00Z\nreply: 1\n---\n\nOn it.\n"},
          {:create, "notes/stray.md", "a stray file\n"}
        ],
        "A task",
        @platform
      )
    end)

    step(ctx, fn ->
      Repos.write(ctx.repo, [{:delete, "notes/stray.md", :any}], "Tidy", @platform)
    end)

    garden
  end

  # ---- what the model answers ----

  defp reads(ctx) do
    w = ctx.w
    files = snapshot(ctx)
    threads = Model.threads(w, :all)
    documents = Model.documents(w)

    %{
      head: Model.head(w) |> then(fn {:ok, h} -> h && h.sha end),
      threads: threads,
      house: Model.threads(w, :house),
      work: Model.threads(w, :work),
      thread: Map.new(threads, &{&1.path, Model.thread(w, &1.path)}),
      reacts: Map.new(threads, &{&1.path, Model.reacts_text(w, &1.path, nil)}),
      documents: documents,
      discussed: Map.new(documents, &{&1.path, Model.discussed(w, &1.path)}),
      files: Map.new(files, fn {path, _} -> {path, Model.file(w, path)} end),
      writes: Model.writes(w),
      work_writes: Model.work_writes(w),
      search: Model.search_rows(w, "everything")
    }
  end

  # The rows, less what records when each was written.
  defp rows(ctx) do
    {kind, id} = Model.space(ctx.w)
    strip = &Map.drop(&1, [:__meta__, :seq, :last_commit])

    Scope.platform(fn ->
      for schema <- [HousePost, HouseFile, HouseThread], into: %{} do
        {schema,
         Repo.all(
           from(r in schema,
             where: r.space_kind == ^kind and r.space_id == ^id,
             order_by: r.path
           )
         )
         |> Enum.map(strip)}
      end
    end)
  end

  defp count(ctx, schema) do
    {kind, id} = Model.space(ctx.w)

    Scope.platform(fn ->
      Repo.aggregate(
        from(r in schema, where: r.space_kind == ^kind and r.space_id == ^id),
        :count
      )
    end)
  end

  defp remove_space(ctx),
    do:
      fold(
        ctx,
        struct!(Events.HouseSpaceRemoved,
          actor: Actor.platform(),
          at: Clock.now(),
          id: "household-" <> ctx.household,
          space_kind: "household",
          space_id: ctx.household
        )
      )

  # ---- the tests ----

  test "a space folded commit by commit reads as the repository, and as its import of the same files",
       ctx do
    garden = script(ctx)
    files = snapshot(ctx)

    folded = reads(ctx)
    folded_rows = rows(ctx)

    # The rows are the repository: every file at the head, its bytes.
    assert folded.head == head(ctx)

    assert folded.files ==
             Map.new(files, fn {p, sha} -> {p, elem(Repos.blob(ctx.repo, sha), 1)} end)

    refute Map.has_key?(folded.files, "notes/stray.md")
    assert Model.file(ctx.w, "notes/stray.md") == nil

    # The script's shape came through.
    assert [%{path: ^garden, replies: 2, last_reply_number: 2} | _] =
             Enum.filter(folded.house, &(&1.path == garden))

    assert [%{path: "threads/task-1", thread_kind: "task", task: 1}] = folded.work
    assert Enum.any?(folded.documents, &(&1.path == "human/andrew/plan.md"))
    assert Enum.any?(folded.documents, &(&1.path == "shared/#{ctx.slug}/design/note.md"))
    assert [%{thread_kind: "house"} | _] = folded.discussed["human/andrew/plan.md"]
    assert folded.reacts[garden] =~ "🌿"

    assert Enum.any?(
             folded.writes,
             &(&1.kind == "document" and &1.path == "human/andrew/plan.md")
           )

    assert [%{kind: "reply", by_id: by_id}] = folded.work_writes
    assert by_id == ctx.andrew.id

    assert {:ok, %{trunk: %{meta: %{"title" => "The garden"}}, replies: [_, _]}} =
             folded.thread[garden]

    # The space removed: every row goes.
    remove_space(ctx)
    for schema <- @tables, do: assert(count(ctx, schema) == 0)
    refute Model.imported?(ctx.w)

    # Imported whole into the emptied space: the same rows, the same reads.
    assert :ok = ModelImport.import_space(ctx.w, recorder(ctx))
    assert Model.imported?(ctx.w)
    assert reads(ctx) == folded
    assert rows(ctx) == folded_rows
  end

  test "an import's close removes what a lower commit wrote and the import did not; the commits before it are no longer the model's",
       ctx do
    step(ctx, fn ->
      Seshat.household_post(ctx.andrew, %{"title" => "Kept", "content" => "Stays."})
    end)

    [%{path: kept}] = Model.threads(ctx.w, :house)
    {:ok, %{sha: first, seq: 1}} = Model.head(ctx.w)
    assert {:ok, 1} = Model.commit_seq(ctx.w, first)

    # A thread and a document the model holds that the repository then
    # loses with no events (as before the deploy): the import is the truth.
    b = base(ctx, next_seq(ctx), String.duplicate("a", 40))

    fold(
      ctx,
      struct!(
        Events.HouseFileWritten,
        b ++
          [
            path: "threads/gone/trunk.md",
            blob_sha: "b1",
            text: "---\ntitle: Gone\nposted_at: 2026-12-13T10:00:00Z\n---\n\nGone.\n"
          ]
      )
    )

    fold(
      ctx,
      struct!(
        Events.HouseFileWritten,
        b ++ [path: "threads/gone/reacts.md", blob_sha: "b3", text: "- trunk 🌿\n"]
      )
    )

    fold(
      ctx,
      struct!(
        Events.HouseFileWritten,
        b ++ [path: "human/andrew/gone.md", blob_sha: "b2", text: "---\ntitle: Gone\n---\n\nx\n"]
      )
    )

    fold(ctx, struct!(Events.HouseCommitRecorded, b ++ [paths: [], message: "lost"]))

    assert Enum.map(Model.threads(ctx.w, :house), & &1.path) |> Enum.sort() ==
             Enum.sort([kept, "threads/gone"])

    assert :ok = ModelImport.import_space(ctx.w, recorder(ctx))

    assert Enum.map(Model.threads(ctx.w, :house), & &1.path) == [kept]
    assert Model.file(ctx.w, "human/andrew/gone.md") == nil
    assert Model.reacts_text(ctx.w, "threads/gone", 99) == nil
    assert {:ok, %{sha: sha, seq: 3}} = Model.head(ctx.w)
    assert sha == head(ctx)
    # The repository did not move: the import names the same head, at its
    # own seq; the lost commit is no longer the model's.
    assert sha == first
    assert {:ok, 3} = Model.commit_seq(ctx.w, sha)
    assert Model.commit_seq(ctx.w, String.duplicate("a", 40)) == :unknown

    # The write before the import is held at the import's seq; a write
    # after it folds on top.
    assert {:ok, %{trunk: _, replies: []}} = Model.thread(ctx.w, kept, at_seq: 3)
    later()
    step(ctx, fn -> Seshat.household_reply(ctx.andrew, kept, %{"content" => "After."}) end)
    assert {:ok, %{replies: [_]}} = Model.thread(ctx.w, kept)
    assert {:ok, %{replies: []}} = Model.thread(ctx.w, kept, at_seq: 3)
    assert {:ok, %{sha: _, seq: 4}} = Model.head(ctx.w)
    assert Model.imported?(ctx.w)
  end

  test "a removed file leaves its thread or row, and a removed reacts.md reads as none from then",
       ctx do
    step(ctx, fn ->
      Seshat.household_post(ctx.andrew, %{"title" => "Short", "content" => "Brief."})
    end)

    [%{path: thread}] = Model.threads(ctx.w, :house)
    later()
    step(ctx, fn -> Seshat.household_reply(ctx.andrew, thread, %{"content" => "One."}) end)
    step(ctx, fn -> Seshat.household_react(ctx.wren, thread, 1, "🌿") end)
    {:ok, %{seq: reacted}} = Model.head(ctx.w)

    reply = hd(Repos.under(snapshot(ctx), thread <> "/replies"))

    step(ctx, fn ->
      Repos.write(
        ctx.repo,
        [{:delete, reply, :any}, {:delete, thread <> "/reacts.md", :any}],
        "Tidy",
        @platform
      )
    end)

    assert [%{replies: 0, last_reply_at: nil, last_reply_number: 0}] =
             Model.threads(ctx.w, :house)

    assert Model.reacts_text(ctx.w, thread, nil) == nil
    assert Model.reacts_text(ctx.w, thread, reacted) =~ "🌿"
    assert Model.reacts_text(ctx.w, thread, reacted + 1) == ""

    step(ctx, fn ->
      Repos.write(ctx.repo, [{:delete, thread <> "/trunk.md", :any}], "Gone", @platform)
    end)

    assert Model.threads(ctx.w, :all) == []
  end

  test "the import runs once: a space imported is never read or recorded again, and never queued",
       ctx do
    step(ctx, fn ->
      Seshat.household_post(ctx.andrew, %{"title" => "Once", "content" => "Only once."})
    end)

    refute Model.imported?(ctx.w)
    assert :ok = ModelImport.enqueue_unimported()
    assert :ok = ModelImport.enqueue_unimported()

    jobs =
      all_enqueued(worker: ModelImportWorker, args: %{"space_id" => ctx.household})

    assert [%{args: %{"space_kind" => "household"}}] = jobs

    assert :ok = ModelImport.import_space(ctx.w, recorder(ctx))
    rows_once = rows(ctx)

    assert :ok = ModelImport.import_space(ctx.w, &never_called/3)

    assert :ok =
             ModelImportWorker.run(%{"space_kind" => "household", "space_id" => ctx.household})

    assert rows(ctx) == rows_once
    assert count(ctx, HouseCommit) == 1

    Scope.platform(fn ->
      Repo.delete_all(from(j in Oban.Job, where: j.worker == ^inspect(ModelImportWorker)))
    end)

    assert :ok = ModelImport.enqueue_unimported()
    refute_enqueued(worker: ModelImportWorker, args: %{"space_id" => ctx.household})
  end

  test "a space with no repository is imported empty; a workspace removed or gone is not imported",
       ctx do
    empty = Ecto.UUID.generate()
    w = Workspace.house(empty, [], nil, %{})
    test = self()

    assert :ok =
             ModelImport.import_space(w, fn _w, sha, files ->
               send(test, {:recorded, sha, files})
               :ok
             end)

    assert_received {:recorded, nil, []}
    assert ModelImport.workspace("workspace", Ecto.UUID.generate()) == nil

    assert :ok =
             ModelImportWorker.run(%{
               "space_kind" => "workspace",
               "space_id" => Ecto.UUID.generate()
             })

    _ = ctx
  end

  test "a file over the bound, or not text, is left out of the import and named", ctx do
    step(ctx, fn ->
      Seshat.household_post(ctx.andrew, %{"title" => "Big", "content" => "Small."})
    end)

    {:ok, _} =
      Repos.write(
        ctx.repo,
        [
          {:create, "SHEET.md", String.duplicate("x", 262_145)},
          {:create, "notes/binary.bin", <<0, 255, 1>>}
        ],
        "Too big",
        @platform
      )

    log =
      capture_log(fn -> assert :ok = ModelImport.import_space(ctx.w, recorder(ctx)) end)

    assert log =~ "left out SHEET.md"
    assert log =~ "left out notes/binary.bin"
    assert Model.file(ctx.w, "SHEET.md") == nil
    assert [%{title: "Big"}] = Model.threads(ctx.w, :house)
  end
end

defmodule Oneiroi.Seshat.HouseModelFoldTest do
  @moduledoc """
  The house's read model's folds and its one-time import (seshat#162,
  #163). A script of real writes (posts, replies, a document, its edit, a
  document post, a react, a contract signature, the sheet's render, a
  promotion, a task's thread and a removal) is recorded commit by commit
  as the write side records it, one event per file and one closing the
  commit, and folded; the same repository then imported whole into the
  emptied space folds to the same rows and the same reads, which are the
  repository's files. Each write records its own events through the
  write side (`Files.commit/4`, `RecordHouseCommit`, which waits on the
  projection); the import dispatches `ImportHouse`, which waits on none,
  and its events are folded here as the projection's process folds them
  once it reaches them.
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
  alias Oneiroi.SandboxCallers
  alias Oneiroi.Scope
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Commands
  alias Oneiroi.Seshat.Events
  alias Oneiroi.Seshat.Store.HouseCommit
  alias Oneiroi.Seshat.Store.HouseFile
  alias Oneiroi.Seshat.Store.HousePost
  alias Oneiroi.Seshat.Store.HouseReactsRev
  alias Oneiroi.Seshat.Store.HouseSpace
  alias Oneiroi.Seshat.Store.HouseThread
  alias Oneiroi.Seshat.Turns.SheetTurns
  alias Oneiroi.Seshat.Workspace
  alias Oneiroi.Seshat.Workspace.Files
  alias Oneiroi.Seshat.Workspace.HouseCommits
  alias Oneiroi.Seshat.Workspace.HouseFilesRouter
  alias Oneiroi.Seshat.Workspace.Model
  alias Oneiroi.Seshat.Workspace.ModelImport
  alias Oneiroi.Seshat.Workspace.ModelImportWorker
  alias Oneiroi.Seshat.Workspace.Projectors.HouseModel
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Repos

  @platform %{name: "Oneiroi", email: "oneiroi@records.invalid"}
  @tables [HousePost, HouseFile, HouseThread, HouseReactsRev, HouseCommit, HouseSpace]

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

  # The projection's fold of an event the test builds (a removal of the
  # space's rows), under a handler name of its own.
  defp fold(ctx, event) do
    :counters.add(ctx.log, 1, 1)

    assert :ok =
             HouseModel.handle(event, %{
               handler_name: ctx.handler,
               event_number: :counters.get(ctx.log, 1),
               stream_id: "house-files-household-" <> ctx.household
             })
  end

  defp snapshot(ctx) do
    {:ok, files} = Repos.snapshot(ctx.repo)
    files
  end

  defp head(ctx) do
    {:ok, head} = Repos.head(ctx.repo)
    head
  end

  # One step of the script: a write through the house's code, whose
  # commit records its events and waits on the projection.
  defp step(_ctx, fun), do: assert({:ok, _} = fun.())

  # A platform commit through `Files.commit/4`, as the house's code makes
  # one, under the house's lock.
  defp commit(ctx, changes, message),
    do: Files.locked(ctx.w, &Files.commit(&1, changes, message, @platform))

  # The import as its job runs it, then its events folded as the
  # projection's own process folds them when it reaches them (the import
  # waits on none; under an async test nothing else folds them).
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
  end

  defp version(stream) do
    case Commanded.EventStore.stream_forward(Oneiroi.Commanded, stream) do
      {:error, :stream_not_found} -> 0
      events -> Enum.count(events)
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
      commit(
        ctx,
        [
          {:create, "threads/task-1/trunk.md",
           "---\ntitle: Task 1\nby: Oneiroi\nby_kind: platform\nposted_at: 2026-12-13T10:00:00Z\nthread_kind: task\ntask: 1\n---\n\nThe task.\n"},
          {:create, "threads/task-1/replies/0001-andrew.md",
           "---\nby: Andrew\nby_id: #{ctx.andrew.id}\nat: 2026-12-13T11:00:00Z\nreply: 1\n---\n\nOn it.\n"},
          {:create, "notes/stray.md", "a stray file\n"}
        ],
        "A task"
      )
    end)

    step(ctx, fn -> commit(ctx, [{:delete, "notes/stray.md", :any}], "Tidy") end)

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

    # Each document's draft is the commit that last changed it.
    drafts = drafts(ctx, folded.documents)
    assert drafts["human/andrew/plan.md"] == last_commit(ctx, "human/andrew/plan.md")

    # The space removed: every row goes.
    remove_space(ctx)
    for schema <- @tables, do: assert(count(ctx, schema) == 0)
    refute Model.imported?(ctx.w)

    # Imported whole into the emptied space: the same rows, the same reads.
    import!(ctx)
    assert Model.imported?(ctx.w)
    assert reads(ctx) == folded
    assert rows(ctx) == folded_rows

    # An imported document's draft is still its own last commit, read once
    # at the import, never the import's head (seshat#83).
    assert drafts(ctx, folded.documents) == drafts
    refute drafts["human/andrew/plan.md"] == head(ctx)
    {:ok, view} = Files.view(ctx.w)
    assert Files.doc_commit(view, "human/andrew/plan.md") == drafts["human/andrew/plan.md"]
  end

  defp drafts(ctx, documents) do
    {kind, id} = Model.space(ctx.w)
    paths = Enum.map(documents, & &1.path)

    Scope.platform(fn ->
      Repo.all(
        from(f in HouseFile,
          where: f.space_kind == ^kind and f.space_id == ^id and f.path in ^paths,
          select: {f.path, f.last_commit}
        )
      )
    end)
    |> Map.new()
  end

  defp last_commit(ctx, path) do
    {:ok, [%{commit: sha} | _]} = Repos.history(ctx.repo, path, 1)
    sha
  end

  test "an import's close removes what a lower commit wrote and the import did not; the commits before it are no longer the model's",
       ctx do
    step(ctx, fn ->
      Seshat.household_post(ctx.andrew, %{"title" => "Kept", "content" => "Stays."})
    end)

    [%{path: kept}] = Model.threads(ctx.w, :house)
    {:ok, %{sha: first, seq: posted}} = Model.head(ctx.w)
    assert {:ok, ^posted} = Model.commit_seq(ctx.w, first)

    # A thread and a document the model holds that the repository then
    # loses with no commit (as before the deploy): the import is the truth.
    lost = String.duplicate("a", 40)

    assert {:ok, _} =
             HouseFilesRouter.dispatch_sited(%Commands.RecordHouseCommit{
               actor: Actor.platform(),
               at: Clock.now(),
               id: "household-" <> ctx.household,
               space_kind: "household",
               space_id: ctx.household,
               sha: lost,
               message: "lost",
               paths: ["threads/gone/trunk.md", "threads/gone/reacts.md", "human/andrew/gone.md"],
               changes: [
                 %{
                   "op" => "write",
                   "path" => "threads/gone/trunk.md",
                   "blob_sha" => "b1",
                   "text" => "---\ntitle: Gone\nposted_at: 2026-12-13T10:00:00Z\n---\n\nGone.\n"
                 },
                 %{
                   "op" => "write",
                   "path" => "threads/gone/reacts.md",
                   "blob_sha" => "b3",
                   "text" => "- trunk 🌿\n"
                 },
                 %{
                   "op" => "write",
                   "path" => "human/andrew/gone.md",
                   "blob_sha" => "b2",
                   "text" => "---\ntitle: Gone\n---\n\nx\n"
                 }
               ]
             })

    assert Enum.map(Model.threads(ctx.w, :house), & &1.path) |> Enum.sort() ==
             Enum.sort([kept, "threads/gone"])

    import!(ctx)
    imported = posted + 2

    assert Enum.map(Model.threads(ctx.w, :house), & &1.path) == [kept]
    assert Model.file(ctx.w, "human/andrew/gone.md") == nil
    assert Model.reacts_text(ctx.w, "threads/gone", 99) == nil
    assert {:ok, %{sha: sha, seq: ^imported}} = Model.head(ctx.w)
    assert sha == head(ctx)
    # The repository did not move: the import names the same head, a sha
    # a commit already recorded, at its own seq (one commit row a sha);
    # the lost commit is no longer the model's.
    assert sha == first
    assert {:ok, ^imported} = Model.commit_seq(ctx.w, sha)
    assert Model.commit_seq(ctx.w, lost) == :unknown
    assert count(ctx, HouseCommit) == 1

    # The write before the import is held at the import's seq; a write
    # after it folds on top.
    assert {:ok, %{trunk: _, replies: []}} = Model.thread(ctx.w, kept, at_seq: imported)
    later()
    step(ctx, fn -> Seshat.household_reply(ctx.andrew, kept, %{"content" => "After."}) end)
    assert {:ok, %{replies: [_]}} = Model.thread(ctx.w, kept)
    assert {:ok, %{replies: []}} = Model.thread(ctx.w, kept, at_seq: imported)
    after_import = imported + 1
    assert {:ok, %{sha: _, seq: ^after_import}} = Model.head(ctx.w)
    assert Model.imported?(ctx.w)
  end

  test "a commit recorded again with its files changed since folds its close alone", ctx do
    step(ctx, fn ->
      Seshat.household_post(ctx.andrew, %{"title" => "Here", "content" => "Words."})
    end)

    {:ok, %{seq: seq}} = Model.head(ctx.w)
    sha = String.duplicate("c", 40)

    # The job's step for a commit whose file a later commit changed: the
    # write is the later commit's to record, so only the close remains,
    # its paths naming a file no event of its own carries.
    assert :ok =
             HouseCommits.redispatch(
               %{
                 "space_kind" => "household",
                 "space_id" => ctx.household,
                 "sha" => sha,
                 "message" => "late",
                 "actor" => %{"kind" => "witness", "id" => ctx.andrew.id},
                 "changes" => [
                   %{
                     "op" => "write",
                     "path" => "notes/late.md",
                     "text" => "x",
                     "blob_sha" => "b9"
                   }
                 ]
               },
               %{"notes/late.md" => "newer"}
             )

    next = seq + 1
    assert {:ok, ^next} = Model.commit_seq(ctx.w, sha)
    assert Model.file(ctx.w, "notes/late.md") == nil

    {kind, id} = Model.space(ctx.w)

    assert ["notes/late.md"] ==
             Scope.platform(fn ->
               Repo.one(
                 from(c in HouseCommit,
                   where: c.space_kind == ^kind and c.space_id == ^id and c.sha == ^sha,
                   select: c.paths
                 )
               )
             end)
  end

  test "the head never moves back: a late record after a later commit leaves it; a commit on it, or on the import, moves it",
       ctx do
    model_head = fn ->
      {:ok, %{sha: sha}} = Model.head(ctx.w)
      sha
    end

    assert {:ok, a} = commit(ctx, [{:create, "notes/a.md", "a\n"}], "a")
    assert model_head.() == a

    # b lands on a and its record fails (written past the write side);
    # c, written on a as the rows have it, is recorded and moves the head.
    b_changes = [{:create, "notes/b.md", "b\n"}]
    {:ok, b} = Repos.write(ctx.repo, b_changes, "b", @platform)
    assert {:ok, c} = commit(ctx, [{:create, "notes/c.md", "c\n"}], "c")
    assert model_head.() == c

    # b's re-record lands after c: its files reach the rows, the head stays.
    assert :ok =
             perform_job(Oneiroi.Seshat.Workspace.HouseCommitWorker, %{
               "space_kind" => "household",
               "space_id" => ctx.household,
               "sha" => b,
               "parent" => a,
               "message" => "b",
               "actor" => %{"kind" => "platform", "id" => nil},
               "changes" => [
                 %{
                   "op" => "write",
                   "path" => "notes/b.md",
                   "text" => "b\n",
                   "blob_sha" => HouseCommits.blob_sha("b\n")
                 }
               ]
             })

    assert {:ok, _seq} = Model.commit_seq(ctx.w, b)
    assert Model.file(ctx.w, "notes/b.md") == "b\n"
    assert model_head.() == c
    assert head(ctx) == c

    # Imported at the repository's head, then a commit on it.
    import!(ctx)
    assert model_head.() == c
    assert {:ok, d} = commit(ctx, [{:create, "notes/d.md", "d\n"}], "d")
    assert model_head.() == d and head(ctx) == d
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
      commit(ctx, [{:delete, reply, :any}, {:delete, thread <> "/reacts.md", :any}], "Tidy")
    end)

    assert [%{replies: 0, last_reply_at: nil, last_reply_number: 0}] =
             Model.threads(ctx.w, :house)

    assert Model.reacts_text(ctx.w, thread, nil) == nil
    assert Model.reacts_text(ctx.w, thread, reacted) =~ "🌿"
    assert Model.reacts_text(ctx.w, thread, reacted + 1) == ""

    step(ctx, fn -> commit(ctx, [{:delete, thread <> "/trunk.md", :any}], "Gone") end)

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

    import!(ctx)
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

  test "an import that landed but has not folded is done when its job runs again", ctx do
    step(ctx, fn ->
      Seshat.household_post(ctx.andrew, %{"title" => "Twice", "content" => "Once."})
    end)

    stream = "house-files-household-" <> ctx.household
    {:ok, head} = Repos.head(ctx.repo)
    files = [%{path: "notes/a.md", blob_sha: "b1", text: "a\n", last_commit: nil}]

    # Its events on the stream (as when the dispatch timed out after they
    # landed), whether or not they have folded yet.
    assert :ok = ModelImport.record(ctx.w, head, files)
    landed = version(stream)

    # The job's retry: the aggregate refuses a second import, which is the
    # import done; nothing more is recorded.
    assert :ok = ModelImport.record(ctx.w, head, files)
    assert version(stream) == landed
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
      capture_log(fn -> import!(ctx) end)

    assert log =~ "left out SHEET.md"
    assert log =~ "left out notes/binary.bin"
    assert Model.file(ctx.w, "SHEET.md") == nil
    assert [%{title: "Big"}] = Model.threads(ctx.w, :house)
  end

  describe "end to end (seshat#162 to #164)" do
    # Each house route's read, by the function behind it.
    defp routes(ctx, thread),
      do: [
        shelf: fn -> Seshat.household_shelf(ctx.andrew, 0) end,
        files: fn -> Seshat.household_files(ctx.andrew) end,
        read_thread: fn -> Seshat.household_read(ctx.andrew, thread) end,
        read_document: fn -> Seshat.household_read(ctx.andrew, "human/andrew/plan.md") end,
        read_contract: fn -> Seshat.household_read(ctx.andrew, "CONTRACT.md") end,
        contract: fn -> Seshat.household_contract(ctx.andrew) end,
        turns: fn -> Seshat.household_turns(ctx.andrew) end,
        unread: fn -> Seshat.household_unreads(ctx.andrew) end,
        search: fn -> Seshat.household_search(ctx.andrew, "draft", "everything") end
      ]

    # Each route's answer, and the repository calls made for it.
    defp answers(ctx, thread) do
      flush_calls()

      for {route, read} <- routes(ctx, thread) do
        assert {:ok, answer} = read.(), "#{route} refused"
        {route, {answer, flush_calls()}}
      end
    end

    defp flush_calls(calls \\ []) do
      receive do
        {:repos_call, name} -> flush_calls([name | calls])
      after
        0 -> Enum.reverse(calls)
      end
    end

    defp imported_at(ctx, at) do
      {kind, id} = Model.space(ctx.w)

      Scope.platform(fn ->
        Repo.update_all(
          from(s in HouseSpace, where: s.space_kind == ^kind and s.space_id == ^id),
          set: [imported_at: at]
        )
      end)
    end

    test "writes to an imported space reach its rows, and every read answers from them as the repository would",
         ctx do
      step(ctx, fn ->
        Seshat.household_post(ctx.andrew, %{"title" => "Before", "content" => "Old words."})
      end)

      step(ctx, fn ->
        Seshat.household_post(ctx.andrew, %{
          "kind" => "human",
          "path" => "human/andrew/plan.md",
          "content" => "First draft."
        })
      end)

      draft = last_commit(ctx, "human/andrew/plan.md")
      import!(ctx)
      assert Model.imported?(ctx.w)

      # Imported and unedited: its draft is its own commit, not the head.
      {:ok, view} = Files.view(ctx.w)
      assert Files.doc_commit(view, "human/andrew/plan.md") == draft

      configure(%{{:sima_qian, :repos_client} => Counted})
      later()

      # Real writes through `Files.commit/4`, each recording its events.
      step(ctx, fn ->
        Seshat.household_post(ctx.andrew, %{"title" => "After", "content" => "New words."})
      end)

      [%{path: thread} | _] = Model.threads(ctx.w, :house)
      step(ctx, fn -> Seshat.household_reply(ctx.andrew, thread, %{"content" => "A reply."}) end)
      step(ctx, fn -> Seshat.household_react(ctx.wren, thread, 1, "🌿") end)

      step(ctx, fn ->
        Seshat.household_edit(ctx.andrew, "human/andrew/plan.md", %{
          "content" => "Second draft."
        })
      end)

      step(ctx, fn -> Seshat.household_sign_contract(ctx.wren) end)
      step(ctx, fn -> SheetTurns.render(ctx.household) end)

      # The events carry their writers.
      {:ok, events} =
        Oneiroi.EventStore.read_stream_forward("house-files-household-" <> ctx.household)

      actors =
        for %{data: %Events.HouseCommitRecorded{actor: a, message: m}} <- events,
            do: {m, a.kind, a.id}

      assert {"Post: After", :witness, ctx.andrew.id} in actors

      assert Enum.any?(actors, fn {m, kind, id} ->
               String.starts_with?(m, "Reacts on") and kind == :resident and id == ctx.wren_id
             end)

      assert Enum.any?(actors, fn {m, kind, _} ->
               m == "Sheet: the record" and kind == :platform
             end)

      # The edited document's draft is the edit's commit.
      edited = last_commit(ctx, "human/andrew/plan.md")
      refute edited == draft
      {:ok, view} = Files.view(ctx.w)
      assert Files.doc_commit(view, "human/andrew/plan.md") == edited

      # Every route from the rows: not one repository call.
      from_rows = answers(ctx, thread)

      for {route, {_answer, calls}} <- from_rows,
          do: assert(calls == [], "#{route} called the repository: #{inspect(calls)}")

      # The same routes read the old way, from the repository: the same
      # answers.
      imported = Model.head(ctx.w)
      imported_at(ctx, nil)
      from_repository = answers(ctx, thread)
      imported_at(ctx, Clock.now())
      assert Model.head(ctx.w) == imported

      for {route, {answer, _calls}} <- from_rows do
        {was, calls} = from_repository[route]

        # The contract answers from Gaia alone, read or not imported
        # (seshat#165).
        if route == :contract,
          do: assert(calls == [], "the contract read the repository"),
          else: assert(calls != [], "#{route} read no repository unimported")

        assert answer == was, "#{route} answered otherwise from the rows"
      end
    end
  end
end

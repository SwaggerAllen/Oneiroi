defmodule Oneiroi.Seshat.HouseFilesTest do
  @moduledoc """
  The house's files as events, the write side (seshat#162): the
  `HouseFiles` aggregate numbers a space's commits and takes a sha and an
  import once; every commit through `Files.commit/4` leaves its events on
  the space's stream, a file over `SESHAT_HOUSE_FILE_BYTES` is refused
  before the commit, and a commit whose events failed to record is
  recorded again by a job, once. A removed workspace's rows are dropped,
  its repository kept (sima-qian#77 as seshat#162 amends it).
  """
  # The bound is read from a setting the suite changes through configure/1.
  use Oneiroi.DataCase, async: true
  use Oban.Testing, repo: Oneiroi.Repo

  alias Commanded.Serialization.JsonDecoder
  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia.Events.WorkspaceClosed
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Commands
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Events
  alias Oneiroi.Seshat.Workspace.HouseFiles
  alias Oneiroi.Seshat.Workspace
  alias Oneiroi.Seshat.Workspace.Core
  alias Oneiroi.Seshat.Workspace.Files
  alias Oneiroi.Seshat.Workspace.Handlers.HouseSpaceRemoval
  alias Oneiroi.Seshat.Workspace.HouseCommits
  alias Oneiroi.Seshat.Workspace.HouseCommitWorker
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Repos

  describe "the aggregate" do
    setup do
      {:ok, actor: Actor.platform(), at: Clock.now()}
    end

    defp commit(ctx, sha, changes, parent \\ nil),
      do: %Commands.RecordHouseCommit{
        actor: ctx.actor,
        at: ctx.at,
        id: "household-h1",
        space_kind: "household",
        space_id: "h1",
        sha: sha,
        message: "m",
        changes: changes,
        paths: Enum.map(changes, & &1["path"]),
        parent: parent
      }

    defp import(ctx, sha, files),
      do: %Commands.ImportHouse{
        actor: ctx.actor,
        at: ctx.at,
        id: "household-h1",
        space_kind: "household",
        space_id: "h1",
        sha: sha,
        files: files
      }

    defp fold(state, events),
      do: events |> List.wrap() |> Enum.reduce(state, &HouseFiles.apply(&2, &1))

    @write %{"op" => "write", "path" => "a.md", "text" => "a", "blob_sha" => "b1"}
    @remove %{"op" => "remove", "path" => "old.md"}

    test "a commit is a file event each, then its close, all at the next seq", ctx do
      events = HouseFiles.execute(%HouseFiles{}, commit(ctx, "s1", [@write, @remove]))

      assert [
               %Events.HouseFileWritten{
                 seq: 1,
                 sha: "s1",
                 path: "a.md",
                 text: "a",
                 blob_sha: "b1"
               },
               %Events.HouseFileRemoved{seq: 1, sha: "s1", path: "old.md"},
               %Events.HouseCommitRecorded{seq: 1, sha: "s1", paths: ["a.md", "old.md"]}
             ] = events

      s = fold(%HouseFiles{}, events)

      assert [_, %Events.HouseCommitRecorded{seq: 2}] =
               HouseFiles.execute(s, commit(ctx, "s2", [@write]))
    end

    test "a sha already recorded is refused, naming its check", ctx do
      s = fold(%HouseFiles{}, HouseFiles.execute(%HouseFiles{}, commit(ctx, "s1", [@write])))

      assert {:error,
              %Error{kind: :seshat_house_commit_recorded, site: :seshat_house_files_repeated_sha}} =
               HouseFiles.execute(s, commit(ctx, "s1", [@write]))
    end

    test "a space is imported once; the import may sit on a commit already recorded", ctx do
      s = fold(%HouseFiles{}, HouseFiles.execute(%HouseFiles{}, commit(ctx, "s1", [@write])))
      files = [%{"path" => "a.md", "text" => "a", "blob_sha" => "b1"}]

      assert [
               %Events.HouseFileWritten{seq: 2},
               %Events.HouseImported{seq: 2, sha: "s1", files: 1}
             ] =
               imported = HouseFiles.execute(s, import(ctx, "s1", files))

      s = fold(s, imported)
      assert s.imported

      assert {:error,
              %Error{kind: :seshat_house_imported, site: :seshat_house_files_second_import}} =
               HouseFiles.execute(s, import(ctx, "s2", files))

      # The import's sha is taken: a late record of that commit is settled.
      assert {:error, %Error{kind: :seshat_house_commit_recorded}} =
               HouseFiles.execute(s, commit(ctx, "s1", [@write]))
    end

    defp moves(state, ctx, sha, parent) do
      events = HouseFiles.execute(state, commit(ctx, sha, [@write], parent))
      %Events.HouseCommitRecorded{head: head, parent: ^parent} = List.last(events)
      {head, fold(state, events)}
    end

    test "a commit on the head moves it; the space's first commit moves it from none", ctx do
      assert {true, s} = moves(%HouseFiles{}, ctx, "s1", nil)
      assert s.head == "s1"
      assert {true, s} = moves(s, ctx, "s2", "s1")
      assert s.head == "s2"
    end

    test "a late record after a later commit leaves the head at the later commit", ctx do
      # s2 was written on s1 and its record failed; s3, written on s1 as
      # the rows had it, is recorded first and moves the head.
      {true, s} = moves(%HouseFiles{}, ctx, "s1", nil)
      {true, s} = moves(s, ctx, "s3", "s1")

      # s2's re-record: its files at the next seq, the head left at s3.
      assert {false, s} = moves(s, ctx, "s2", "s1")
      assert s.head == "s3" and s.seq == 3

      # A job queued before the parent was carried is late too.
      assert {false, s} = moves(s, ctx, "s4", nil)
      assert s.head == "s3"

      # The sha is still taken once.
      assert {:error, %Error{kind: :seshat_house_commit_recorded}} =
               HouseFiles.execute(s, commit(ctx, "s2", [@write], "s3"))
    end

    test "an import's sha is the head: a commit on it moves the head", ctx do
      {true, s} = moves(%HouseFiles{}, ctx, "s1", nil)
      files = [%{"path" => "a.md", "text" => "a", "blob_sha" => "b1"}]
      s = fold(s, HouseFiles.execute(s, import(ctx, "s2", files)))
      assert s.head == "s2"

      assert {false, s} = moves(s, ctx, "s0", "s1")
      assert {true, s} = moves(s, ctx, "s3", "s2")
      assert s.head == "s3"
    end

    test "a removed space records nothing more; a second removal is nothing", ctx do
      remove = %Commands.RemoveHouseSpace{
        actor: ctx.actor,
        at: ctx.at,
        id: "workspace-w1",
        space_kind: "workspace",
        space_id: "w1"
      }

      s = fold(%HouseFiles{}, HouseFiles.execute(%HouseFiles{}, remove))
      assert [] = HouseFiles.execute(s, remove)

      assert {:error, %Error{kind: :seshat_house_files_removed}} =
               HouseFiles.execute(s, commit(ctx, "s1", [@write]))
    end

    test "the snapshot carries the shas as a list and reads back the same state" do
      s = %HouseFiles{
        id: "household-h1",
        seq: 4,
        shas: MapSet.new(["s1", "s2"]),
        head: "s2",
        imported: true
      }

      decoded = s |> Jason.encode!() |> Jason.decode!(keys: :atoms)

      assert JsonDecoder.decode(struct(HouseFiles, decoded)) == s
    end

    test "a blob sha is git's" do
      # `printf 'hello\n' | git hash-object --stdin`
      assert HouseCommits.blob_sha("hello\n") == "ce013625030ba8dba906f756967f9e9ca394464a"
    end
  end

  describe "a house's commits" do
    setup do
      witness = Fixtures.account!()
      andrew = Actor.new(:witness, witness.id)
      {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding")
      on_exit(fn -> File.rm_rf!(SimaQian.Household.dir(witness.id)) end)
      {:ok, andrew: andrew, h: witness.id, w: Workspace.house(witness.id)}
    end

    test "every commit leaves its files' events and its close, numbered densely", ctx do
      {:ok, %{path: thread}} =
        Seshat.household_post(ctx.andrew, %{"title" => "Plans", "content" => "For the week."})

      {:ok, view} = Files.view(ctx.w)
      events = stream(ctx.h)
      closes = for %Events.HouseCommitRecorded{} = e <- events, do: e

      # Provisioning, the contract and the post: each its own commit.
      assert length(closes) >= 2
      assert Enum.map(closes, & &1.seq) == Enum.to_list(1..length(closes))
      assert Enum.uniq_by(closes, & &1.sha) == closes

      trunk = thread <> "/trunk.md"
      written = Enum.find(events, &match?(%Events.HouseFileWritten{path: ^trunk}, &1))
      assert written.text == Files.file(view, trunk)
      assert written.blob_sha == view.files[trunk]
      assert written.space_kind == "household" and written.space_id == ctx.h

      post = List.last(closes)
      assert trunk in post.paths
      assert written.seq == post.seq and written.sha == post.sha

      # Every written file is one the repository holds at that blob.
      for %Events.HouseFileWritten{path: p, blob_sha: b} <- events,
          Map.get(view.files, p) == b,
          do: assert(Files.file(view, p) != nil)
    end

    test "an oversize file is refused before the commit, naming it", ctx do
      configure(%{{:seshat, :house_file_bytes} => 100})
      before = stream(ctx.h)

      assert {:error, %Error{kind: :seshat_house_file_too_large, details: details}} =
               Seshat.household_post(ctx.andrew, %{
                 "title" => "Long",
                 "content" => String.duplicate("word ", 50)
               })

      assert details[:path] =~ ~r{^threads/.+/trunk\.md$}
      assert stream(ctx.h) == before
      {:ok, view} = Files.view(ctx.w)
      refute Enum.any?(Map.keys(view.files), &(&1 == details[:path]))
    end

    test "a file that is not UTF-8 text is refused before the commit, naming it", ctx do
      before = stream(ctx.h)

      assert {:error, %Error{kind: :seshat_house_file_not_text, details: [path: "notes/raw.md"]}} =
               Files.locked(ctx.w, fn view ->
                 Files.commit(
                   view,
                   [{:create, "notes/raw.md", <<0xFF, 0xFE>>}],
                   "raw",
                   Repos.platform()
                 )
               end)

      assert Repos.text({:household, ctx.h}, "notes/raw.md") == nil
      assert stream(ctx.h) == before
    end

    test "a commit whose events fail to record is queued again, and the job records it once",
         ctx do
      # The space's aggregate broken in place: the dispatch fails after
      # the commit has landed, and the call still answers as the commit's.
      stream_id = "house-files-household-" <> ctx.h

      {:ok, _} =
        Commanded.Aggregates.Supervisor.open_aggregate(Oneiroi.Commanded, HouseFiles, stream_id)

      [{pid, _}] =
        Registry.lookup(
          Oneiroi.Commanded.LocalRegistry,
          {Oneiroi.Commanded, HouseFiles, stream_id}
        )

      :sys.replace_state(pid, &%{&1 | aggregate_state: %HouseFiles{shas: :broken}})
      parent = HouseCommits.parent({:household, ctx.h})
      assert is_binary(parent)

      assert {:ok, sha} =
               Files.locked(ctx.w, fn view ->
                 Files.commit(view, [{:create, "notes/a.md", "a\n"}], "a", Repos.platform())
               end)

      assert Repos.text({:household, ctx.h}, "notes/a.md") == "a\n"
      refute Enum.any?(stream(ctx.h), &match?(%{sha: ^sha}, &1))
      assert [job] = all_enqueued(worker: HouseCommitWorker)
      assert %{"sha" => ^sha, "space_kind" => "household", "space_id" => h} = job.args
      assert h == ctx.h
      # The head it was written on, as the rows had it.
      assert job.args["parent"] == parent

      # The broken process ended with the raise; the next loads from its
      # stream, and the job records the commit; run again, it records
      # nothing twice.
      refute Process.alive?(pid)
      assert :ok = perform_job(HouseCommitWorker, job.args)
      once = for %{sha: ^sha} = e <- stream(ctx.h), do: e
      assert [%Events.HouseFileWritten{path: "notes/a.md"}, %Events.HouseCommitRecorded{}] = once

      assert :ok = perform_job(HouseCommitWorker, job.args)
      assert once == for(%{sha: ^sha} = e <- stream(ctx.h), do: e)
    end

    test "a late record leaves a file a later commit changed to that commit", ctx do
      repo = {:household, ctx.h}
      {:ok, first} = Repos.write(repo, [{:create, "notes/b.md", "one\n"}], "1", Repos.platform())
      {:ok, view} = Files.view(ctx.w)

      {:ok, _second} =
        Files.commit(
          view,
          [{:put, "notes/b.md", "two\n", view.files["notes/b.md"]}],
          "2",
          Repos.platform()
        )

      assert :ok =
               perform_job(
                 HouseCommitWorker,
                 args(ctx.h, first, [{:create, "notes/b.md", "one\n"}])
               )

      late = for %{sha: ^first} = e <- stream(ctx.h), do: e
      assert [%Events.HouseCommitRecorded{paths: ["notes/b.md"]}] = late
    end

    test "provisioning commits under the lock and records its commit", ctx do
      descriptor = "threads/kind.json"
      {:ok, view} = Files.view(ctx.w)
      refute Map.has_key?(view.files, descriptor)

      assert {:ok, view} = Core.provision_for_write(ctx.w)
      assert blob = view.files[descriptor]

      assert Enum.any?(
               stream(ctx.h),
               &match?(%Events.HouseFileWritten{path: ^descriptor, blob_sha: ^blob}, &1)
             )

      # Provisioned, it writes nothing more.
      before = stream(ctx.h)
      assert {:ok, _view} = Core.provision_for_write(ctx.w)
      assert stream(ctx.h) == before
    end

    test "a step taken under the lock may take it again, and keeps it to its end", ctx do
      key = {:"Elixir.Oneiroi.Seshat.Household", ctx.w.id}
      me = self()

      Files.locked(ctx.w, fn _view ->
        Files.locked(ctx.w, fn _view -> :ok end)
        # Still held: another process cannot take it.
        task = Task.async(fn -> :global.set_lock({key, self()}, [node()], 0) end)
        send(me, {:other, Task.await(task)})
      end)

      assert_received {:other, false}
    end
  end

  describe "the actor" do
    test "a commit's events carry the writer its author names, the platform for its renders" do
      witness = Fixtures.account!()
      resident = Fixtures.resident!(witness)
      w = Workspace.house(Ecto.UUID.generate(), [], nil, %{})
      as_witness = Actor.new(:witness, witness.id)
      as_resident = Actor.new(:resident, resident.id)

      assert HouseCommits.actor(Core.author(w, as_witness)) == as_witness
      assert HouseCommits.actor(Core.author(w, as_resident)) == as_resident
      assert HouseCommits.actor(Repos.author(as_witness)) == as_witness
      assert HouseCommits.actor(Repos.author(as_resident)) == as_resident
      assert HouseCommits.actor(Core.author(w, Actor.platform())) == Actor.platform()
      assert HouseCommits.actor(Repos.platform()) == Actor.platform()

      assert HouseCommits.actor(%{name: "x", email: "nobody-here@residents.oneiroi.invalid"}) ==
               Actor.platform()
    end
  end

  test "a removed workspace's close drops its rows and keeps its repository" do
    id = Ecto.UUID.generate()

    event = %WorkspaceClosed{
      actor: Actor.platform(),
      at: Clock.now(),
      id: id,
      outcome: "remove",
      note: "the dry run ended"
    }

    assert :ok = HouseSpaceRemoval.handle(event, %{})

    assert {:ok, [%{data: %Events.HouseSpaceRemoved{space_kind: "workspace", space_id: ^id}}]} =
             Oneiroi.EventStore.read_stream_forward("house-files-workspace-" <> id)

    # An archive keeps its rows.
    assert :ok =
             HouseSpaceRemoval.handle(
               %{event | outcome: "archive", id: Ecto.UUID.generate()},
               %{}
             )
  end

  defp stream(h) do
    case Oneiroi.EventStore.read_stream_forward("house-files-household-" <> h, 0, 10_000) do
      {:ok, events} -> Enum.map(events, & &1.data)
      {:error, :stream_not_found} -> []
    end
  end

  defp args(h, sha, changes),
    do: %{
      "space_kind" => "household",
      "space_id" => h,
      "sha" => sha,
      "message" => "late",
      "changes" => Enum.map(changes, &write/1)
    }

  defp write({:create, p, text}),
    do: %{"op" => "write", "path" => p, "text" => text, "blob_sha" => HouseCommits.blob_sha(text)}
end

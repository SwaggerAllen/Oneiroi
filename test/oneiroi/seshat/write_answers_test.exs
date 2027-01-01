defmodule Oneiroi.Seshat.WriteAnswersTest do
  @moduledoc """
  A write's answer says whether the file changed (T256): indexing runs
  after the answer in one job a resident (seshat/library#5), the answer
  is the file's after a fault past the commit (seshat/library#6), a
  dispatch whose read copy was late is recorded (seshat/library#7,
  seshat/journal#3), and an exact retry changes nothing
  (seshat/library#8, seshat/journal#2). Faults are forced in the test
  process: the fake provider's embedding spy, a repository adapter that
  fails as Gitea can, and Commanded's consistency wait for one command.
  """
  # Commanded reads its consistency timeout from the application env, and
  # the repository adapter is a store setting: neither is per process.
  use Oneiroi.DataCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  import Ecto.Query, only: [from: 2]
  import ExUnit.CaptureLog

  alias Oneiroi.Actor
  alias Oneiroi.Brain.Toolkit.Common
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Conversation.Commands.RecordContext
  alias Oneiroi.Nisaba.Provider.Fake, as: Model
  alias Oneiroi.Repo
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Commands.WriteDocument
  alias Oneiroi.Seshat.Journal.Commands.AddJournalEntry
  alias Oneiroi.Seshat.Journal.Commands.MarkTodoDone
  alias Oneiroi.Seshat.Journal.RenderWorker
  alias Oneiroi.Seshat.Journal.SceneCommands.CloseScenes
  alias Oneiroi.Seshat.Journal.SceneCommands.CorrectScene
  alias Oneiroi.Seshat.Journal.SceneCommands.WriteScene
  alias Oneiroi.Seshat.Library.Documents
  alias Oneiroi.Seshat.Library.IndexWorker
  alias Oneiroi.Seshat.Library.MessageSections
  alias Oneiroi.Seshat.Library.PublishedWorker
  alias Oneiroi.Seshat.Library.Router
  alias Oneiroi.Seshat.Store.JournalEntry
  alias Oneiroi.Seshat.Store.Scene
  alias Oneiroi.Seshat.Store.SceneDay
  alias Oneiroi.SimaQian.Household
  alias Oneiroi.SimaQian.Repos.Cache

  @day "2026-10-26"

  defmodule Repos do
    @moduledoc """
    The disk's repositories, with a write and a read that fail as Gitea
    can, by what the test process put under `{Repos, :fault}`.
    """
    @behaviour Oneiroi.SimaQian.Repos.Adapter

    alias Oneiroi.SimaQian.Error
    alias Oneiroi.SimaQian.Repos.Local

    @impl true
    def read(repo, path) do
      case Process.get({__MODULE__, :fault}) do
        :unreadable ->
          if Process.get({__MODULE__, :written}), do: unread(), else: Local.read(repo, path)

        {:notify_read, parent} ->
          result = Local.read(repo, path)
          send(parent, {:read, path, result})
          result

        :raise_read ->
          raise "secret words of the file"

        # One path the repository can't read, whatever was written.
        {:unreadable_path, ^path} ->
          unread()

        _ ->
          Local.read(repo, path)
      end
    end

    defp unread, do: {:error, Error.new(:sima_qian_gitea_unavailable, :sima_qian_repos_test_read)}

    @impl true
    def write(repo, changes, message, author) do
      Process.put({__MODULE__, :written}, true)

      faulted(Process.get({__MODULE__, :fault}), repo, changes, message, author)
    end

    # The commit lands, and the connection drops before its answer.
    defp faulted(:lands_then_drops, repo, changes, message, author) do
      {:ok, _} = Local.write(repo, changes, message, author)
      {:error, Error.new(:sima_qian_gitea_unavailable, :sima_qian_repos_test_dropped)}
    end

    # Something else landed: the file holds other words.
    defp faulted(:something_else, repo, changes, message, author) do
      other =
        for({:put, p, _w, b} <- changes, do: {:put, p, "other words", b}) ++
          for({:create, p, _w} <- changes, do: {:create, p, "other words"})

      {:ok, _} = Local.write(repo, other, message, author)
      {:error, Error.new(:sima_qian_gitea_unavailable, :sima_qian_repos_test_other)}
    end

    defp faulted(hook, repo, changes, message, author) when is_function(hook, 1) do
      hook.(changes)
      Local.write(repo, changes, message, author)
    end

    defp faulted(fault, repo, changes, message, author) do
      case fault do
        # The repository answers with a status nobody expected.
        :unexpected_status ->
          {:error, Error.new(:sima_qian_gitea_failed, :sima_qian_repos_test_status)}

        # No answer comes, and nothing has landed (yet).
        :no_answer ->
          {:error, Error.new(:sima_qian_gitea_unavailable, :sima_qian_repos_test_timeout)}

        :unreadable ->
          {:error, Error.new(:sima_qian_gitea_unavailable, :sima_qian_repos_test_unread)}

        :conflict ->
          for {:put, "human-correspondence/" <> _, body, _} <- changes do
            id = Regex.scan(~r/"id":"([^"]+)"/, body) |> List.last() |> List.last()
            Process.put(:attempted_ids, [id | Process.get(:attempted_ids, [])])
          end

          {:error, Error.new(:sima_qian_repos_conflict, :sima_qian_repos_test_conflict)}

        # One path's writes refused, every other written.
        {:refused_path, path} ->
          if Enum.any?(changes, &(elem(&1, 1) == path)),
            do: {:error, Error.new(:sima_qian_repos_conflict, :sima_qian_repos_test_conflict)},
            else: Local.write(repo, changes, message, author)

        _ ->
          Local.write(repo, changes, message, author)
      end
    end

    @impl true
    def tree(repo) do
      if Process.get({__MODULE__, :fault}) == :raise_read,
        do: raise("secret words of the file"),
        else: Local.tree(repo)
    end

    @impl true
    defdelegate log(repo, path, limit), to: Local
    @impl true
    defdelegate history(repo, path, limit), to: Local
    @impl true
    def blob(repo, sha) do
      if Process.get({__MODULE__, :fault}) == :unreadable_blob,
        do: unread(),
        else: Local.blob(repo, sha)
    end

    @impl true
    defdelegate blobs(repo, shas), to: Local
    @impl true
    defdelegate head(repo), to: Local
    @impl true
    defdelegate tree_with_head(repo), to: Local
    @impl true
    defdelegate tree_at(repo, commit), to: Local
    @impl true
    defdelegate resolve(repo, sha), to: Local
    @impl true
    defdelegate delete(repo), to: Local
    @impl true
    defdelegate archive(repo), to: Local
    @impl true
    defdelegate copy(from, to), to: Local
    @impl true
    defdelegate graft(target, source, message, author), to: Local
  end

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    actor = Actor.new(:witness, witness.id)
    brain = Actor.new(:resident, resident.id, "fake/model")
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", actor)
    {:ok, key} = Kumbukumbu.main_session(resident.id, witness.id, actor)
    {:ok, dir} = Oneiroi.SimaQian.repository_dir(resident.id)
    Model.clear()

    on_exit(fn ->
      Application.delete_env(:commanded, :dispatch_consistency_timeout)
      Model.clear(for: resident.id)
      File.rm_rf!(dir)
    end)

    turn = %{
      resident_id: resident.id,
      session_key: key,
      turn_ref: "t-answers",
      started_at: ~U[2026-10-26 12:00:00.000000Z],
      resident: brain
    }

    {:ok, id: resident.id, slug: resident.slug, actor: actor, brain: brain, dir: dir, turn: turn}
  end

  # ---- helpers ----

  defp tool(ctx, name, args), do: Tools.run(name, Jason.encode!(args), ctx.turn)

  # The write asks for its run as production does: a job, not at once.
  defp queued, do: Process.put({IndexWorker, :queued}, true)

  defp jobs(id), do: all_enqueued(worker: IndexWorker, args: %{"resident_id" => id})

  defp words(ctx, path), do: File.read!(Path.join(ctx.dir, path))

  defp row(ctx, path), do: Enum.find(Seshat.documents(ctx.id), &(&1.path == path))

  defp found?(ctx, q, path) do
    case Seshat.search(ctx.id, q, ctx.brain) do
      {:ok, hits, _} -> Enum.any?(hits, &(&1.path == path))
      _ -> false
    end
  end

  defp faulty(fault) do
    configure(%{{:sima_qian, :repos_client} => Repos})
    Process.put({Repos, :fault}, fault)
    Process.delete({Repos, :written})
  end

  defp healthy, do: Process.delete({Repos, :fault})

  # Commanded's consistency wait forced to nothing for `command` alone.
  defp late_for(command) do
    handler = "late-#{inspect(command)}-#{System.unique_integer()}"

    :ok =
      :telemetry.attach_many(
        handler,
        [
          [:commanded, :application, :dispatch, :start],
          [:commanded, :application, :dispatch, :stop]
        ],
        &__MODULE__.forced/4,
        command
      )

    on_exit(fn -> :telemetry.detach(handler) end)
    handler
  end

  @doc false
  def forced([_, _, _, phase], _m, %{execution_context: %{command: %struct{}}}, struct) do
    case phase do
      :start -> Application.put_env(:commanded, :dispatch_consistency_timeout, 0)
      :stop -> Application.delete_env(:commanded, :dispatch_consistency_timeout)
    end
  end

  def forced(_event, _m, _metadata, _command), do: :ok

  # The read copy behind `command`'s change, made certain: recorded with
  # the consistency wait forced to nothing, then, once the copy has folded
  # the change (`folded`), the change taken out of the copy again
  # (`unfold`), so the call that dispatched it reads the copy without it.
  defp stale_after(command, folded, unfold) do
    handler = "stale-#{inspect(command)}-#{System.unique_integer()}"

    :ok =
      :telemetry.attach_many(
        handler,
        [
          [:commanded, :application, :dispatch, :start],
          [:commanded, :application, :dispatch, :stop]
        ],
        &__MODULE__.staled/4,
        {command, folded, unfold}
      )

    on_exit(fn -> :telemetry.detach(handler) end)
    handler
  end

  @doc false
  def staled([_, _, _, phase], _m, %{execution_context: %{command: %struct{}}}, {struct, f, u}) do
    case phase do
      :start ->
        Application.put_env(:commanded, :dispatch_consistency_timeout, 0)

      :stop ->
        Application.delete_env(:commanded, :dispatch_consistency_timeout)
        _folded = eventually(f)
        u.()
    end
  end

  def staled(_event, _m, _metadata, _config), do: :ok

  defp entry(id, number),
    do:
      Oneiroi.Scope.platform(fn ->
        Repo.get_by(JournalEntry, resident_id: id, day: @day, number: number)
      end)

  defp scene_row(id, number),
    do:
      Oneiroi.Scope.platform(fn ->
        Repo.get_by(Scene, resident_id: id, day: @day, number: number)
      end)

  defp scene_day(id),
    do: Oneiroi.Scope.platform(fn -> Repo.get_by(SceneDay, resident_id: id, day: @day) end)

  defp set_rows(query, set),
    do: Oneiroi.Scope.platform(fn -> Repo.update_all(query, set: set) end)

  defp render_jobs(id), do: all_enqueued(worker: RenderWorker, args: %{"resident_id" => id})

  defp scene(extra \\ %{}) do
    Map.merge(
      %{
        "day" => @day,
        "title" => "The morning check-in",
        "from_turn" => "aaaaaaaaaaaaaaaa",
        "to_turn" => "bbbbbbbbbbbbbbbb",
        "from_time" => "08:00",
        "to_time" => "08:40",
        "summary" => "He asked how the night went; I told him.",
        "register" => "his"
      },
      extra
    )
  end

  # ---- 2.2: indexing after the answer ----

  test "1: the index run raises in its job: the write had answered, the failed run is visible and retried, and the retry indexes",
       ctx do
    queued()
    path = "writing/oats.md"

    assert tool(ctx, "document_write", %{path: path, content: "# Oats\n\nAll about oats."}) ==
             "Written #{path}. Search will find it shortly."

    assert words(ctx, path) == "# Oats\n\nAll about oats."
    assert [job] = jobs(ctx.id)

    Process.put({Model, :observe_embedding}, fn _m, _t ->
      raise ArgumentError, "embedding broke"
    end)

    assert_raise ArgumentError, fn -> perform_job(IndexWorker, job.args) end
    assert [%{outcome: "failed", reason: reason} | _] = Seshat.index_runs(ctx.id, 5)
    assert reason =~ "ArgumentError"
    refute found?(ctx, "all about oats", path)

    Process.delete({Model, :observe_embedding})
    assert :ok = perform_job(IndexWorker, job.args, attempt: 2)
    assert found?(ctx, "all about oats", path)
  end

  test "2: a retry runs the bookmark citation pass though no file changed; a first try with nothing changed does not",
       ctx do
    queued()
    {:ok, _} = Seshat.write(ctx.id, "writing/rye.md", "# Rye\n\nRye.", ctx.brain)
    assert :ok = perform_job(IndexWorker, %{"resident_id" => ctx.id})

    me = self()
    handler = "cite-#{System.unique_integer()}"

    :telemetry.attach(
      handler,
      [:commanded, :application, :dispatch, :start],
      fn _, _, meta, _ ->
        with %{
               execution_context: %{
                 command: %Oneiroi.Kumbukumbu.MemoryStream.Commands.RecordCitations{}
               }
             } <- meta,
             do: send(me, :cited)
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)

    assert :ok = perform_job(IndexWorker, %{"resident_id" => ctx.id})
    refute_received :cited
    assert :ok = perform_job(IndexWorker, %{"resident_id" => ctx.id}, attempt: 2)
    assert_received :cited
  end

  test "3: with the resident's run held elsewhere, the write answers at once and its job waits its turn",
       ctx do
    queued()
    me = self()

    holder =
      spawn(fn ->
        :global.trans({{Oneiroi.Seshat.Library.Index, ctx.id}, self()}, fn ->
          send(me, :held)
          receive do: (:release -> :ok)
        end)
      end)

    assert_receive :held

    assert {:ok, %{changed: true, indexed: true}} =
             Seshat.write(ctx.id, "writing/spelt.md", "# Spelt\n\nSpelt.", ctx.brain)

    assert {:snooze, _} = perform_job(IndexWorker, %{"resident_id" => ctx.id})
    send(holder, :release)
  end

  test "4 and 5: writes close together share one run, and a write during a run gets a run of its own",
       ctx do
    queued()
    {:ok, _} = Seshat.write(ctx.id, "writing/a.md", "# A\n\nApples.", ctx.brain)
    {:ok, _} = Seshat.write(ctx.id, "writing/b.md", "# B\n\nBananas.", ctx.brain)
    assert [_one] = jobs(ctx.id)

    # During that run's embedding, another file is written.
    id = ctx.id
    brain = ctx.brain

    Process.put({Model, :observe_embedding}, fn _m, _t ->
      if Process.get(:late_write) == nil do
        Process.put(:late_write, true)
        {:ok, _} = Seshat.write(id, "writing/c.md", "# C\n\nCherries.", brain)
      end
    end)

    assert %{success: 2} = drain(:seshat_index, with_scheduled: true, with_recursion: true)
    Process.delete({Model, :observe_embedding})

    for {p, q} <- [
          {"writing/a.md", "apples"},
          {"writing/b.md", "bananas"},
          {"writing/c.md", "cherries"}
        ],
        do: assert(found?(ctx, q, p), "#{p} is not indexed")

    assert Enum.all?(Seshat.index_runs(ctx.id, 10), &(&1.outcome == "ok"))
  end

  # ---- 2.3: a consistency timeout means recorded ----

  test "6: with the read copy late, a document, a journal row and a scene are recorded, and the day's files end up with them",
       ctx do
    late_for(WriteDocument)
    path = "writing/late.md"

    assert tool(ctx, "document_write", %{path: path, content: "# Late\n\nRecorded late."}) =~
             "Written #{path}."

    assert words(ctx, path) == "# Late\n\nRecorded late."

    late_for(AddJournalEntry)
    answer = tool(ctx, "journal_add", %{kind: "note", text: "The heron came back.", day: @day})
    assert answer =~ "Recorded:"
    refute answer =~ "Not done"

    eventually(fn ->
      _ = Oban.drain_queue(queue: :seshat_journal, with_scheduled: true, with_safety: false)

      File.exists?(Path.join(ctx.dir, "journal/#{@day}.md")) and
        words(ctx, "journal/#{@day}.md") =~ "The heron came back."
    end)

    assert words(ctx, "journal/#{@day}.md") =~ "The heron came back."

    late_for(WriteScene)
    assert {:ok, %{late: true}} = Seshat.scene_write(ctx.id, scene(), ctx.brain)

    eventually(fn ->
      _ = Oban.drain_queue(queue: :seshat_journal, with_scheduled: true, with_safety: false)

      File.exists?(Path.join(ctx.dir, "scenes/#{@day}.md")) and
        words(ctx, "scenes/#{@day}.md") =~ "The morning check-in"
    end)

    assert words(ctx, "scenes/#{@day}.md") =~ "The morning check-in"
  end

  test "the render job never renders from rows that lack the row recorded", ctx do
    {:ok, _} = Seshat.journal_add(ctx.id, @day, "note", "First.", ctx.brain)

    assert {:error, %{kind: :seshat_day_rows_late}} =
             perform_job(RenderWorker, %{
               "resident_id" => ctx.id,
               "file" => "journal",
               "day" => @day,
               "number" => 7
             })
  end

  # ---- 2.5: an exact retry is safe ----

  test "7: each call sent twice changes once: a write, an insertion edit, a journal row (the first late), a scene and a summary correction",
       ctx do
    path = "design/note.md"

    assert tool(ctx, "document_write", %{path: path, content: "# Note\n\nOne.\n"}) =~
             "Written #{path}."

    assert tool(ctx, "document_write", %{path: path, content: "# Note\n\nOne.\n"}) ==
             "#{path} already says this; nothing changed."

    insertion = %{path: path, edits: [%{old: "One.", new: "One.\n\nTwo."}]}
    assert tool(ctx, "document_edit", insertion) =~ "Written #{path}."

    assert tool(ctx, "document_edit", insertion) ==
             "#{path}: this edit was already applied; nothing changed."

    assert words(ctx, path) == "# Note\n\nOne.\n\nTwo.\n"

    handler = late_for(AddJournalEntry)
    assert tool(ctx, "journal_add", %{kind: "note", text: "Rain.", day: @day}) =~ "Recorded:"
    :telemetry.detach(handler)

    assert tool(ctx, "journal_add", %{kind: "note", text: "Rain.", day: @day}) =~
             "Already there as note 1"

    assert [%{number: 1}] = eventually(fn -> Seshat.journal_day(ctx.id, @day).entries end)

    assert {:ok, %{number: 1, done: "written"}} = Seshat.scene_write(ctx.id, scene(), ctx.brain)
    assert {:ok, %{number: 1, done: "already"}} = Seshat.scene_write(ctx.id, scene(), ctx.brain)

    correction =
      scene(%{
        "corrects" => 1,
        "summary" => "He asked; I said the night was long.",
        "note" => "it was long"
      })
      |> Map.drop(["title", "from_time", "to_time", "register"])

    assert {:ok, %{done: "summary_corrected"}} = Seshat.scene_write(ctx.id, correction, ctx.brain)
    assert {:ok, %{done: "unchanged"}} = Seshat.scene_write(ctx.id, correction, ctx.brain)

    assert [_scene, _correction] =
             Seshat.scenes(ctx.id, @day, @day) |> hd() |> Map.fetch!(:scenes)
  end

  test "8 (guard): a todo already done, added again, is a new row, and its exact retry is that row",
       ctx do
    {:ok, %{number: 1}} = Seshat.journal_add(ctx.id, @day, "todo", "Water the beans.", ctx.brain)
    :ok = Seshat.journal_done(ctx.id, @day, 1, ctx.brain)

    assert {:ok, %{number: 2}} =
             Seshat.journal_add(ctx.id, @day, "todo", "Water the beans.", ctx.brain)

    # Its answer lost, the same call again is row 2, never a row 3.
    assert {:ok, %{number: 2, already: true}} =
             Seshat.journal_add(ctx.id, @day, "todo", "Water the beans.", ctx.brain)

    assert [1, 2] = Enum.map(Seshat.journal_day(ctx.id, @day).entries, & &1.number)
  end

  test "8b: a todo done and added again with its read copy late learns its number", ctx do
    {:ok, %{number: 1}} = Seshat.journal_add(ctx.id, @day, "todo", "Water the beans.", ctx.brain)
    :ok = Seshat.journal_done(ctx.id, @day, 1, ctx.brain)
    {:ok, %{number: 2}} = Seshat.journal_add(ctx.id, @day, "todo", "Water the beans.", ctx.brain)
    :ok = Seshat.journal_done(ctx.id, @day, 2, ctx.brain)
    handler = late_for(AddJournalEntry)

    assert {:ok, %{number: 3, late: true}} =
             Seshat.journal_add(ctx.id, @day, "todo", "Water the beans.", ctx.brain)

    :telemetry.detach(handler)

    refute match?(
             {:ok, %{already: true}},
             Seshat.journal_add(ctx.id, @day, "note", "Water the beans.", ctx.brain)
           )
  end

  test "24 (guard): an edit repeated after another version came between is refused when its old is gone; an insertion applies again",
       ctx do
    path = "design/again.md"
    tool(ctx, "document_write", %{path: path, content: "# Again\n\nRed.\n"})
    replace = %{path: path, edits: [%{old: "Red.", new: "Blue."}]}
    assert tool(ctx, "document_edit", replace) =~ "Written"
    tool(ctx, "document_edit", %{path: path, edits: [%{old: "Blue.", new: "Blue!"}]})
    assert tool(ctx, "document_edit", replace) =~ "old is not in the file"

    insert = %{path: path, edits: [%{old: "# Again", new: "# Again\n\nAdded."}]}
    tool(ctx, "document_edit", insert)
    tool(ctx, "document_edit", %{path: path, edits: [%{old: "Blue!", new: "Green."}]})
    tool(ctx, "document_edit", insert)
    assert words(ctx, path) == "# Again\n\nAdded.\n\nAdded.\n\nGreen.\n"
  end

  # ---- 2.1 and 2.3: once recorded, the answer says so whatever the render does ----

  test "25: a journal row recorded whose render fails is answered as added; its exact retry renders the day's file",
       ctx do
    faulty(:conflict)
    answer = tool(ctx, "journal_add", %{kind: "note", text: "The fox at dusk.", day: @day})
    assert answer =~ "Added note 1"
    refute answer =~ "Not done"
    assert [_job] = render_jobs(ctx.id)
    healthy()

    assert tool(ctx, "journal_add", %{kind: "note", text: "The fox at dusk.", day: @day}) =~
             "Already there as note 1"

    assert words(ctx, "journal/#{@day}.md") =~ "The fox at dusk."
  end

  test "26: a todo marked done whose render fails is answered as done", ctx do
    {:ok, %{number: 1}} = Seshat.journal_add(ctx.id, @day, "todo", "Mend the gate.", ctx.brain)
    faulty(:conflict)
    assert :ok = Seshat.journal_done(ctx.id, @day, 1, ctx.brain)
    healthy()
    _ = Oban.drain_queue(queue: :seshat_journal, with_scheduled: true, with_safety: false)
    assert words(ctx, "journal/#{@day}.md") =~ "[x] (1) Mend the gate."
  end

  test "26b: a scene written whose render fails is answered as written; its exact retry renders the day's file",
       ctx do
    faulty(:conflict)

    assert {:ok, %{done: "written", number: 1, complete: true}} =
             Seshat.scene_write(ctx.id, scene(%{"final" => true}), ctx.brain)

    healthy()

    assert {:ok, %{done: "already"}} =
             Seshat.scene_write(ctx.id, scene(%{"final" => true}), ctx.brain)

    assert words(ctx, "scenes/#{@day}.md") =~ "The morning check-in"
    refute words(ctx, "scenes/#{@day}.md") =~ "Not finished"
  end

  # ---- 2.3: a late render waits for the change itself ----

  test "27: a todo done late waits for the copy to hold it done, never for the row alone",
       ctx do
    {:ok, %{number: 1}} = Seshat.journal_add(ctx.id, @day, "todo", "Sweep.", ctx.brain)
    id = ctx.id
    q = from(e in JournalEntry, where: e.resident_id == ^id and e.day == @day and e.number == 1)

    stale_after(
      MarkTodoDone,
      fn -> entry(id, 1).done_at end,
      fn -> set_rows(q, done_at: nil) end
    )

    assert :ok = Seshat.journal_done(ctx.id, @day, 1, ctx.brain)
    assert [%{args: %{"wait" => "done", "number" => 1} = args}] = render_jobs(ctx.id)
    refute words(ctx, "journal/#{@day}.md") =~ "[x] (1) Sweep."

    assert {:error, %{kind: :seshat_day_rows_late}} = perform_job(RenderWorker, args)
    set_rows(q, done_at: DateTime.utc_now())
    assert :ok = perform_job(RenderWorker, args)
    assert words(ctx, "journal/#{@day}.md") =~ "[x] (1) Sweep."
  end

  test "28: a scene corrected late waits for its correction, never for the row alone",
       ctx do
    {:ok, %{number: 1}} = Seshat.scene_write(ctx.id, scene(), ctx.brain)
    id = ctx.id
    q = from(s in Scene, where: s.resident_id == ^id and s.day == @day and s.number == 1)

    handler =
      stale_after(
        CorrectScene,
        fn -> scene_row(id, 1).corrected_at end,
        fn -> set_rows(q, corrected_at: nil, title: "The morning check-in") end
      )

    correction = %{
      "day" => @day,
      "scene" => 1,
      "title" => "The long check-in",
      "note" => "it ran long"
    }

    assert {:ok, %{done: "corrected", late: true}} =
             Seshat.scene_write(ctx.id, correction, ctx.brain)

    :telemetry.detach(handler)
    assert [%{args: %{"wait" => "corrected", "number" => 1} = args}] = render_jobs(ctx.id)
    assert {:error, %{kind: :seshat_day_rows_late}} = perform_job(RenderWorker, args)
    set_rows(q, corrected_at: DateTime.utc_now(), title: "The long check-in")
    assert :ok = perform_job(RenderWorker, args)
    assert words(ctx, "scenes/#{@day}.md") =~ "The long check-in"
  end

  test "28b: a day closed late waits for the close, never renders without it", ctx do
    {:ok, %{number: 1}} = Seshat.scene_write(ctx.id, scene(), ctx.brain)
    id = ctx.id
    days = from(d in SceneDay, where: d.resident_id == ^id and d.day == @day)

    stale_after(
      CloseScenes,
      fn -> scene_day(id) && scene_day(id).complete end,
      fn -> set_rows(days, complete: false) end
    )

    assert {:ok, %{done: "closed", complete: true}} =
             Seshat.scene_write(ctx.id, %{"day" => @day, "final" => true}, ctx.brain)

    assert [%{args: %{"wait" => "closed"} = args}] = render_jobs(ctx.id)
    # Not rendered from the copy without the close.
    assert words(ctx, "scenes/#{@day}.md") =~ "Not finished"
    assert {:error, %{kind: :seshat_day_rows_late}} = perform_job(RenderWorker, args)
    set_rows(days, complete: true)
    assert :ok = perform_job(RenderWorker, args)
    refute words(ctx, "scenes/#{@day}.md") =~ "Not finished"
  end

  test "33: an import goes on past a row the day already holds and renders the day", ctx do
    notes = [
      %{day: @day, kind: "note", text: "From before."},
      %{day: @day, kind: "note", text: "From before."},
      %{day: @day, kind: "note", text: "And after."}
    ]

    assert {:ok, 2} = Seshat.import_journal(ctx.id, notes, ctx.actor)
    assert words(ctx, "journal/#{@day}.md") =~ "And after."
  end

  test "34: a scene recorded with its read copy late is answered Recorded:", ctx do
    late_for(WriteScene)
    answer = tool(ctx, "scene_write", scene())
    assert answer =~ ~r/^Recorded: Wrote scene/
    refute answer =~ "scene  of"
  end

  # ---- 2.4: only "absent" is absent ----

  test "29: a remove whose file can't be read stops before its dispatch, and nothing changed",
       ctx do
    path = "scratch/kept.md"
    {:ok, _} = Seshat.write(ctx.id, path, "# Kept\n\nStill here.", ctx.brain)
    faulty({:unreadable_path, path})
    answer = tool(ctx, "document_remove", %{path: path})
    assert answer =~ "Not done"
    refute answer =~ "Removed"
    healthy()
    assert words(ctx, path) == "# Kept\n\nStill here."
    assert row(ctx, path)
  end

  test "30: an archive whose path can't be read stops before anything is recorded", ctx do
    path = "writing/old.md"
    {:ok, _} = Seshat.write(ctx.id, path, "# Old\n\nWords.", ctx.brain)
    faulty({:unreadable_path, "archive/" <> path})

    assert {:error, %{kind: :sima_qian_gitea_unavailable}} =
             Seshat.archive(ctx.id, path, "done with it", ctx.brain)

    healthy()
    assert words(ctx, path) == "# Old\n\nWords."
    refute File.exists?(Path.join(ctx.dir, "archive/" <> path))
  end

  test "31: a move whose target can't be read stops before anything is recorded", ctx do
    path = "writing/old.md"
    {:ok, _} = Seshat.write(ctx.id, path, "# Old\n\nWords.", ctx.brain)
    faulty({:unreadable_path, "writing/new.md"})

    assert {:error, %{kind: :sima_qian_gitea_unavailable}} =
             Seshat.move(ctx.id, path, "writing/new.md", ctx.brain)

    healthy()
    assert words(ctx, path) == "# Old\n\nWords."
    assert row(ctx, path)
  end

  test "32: a write whose file can't be read before stops before anything is recorded", ctx do
    path = "writing/old.md"
    {:ok, _} = Seshat.write(ctx.id, path, "# Old\n\nWords.", ctx.brain)
    # The blob the head names, out of the cache so it is read.
    Cache.clear()
    faulty(:unreadable_blob)

    assert {:error, %{kind: :sima_qian_gitea_unavailable}} =
             Seshat.write(ctx.id, path, "# Old\n\nOther words.", ctx.brain)

    healthy()
    assert words(ctx, path) == "# Old\n\nWords."
    assert row(ctx, path).hash == Documents.hash("# Old\n\nWords.")
  end

  # ---- 2.3 and 2.4: a publish (seshat/library#7) ----

  defp published_lines(ctx) do
    case Oneiroi.SimaQian.repo_read({:resident, ctx.id}, "PUBLISHED.md") do
      {:ok, text, _} -> text |> String.split("\n") |> Enum.filter(&String.starts_with?(&1, "- "))
      _absent -> []
    end
  end

  defp publish_events(ctx) do
    case Commanded.EventStore.stream_forward(Oneiroi.Commanded, "library-" <> ctx.id) do
      {:error, _} ->
        0

      events ->
        Enum.count(events, &match?(%{data: %Oneiroi.Seshat.Events.DocumentPublished{}}, &1))
    end
  end

  defp draft(ctx, path, words) do
    {:ok, _} = Seshat.write(ctx.id, path, words, ctx.brain)
    {:ok, [%{commit: sha} | _]} = Oneiroi.SimaQian.repo_history({:resident, ctx.id}, path, 1)
    sha
  end

  test "35: a publish whose line fails is answered recorded and pending, and its job writes the line once",
       ctx do
    path = "writing/shown.md"
    # Written in her turn, so its words may reach the house (kumbukumbu#83).
    assert tool(ctx, "document_write", %{path: path, content: "# Shown\n\nFor the house.\n"}) =~
             path

    {:ok, [%{commit: sha} | _]} = Oneiroi.SimaQian.repo_history({:resident, ctx.id}, path, 1)
    faulty({:refused_path, "PUBLISHED.md"})

    answer =
      capture_log(fn -> Process.put(:answer, tool(ctx, "document_publish", %{path: path})) end)
      |> then(fn log ->
        assert log =~ "was not written"
        Process.get(:answer)
      end)

    assert answer =~ "Recorded: #{path} @ #{String.slice(sha, 0, 12)} is published."
    assert answer =~ "isn't written yet, so your housemates can't read it"
    refute answer =~ ~r/^Published/
    healthy()
    refute Seshat.published_latest(ctx.id, path)
    assert [%{args: args}] = all_enqueued(worker: PublishedWorker)
    assert :ok = perform_job(PublishedWorker, args)
    assert Seshat.published_latest(ctx.id, path) == sha
    {:ok, head} = Oneiroi.SimaQian.repo_head({:resident, ctx.id})
    assert :ok = perform_job(PublishedWorker, args)
    assert {:ok, ^head} = Oneiroi.SimaQian.repo_head({:resident, ctx.id})
    assert [_one] = published_lines(ctx)
  end

  test "36: a publish whose line landed and whose answer was lost is published, one line", ctx do
    path = "writing/shown.md"
    sha = draft(ctx, path, "# Shown\n\nFor the house.")
    faulty(:lands_then_drops)

    capture_log(fn ->
      assert {:ok, %{commit: ^sha, pending: false}} =
               Seshat.publish(ctx.id, path, nil, "for the house", ctx.brain)
    end)

    healthy()
    assert [_one] = published_lines(ctx)
    assert :ok = perform_job(PublishedWorker, %{"resident_id" => ctx.id})
    assert [_one] = published_lines(ctx)
  end

  test "37: a pending line written after a later draft's never moves the public draft back",
       ctx do
    path = "writing/shown.md"
    a = draft(ctx, path, "# Shown\n\nA.")
    faulty({:refused_path, "PUBLISHED.md"})

    capture_log(fn ->
      assert {:ok, %{commit: ^a, pending: true}} =
               Seshat.publish(ctx.id, path, nil, "a", ctx.brain)
    end)

    healthy()
    b = draft(ctx, path, "# Shown\n\nB.")
    faulty({:refused_path, "PUBLISHED.md"})

    capture_log(fn ->
      assert {:ok, %{commit: ^b, pending: true}} =
               Seshat.publish(ctx.id, path, nil, "b", ctx.brain)
    end)

    healthy()
    # B listed and A not, as a file written by a line's own write had it.
    line = "- #{path} @ #{b} · 2026-12-31T00:00:00Z · resident:#{ctx.id} · b"

    {:ok, _} =
      Oneiroi.SimaQian.repo_write(
        {:resident, ctx.id},
        [{:put, "PUBLISHED.md", "# PUBLISHED\n\n" <> line <> "\n", nil}],
        "B listed",
        Oneiroi.SimaQian.repo_platform()
      )

    assert Seshat.published_latest(ctx.id, path) == b
    assert :ok = perform_job(PublishedWorker, %{"resident_id" => ctx.id})
    assert Seshat.published_latest(ctx.id, path) == b
    assert [first, second] = published_lines(ctx)
    assert first =~ a
    assert second =~ b
  end

  test "38: a repeat while the line is pending records nothing, and an earlier draft is refused",
       ctx do
    path = "writing/shown.md"
    earlier = draft(ctx, path, "# Shown\n\nEarlier.")
    sha = draft(ctx, path, "# Shown\n\nLater.")
    faulty({:refused_path, "PUBLISHED.md"})

    capture_log(fn ->
      assert {:ok, %{commit: ^sha, pending: true}} =
               Seshat.publish(ctx.id, path, nil, "once", ctx.brain)

      assert {:ok, %{commit: ^sha, pending: true}} =
               Seshat.publish(ctx.id, path, nil, "once", ctx.brain)
    end)

    assert publish_events(ctx) == 1
    healthy()

    assert {:error, %{kind: :seshat_publish_already}} =
             Seshat.publish(ctx.id, path, earlier, "back", ctx.brain)

    assert publish_events(ctx) == 1
  end

  test "39: a publish whose PUBLISHED.md can't be read at its check is Not done, and nothing is recorded",
       ctx do
    path = "writing/shown.md"
    first = draft(ctx, path, "# Shown\n\nFirst.")
    {:ok, %{commit: ^first}} = Seshat.publish(ctx.id, path, nil, "first", ctx.brain)
    _second = draft(ctx, path, "# Shown\n\nSecond.")
    faulty({:unreadable_path, "PUBLISHED.md"})

    assert {:error, %{kind: :sima_qian_gitea_unavailable} = e} =
             Seshat.publish(ctx.id, path, nil, "second", ctx.brain)

    # The tools give a repository's fault as Not done (brain#10).
    assert Common.text({:error, e}) =~ ~r/^Not done/
    healthy()
    assert publish_events(ctx) == 1
    assert Seshat.published_latest(ctx.id, path) == first
  end

  test "40: a promote whose publication's line is pending still makes the house copy", ctx do
    {:ok, _} = Seshat.household_propose_contract(ctx.actor, "We share this house.", "founding")
    Fixtures.agreed!(ctx.id, ctx.actor.id)
    on_exit(fn -> File.rm_rf!(Household.dir(ctx.actor.id)) end)
    path = "writing/shown.md"

    assert tool(ctx, "document_write", %{path: path, content: "# Shown\n\nFor the house.\n"}) =~
             path

    faulty({:refused_path, "PUBLISHED.md"})

    answer =
      capture_log(fn -> Process.put(:answer, tool(ctx, "household_promote", %{path: path})) end)
      |> then(fn _ -> Process.get(:answer) end)

    healthy()
    assert answer =~ "Promoted"
    assert answer =~ "its line in PUBLISHED.md isn't written yet"
  end

  # ---- 2.4: three answers ----

  test "9: the answer is the file's after each fault past the commit", ctx do
    path = "writing/faults.md"
    {:ok, _} = Seshat.write(ctx.id, path, "# Faults\n\nBefore.", ctx.brain)

    write = fn n ->
      tool(ctx, "document_write", %{path: path, content: "# Faults\n\nAfter #{n}."})
    end

    faulty(:lands_then_drops)
    assert write.(1) == "Written #{path}. Search will find it shortly."
    assert words(ctx, path) == "# Faults\n\nAfter 1."

    faulty(:unexpected_status)
    assert write.(2) =~ "Not done:"
    assert words(ctx, path) == "# Faults\n\nAfter 1."

    faulty(:no_answer)

    assert write.(3) ==
             "#{path} had not changed when I checked, but the write may still land. Sending the same call again is safe."

    faulty(:something_else)
    assert write.(4) == "It isn't known whether #{path} changed. Read it before trying again."
    assert words(ctx, path) == "other words"

    faulty(:unreadable)
    assert write.(5) == "It isn't known whether #{path} changed. Read it before trying again."
    healthy()

    # The words already there: nothing changed, and no commit.
    {:ok, before} = Oneiroi.SimaQian.repo_head({:resident, ctx.id})

    assert tool(ctx, "document_write", %{path: path, content: "other words"}) ==
             "#{path} already says this; nothing changed."

    assert {:ok, ^before} = Oneiroi.SimaQian.repo_head({:resident, ctx.id})

    # A remove that would be refused leaves the file.
    assert tool(ctx, "document_remove", %{path: path}) =~ "Not done"
    assert words(ctx, path) == "other words"
  end

  test "10 (guard): a conflict is Not done and the file is untouched", ctx do
    path = "writing/conflict.md"
    {:ok, _} = Seshat.write(ctx.id, path, "# C\n\nBefore.", ctx.brain)
    faulty(:conflict)
    assert tool(ctx, "document_write", %{path: path, content: "# C\n\nAfter."}) =~ "Not done:"
    healthy()
    assert words(ctx, path) == "# C\n\nBefore."
  end

  # ---- 2.1: the index's fault never undoes a received copy ----

  test "11: an external copy is recorded as received when the index run raises", ctx do
    url = "https://example.invalid/p/house"
    assert {:ok, 1, :new} = Seshat.commission_external(ctx.id, nil, url, ctx.actor)

    Process.put({Model, :observe_embedding}, fn _m, _t ->
      raise ArgumentError, "embedding broke"
    end)

    assert {:ok, path} =
             Seshat.external_fetched(
               ctx.id,
               1,
               %{text: "# House\n\nRooms.\n", title: "House"},
               Actor.new(:hands, "reader")
             )

    Process.delete({Model, :observe_embedding})
    assert %{status: "fetched", path: ^path} = Seshat.external(ctx.id, 1)
    assert words(ctx, path) =~ "Rooms."
  end

  # ---- 2.6: a writing tool that raised ----

  test "12: a writing tool that raised never answers Not done, and its log has the class and stack but no words",
       ctx do
    faulty(:raise_read)

    log =
      capture_log(fn ->
        answer =
          tool(ctx, "document_write", %{path: "writing/secret.md", content: "the private content"})

        refute String.starts_with?(answer, "Not done:")
        assert answer =~ "It isn't known whether document_write changed anything"
      end)

    healthy()
    assert log =~ "RuntimeError"
    assert log =~ "write_answers_test.exs"
    refute log =~ "secret words of the file"
    refute log =~ "the private content"
  end

  # ---- the reach record after a tool's work ----

  test "a tool's reach recorded with the read copy late is recorded, never the call's crash",
       ctx do
    {:ok, _} = Seshat.write(ctx.id, "writing/reach.md", "# Reach\n\nThe far shore.", ctx.brain)
    late_for(RecordContext)

    {answer, _turn} =
      Tools.execute("library", ~s({"action":"search","q":"far shore"}), ctx.turn, uses: :record)

    assert answer =~ "writing/reach.md"
  end

  test "a dispatch recorded with its read copy late answers Recorded:, never Not done:" do
    late = %{
      kind: :seshat_dispatch_failed,
      meaning: "the read copy was behind",
      remedy: "read it again shortly",
      cause: :consistency_timeout
    }

    assert Common.text({:error, late}) =~ ~r/^Recorded: /
    named = %{late | kind: :seshat_recorded_late, cause: nil}
    assert Common.text({:error, named}) =~ ~r/^Recorded: /
    refused = %{late | cause: nil}
    assert Common.text({:error, refused}) =~ ~r/^Not done: /
  end

  # ---- 2.2: the write's own row ----

  test "18: before the job runs, a rewrite's row has its new title, status, hash and citations, the witness's decision the file's hash, and recall leaves the old passages out",
       ctx do
    path = "writing/piece.md"

    {:ok, _} =
      Seshat.write(ctx.id, path, "---\nstatus: review\n---\n# Old title\n\nOld words.", ctx.brain)

    queued()

    {:ok, _} =
      Seshat.write(
        ctx.id,
        path,
        "---\nstatus: review\n---\n# New title\n\nNew words citing #{ctx.slug}:bookmark/1.",
        ctx.brain
      )

    assert [_job] = jobs(ctx.id)
    doc = row(ctx, path)
    assert doc.title == "New title"
    assert doc.status == "review"
    assert is_nil(doc.paragraph_digest)
    assert %{for_review: [%{path: ^path, title: "New title"}]} = Seshat.pieces(ctx.id)

    :ok = Seshat.review_piece(ctx.id, path, "approve", "good", ctx.actor)
    assert %{approved: [%{path: ^path}]} = Seshat.pieces(ctx.id)
    assert Enum.any?(Seshat.cited_by(ctx.id, "#{ctx.slug}:bookmark/1"), &(&1.from_path == path))

    assert :ok = perform_job(IndexWorker, %{"resident_id" => ctx.id})
    assert %{paragraph_digest: digest, indexed_at: %DateTime{}} = row(ctx, path)
    assert is_binary(digest)
    assert found?(ctx, "new words citing", path)
  end

  test "19: a run that read a file before a newer write leaves that file's row to the next run",
       ctx do
    path = "writing/race.md"
    {:ok, _} = Seshat.write(ctx.id, path, "# First\n\nFirst words.", ctx.brain)
    queued()
    {:ok, _} = Seshat.write(ctx.id, path, "# Second\n\nSecond words.", ctx.brain)
    id = ctx.id
    brain = ctx.brain

    Process.put({Model, :observe_embedding}, fn _m, _t ->
      if Process.get(:newer) == nil do
        Process.put(:newer, true)
        {:ok, _} = Seshat.write(id, path, "# Third\n\nThird words.", brain)
      end
    end)

    assert :ok = perform_job(IndexWorker, %{"resident_id" => ctx.id})
    Process.delete({Model, :observe_embedding})
    doc = row(ctx, path)
    assert doc.title == "Third"
    assert doc.hash == Documents.hash("# Third\n\nThird words.")
    assert is_nil(doc.paragraph_digest)
    # No passage of the version the run read was put.
    {:ok, hits, _} = Seshat.search(ctx.id, "second words", ctx.brain)
    refute Enum.any?(hits, &(inspect(&1) =~ "Second words"))
  end

  # The adapter interposes after both reads and the command preflight,
  # just before Local checks the actual put condition.
  @sam "human-correspondence/conversation-with-sam.md"
  defp sam(ctx) do
    Oneiroi.Apsu.Clock.Fake.put(~U[2026-12-15 20:00:00.000000Z])

    {:ok, _} =
      Seshat.define_kind(ctx.id, %{"kind" => "human-correspondence"}, "messages", ctx.brain)

    queued()

    %{
      "with" => "Sam",
      "from" => "Sam",
      "text" => "Signed.",
      "written_at" => "2026-12-14T09:05-08:00",
      "submission" => Ecto.UUID.generate()
    }
  end

  defp send_message(ctx, body), do: Seshat.paste_correspondence(ctx.id, body, ctx.actor)

  defp ongoing(ctx) do
    first = sam(ctx)
    {:ok, _} = send_message(ctx, first)

    first
    |> Map.delete("with")
    |> Map.merge(%{
      "path" => @sam,
      "text" => "Ready.",
      "written_at" => "2026-12-14T10:00-08:00",
      "submission" => Ecto.UUID.generate()
    })
  end

  defp record(ctx) do
    {:ok, %{versions: versions}} = Seshat.versions(ctx.id, @sam)
    stream = Commanded.EventStore.stream_forward(Oneiroi.Commanded, "library-" <> ctx.id)

    %{
      versions: versions,
      events: if(stream == {:error, :stream_not_found}, do: [], else: Enum.to_list(stream)),
      head: Oneiroi.SimaQian.repo_head({:resident, ctx.id}),
      file: words(ctx, @sam),
      jobs: jobs(ctx.id)
    }
  end

  defp interpose(ctx, winner) do
    faulty(fn _changes ->
      healthy()
      {:ok, added} = send_message(ctx, winner)
      Process.put(:winner, {added, record(ctx)})
      Oneiroi.Apsu.Clock.Fake.advance(2)
    end)
  end

  test "18 stale add recomputes after Sam wins the put", ctx do
    sam = ongoing(ctx)
    before = record(ctx)
    interpose(ctx, sam)

    andrew = %{
      sam
      | "from" => "Andrew",
        "written_at" => "2026-12-14T10:01-08:00",
        "text" => "Thanks.",
        "submission" => Ecto.UUID.generate()
    }

    assert {:ok, %{section: %{added: "2026-12-15T20:00:02+00:00"}}} = send_message(ctx, andrew)
    current = record(ctx)
    assert current.file =~ ~r/Ready\..*Thanks\./s
    assert length(current.versions) == length(before.versions) + 2
    assert length(current.events) == length(before.events) + 2
  end

  test "19 racing identical fields return duplicate", ctx do
    sam = ongoing(ctx)
    before = record(ctx)
    interpose(ctx, sam)

    assert {:error, %{kind: :seshat_paste_duplicate}} =
             send_message(ctx, %{sam | "submission" => Ecto.UUID.generate()})

    {_, winner} = Process.get(:winner)
    assert record(ctx) == winner
    assert length(winner.versions) == length(before.versions) + 1
    assert length(winner.events) == length(before.events) + 1
  end

  test "20 and 22 three lost conditions leave only the other writer's records", ctx do
    sam = ongoing(ctx)
    before = record(ctx)

    faulty(fn _ ->
      healthy()
      n = Process.get(:races, 0) + 1
      Process.put(:races, n)

      {:ok, _} =
        send_message(ctx, %{sam | "submission" => Ecto.UUID.generate(), "text" => "Other #{n}"})

      Process.put(:last, record(ctx))
      Process.put({Repos, :fault}, Process.get(:interpose))
    end)

    Process.put(:interpose, Process.get({Repos, :fault}))
    assert {:error, %{kind: :seshat_paste_busy}} = send_message(ctx, sam)
    assert Process.get(:races) == 3
    current = record(ctx)
    assert current == Process.get(:last)
    assert length(current.events) == length(before.events) + 3
    assert length(current.versions) == length(before.versions) + 3
    refute current.file =~ "Ready."
  end

  test "21 and 22 race to create returns taken and leaves just the winner", ctx do
    sam = sam(ctx)
    interpose(ctx, sam)

    assert {:error, %{site: :seshat_pastes_taken, details: details}} =
             send_message(ctx, %{sam | "submission" => Ecto.UUID.generate(), "text" => "Other."})

    assert details[:shown].path == @sam
    {_, winner} = Process.get(:winner)
    assert record(ctx) == winner
    assert length(winner.versions) == 1

    assert Enum.count(
             winner.events,
             &match?(%{data: %Oneiroi.Seshat.Events.DocumentWritten{path: @sam}}, &1)
           ) == 1

    assert Path.wildcard(Path.join(ctx.dir, "human-correspondence/*.md")) == [
             Path.join(ctx.dir, @sam)
           ]
  end

  test "28 busy leaves nothing and a resend uses the same computed id", ctx do
    sam = ongoing(ctx)
    before = record(ctx)
    faulty(:conflict)
    assert {:error, %{kind: :seshat_paste_busy}} = send_message(ctx, sam)
    healthy()
    assert before == record(ctx)
    assert {:ok, %{section: %{id: id}}} = send_message(ctx, sam)
    assert [^id, ^id, ^id] = Process.get(:attempted_ids)
    assert length(record(ctx).versions) == length(before.versions) + 1
  end

  test "30 racing same submission replays the winner", ctx do
    sam = ongoing(ctx)
    before = record(ctx)
    interpose(ctx, sam)
    assert {:ok, %{replayed: true, section: section}} = send_message(ctx, sam)
    {%{section: ^section}, winner} = Process.get(:winner)
    assert record(ctx) == winner
    assert length(winner.versions) == length(before.versions) + 1
    assert length(winner.events) == length(before.events) + 1
  end

  for {fault, kind} <- [no_answer: :seshat_write_may_land, unreadable: :seshat_write_unknown] do
    test "resend after #{kind} leaves one section", ctx do
      first = sam(ctx)
      faulty(unquote(fault))
      assert {:error, %{kind: unquote(kind)}} = send_message(ctx, first)
      healthy()
      assert {:ok, %{section: section}} = send_message(ctx, first)
      assert {:ok, %{replayed: true, section: ^section}} = send_message(ctx, first)
      assert length(record(ctx).versions) == 1
      assert length(String.split(words(ctx, @sam), "<!-- oneiroi:message")) == 2
    end
  end

  defp fail_dispatch do
    Process.put({Documents, :dispatch_add}, fn command ->
      Process.delete({Documents, :dispatch_add})
      {:error, Router.__failed__(:timeout, command)}
    end)
  end

  defp writes(record) do
    for %{data: %Oneiroi.Seshat.Events.DocumentWritten{path: @sam} = event} <- record.events,
        do: event
  end

  for {scenario, count} <- [first: 1, extension: 2] do
    test "resend finishes #{scenario} after dispatch failure exactly once", ctx do
      body = if unquote(count) == 1, do: sam(ctx), else: ongoing(ctx)
      fail_dispatch()
      assert {:error, %{kind: :seshat_write_unknown}} = send_message(ctx, body)
      landed = words(ctx, @sam)
      head = Oneiroi.SimaQian.repo_head({:resident, ctx.id})
      assert {:ok, %{replayed: true, changed: false, indexed: true}} = send_message(ctx, body)
      finished = record(ctx)
      assert finished.file == landed
      assert finished.head == head

      assert length(MessageSections.parse(landed).sections) ==
               unquote(count)

      assert length(finished.versions) == unquote(count)
      assert length(writes(finished)) == unquote(count)
      last = List.last(writes(finished))
      assert last.actor == ctx.actor
      assert last.note == "Added a message from Sam"
      assert last.hash == Documents.hash(landed)
      assert {:ok, %{replayed: true, indexed: false}} = send_message(ctx, body)
      assert record(ctx) == finished

      next =
        Map.merge(body, %{
          "path" => @sam,
          "text" => "Another.",
          "submission" => Ecto.UUID.generate()
        })

      assert {:ok, %{changed: true}} = send_message(ctx, next)
    end

    test "resend leaves an outside edit after #{scenario} dispatch failure unrecorded", ctx do
      body = if unquote(count) == 1, do: sam(ctx), else: ongoing(ctx)
      fail_dispatch()
      assert {:error, %{kind: :seshat_write_unknown}} = send_message(ctx, body)
      edited = "# Outside edit\n" <> words(ctx, @sam)
      File.write!(Path.join(ctx.dir, @sam), edited)
      before = record(ctx)
      assert {:ok, %{replayed: true, indexed: false}} = send_message(ctx, body)
      assert record(ctx) == before
      assert length(writes(before)) == unquote(count) - 1
    end
  end

  test "resend recognizes the single newline added after a note", ctx do
    body = ongoing(ctx)
    edited = words(ctx, @sam) <> "\n---\n\nMy note"
    assert {:ok, _} = Seshat.write(ctx.id, @sam, edited, ctx.actor)
    fail_dispatch()
    assert {:error, %{kind: :seshat_write_unknown}} = send_message(ctx, body)
    landed = words(ctx, @sam)
    assert {:ok, %{replayed: true, indexed: true}} = send_message(ctx, body)
    assert words(ctx, @sam) == landed
    assert List.last(writes(record(ctx))).hash == Documents.hash(landed)
  end

  test "resend waits for the first add between put and dispatch", ctx do
    body = sam(ctx)
    parent = self()
    configure(%{{:sima_qian, :repos_client} => Repos})

    Process.put({Documents, :dispatch_add}, fn command ->
      task =
        Task.async(fn ->
          Oneiroi.Apsu.Clock.Fake.put(~U[2026-12-15 20:00:00.000000Z])
          Process.put({Repos, :fault}, {:notify_read, parent})
          send_message(ctx, body)
        end)

      assert_receive {:read, @sam, {:ok, _, _}}, 5_000
      assert Task.yield(task, 200) == nil
      Process.put(:resend, task)
      Router.dispatch_sited(command)
    end)

    assert {:ok, %{created: true}} = send_message(ctx, body)
    assert {:ok, %{replayed: true, indexed: false}} = Task.await(Process.get(:resend))
    assert length(writes(record(ctx))) == 1
  end

  test "a second add sees the recorded first add with its document row late", ctx do
    first = sam(ctx)

    handler =
      stale_after(WriteDocument, fn -> row(ctx, @sam) end, fn ->
        Oneiroi.Scope.platform(fn ->
          Repo.delete_all(
            from(d in Oneiroi.Seshat.Store.Document,
              where: d.resident_id == ^ctx.id and d.path == @sam
            )
          )
        end)
      end)

    assert {:ok, %{created: true, indexed: true}} = send_message(ctx, first)
    :telemetry.detach(handler)
    refute row(ctx, @sam)
    before = record(ctx)
    assert {:ok, %{replayed: true, indexed: false}} = send_message(ctx, first)
    assert record(ctx) == before
    refute row(ctx, @sam)

    next =
      Map.merge(first, %{
        "path" => @sam,
        "submission" => Ecto.UUID.generate(),
        "text" => "Thanks."
      })

    assert {:ok, %{created: false, changed: true}} = send_message(ctx, next)
    assert words(ctx, @sam) =~ ~r/Signed\..*Thanks\./s
    assert length(record(ctx).versions) == 2
  end
end

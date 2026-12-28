defmodule Oneiroi.Seshat.TaskThreadsTest do
  @moduledoc """
  A house queue task's threads (seshat#128 to #131, #133): its one task
  thread, opened with it and listed under Work, never on the house's
  shelf or in its unread; work document threads, a kind fixed at their
  opening; the link line a person's post in one adds to its task's
  thread; the platform's lines in the task's thread alone; a name there
  a session's, never a main chat's. The in-memory provider; no network.
  """
  use Oneiroi.DataCase, async: true
  use Oban.Testing, repo: Oneiroi.Repo

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Queue.HouseQueue
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Household.Handlers.QueueIndex
  alias Oneiroi.Seshat.Household.ReviewThreadWorker
  alias Oneiroi.Seshat.Household.TaskThreadWorker
  alias Oneiroi.Seshat.Sheet.TurnWorker
  alias Oneiroi.Seshat.Workspace
  alias Oneiroi.Seshat.Workspace.Files
  alias Oneiroi.SimaQian
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Commands.WorkRouter
  alias Oneiroi.Sunna.Events
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Queue.Service
  alias Oneiroi.Sunna.Work.Title

  @plan "human/andrew/plan.md"
  @notes "human/andrew/notes.md"

  setup do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)
    {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding")

    resident = fn name ->
      slug = "#{String.downcase(name)}-#{System.unique_integer([:positive])}"
      {:ok, id} = AgathosDaimon.create(name, slug, witness.id, andrew)
      Fixtures.agreed!(id, witness.id)
      {:ok, chat} = Kumbukumbu.main_session(id, witness.id, andrew)
      %{id: id, slug: slug, actor: Actor.new(:resident, id), chat: chat}
    end

    lily = resident.("Lily")
    scarlett = resident.("Scarlett")
    :ok = Gaia.name_witness(witness.id, "Andrew", andrew)
    house = "nest#{System.unique_integer([:positive])}"
    {:ok, _} = Seshat.household_name(andrew, house)

    for {path, title} <- [{@plan, "The plan"}, {@notes, "Notes"}] do
      {:ok, _} =
        Seshat.household_post(andrew, %{
          "kind" => "human",
          "path" => path,
          "title" => title,
          "content" => "Draft one."
        })
    end

    h = Gaia.household_of(andrew)
    :ok = Service.open_project(h, %{slug: "p", name: "P"}, andrew)

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      for r <- [lily, scarlett], do: File.rm_rf!(SimaQian.Backup.dir(r.id))
    end)

    {:ok, andrew: andrew, lily: lily, scarlett: scarlett, h: h, house: house}
  end

  # A task whose first step reviews `doc`, ready from its opening.
  defp task!(ctx, slug, doc) do
    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: slug,
          title: "Task #{slug}",
          outcome: "read",
          layers: [
            [
              %{
                name: "Read it",
                type: "review",
                assignee: "witness:#{ctx.andrew.id}",
                artifact: "house/#{ctx.house}:doc/#{doc}"
              }
            ]
          ]
        },
        ctx.andrew
      )

    n
  end

  defp opened!(ctx, n) do
    assert :ok =
             perform_job(TaskThreadWorker, %{"op" => "open", "household_id" => ctx.h, "task" => n})

    Seshat.task_thread_path(n)
  end

  defp replies(ctx, thread) do
    {:ok, t} = Seshat.household_read(ctx.andrew, thread)
    t.replies
  end

  defp run(name, args, r),
    do:
      Tools.run(name, Jason.encode!(args), %{
        resident_id: r.id,
        session_key: r.chat,
        turn_ref: "t",
        resident: r.actor
      })

  defp shelf_paths(ctx) do
    {:ok, shelf} = Seshat.household_shelf(ctx.andrew, 0)
    Enum.map(shelf.threads, & &1.path)
  end

  defp work_task(ctx, n, filter \\ %{}) do
    {:ok, %{tasks: tasks}} = Seshat.household_work_threads(ctx.andrew, Map.put(filter, :task, n))
    Enum.find(tasks, &(&1.number == n))
  end

  # seshat#128
  test "a task opened has its one thread; a second open answers the same thread", ctx do
    n = task!(ctx, "one", @plan)

    # Its opening asks for the thread, a moment later.
    :ok =
      QueueIndex.handle(
        %E.TaskOpened{actor: Actor.platform(), at: Clock.now(), id: ctx.h, number: n},
        %{event_number: 1}
      )

    assert_enqueued(worker: TaskThreadWorker, args: %{"op" => "open", "task" => n})

    thread = opened!(ctx, n)
    assert ^thread = opened!(ctx, n)
    assert thread == "threads/work-task-#{n}"

    assert {:ok, %{thread_kind: "task", task: ^n, replies: []}} =
             Seshat.household_read(ctx.andrew, thread)

    {:ok, view} = Files.view(Workspace.house(ctx.h))
    assert Files.work_thread_ids(view) == ["work-task-#{n}"]
  end

  # seshat#128
  test "a member's post in a task's thread is Work's: never the house's shelf or unread", ctx do
    n = task!(ctx, "two", @plan)
    thread = opened!(ctx, n)

    # The witness's first looks set both baselines.
    {:ok, %{count: 0}} = Seshat.household_unread(ctx.andrew)
    {:ok, %{count: 0}} = Seshat.household_work_unread(ctx.andrew)
    Clock.Fake.advance(60)

    # Outside any turn: a task's thread runs no beats.
    assert {:ok, %{thread: ^thread}} =
             Seshat.household_reply(ctx.lily.actor, thread, %{"content" => "Kingfishers today."})

    assert {:ok, house} = Seshat.household_unread(ctx.andrew)
    assert house.count == 0
    refute Map.has_key?(house.threads, thread)
    refute thread in shelf_paths(ctx)

    assert {:ok, %{results: []}} =
             Seshat.household_search(ctx.andrew, "Kingfishers", "everything")

    assert {:ok, %{count: 1, threads: %{^thread => 1}}} = Seshat.household_work_unread(ctx.andrew)

    assert %{thread: %{path: ^thread, thread_kind: "task", unread: 1, replies: 1}} =
             work_task(ctx, n)

    # A work document thread is listed under its task, never on the shelf.
    {:ok, %{path: doc_thread, thread_kind: "work_doc"}} =
      Seshat.household_post(ctx.andrew, %{
        "doc" => @plan,
        "task" => n,
        "content" => "Notes on it."
      })

    refute doc_thread in shelf_paths(ctx)

    assert %{doc_threads: [%{path: ^doc_thread, thread_kind: "work_doc", doc: @plan}]} =
             work_task(ctx, n)

    # Read up to now under Work's own mark; the house's is untouched.
    :ok = Seshat.household_mark_seen(ctx.andrew, thread, Clock.now(), :work)
    assert {:ok, %{threads: threads}} = Seshat.household_work_unread(ctx.andrew)
    refute Map.has_key?(threads, thread)
  end

  # seshat#129
  test "a document thread's kind is fixed where it came from, and its context lists each", ctx do
    # A resident's promotion for a task opens the task's work document thread.
    {:ok, _} =
      Seshat.write(
        ctx.lily.id,
        "design/note.md",
        "---\ntitle: A note\n---\n\nWords.\n",
        ctx.lily.actor
      )

    n = task!(ctx, "promo", @plan)

    assert {:ok, %{path: copy, thread: promoted}} =
             Seshat.household_promote(ctx.lily.actor, "design/note.md", %{"task" => n})

    assert {:ok, %{thread_kind: "work_doc", task: ^n}} =
             Seshat.household_read(ctx.andrew, promoted)

    # The witness starts a thread on a document no task cites: the house's.
    {:ok, %{path: house_thread, thread_kind: "house"}} =
      Seshat.household_post(ctx.andrew, %{"doc" => @notes, "content" => "On the notes."})

    assert {:ok, %{thread_kind: "house", task: nil}} =
             Seshat.household_read(ctx.andrew, house_thread)

    # A task citing it later leaves it the house's.
    _m = task!(ctx, "cites-notes", @notes)
    assert {:ok, %{thread_kind: "house"}} = Seshat.household_read(ctx.andrew, house_thread)
    assert house_thread in shelf_paths(ctx)
    assert {:ok, %{path: ^house_thread}} = Seshat.household_doc_thread(ctx.andrew, @notes)

    # The copy carries both kinds once the witness starts its house thread.
    Clock.Fake.advance(86_400)

    {:ok, %{path: copy_house, thread_kind: "house"}} =
      Seshat.household_post(ctx.andrew, %{"doc" => copy, "content" => "For the house."})

    assert {:ok, threads} = Seshat.household_doc_threads(ctx.andrew, copy)

    assert Enum.sort(threads) ==
             Enum.sort([
               %{path: promoted, title: "On A note", thread_kind: "work_doc", task: n},
               %{path: copy_house, title: "On A note", thread_kind: "house", task: nil}
             ])
  end

  # seshat#130
  test "a person's post in a work document thread adds one link line to its task's thread",
       ctx do
    n = task!(ctx, "links", @plan)
    thread = opened!(ctx, n)
    {:ok, %{count: 0}} = Seshat.household_work_unread(ctx.andrew)
    Clock.Fake.advance(60)

    long = String.duplicate("The window case matters here. ", 6)

    {:ok, %{path: doc_thread}} =
      Seshat.household_post(ctx.andrew, %{"doc" => @plan, "task" => n, "content" => long})

    assert [%{by_kind: "link", link: link, body: body}] = replies(ctx, thread)
    assert %{thread: ^doc_thread, reply: 0, doc: @plan, author: "Andrew"} = link
    assert body =~ "Andrew in #{@plan}: The window case matters here."
    assert String.ends_with?(String.trim(body), "…")

    {:ok, %{number: r}} =
      Seshat.household_reply(ctx.lily.actor, doc_thread, %{"content" => "Agreed, and the door."})

    assert [_, %{by_kind: "link", link: %{reply: ^r, author: "Lily"}}] = replies(ctx, thread)

    # The link lines are no one's posts: only Lily's reply is unread.
    assert {:ok, %{count: 1, threads: unread}} = Seshat.household_work_unread(ctx.andrew)
    assert unread == %{doc_thread => 1}

    # A house document thread on the linked document adds none.
    {:ok, %{thread_kind: "house"}} =
      Seshat.household_post(ctx.andrew, %{"doc" => @plan, "content" => "House talk."})

    assert length(replies(ctx, thread)) == 2
  end

  # seshat#131
  test "an edit's draft line goes in each task with a step on it, never a document thread",
       ctx do
    n = task!(ctx, "a", @plan)
    m = task!(ctx, "b", @plan)
    other = task!(ctx, "c", @notes)

    {:ok, %{path: house_thread}} =
      Seshat.household_post(ctx.andrew, %{"doc" => @plan, "content" => "Thoughts?"})

    {:ok, %{path: work_thread}} =
      Seshat.household_post(ctx.andrew, %{"doc" => @plan, "task" => n, "content" => ""})

    before = replies(ctx, house_thread)
    Clock.Fake.advance(86_400)
    {:ok, %{commit: second}} = Seshat.household_edit(ctx.andrew, @plan, %{"content" => "Two."})

    for t <- [n, m] do
      assert [%{by_kind: "platform", body: body}] = replies(ctx, Seshat.task_thread_path(t))
      assert body =~ "Draft changed on #{@plan}:"
      assert body =~ String.slice(second, 0, 12)
    end

    assert replies(ctx, house_thread) == before
    assert replies(ctx, work_thread) == []

    # A document no task works on gets no line anywhere.
    {:ok, _} =
      Seshat.household_post(ctx.andrew, %{
        "kind" => "human",
        "path" => "human/andrew/aside.md",
        "content" => "Aside."
      })

    Clock.Fake.advance(86_400)
    {:ok, _} = Seshat.household_edit(ctx.andrew, "human/andrew/aside.md", %{"content" => "Two."})
    # (Its thread may be open by now, from its opening: no line in it.)
    assert match?({:error, _}, Seshat.household_read(ctx.andrew, Seshat.task_thread_path(other))) or
             replies(ctx, Seshat.task_thread_path(other)) == []

    assert length(replies(ctx, Seshat.task_thread_path(n))) == 1
  end

  # seshat#131
  test "a repin, a review's decision and a merge are lines in the task's thread alone", ctx do
    n = task!(ctx, "lines", @plan)

    {:ok, %{path: house_thread}} =
      Seshat.household_post(ctx.andrew, %{"doc" => @plan, "content" => "Thoughts?"})

    repin = %E.ArtifactRepointed{
      actor: Actor.platform(),
      at: Clock.now(),
      id: ctx.h,
      task: n,
      act: "#{n}.1",
      from: "lily:design/plan.md",
      to: "house/#{ctx.house}:doc/#{@plan}",
      acts: ["#{n}.2"]
    }

    merged = %E.MergedByPlatform{
      actor: Actor.platform(),
      at: Clock.now(),
      id: ctx.h,
      task: n,
      act: "#{n}.3",
      pr: "https://github.com/o/r/pull/9",
      sha: "abcdef1234567890",
      gate: "Its review approved this head."
    }

    for {event, number} <- [{repin, 41}, {merged, 42}] do
      :ok = QueueIndex.handle(event, %{event_number: number})
    end

    jobs = all_enqueued(worker: TaskThreadWorker)
    lines = Enum.filter(jobs, &(&1.args["op"] == "line"))
    assert length(lines) == 2

    # A replayed handler or a retried job writes each once.
    for job <- lines ++ lines, do: assert(:ok = perform_job(TaskThreadWorker, job.args))

    :ok =
      ReviewThreadWorker.run(%{
        "household_id" => ctx.h,
        "task" => n,
        "act" => "#{n}.1",
        "outcome" => "changes",
        "pin" => "4e1c9a2",
        "note" => "Name the window case.",
        "actor_kind" => "witness",
        "actor_id" => ctx.andrew.id,
        "event" => 43
      })

    bodies = Enum.map(replies(ctx, Seshat.task_thread_path(n)), & &1.body)
    assert Enum.count(bodies) == 3
    assert Enum.any?(bodies, &(&1 =~ "Pin changed: #{n}.1's promotion moved #{n}.2"))

    assert Enum.any?(
             bodies,
             &(&1 =~ "Merged by the platform: https://github.com/o/r/pull/9 at abcdef123456")
           )

    assert Enum.any?(bodies, &(&1 =~ "Read it: changes asked on @4e1c9a2, by Andrew."))
    assert replies(ctx, house_thread) == []
  end

  # seshat/turns#3: a plain name in a task's thread is a session's, never
  # a main chat's; one not on the task wakes nobody, and the writer is told.
  test "a name in a task's thread reaches no main chat; one not on the task is named back",
       ctx do
    n = task!(ctx, "ask", @plan)
    thread = opened!(ctx, n)

    said =
      run(
        "household_reply",
        %{thread: thread, content: "@Andrew @Scarlett is this right?"},
        ctx.lily
      )

    assert said =~ "Replied in #{thread}"
    assert said =~ "Scarlett is not on task ##{n}, so naming her woke nobody."

    assert [%{body: "@Andrew @Scarlett is this right?\n"}] = replies(ctx, thread)
    assert all_enqueued(worker: TurnWorker) == []

    # The witness's reply there carries the note too.
    assert {:ok, %{note: "Scarlett is not on task" <> _}} =
             Seshat.household_reply(ctx.andrew, thread, %{"content" => "@Scarlett, see above."})

    assert all_enqueued(worker: TurnWorker) == []

    # The same mention in a house thread wakes her: on the sheet, a
    # mention wake (gaia#74).
    {:ok, house} =
      Seshat.household_post(ctx.andrew, %{
        "title" => "Dinner",
        "content" => "@Scarlett, see above."
      })

    refute Map.has_key?(house, :note)
    assert [job] = all_enqueued(worker: TurnWorker)
    assert job.args["sheet_mention"] == ctx.scarlett.id
  end

  defp note!(ctx, path),
    do: Seshat.write(ctx.lily.id, path, "---\ntitle: A note\n---\n\nWords.\n", ctx.lily.actor)

  # Her file in the common room, so the house's audience may have it.
  defp common!(ctx, path) do
    said =
      run("document_classify", %{path: path, domain: "none", note: "its words are"}, ctx.lily)

    assert said =~ "Classified", said
  end

  defp kind_of(ctx, thread) do
    {:ok, t} = Seshat.household_read(ctx.andrew, thread)
    {t.thread_kind, t.task}
  end

  # seshat#129, the witness's answer to queue question 50.19
  test "a promote or post by the task's step opens its work document thread; by hand, the house's",
       ctx do
    n = task!(ctx, "promote", @plan)

    # The platform's promote step, carrying its task.
    {:ok, _} = note!(ctx, "design/step.md")

    assert {:ok, %{thread: by_step}} =
             HouseQueue.promote(ctx.lily.actor, "design/step.md", ctx.h, n, "#{n}.1", %{})

    assert kind_of(ctx, by_step) == {"work_doc", n}

    # From inside the task's work session.
    {:ok, _} = note!(ctx, "design/session.md")

    {:ok, key} =
      Kumbukumbu.open_session(ctx.lily.id, "work", "brain", [ctx.andrew.id], Actor.platform(),
        label: "##{n} a task · #{n}.1",
        work: Title.session_work(%{task: n, act: "#{n}.1", household: ctx.h})
      )

    {:ok, _} =
      WorkRouter.dispatch(%Commands.StartActivityRun{
        actor: Actor.platform(),
        at: Clock.now(),
        id: ctx.lily.id,
        run_id: key,
        household: ctx.h,
        task: n,
        act: "#{n}.1",
        session_key: key,
        day: "2026-10-26"
      })

    common!(ctx, "design/session.md")
    said = run("household_promote", %{path: "design/session.md"}, %{ctx.lily | chat: key})
    assert said =~ "Its document post is", said
    [_, from_session] = Regex.run(~r/Its document post is (threads\/[^.\s]+)/, said)
    assert kind_of(ctx, from_session) == {"work_doc", n}

    # A document post from the same session answers the task's work
    # document thread on it, outside any turn.
    said =
      run("household_post", %{doc: @notes, content: "From the step."}, %{ctx.lily | chat: key})

    [_, posted] = Regex.run(~r/Posted (threads\/[^.\s]+)/, said)
    assert kind_of(ctx, posted) == {"work_doc", n}

    # By hand, from her main chat, in her turn on the house's sheet.
    {:ok, _} = Seshat.household_register(ctx.lily.actor)
    {:ok, _} = note!(ctx, "design/hand.md")
    common!(ctx, "design/hand.md")
    said = run("household_promote", %{path: "design/hand.md"}, ctx.lily)
    assert said =~ "Its document post is", said
    [_, by_hand] = Regex.run(~r/Its document post is (threads\/[^.\s]+)/, said)
    assert kind_of(ctx, by_hand) == {"house", nil}
  end

  # seshat#131, the witness's answer to queue question 50.17
  test "a work run's own start and end are no lines in the task's thread", ctx do
    n = task!(ctx, "runs", @plan)

    for event <- [
          %Events.ActivityRunStarted{
            actor: Actor.platform(),
            at: Clock.now(),
            id: ctx.lily.id,
            run_id: "k",
            household: ctx.h,
            task: n,
            act: "#{n}.1",
            session_key: "k",
            day: "2026-10-26"
          },
          %Events.ActivityRunEnded{actor: Actor.platform(), at: Clock.now(), id: ctx.lily.id}
        ] do
      :ok = QueueIndex.handle(event, %{event_number: 9})
    end

    refute Enum.any?(all_enqueued(worker: TaskThreadWorker), &(&1.args["op"] == "line"))
  end

  # seshat#131, sunna#188 (the witness's answer to 50.17): her session's
  # claim and release are one line each in the task's thread, once
  # however often the event is handled; a succession's session none.
  test "her task session's claim and release are one line each in the task's thread", ctx do
    n = task!(ctx, "session", @plan)

    opened = %Events.WorkSessionOpened{
      actor: Actor.platform(),
      at: Clock.now(),
      id: ctx.lily.id,
      session_key: "s",
      space: "house",
      task: n,
      act: "#{n}.1"
    }

    released = %Events.WorkSessionReleased{
      actor: Actor.platform(),
      at: Clock.now(),
      id: ctx.lily.id,
      session_key: "s",
      space: "house",
      task: n,
      reason: "complete"
    }

    elsewhere = %{opened | space: "succession:lily-1"}

    for {event, number} <- [{opened, 61}, {released, 62}, {elsewhere, 63}] do
      :ok = QueueIndex.handle(event, %{event_number: number})
    end

    lines = Enum.filter(all_enqueued(worker: TaskThreadWorker), &(&1.args["op"] == "line"))
    assert length(lines) == 2

    for job <- lines ++ lines, do: assert(:ok = perform_job(TaskThreadWorker, job.args))

    bodies = Enum.map(replies(ctx, Seshat.task_thread_path(n)), & &1.body)

    assert bodies |> Enum.map(&String.trim/1) |> Enum.sort() == [
             "Lily claimed her session on this task.",
             "Lily released her session on this task (complete)."
           ]
  end

  # sunna/wakes#5 through seshat#128: a person's post in a task's thread
  # or a work document thread starts that thread's round, each counted
  # apart; her own main-chat post joins the one running.
  test "a person's post in a task's thread or a work document thread starts its round", ctx do
    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: "wake",
          title: "Task wake",
          outcome: "read",
          layers: [[%{name: "Draft it", type: "draft", assignee: "resident:#{ctx.lily.id}"}]]
        },
        ctx.andrew
      )

    thread = opened!(ctx, n)
    turns = Oneiroi.Sunna.Work.TaskTurnWorker
    posts = Oneiroi.Sunna.Wakes.TaskPostWorker

    {:ok, %{number: reply}} =
      Seshat.household_reply(ctx.andrew, thread, %{"content" => "Start with the intro."})

    assert_enqueued(
      worker: turns,
      args: %{
        "task" => n,
        "resident_id" => ctx.lily.id,
        "kind" => "round",
        "thread" => thread,
        "reply" => reply
      }
    )

    {:ok, %{path: doc_thread}} =
      Seshat.household_post(ctx.andrew, %{"doc" => @plan, "task" => n, "content" => "See here."})

    assert_enqueued(
      worker: turns,
      args: %{
        "task" => n,
        "resident_id" => ctx.lily.id,
        "kind" => "round",
        "thread" => doc_thread
      }
    )

    # Her own post, from her main chat, joins the round running there: no
    # second round, no wake, no context letter.
    {:ok, %{number: hers}} =
      Seshat.household_reply(ctx.lily.actor, thread, %{"content" => "On it."})

    assert [%{thread: ^thread, pass: 1}, %{thread: ^doc_thread}] =
             Enum.sort_by(Oneiroi.Sunna.task_rounds(ctx.h, n), &(&1.thread != thread))

    refute_enqueued(worker: posts, args: %{"ref" => "post:#{thread}##{hers}"})
    refute_enqueued(worker: posts, args: %{"ref" => "post:#{thread}##{reply}"})
  end
end

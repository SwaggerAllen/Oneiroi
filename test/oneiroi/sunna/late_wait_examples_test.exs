defmodule Oneiroi.Sunna.LateWaitExamplesTest do
  @moduledoc """
  sunna/queue#61's acceptance examples for a late wait, run through the
  queue's service, its projection and its reads (sunna/queue#55 to #60,
  client#90's server read): each test names the examples it runs, by
  number. The merge and release examples (17, 18, 20 to 22, 24, 25 and 28) run in
  `Oneiroi.Brain.AutoMergeTest`, beside the merge's own fixtures; the
  classification test reads the task router's dispatch list.
  """
  # Sync: reads and writes the event store across task streams, and the
  # release manager's clearing is eventual.
  use Oneiroi.DataCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Queue.Service
  alias Oneiroi.Sunna.Queue.Task.Waits
  alias Oneiroi.Sunna.Wakes.TaskSessionWorker
  alias Oneiroi.Sunna.Work.Loop

  @doc_cite "lily:design/x"

  setup do
    witness = Fixtures.account!()
    lily = Fixtures.resident!(witness)
    scarlett = Fixtures.resident!(witness)
    andrew = Actor.new(:witness, witness.id)
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", andrew)

    for r <- [lily, scarlett] do
      Fixtures.agreed!(r.id, witness.id)
      {:ok, dir} = Oneiroi.SimaQian.repository_dir(r.id)
      on_exit(fn -> File.rm_rf!(dir) end)
      on_exit(fn -> Fake.clear(for: r.id) end)
      Fake.script(fn _request -> {:ok, "On it."} end, for: r.id)
    end

    h = witness.id
    :ok = Service.open_project(h, %{slug: "q", name: "Q"}, andrew)

    %{
      h: h,
      andrew: andrew,
      lily: Actor.new(:resident, lily.id, "fake/model"),
      lily_id: lily.id,
      scarlett: Actor.new(:resident, scarlett.id, "fake/model"),
      scarlett_id: scarlett.id,
      a_lily: "resident:#{lily.id}",
      a_scarlett: "resident:#{scarlett.id}",
      a_andrew: "witness:#{witness.id}"
    }
  end

  defp open(ctx, slug, layers) do
    {:ok, n} =
      Fixtures.queue_open_task(
        ctx.h,
        %{project: "q", slug: slug, title: slug, outcome: "the #{slug}", layers: layers},
        ctx.lily
      )

    n
  end

  defp step(who, type \\ "draft"),
    do: %{name: "#{type} it", type: type, assignee: who, artifact: @doc_cite}

  # The task waited on: one step of the witness's, completed by finishing it.
  defp blocker(ctx, slug), do: open(ctx, slug, [[step(ctx.a_andrew)]])

  defp complete(ctx, on) do
    :ok = Service.take(ctx.h, on, "#{on}.1", ctx.andrew)
    :ok = Service.finish(ctx.h, on, "#{on}.1", %{note: "done"}, ctx.andrew)
  end

  defp wait(ctx, n, on), do: Service.set_task_wait(ctx.h, n, on, "needs its work", ctx.andrew)

  defp unwait(ctx, n, on, note \\ "it no longer needs it"),
    do: Service.clear_task_wait(ctx.h, n, on, note, ctx.andrew)

  defp arrange(ctx, tasks),
    do:
      :ok =
        Sunna.queue_arrange(
          ctx.h,
          for(t <- tasks, do: %{"task" => t, "open" => true}),
          ctx.andrew
        )

  defp banner(ctx, n), do: Map.get(Reads.wait_banners(ctx.h, [n]), n)
  defp row(ctx, n), do: Reads.task(ctx.h, n).task

  defp act(ctx, n, id),
    do: Enum.find(List.flatten(Reads.task(ctx.h, n).layers), &(&1.act_id == id))

  defp waits(ctx, n),
    do: ctx.h |> Reads.task_waits([n]) |> Map.get(n, []) |> Enum.map(& &1.number)

  defp offered(ctx, who), do: Enum.map(Reads.waiting_on(ctx.h, who).ready, & &1.act)

  defp history(ctx, n), do: Enum.map(Reads.task(ctx.h, n).history, & &1.what)
  defp count(ctx, n, what), do: Enum.count(history(ctx, n), &(&1 == what))

  defp cleared(ctx, n), do: eventually(fn -> waits(ctx, n) end, &(&1 == []))

  defp clear_jobs do
    Oneiroi.Scope.platform(fn ->
      Oneiroi.Repo.delete_all(from(j in Oban.Job, where: j.worker == "Oneiroi.Sunna.Work.Worker"))
    end)
  end

  # ---- seen ----

  test "1, 2 (sunna/queue#55, client#90): an active step keeps going under the banner; a ready review is offered by no line",
       ctx do
    on = blocker(ctx, "on")
    n = open(ctx, "t", [[step(ctx.a_lily), step(ctx.a_scarlett, "review")]])
    arrange(ctx, [n, on])
    :ok = Service.take(ctx.h, n, "#{n}.1", ctx.lily)
    assert "#{n}.2" in offered(ctx, ctx.a_scarlett)
    :ok = wait(ctx, n, on)

    assert %{state: "started", steps: [one], words: words} = banner(ctx, n)
    assert one == "#{n}.1"

    assert words ==
             "Blocked by ##{on}. #{n}.1 keeps going; what follows it waits until ##{on} clears. Nothing was cancelled."

    refute "#{n}.2" in offered(ctx, ctx.a_scarlett)

    # The review alone, nothing started: unstarted steps wait.
    r = open(ctx, "r", [[step(ctx.a_scarlett, "review")]])
    :ok = wait(ctx, r, on)
    assert %{state: "unstarted", words: words} = banner(ctx, r)
    assert words == "Blocked by ##{on}. Unstarted steps wait."
    refute "#{r}.1" in offered(ctx, ctx.a_scarlett)
  end

  test "3 (client#90): a listening step keeps going under the wait banner", ctx do
    on = blocker(ctx, "on")
    n = open(ctx, "t", [[step(ctx.a_lily)]])
    id = "#{n}.1"
    :ok = Service.take(ctx.h, n, id, ctx.lily)
    event = %{kind: "external", number: 1, request: %{status: "asked"}}
    assert {:ok, _} = Sunna.queue_listen(ctx.h, n, id, %{events: [event]}, ctx.lily)

    :ok = wait(ctx, n, on)
    assert %{status: "listening"} = act(ctx, n, id)
    assert %{state: "started", steps: [^id], words: words} = banner(ctx, n)

    assert words ==
             "Blocked by ##{on}. #{id} keeps going; what follows it waits until ##{on} clears. Nothing was cancelled."
  end

  test "3, 4 (client#90): a step resting on a question shows the banner; a stuck step stands beside it, apart",
       ctx do
    on = blocker(ctx, "on")
    n = open(ctx, "t", [[step(ctx.a_lily), step(ctx.a_lily)]])
    :ok = Service.take(ctx.h, n, "#{n}.1", ctx.lily)

    {:ok, _} =
      Service.add_question(
        ctx.h,
        n,
        %{asks: "#{n}.1", answerer: ctx.a_andrew, decision: "Keep it?", lean: "Yes."},
        ctx.lily
      )

    :ok = Service.block(ctx.h, n, "#{n}.2", "the key is missing", nil, ctx.lily)
    :ok = wait(ctx, n, on)

    assert %{words: words, stuck: [stuck]} = banner(ctx, n)
    assert words =~ "Blocked by ##{on}."
    refute words =~ "Stuck"
    assert stuck == %{act: "#{n}.2", words: "Stuck: the key is missing (#{n}.2)"}
  end

  # sunna/queue#61 example 13 through the read path: a step whose run ended
  # without finishing rests on an ordinary wait as on a spin-off's, read as
  # resting, not now, and until the wait clears; lifted at the clear.
  test "13 (sunna/queue#55): a run that can't go on rests on the wait, read as resting until it clears",
       ctx do
    on = blocker(ctx, "on")
    n = open(ctx, "t", [[step(ctx.a_lily)]])
    :ok = Service.take(ctx.h, n, "#{n}.1", ctx.lily)
    :ok = wait(ctx, n, on)
    assert {:ok, :rested} = Service.rest_step(ctx.h, n, "#{n}.1", "run-1")

    w = Reads.waiting_on(ctx.h, ctx.a_lily)
    card = Enum.find(w.now ++ w.ready ++ w.later, &(&1.act == "#{n}.1"))
    assert %{rest: %{waits_on: [^on]}} = card
    assert Reads.resting?(card)
    refute Reads.now?(card)

    :ok = unwait(ctx, n, on)
    assert act(ctx, n, "#{n}.1").status == "active"
    w = Reads.waiting_on(ctx.h, ctx.a_lily)
    card = Enum.find(w.now ++ w.ready ++ w.later, &(&1.act == "#{n}.1"))
    refute Reads.resting?(card)
  end

  # ---- set late ----

  test "5 (sunna/queue#55): a wait set on started work changes no status, withdraws no question, and tells each holder of a started step once",
       ctx do
    on = blocker(ctx, "on")
    other = blocker(ctx, "other")
    n = open(ctx, "t", [[step(ctx.a_lily), step(ctx.a_lily)], [step(ctx.a_scarlett)]])
    :ok = Service.take(ctx.h, n, "#{n}.1", ctx.lily)
    :ok = Service.take(ctx.h, n, "#{n}.2", ctx.lily)

    {:ok, _} =
      Service.add_question(
        ctx.h,
        n,
        %{asks: "#{n}.1", answerer: ctx.a_andrew, decision: "Keep it?", lean: "Yes."},
        ctx.lily
      )

    :ok = wait(ctx, n, on)
    assert %{status: "active"} = act(ctx, n, "#{n}.1")
    assert %{status: "active"} = act(ctx, n, "#{n}.2")
    assert %{status: "pending"} = act(ctx, n, "#{n}.3")
    assert [%{status: "open"}] = Reads.task(ctx.h, n).questions

    assert posts(ctx, n, on) == [ctx.lily_id]
    [post] = posts_of(ctx, n)
    assert post.args["about"]["line"] =~ "#{n}.1, #{n}.2 keep going and may finish"
    assert post.args["about"]["line"] =~ "Nothing was cancelled."

    # A second wait: one more notice.
    :ok = wait(ctx, n, other)
    assert posts(ctx, n, other) == [ctx.lily_id]
    assert length(posts_of(ctx, n)) == 2
  end

  # The "waited" job for the wait on `on` run, and the residents its
  # posts went to.
  defp posts(ctx, n, on) do
    args = %{"step" => "waited", "task" => n, "on" => on}
    assert_enqueued([worker: TaskSessionWorker, args: args], 5_000)
    [job] = all_enqueued(worker: TaskSessionWorker, args: args)
    before = posts_of(ctx, n)
    :ok = perform_job(TaskSessionWorker, job.args)

    for p <- posts_of(ctx, n) -- before,
        id <- [ctx.lily_id, ctx.scarlett_id],
        p.args["recipient"] =~ id,
        do: id
  end

  defp posts_of(_ctx, n),
    do: all_enqueued(worker: Oneiroi.Sunna.Wakes.TaskPostWorker, args: %{"task" => n})

  test "6, 7 (sunna/queue#56): a step ready and offered before the wait is claimed by no line after it, the claim racing the wait included",
       ctx do
    on = blocker(ctx, "on")
    n = open(ctx, "t", [[step(ctx.a_scarlett)]])
    arrange(ctx, [n, on])
    act_id = "#{n}.1"
    assert act_id in offered(ctx, ctx.a_scarlett)
    :ok = wait(ctx, n, on)

    w = Reads.waiting_on(ctx.h, ctx.a_scarlett)
    refute act_id in Enum.map(w.ready, & &1.act)
    assert [%{explanation: "waits on task #" <> _}] = Enum.filter(w.later, &(&1.act == act_id))
    assert {:rested, _} = Loop.check(ctx.scarlett_id)

    # The line's claim, made after its read and after the wait: refused.
    assert {:error, %{details: details}} =
             Service.take(ctx.h, n, act_id, ctx.scarlett, line: true)

    assert details[:waits] == true
    assert %{status: "pending", view: "ready"} = act(ctx, n, act_id)

    # By hand, the same take is hers to make (sunna/queue#55).
    assert :ok = Service.take(ctx.h, n, act_id, ctx.scarlett)
    clear_jobs()
  end

  test "11, 12 (sunna/queue#55, #57, #58): a finish by hand is recorded; one that would complete the task is held, and takes effect once when the wait clears",
       ctx do
    on = blocker(ctx, "on")
    n = open(ctx, "t", [[step(ctx.a_lily)], [step(ctx.a_lily)]])
    dep = blocker(ctx, "dep")
    :ok = Service.set_task_wait(ctx.h, dep, n, "after t", ctx.andrew)
    :ok = Service.take(ctx.h, n, "#{n}.1", ctx.lily)
    :ok = wait(ctx, n, on)

    # 11: recorded, and the next layer opens, offered to no one.
    :ok = Service.finish(ctx.h, n, "#{n}.1", %{note: "drafted"}, ctx.lily)
    assert %{status: "done"} = act(ctx, n, "#{n}.1")
    assert %{view: "ready"} = act(ctx, n, "#{n}.2")
    refute "#{n}.2" in offered(ctx, ctx.a_lily)

    # 12: the last step finished by hand is recorded and held.
    :ok = Service.take(ctx.h, n, "#{n}.2", ctx.lily)
    :ok = Service.finish(ctx.h, n, "#{n}.2", %{note: "done"}, ctx.lily)

    assert %{status: "active", held_close: %{"why" => "wait", "note" => note}} =
             act(ctx, n, "#{n}.2")

    assert note == "Recorded; it takes effect when ##{on} clears."
    assert %{status: "open"} = row(ctx, n)
    assert waits(ctx, dep) == [n]
    assert %{state: "close_held", steps: [_]} = banner(ctx, n)

    complete(ctx, on)
    assert [] = cleared(ctx, n)

    assert %{status: "done", held_close: nil} =
             eventually(fn -> act(ctx, n, "#{n}.2") end, &(&1.status == "done"))

    assert %{status: "complete"} = row(ctx, n)
    assert count(ctx, n, "completed") == 1
    assert [] = cleared(ctx, dep)
    assert banner(ctx, n) == nil
  end

  # ---- waivers ----

  test "14 (sunna/queue#57, #59): a standing waiver waives nothing while the task waits; at the clear the review is waived under it",
       ctx do
    on = blocker(ctx, "on")
    n = open(ctx, "t", [[step(ctx.a_lily)], [step(ctx.a_scarlett, "review")]])
    :ok = Service.stand_waiver(ctx.h, n, nil, ctx.scarlett)
    :ok = Service.take(ctx.h, n, "#{n}.1", ctx.lily)
    :ok = wait(ctx, n, on)
    :ok = Service.finish(ctx.h, n, "#{n}.1", %{note: "drafted"}, ctx.lily)

    assert %{view: "ready", waived_by: nil} = act(ctx, n, "#{n}.2")
    refute "#{n}.2" in offered(ctx, ctx.a_scarlett)

    :ok = unwait(ctx, n, on)

    assert %{waived_by: by} = act(ctx, n, "#{n}.2")
    assert by == ctx.a_scarlett
    assert %{status: "complete"} = row(ctx, n)
    assert count(ctx, n, "completed") == 1
  end

  test "15 (sunna/queue#56): a review assigned to a holder of a standing waiver while the task waits is waived only at the clear",
       ctx do
    on = blocker(ctx, "on")

    n =
      open(ctx, "t", [
        [step(ctx.a_lily), step(ctx.a_andrew, "review")],
        [step(ctx.a_scarlett, "review")]
      ])

    :ok = Service.stand_waiver(ctx.h, n, nil, ctx.scarlett)
    :ok = Service.take(ctx.h, n, "#{n}.1", ctx.lily)
    :ok = wait(ctx, n, on)
    :ok = Service.assign(ctx.h, n, "#{n}.2", ctx.a_scarlett, nil, ctx.andrew)
    assert %{assignee: a, waived_by: nil} = act(ctx, n, "#{n}.2")
    assert a == ctx.a_scarlett

    :ok = unwait(ctx, n, on)
    assert %{waived_by: by} = act(ctx, n, "#{n}.2")
    assert by == ctx.a_scarlett
    assert %{status: "active"} = act(ctx, n, "#{n}.1")
  end

  test "16 (sunna/queue#55): Waive all my reviews while the task waits waives her live reviews at once, holding the one that would complete it",
       ctx do
    on = blocker(ctx, "on")
    n = open(ctx, "t", [[step(ctx.a_scarlett, "review"), step(ctx.a_lily)], [step(ctx.a_andrew)]])
    :ok = wait(ctx, n, on)
    :ok = Service.stand_waiver(ctx.h, n, nil, ctx.scarlett)
    assert %{waived_by: by, held_close: nil} = act(ctx, n, "#{n}.1")
    assert by == ctx.a_scarlett

    last = open(ctx, "last", [[step(ctx.a_scarlett, "review")]])
    :ok = wait(ctx, last, on)
    :ok = Service.stand_waiver(ctx.h, last, nil, ctx.scarlett)
    assert %{held_close: %{"why" => "wait"}} = act(ctx, last, "#{last}.1")
    assert %{status: "open"} = row(ctx, last)

    :ok = unwait(ctx, last, on)
    assert %{status: "complete"} = row(ctx, last)
    assert count(ctx, last, "completed") == 1
  end

  # ---- completion held, cleared ----

  test "22, 23, 26 (sunna/queue#58, #59): completion held; still commandable; one clearing of two reconciles nothing; the last, once, in order",
       ctx do
    on = blocker(ctx, "on")
    second = blocker(ctx, "second")
    n = open(ctx, "t", [[step(ctx.a_lily)]])
    :ok = Service.take(ctx.h, n, "#{n}.1", ctx.lily)
    :ok = wait(ctx, n, on)
    :ok = Service.finish(ctx.h, n, "#{n}.1", %{note: "done"}, ctx.lily)

    # 23: a note and a second wait, both accepted.
    :ok = Service.note_task(ctx.h, n, "a note while it waits", ctx.lily)
    :ok = wait(ctx, n, second)

    complete(ctx, on)
    assert eventually(fn -> waits(ctx, n) end, &(&1 == [second])) == [second]
    assert %{status: "open"} = row(ctx, n)
    assert count(ctx, n, "completed") == 0

    complete(ctx, second)
    assert [] = cleared(ctx, n)
    assert %{status: "complete"} = eventually(fn -> row(ctx, n) end, &(&1.status == "complete"))
    assert count(ctx, n, "completed") == 1

    # 26: the clearing, the close taken up, then the completion.
    h = history(ctx, n)

    last_clear =
      h
      |> Enum.with_index()
      |> Enum.filter(&(elem(&1, 0) == "no longer waits"))
      |> List.last()
      |> elem(1)

    done = Enum.find_index(h, &(&1 == "done"))
    completed = Enum.find_index(h, &(&1 == "completed"))
    assert last_clear < completed
    assert done == nil or last_clear < done

    # sunna/queue#49 with #510: every row this wait's events wrote, the
    # several rows of the clearing's reconciliation included, names its
    # event and its place among that event's rows, and the task's read
    # gives them in the order they happened.
    rows = Reads.task(ctx.h, n).history
    assert Enum.all?(rows, &(is_integer(&1.event_number) and is_integer(&1.ordinal)))
    assert rows == Enum.sort_by(rows, &{&1.at, &1.event_number, &1.ordinal})
    assert length(Enum.uniq_by(rows, &{&1.event_number, &1.ordinal})) == length(rows)

    tail = Enum.drop(rows, last_clear)
    keys = Enum.map(tail, &{&1.event_number, &1.ordinal})
    assert keys == Enum.sort(keys)
    assert Enum.map(tail, & &1.what) |> Enum.take(1) == ["no longer waits"]
    assert List.last(Enum.map(tail, & &1.what)) == "completed"
  end

  test "22, 27 (sunna/queue#59): Stop waiting with a note records the note, then the completion, and nothing later completes it twice",
       ctx do
    on = blocker(ctx, "on")
    n = open(ctx, "t", [[step(ctx.a_lily)]])
    :ok = Service.take(ctx.h, n, "#{n}.1", ctx.lily)
    :ok = wait(ctx, n, on)
    :ok = Service.finish(ctx.h, n, "#{n}.1", %{note: "done"}, ctx.lily)
    assert %{state: "close_held"} = banner(ctx, n)

    :ok = unwait(ctx, n, on, "##{on} doesn't touch this")

    assert Enum.any?(
             Reads.task(ctx.h, n).history,
             &(&1.what == "no longer waits" and &1.note == "##{on} doesn't touch this")
           )

    assert %{status: "complete"} = row(ctx, n)

    complete(ctx, on)
    assert count(ctx, n, "completed") == 1
  end

  test "sunna/queue#55: a held close dropped or archived is completed by no later clearing",
       ctx do
    on = blocker(ctx, "on")

    held = fn slug ->
      n = open(ctx, slug, [[step(ctx.a_lily)]])
      :ok = Service.take(ctx.h, n, "#{n}.1", ctx.lily)
      :ok = wait(ctx, n, on)
      :ok = Service.finish(ctx.h, n, "#{n}.1", %{note: "done"}, ctx.lily)
      n
    end

    dropped = held.("dropped")
    :ok = Service.drop(ctx.h, dropped, "not needed", ctx.andrew)
    archived = held.("archived")
    :ok = Service.archive(ctx.h, archived, "made by mistake", ctx.andrew)

    complete(ctx, on)

    for n <- [dropped, archived] do
      assert count(ctx, n, "completed") == 0
      assert row(ctx, n).status == "dropped"
    end
  end

  # ---- both kinds ----

  test "30 (sunna/queue#55): a spin-off's wait and an ordinary one hold alike, the banner naming both; the last clearing reconciles, once",
       ctx do
    other = blocker(ctx, "other")
    n = open(ctx, "t", [[step(ctx.a_lily)]])
    :ok = Service.take(ctx.h, n, "#{n}.1", ctx.lily)

    {:ok, spun} =
      Sunna.queue_open_task(
        ctx.h,
        %{
          project: "q",
          slug: "spun",
          title: "spun",
          outcome: "the spun work",
          layers: [[step(ctx.a_andrew)]],
          source: %{task: n, act: "#{n}.1"},
          filing: %{conversation: "k-work", surface: "work", source_waits: true}
        },
        ctx.lily
      )

    :ok = wait(ctx, n, other)
    assert %{words: words, waits: ws} = banner(ctx, n)

    assert Enum.sort_by(ws, & &1.number) ==
             Enum.sort_by(
               [
                 %{number: other, title: "other", spin_off: false},
                 %{number: spun, title: "spun", spin_off: true}
               ],
               & &1.number
             )

    assert words =~ "##{other}"
    assert words =~ "its spin-off ##{spun}"

    complete(ctx, other)
    assert eventually(fn -> waits(ctx, n) end, &(&1 == [spun])) == [spun]

    {:ok, _} = Sunna.queue_triage_drop(ctx.h, spun, "not needed", ctx.andrew, %{})
    assert [] = cleared(ctx, n)
    :ok = Service.finish(ctx.h, n, "#{n}.1", %{note: "done"}, ctx.lily)
    assert %{status: "complete"} = eventually(fn -> row(ctx, n) end, &(&1.status == "complete"))
    assert count(ctx, n, "completed") == 1
  end

  # ---- the classification (sunna/queue#60) ----

  test "60: every command the task router dispatches is classified against a standing wait" do
    source = File.read!("lib/oneiroi/sunna/commands/task_router.ex")
    [_, names] = Regex.run(~r/dispatching:\s*~w\(([^)]*)\)/s, source)
    commands = String.split(names)
    assert length(commands) == 62
    assert Enum.reject(commands, &Waits.classification/1) == []
    assert Waits.classification("NoSuchCommand") == nil
  end
end

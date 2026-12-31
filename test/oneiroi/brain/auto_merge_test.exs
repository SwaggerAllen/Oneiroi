defmodule Oneiroi.Brain.AutoMergeTest do
  @moduledoc """
  The platform's merge of a task's pull request into staging (sunna#182,
  brain#169) and the release pull request kept open (brain#170), through
  the queue and the brain, GitHub behind the pull requests port's fake:
  it merges when every review before it is approved or waived,
  including the merge review itself, CI is green, the pull request
  goes into staging and its head is the one approved, with the
  witness's token; and says which part is missing otherwise. Waivers go
  through the decide path (sunna#180), and the task's stream replays to
  the state the rows show (the queue's fixture log predates the task
  streams, so the replay is read off the task's own stream here).
  """
  # Sync: the pull requests port's fake is process-global.
  use Oneiroi.DataCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  alias Oneiroi.Actor
  alias Oneiroi.Brain
  alias Oneiroi.Brain.Queue.AutoMerge
  alias Oneiroi.Brain.Queue.AutoMergeTickWorker
  alias Oneiroi.Brain.Queue.AutoMergeWorker
  alias Oneiroi.Brain.Queue.Pulls.Fake, as: Pulls
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.MergePass.AutoMerge, as: QueueAutoMerge
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Queue.Service
  alias Oneiroi.Sunna.Queue.Task, as: QueueTask
  @pr "https://github.com/SwaggerAllen/Oneiroi/pull/601"
  @head "feed601aaaa"
  @green [%{"name" => "ci", "status" => "completed", "conclusion" => "success"}]

  setup do
    Pulls.clear()
    on_exit(&Pulls.clear/0)

    witness = Fixtures.account!()
    lily = Fixtures.resident!(witness)

    {:ok, scarlett} =
      Oneiroi.AgathosDaimon.create(
        "Scarlett",
        "scarlett-#{System.unique_integer([:positive])}",
        witness.id,
        Actor.new(:witness, witness.id)
      )

    {:ok, _code} =
      Kumbukumbu.open_adapter(
        lily.id,
        "laptop",
        [witness.id],
        Actor.new(:resident, lily.id),
        runtime: "claude-code",
        label: "Oneiroi"
      )

    andrew = Actor.new(:witness, witness.id)
    :ok = Gaia.store_github_token(witness.id, "ghp_write", andrew)
    pull()

    %{
      h: witness.id,
      witness: witness,
      andrew: andrew,
      lily: Actor.new(:resident, lily.id),
      scarlett: Actor.new(:resident, scarlett),
      a_andrew: "witness:#{witness.id}",
      a_lily: "resident:#{lily.id}",
      a_scarlett: "resident:#{scarlett}",
      cc_lily: "coder:#{lily.id}"
    }
  end

  defp pull(extra \\ %{}, checks \\ @green) do
    Pulls.put(
      601,
      Map.merge(
        %{
          "title" => "A task's build",
          "state" => "open",
          "merged" => false,
          "mergeable" => true,
          "head" => %{"ref" => "claude/task", "sha" => @head},
          "base" => %{"ref" => "staging"}
        },
        extra
      ),
      [],
      checks
    )
  end

  # The build imported done; the as-built review (Lily's), the peer's
  # review of the pull request (Scarlett's) and the witness's merge
  # review in one layer; the release after.
  defp open(ctx) do
    :ok = Service.open_project(ctx.h, %{slug: "q", name: "Q"}, ctx.andrew)

    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "q",
          slug: "build",
          title: "Build",
          outcome: "merged",
          owner: ctx.a_lily,
          # The second layer, by its number: the build imported done.
          start_layer: 2,
          layers: [
            [%{name: "Build it", type: "implement", assignee: ctx.cc_lily, artifact: @pr}],
            [
              %{name: "As-built", type: "review", assignee: ctx.a_lily, artifact: @pr},
              %{name: "Peer PR review", type: "review", assignee: ctx.a_scarlett, artifact: @pr},
              %{
                name: "PR review",
                type: "review",
                assignee: ctx.a_andrew,
                artifact: @pr,
                destination: "staging",
                action: "merge"
              }
            ],
            [
              %{
                name: "Release",
                type: "release",
                assignee: ctx.a_andrew,
                artifact: @pr,
                destination: "main"
              }
            ]
          ]
        },
        ctx.lily
      )

    n
  end

  defp act(ctx, n, name),
    do:
      ctx.h
      |> Reads.task(n)
      |> Map.fetch!(:layers)
      |> List.flatten()
      |> Enum.find(&(&1.name == name))

  defp decide(ctx, n, name, outcome, by, extra \\ %{}) do
    Brain.queue_decide(
      ctx.h,
      n,
      act(ctx, n, name).act_id,
      Map.merge(%{outcome: outcome, note: "#{outcome} by test"}, extra),
      by
    )
  end

  defp peers_approved(ctx) do
    n = open(ctx)
    :ok = decide(ctx, n, "As-built", "approved", ctx.lily)
    :ok = decide(ctx, n, "Peer PR review", "approved", ctx.scarlett)
    n
  end

  defp all_approved(ctx) do
    n = peers_approved(ctx)
    :ok = decide(ctx, n, "PR review", "approved", ctx.andrew)
    n
  end

  defp merge_review(ctx, n), do: act(ctx, n, "PR review")

  # sunna/merge_pass#4 (superseding #3), sunna/queue#15 example 78: a
  # task waiting on any task, a spin-off or not, is merged by neither
  # route, the one hold naming each wait and which is a spin-off.
  test "78: every wait holds the merge, a spin-off's and an ordinary one alike", ctx do
    n = all_approved(ctx)
    id = merge_review(ctx, n).act_id
    assert {:ok, _} = Oneiroi.Sunna.queue_auto_merge_gate(ctx.h, n, id)

    {:ok, other} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "q",
          slug: "other",
          title: "Other",
          outcome: "o",
          layers: [[%{name: "D", type: "draft", assignee: ctx.a_lily}]]
        },
        ctx.lily
      )

    :ok = Oneiroi.Sunna.queue_task_wait(ctx.h, n, other, "an ordinary wait", ctx.andrew)
    assert {:held, "spin_off", line} = Oneiroi.Sunna.queue_auto_merge_gate(ctx.h, n, id)
    assert line == "waits on ##{other} (sunna/queue#55)"

    {:ok, spun} =
      Oneiroi.Sunna.queue_open_task(
        ctx.h,
        %{
          project: "q",
          slug: "spun",
          title: "Spun",
          outcome: "s",
          layers: [[%{name: "D", type: "draft", assignee: ctx.a_lily}]],
          source: %{task: n, act: id},
          filing: %{surface: "work", conversation: "k-run", source_waits: true}
        },
        ctx.lily
      )

    assert [^spun] = QueueAutoMerge.spin_offs(ctx.h, n)
    assert {:held, "spin_off", line} = Oneiroi.Sunna.queue_auto_merge_gate(ctx.h, n, id)
    assert line == "waits on ##{other}, its spin-off ##{spun} (sunna/queue#55)"

    # The ordinary wait cleared, the spin-off's alone holds it.
    :ok = Service.clear_task_wait(ctx.h, n, other, "not needed", ctx.andrew)
    assert {:held, "spin_off", line} = Oneiroi.Sunna.queue_auto_merge_gate(ctx.h, n, id)
    assert line == "waits on its spin-off ##{spun} (sunna/queue#55)"
  end

  # sunna/merge_pass#4, sunna/queue#57 and #61 example 18 (sunna/queue#15
  # example 79): merged by hand while the task waits, the merge settles as
  # the fact it is; the release step stays pending, its wait for its
  # release recorded only by the reconciliation when the wait clears.
  test "79: a merge by hand while a spin-off waits is recorded; the release waits for the wait to clear",
       ctx do
    n = all_approved(ctx)
    id = merge_review(ctx, n).act_id

    {:ok, spun} =
      Oneiroi.Sunna.queue_open_task(
        ctx.h,
        %{
          project: "q",
          slug: "spun",
          title: "Spun",
          outcome: "s",
          layers: [[%{name: "D", type: "draft", assignee: ctx.a_lily}]],
          source: %{task: n, act: id},
          filing: %{surface: "work", conversation: "k-run", source_waits: true}
        },
        ctx.lily
      )

    assert :ok = Service.settle_merge(ctx.h, n, id, @head, Oneiroi.Actor.platform(), "staging")
    page = Reads.task(ctx.h, n)
    assert Enum.any?(page.history, &(&1.act_id == id))
    assert %{status: "done", held_close: nil} = merge_review(ctx, n)
    assert %{status: "pending", awaiting_release: false} = act(ctx, n, "Release")

    {:ok, ^spun} = Oneiroi.Sunna.queue_triage_drop(ctx.h, spun, "not needed", ctx.andrew, %{})

    assert %{status: "active"} =
             eventually(fn -> act(ctx, n, "Release") end, &(&1.status == "active"))

    assert merge_review(ctx, n).status == "done"
  end

  # sunna/queue#61's merge and release examples (sunna/queue#55 to #59,
  # sunna/merge_pass#4): a task waited on, one step of the witness's.
  defp blocker(ctx, slug) do
    {:ok, b} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "q",
          slug: slug,
          title: slug,
          outcome: "done",
          layers: [[%{name: "Do it", type: "draft", assignee: ctx.a_andrew}]]
        },
        ctx.andrew
      )

    b
  end

  defp complete(ctx, b) do
    :ok = Service.take(ctx.h, b, "#{b}.1", ctx.andrew)
    :ok = Service.finish(ctx.h, b, "#{b}.1", %{note: "done"}, ctx.andrew)
  end

  defp waits_of(ctx, n),
    do: ctx.h |> Reads.task_waits([n]) |> Map.get(n, []) |> Enum.map(& &1.number)

  defp completions(ctx, n),
    do: Enum.count(Reads.task(ctx.h, n).history, &(&1.what == "completed"))

  test "61 example 17: a wait set after the merge's review was approved holds auto-merge, which calls nothing and records its hold naming the wait",
       ctx do
    n = all_approved(ctx)
    other = blocker(ctx, "other")
    :ok = Service.set_task_wait(ctx.h, n, other, "needs it", ctx.andrew)

    assert [{:held, "spin_off"}] = AutoMerge.evaluate(ctx.h, n)
    assert Pulls.writes() == []

    assert Enum.any?(
             Reads.task(ctx.h, n).history,
             &(&1.what == "auto-merge held" and &1.note =~ "##{other}")
           )
  end

  test "61 example 18: an outside merge while the task waits settles; the release does not wait and no dependant is freed until the wait clears",
       ctx do
    n = all_approved(ctx)
    other = blocker(ctx, "other")
    dep = blocker(ctx, "dep")
    :ok = Service.set_task_wait(ctx.h, dep, n, "after the build", ctx.andrew)
    :ok = Service.set_task_wait(ctx.h, n, other, "needs it", ctx.andrew)
    id = merge_review(ctx, n).act_id

    assert :ok = Service.settle_merge(ctx.h, n, id, @head, Oneiroi.Actor.platform(), "staging")
    assert %{status: "done"} = merge_review(ctx, n)
    assert %{status: "pending", awaiting_release: false} = act(ctx, n, "Release")
    assert %{state: "release_held"} = Reads.wait_banners(ctx.h, [n])[n]
    assert waits_of(ctx, dep) == [n]

    complete(ctx, other)

    assert %{awaiting_release: true} =
             eventually(fn -> act(ctx, n, "Release") end, &(&1.awaiting_release == true))

    assert [] = eventually(fn -> waits_of(ctx, dep) end, &(&1 == []))
  end

  test "61 examples 20, 21, 22: a release settled while the task waits holds its completion until the clear; one never opened is refused its settlement",
       ctx do
    # 20, 22: the release waiting on main before the wait.
    {n, other} = held_completion(ctx)
    assert %{status: "done"} = act(ctx, n, "Release")
    assert Reads.task(ctx.h, n).task.status == "open"

    assert %{state: "completion_held", words: words} = Reads.wait_banners(ctx.h, [n])[n]
    assert words =~ "Everything here is done; the task completes when ##{other} clears."

    complete(ctx, other)

    assert "complete" =
             eventually(fn -> Reads.task(ctx.h, n).task.status end, &(&1 == "complete"))

    assert completions(ctx, n) == 1
  end

  defp held_completion(ctx) do
    n = all_approved(ctx)
    assert [:merged] = AutoMerge.evaluate(ctx.h, n)
    release = act(ctx, n, "Release")
    assert release.awaiting_release
    other = blocker(ctx, "other")
    :ok = Service.set_task_wait(ctx.h, n, other, "needs it", ctx.andrew)
    :ok = Service.settle_release(ctx.h, n, release.act_id, @head, Actor.platform())
    assert %{state: "completion_held"} = Reads.wait_banners(ctx.h, [n])[n]

    {n, other}
  end

  defp events(ctx, n) do
    {:ok, recorded} = Oneiroi.EventStore.read_stream_forward("task-#{ctx.h}-#{n}", 0, 10_000)
    Enum.map(recorded, & &1.data.__struct__)
  end

  defp marked_completion(ctx) do
    {n, other} = held_completion(ctx)

    assert {:ok, _} =
             Oneiroi.Sunna.queue_action(
               ctx.h,
               "mark",
               %{"task" => n, "question" => "Still needed?"},
               ctx.andrew
             )

    {n, other}
  end

  defp clear_under_mark(ctx) do
    {n, other} = marked_completion(ctx)
    before = events(ctx, n)
    :ok = Service.clear_task_wait(ctx.h, n, other, "no longer needed", ctx.andrew)
    assert events(ctx, n) == before ++ [E.TaskWaitCleared]
    n
  end

  defp proceed(ctx, n) do
    assert {:ok, _} =
             Oneiroi.Sunna.queue_action(
               ctx.h,
               "mark_answer",
               %{"task" => n, "answer" => "proceed", "note" => "still needed"},
               ctx.andrew
             )
  end

  describe "held completion under a mark" do
    test "clearing then proceed completes once", ctx do
      n = clear_under_mark(ctx)
      proceed(ctx, n)
      assert Enum.take(events(ctx, n), -2) == [E.MarkChanged, E.TaskCompleted]
      assert completions(ctx, n) == 1
    end

    test "clearing then withdrawal completes once", ctx do
      n = clear_under_mark(ctx)

      assert {:ok, _} =
               Oneiroi.Sunna.queue_action(
                 ctx.h,
                 "mark_withdraw",
                 %{"task" => n, "reason" => "settled"},
                 ctx.andrew
               )

      assert Enum.take(events(ctx, n), -2) == [E.MarkChanged, E.TaskCompleted]
      assert completions(ctx, n) == 1
    end

    test "proceed then clearing completes once", ctx do
      {n, other} = marked_completion(ctx)
      before = events(ctx, n)
      proceed(ctx, n)
      assert events(ctx, n) == before ++ [E.MarkChanged]
      :ok = Service.clear_task_wait(ctx.h, n, other, "no longer needed", ctx.andrew)
      assert events(ctx, n) == before ++ [E.MarkChanged, E.TaskWaitCleared, E.TaskCompleted]
      assert completions(ctx, n) == 1
    end

    test "a drop after clearing records the drop", ctx do
      n = clear_under_mark(ctx)
      :ok = Service.drop(ctx.h, n, "not needed", ctx.andrew)
      assert Enum.take(events(ctx, n), -2) == [E.MarkChanged, E.TaskDropped]
    end

    test "an archive after clearing drops first", ctx do
      n = clear_under_mark(ctx)
      :ok = Service.archive(ctx.h, n, "made by mistake", ctx.andrew)
      assert Enum.take(events(ctx, n), -3) == [E.MarkChanged, E.TaskDropped, E.TaskArchived]
    end
  end

  # A release already opened frees even a new dependant (sunna#208).
  # To keep one waiting until the drop, settle an outside merge as the
  # last step instead (sunna/queue#58).
  defp held_with_dependant(ctx) do
    {n, id} = build(ctx, docs: false)
    :ok = decide(ctx, n, "As built review", "approved", ctx.lily)
    other = blocker(ctx, "other")
    dep = blocker(ctx, "dep")
    :ok = Service.set_task_wait(ctx.h, dep, n, "after the build", ctx.andrew)
    :ok = Service.set_task_wait(ctx.h, n, other, "needs it", ctx.andrew)
    :ok = Service.settle_merge(ctx.h, n, id, @head, Actor.platform(), "staging")
    assert %{state: "completion_held"} = Reads.wait_banners(ctx.h, [n])[n]
    assert waits_of(ctx, dep) == [n]
    {n, dep}
  end

  describe "61 example 24" do
    test "drop after a settled release leaves no completion", ctx do
      {n, other} = held_completion(ctx)
      :ok = Service.drop(ctx.h, n, "not needed", ctx.andrew)
      complete(ctx, other)
      assert [] = eventually(fn -> waits_of(ctx, n) end, &(&1 == []))
      assert Enum.take(events(ctx, n), -2) == [E.TaskDropped, E.TaskWaitCleared]
      assert completions(ctx, n) == 0
    end

    test "archive after a settled release drops first and leaves no completion", ctx do
      {n, other} = held_completion(ctx)
      :ok = Service.archive(ctx.h, n, "made by mistake", ctx.andrew)
      complete(ctx, other)
      assert [] = eventually(fn -> waits_of(ctx, n) end, &(&1 == []))
      assert Enum.take(events(ctx, n), -3) == [E.TaskDropped, E.TaskArchived, E.TaskWaitCleared]
      assert completions(ctx, n) == 0
    end

    test "drop releases a dependant", ctx do
      {n, dep} = held_with_dependant(ctx)
      :ok = Service.drop(ctx.h, n, "not needed", ctx.andrew)
      assert [] = eventually(fn -> waits_of(ctx, dep) end, &(&1 == []))
      assert List.last(events(ctx, n)) == E.TaskDropped
    end

    test "archive drops first and releases a dependant", ctx do
      {n, dep} = held_with_dependant(ctx)
      :ok = Service.archive(ctx.h, n, "made by mistake", ctx.andrew)
      assert [] = eventually(fn -> waits_of(ctx, dep) end, &(&1 == []))
      assert Enum.take(events(ctx, n), -2) == [E.TaskDropped, E.TaskArchived]
    end
  end

  test "61 example 25: a document reset rebuilds the steps and the surviving wait clears without completion",
       ctx do
    {n, other} = held_completion(ctx)
    before = Reads.task(ctx.h, n).layers
    old_ids = Enum.map(List.flatten(before), & &1.act_id)
    :ok = Oneiroi.Sunna.queue_reset_documents(ctx.h, n, "start again", ctx.andrew)
    rebuilt = Reads.task(ctx.h, n).layers
    names = fn layers -> Enum.map(layers, fn layer -> Enum.map(layer, & &1.name) end) end
    assert names.(rebuilt) == names.(before)

    for step <- List.flatten(rebuilt) do
      refute step.act_id in old_ids
      assert step.status == "pending"
    end

    assert waits_of(ctx, n) == [other]
    assert %{state: "unstarted"} = Reads.wait_banners(ctx.h, [n])[n]
    complete(ctx, other)
    assert [] = eventually(fn -> waits_of(ctx, n) end, &(&1 == []))
    assert Reads.task(ctx.h, n).task.status == "open"
    recorded = events(ctx, n)
    assert E.TaskWaitCleared in recorded
    refute E.TaskCompleted in recorded
  end

  test "61 example 21: a release whose layer opened while the task waits is not waiting on main, and its settlement is refused",
       ctx do
    n = all_approved(ctx)
    other = blocker(ctx, "other")
    :ok = Service.set_task_wait(ctx.h, n, other, "needs it", ctx.andrew)
    id = merge_review(ctx, n).act_id
    assert :ok = Service.settle_merge(ctx.h, n, id, @head, Oneiroi.Actor.platform(), "staging")
    release = act(ctx, n, "Release")
    assert %{status: "pending", awaiting_release: false} = release

    assert {:error, _} =
             Service.settle_release(ctx.h, n, release.act_id, @head, Oneiroi.Actor.platform())

    assert %{status: "pending"} = act(ctx, n, "Release")
  end

  # sunna/queue#15 example 55: beside a merge. A fold into a review open
  # beside an approved merge review holds the merge, and the send-back
  # takes the approval with it.
  test "55: a fold beside an approved merge holds the merge, and its send-back undoes the approval",
       ctx do
    n = open(ctx)
    :ok = decide(ctx, n, "Peer PR review", "approved", ctx.scarlett)
    :ok = decide(ctx, n, "PR review", "approved", ctx.andrew)
    id = merge_review(ctx, n).act_id
    as_built = act(ctx, n, "As-built").act_id
    build = act(ctx, n, "Build it").act_id

    {:ok, f} =
      Oneiroi.Sunna.queue_open_task(
        ctx.h,
        %{
          project: "q",
          slug: "found",
          title: "Found",
          outcome: "f",
          layers: [[%{name: "D", type: "draft", assignee: ctx.a_lily}]],
          source: %{task: n, act: as_built},
          filing: %{surface: "work", conversation: "k-run"}
        },
        ctx.lily
      )

    assert {:ok, ^f} =
             Oneiroi.Sunna.queue_triage_fold(
               ctx.h,
               f,
               %{read: "merged", owing: build},
               ctx.andrew,
               %{}
             )

    assert Reads.task(ctx.h, n).task.owes == %{build => [f]}
    refute match?({:ok, _}, Oneiroi.Sunna.queue_auto_merge_gate(ctx.h, n, id))
    assert [] == Enum.filter(Pulls.writes(), &match?({:merge, _, _, _}, &1))

    :ok = decide(ctx, n, "As-built", "changes", ctx.lily, %{note: "do the folded work"})
    assert act(ctx, n, "Build it").status in ["ready", "pending"]
    assert %{status: "pending", approved_pin: nil} = merge_review(ctx, n)
  end

  test "a questionable task leaves the merge candidates", ctx do
    n = all_approved(ctx)
    id = merge_review(ctx, n).act_id
    candidate = &(&1.household == ctx.h and &1.task == n)
    assert Enum.any?(QueueAutoMerge.candidates(), candidate)

    assert {:ok, _} =
             Oneiroi.Sunna.queue_action(
               ctx.h,
               "mark",
               %{"task" => n, "question" => "Why?"},
               ctx.andrew
             )

    refute Enum.any?(QueueAutoMerge.candidates(), candidate)
    assert :none == Oneiroi.Sunna.queue_auto_merge_gate(ctx.h, n, id)
  end

  test "E6: merges when every part holds, with a merge commit at the approved head and the witness's token, and settles the review naming the gate",
       ctx do
    :ok = Gaia.name_witness(ctx.witness.id, "Andrew", ctx.andrew)
    n = peers_approved(ctx)
    :ok = decide(ctx, n, "PR review", "waived", ctx.andrew, %{note: nil})
    waived = merge_review(ctx, n)
    assert %{waived_by: "witness:" <> _, approved_pin: nil, awaiting_merge: true} = waived

    # The decision asked for an evaluation.
    assert_enqueued(worker: AutoMergeWorker, args: %{"household_id" => ctx.h, "task" => n})

    assert [:merged] = AutoMerge.evaluate(ctx.h, n)
    assert {:merge, 601, @head, "ghp_write"} in Pulls.writes()

    review = merge_review(ctx, n)
    assert review.status == "done"
    assert review.merge_gate == nil
    assert act(ctx, n, "Release").status == "active"

    page = Reads.task(ctx.h, n)
    merged = Enum.find(page.history, &(&1.what == "merged by the platform"))

    assert merged.note ==
             "Merged into staging by the platform at feed601 with a merge commit (sunna#182): signed off by #{review.act_id}, waived by Andrew; CI green on that head; every review before it decided."

    assert Enum.any?(page.history, &(&1.what == "waived" and &1.note == "Waived without a note."))
  end

  # PR #347's sequence: a docs approval, the author's coder building on
  # that revision, and the author's as-built review alone in its layer.
  defp build(ctx, opts \\ []) do
    :ok = Service.open_project(ctx.h, %{slug: "q", name: "Q"}, ctx.andrew)
    transfer = [%{name: "Transfer", type: "review", assignee: ctx.a_scarlett, artifact: @pr}]
    implement = [%{name: "Build", type: "implement", assignee: ctx.cc_lily, artifact: @pr}]

    review = [
      %{
        name: "As built review",
        type: "review",
        assignee: ctx.a_lily,
        artifact: @pr,
        action: "merge",
        destination: "staging"
      }
    ]

    docs? = Keyword.get(opts, :docs, true)
    layers = if docs?, do: [transfer, implement, review], else: [implement, review]

    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "q",
          slug: "build",
          title: "Build",
          outcome: "merged",
          owner: ctx.a_lily,
          layers: layers
        },
        ctx.lily
      )

    if docs? do
      pull(%{"head" => %{"ref" => "claude/task", "sha" => "65d1f4a"}})

      :ok =
        decide(ctx, n, "Transfer", "approved", ctx.scarlett, %{
          note: "Docs only. This approves no merge."
        })

      assert act(ctx, n, "Transfer").approved_pin == "65d1f4a"
    end

    pull()
    build = act(ctx, n, "Build")
    :ok = Brain.queue_take(ctx.h, n, build.act_id, ctx.lily)
    :ok = Brain.queue_finish(ctx.h, n, build.act_id, %{result: @pr, note: "Built"}, ctx.lily)
    id = act(ctx, n, "As built review").act_id
    if Keyword.get(opts, :take, true), do: :ok = Brain.queue_take(ctx.h, n, id, ctx.lily)
    {n, id}
  end

  defp held(ctx, n, id, view) do
    assert [{:held, "merge_review_open"}] = AutoMerge.evaluate(ctx.h, n)
    assert Pulls.writes() == []
    review = act(ctx, n, "As built review")
    assert review.view == view
    refute review.status == "done"

    assert review.merge_gate ==
             "Waiting on #{id}, Lily's As built review, to be decided. Nothing merges while this review is open."

    refute Enum.any?(Reads.task(ctx.h, n).history, &(&1.what == "merged by the platform"))
  end

  defp author_merges(ctx, n, id) do
    :ok = decide(ctx, n, "As built review", "approved", ctx.lily)
    assert [:merged] = AutoMerge.evaluate(ctx.h, n)
    assert {:merge, 601, @head, "ghp_write"} in Pulls.writes()

    assert %{approved_pin: @head, status: "done", merge_gate: nil} =
             act(ctx, n, "As built review")

    merged = Enum.find(Reads.task(ctx.h, n).history, &(&1.what == "merged by the platform"))

    assert merged.note ==
             "Merged into staging by the platform at feed601 with a merge commit (sunna#182): signed off by #{id}, Lily's approval at feed601; CI green on that head; every review before it decided."
  end

  test "E1: the earlier docs approval cannot merge the build while its review is taken (#81)",
       ctx do
    {n, id} = build(ctx)
    held(ctx, n, id, "active")
  end

  test "E2: a ready merge review holds too", ctx do
    {n, id} = build(ctx, take: false)
    held(ctx, n, id, "ready")
  end

  test "E3: the author's as-built approval alone signs off at the build head", ctx do
    {n, id} = build(ctx)
    held(ctx, n, id, "active")
    author_merges(ctx, n, id)
  end

  test "E4: a new commit after sign-off holds the merge at the review's pin", ctx do
    {n, _id} = build(ctx)
    :ok = decide(ctx, n, "As built review", "approved", ctx.lily)
    Pulls.commits("staging", @head, [{@head, 1}])
    Pulls.commits("staging", "beef999", [{@head, 1}, {"beef999", 1}])
    pull(%{"head" => %{"ref" => "claude/task", "sha" => "beef999"}})
    assert [{:held, "head_moved"}] = AutoMerge.evaluate(ctx.h, n)
    assert Pulls.writes() == []
  end

  test "E5: changes return the build and no tick merges it", ctx do
    {n, id} = build(ctx)
    held(ctx, n, id, "active")
    build = act(ctx, n, "Build")
    :ok = decide(ctx, n, "As built review", "changes", ctx.lily, %{return_to: build.act_id})
    assert act(ctx, n, "Build").view == "ready"
    assert [] = AutoMerge.evaluate(ctx.h, n)
    assert Pulls.writes() == []
  end

  test "E7: three ticks record one hold", ctx do
    {n, id} = build(ctx)

    for _ <- 1..3 do
      AutoMergeTickWorker.tick()
      :ok = AutoMergeWorker.run(%{"household_id" => ctx.h, "task" => n})
    end

    assert [entry] =
             Enum.filter(Reads.task(ctx.h, n).history, &(&1.what == "auto-merge held"))

    assert entry.note == act(ctx, n, "As built review").merge_gate
    assert entry.note =~ "#{id}, Lily's As built review"
    assert Pulls.writes() == []
  end

  test "E8: the author can sign off without any other approval", ctx do
    {n, id} = build(ctx, docs: false)
    author_merges(ctx, n, id)
  end

  test "a waiver can authorize a merge without a pin", ctx do
    {n, id} = build(ctx)
    :ok = decide(ctx, n, "As built review", "waived", ctx.lily)

    assert {:ok, %{pins: [], sign_off: {:waived, "Lily"}}} =
             Oneiroi.Sunna.queue_auto_merge_gate(ctx.h, n, id)

    assert [:merged] = AutoMerge.evaluate(ctx.h, n)
    assert {:merge, 601, @head, "ghp_write"} in Pulls.writes()
  end

  test "an earlier review still open merges nothing", ctx do
    n = open(ctx)
    :ok = decide(ctx, n, "Peer PR review", "approved", ctx.scarlett)
    assert [{:held, "reviews_open"}] = AutoMerge.evaluate(ctx.h, n)
    assert Pulls.writes() == []
  end

  test "CI pending or failed merges nothing, saying how many", ctx do
    n = all_approved(ctx)

    pull(%{}, [
      %{"name" => "ci 1", "status" => "in_progress", "conclusion" => nil},
      %{"name" => "ci 2", "status" => "completed", "conclusion" => "success"}
    ])

    assert [{:held, "ci_pending"}] = AutoMerge.evaluate(ctx.h, n)
    assert merge_review(ctx, n).merge_gate == "Waiting on CI: 1 pending, 0 failed."

    pull(%{}, [%{"name" => "ci", "status" => "completed", "conclusion" => "failure"}])
    assert [{:held, "ci_failed"}] = AutoMerge.evaluate(ctx.h, n)
    assert merge_review(ctx, n).merge_gate == "Waiting on CI: 0 pending, 1 failed."

    pull(%{}, [])
    assert [{:held, "ci_pending"}] = AutoMerge.evaluate(ctx.h, n)
    assert Pulls.writes() == []
  end

  test "a pull request whose base is not staging, a draft, or whose head moved, merges nothing",
       ctx do
    n = all_approved(ctx)

    pull(%{"base" => %{"ref" => "main"}})
    assert [{:held, "base"}] = AutoMerge.evaluate(ctx.h, n)

    pull(%{"draft" => true})
    assert [{:held, "draft"}] = AutoMerge.evaluate(ctx.h, n)

    pull(%{"head" => %{"ref" => "claude/task", "sha" => "beef999"}})
    assert [{:held, "head_moved"}] = AutoMerge.evaluate(ctx.h, n)

    pull(%{"mergeable" => false})
    assert [{:held, "not_mergeable"}] = AutoMerge.evaluate(ctx.h, n)
    assert Pulls.writes() == []
  end

  describe "the witness's sign-off, its own layer's pins, and staging merged in (sunna#196)" do
    test "the merge's review waived by its reviewer is the sign-off when no resident other than the author approved",
         ctx do
      n = open(ctx)
      :ok = decide(ctx, n, "As-built", "approved", ctx.lily)
      :ok = decide(ctx, n, "Peer PR review", "waived", ctx.scarlett)
      assert [{:held, "merge_review_open"}] = AutoMerge.evaluate(ctx.h, n)

      :ok = decide(ctx, n, "PR review", "waived", ctx.andrew, %{note: nil})
      assert [:merged] = AutoMerge.evaluate(ctx.h, n)
      assert {:merge, 601, @head, "ghp_write"} in Pulls.writes()
      assert merge_review(ctx, n).status == "done"
    end

    test "an approval in an earlier layer, of a revision since built on, does not hold the merge",
         ctx do
      :ok = Service.open_project(ctx.h, %{slug: "q", name: "Q"}, ctx.andrew)

      {:ok, n} =
        Oneiroi.Fixtures.queue_open_task(
          ctx.h,
          %{
            project: "q",
            slug: "transfer",
            title: "Transfer, then build",
            outcome: "merged",
            owner: ctx.a_lily,
            layers: [
              [
                %{
                  name: "Transfer review",
                  type: "review",
                  assignee: ctx.a_scarlett,
                  artifact: @pr
                }
              ],
              [
                %{name: "As-built", type: "review", assignee: ctx.a_lily, artifact: @pr},
                %{
                  name: "PR review",
                  type: "review",
                  assignee: ctx.a_andrew,
                  artifact: @pr,
                  destination: "staging",
                  action: "merge"
                }
              ]
            ]
          },
          ctx.lily
        )

      # The transfer approved at the docs' head; the build moved it on.
      pull(%{"head" => %{"ref" => "claude/task", "sha" => "d0c5aaa"}})
      :ok = decide(ctx, n, "Transfer review", "approved", ctx.scarlett)
      assert act(ctx, n, "Transfer review").approved_pin == "d0c5aaa"

      pull()
      :ok = decide(ctx, n, "As-built", "approved", ctx.lily)
      :ok = decide(ctx, n, "PR review", "waived", ctx.andrew, %{note: nil})

      assert [:merged] = AutoMerge.evaluate(ctx.h, n)
      assert {:merge, 601, @head, "ghp_write"} in Pulls.writes()
    end

    test "a head moved by a merge of staging keeps the approvals; a commit of its own besides holds it",
         ctx do
      n = all_approved(ctx)

      merged = "a1b2c3merge"
      Pulls.commits("staging", @head, [{@head, 1}])
      Pulls.commits("staging", merged, [{@head, 1}, {merged, 2}])

      edited = "e4d5c6edit"
      Pulls.commits("staging", edited, [{@head, 1}, {merged, 2}, {edited, 1}])

      pull(%{"head" => %{"ref" => "claude/task", "sha" => edited}})
      assert [{:held, "head_moved"}] = AutoMerge.evaluate(ctx.h, n)
      assert merge_review(ctx, n).merge_gate =~ "by commits of its own besides merges"

      pull(%{"head" => %{"ref" => "claude/task", "sha" => merged}})
      assert [:merged] = AutoMerge.evaluate(ctx.h, n)
      assert {:merge, 601, merged, "ghp_write"} in Pulls.writes()
    end
  end

  test "no token stored merges nothing and says so", ctx do
    :ok = Gaia.revoke_github_token(ctx.witness.id, ctx.andrew)
    n = all_approved(ctx)

    assert [{:held, "brain_github_no_token"}] = AutoMerge.evaluate(ctx.h, n)
    assert merge_review(ctx, n).merge_gate =~ "No GitHub token is stored"
    assert Pulls.writes() == []
  end

  test "GitHub's refusal is named by its status", ctx do
    n = all_approved(ctx)
    Pulls.refuse_writes(405)

    assert [{:held, "brain_github_write_not_allowed"}] = AutoMerge.evaluate(ctx.h, n)
    assert merge_review(ctx, n).merge_gate =~ "status 405"
    assert merge_review(ctx, n).status != "done"
  end

  test "the switch off is today's behaviour: nothing is asked, read or merged", ctx do
    configure(%{{:sunna, :auto_merge_staging} => false})
    n = all_approved(ctx)

    refute_enqueued(worker: AutoMergeWorker)
    assert [] = AutoMerge.evaluate(ctx.h, n)
    assert Pulls.writes() == []
    assert merge_review(ctx, n).merge_gate == nil
  end

  describe "the release pull request (brain#170)" do
    test "opened once when staging is ahead of main and none is open", ctx do
      Pulls.ahead("main", "staging", 3)
      assert :opened = AutoMerge.release_pr(ctx.h)

      assert [
               {:create,
                %{
                  head: "staging",
                  base: "main",
                  title: "Release: staging into main [render preview]"
                } = f, "ghp_write"}
             ] =
               Pulls.writes()

      assert f.body =~ "never a squash"
      assert :open = AutoMerge.release_pr(ctx.h)
      assert length(Pulls.writes()) == 1
    end

    test "not opened when staging is not ahead", ctx do
      Pulls.ahead("main", "staging", 0)
      assert :not_ahead = AutoMerge.release_pr(ctx.h)
      assert Pulls.writes() == []
    end

    test "not opened when one is open already", ctx do
      Pulls.ahead("main", "staging", 2)
      Pulls.open("staging", "main")
      assert :open = AutoMerge.release_pr(ctx.h)
      assert Pulls.writes() == []
    end

    test "the tick opens one for a household whose release step is not waiting yet", ctx do
      # Merged into staging by hand, its as-built review still open: the
      # release step has not opened, and staging is ahead all the same.
      _n = open(ctx)
      Pulls.ahead("main", "staging", 2)
      AutoMergeTickWorker.tick()

      assert [{:create, %{head: "staging", base: "main"}, "ghp_write"}] = Pulls.writes()
    end

    test "the tick opens none for a household with no release step", _ctx do
      Pulls.ahead("main", "staging", 2)
      AutoMergeTickWorker.tick()
      assert Pulls.writes() == []
    end

    test "opened after the platform's merge", ctx do
      Pulls.ahead("main", "staging", 1)
      n = all_approved(ctx)
      assert [:merged] = AutoMerge.evaluate(ctx.h, n)
      assert Enum.any?(Pulls.writes(), &match?({:create, %{base: "main"}, _}, &1))
    end
  end

  test "the task's stream replays waivers, standing waivers and the platform's merge to what the rows say",
       ctx do
    n = open(ctx)
    :ok = decide(ctx, n, "As-built", "approved", ctx.lily, %{waive_rest: true})
    :ok = decide(ctx, n, "Peer PR review", "approved", ctx.scarlett)
    :ok = decide(ctx, n, "PR review", "waived", ctx.andrew, %{note: "the gate decides"})
    assert [:merged] = AutoMerge.evaluate(ctx.h, n)

    {:ok, recorded} = Oneiroi.EventStore.read_stream_forward("task-#{ctx.h}-#{n}", 0, 10_000)
    events = Enum.map(recorded, & &1.data)

    assert Enum.any?(events, &match?(%E.WaiverStood{}, &1))
    assert Enum.any?(events, &match?(%E.ReviewWaived{awaiting: true}, &1))
    assert Enum.any?(events, &match?(%E.MergedByPlatform{}, &1))

    s = Enum.reduce(events, %QueueTask{}, &QueueTask.apply(&2, &1))
    rows = ctx.h |> Reads.task(n) |> Map.fetch!(:layers) |> List.flatten()

    for row <- rows do
      a = s.acts[row.act_id]

      assert {a.status, a.waived_by, a.approved_pin} ==
               {row.status, row.waived_by, row.approved_pin}
    end

    assert Map.get(s.tasks[n], :waivers) == %{ctx.a_lily => act(ctx, n, "As-built").act_id}
  end
end

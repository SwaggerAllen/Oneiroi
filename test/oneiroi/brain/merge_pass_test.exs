defmodule Oneiroi.Brain.MergePassTest do
  @moduledoc """
  The merge pass (sunna#199 to #204, brain#175) and resolve-conflicts
  (sunna#198), through the queue and the brain, GitHub behind the pull
  requests port's fake: a task opened from a template whose layers hold
  resolve-conflicts is walked, merged at its approved head (behind
  staging or not, sunna/merge_pass#5), returned for a conflict or failing
  checks, held for anything else, and escalated on its third counted return; a task on an older
  version is never touched (sunna#207). The proposal's acceptance
  examples, adapted to the merge without GitHub's merge queue that the
  maintained documents settled, are named "example N".
  """
  # Sync: the pull requests port's fake is process-global.
  use Oneiroi.DataCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain
  alias Oneiroi.Brain.Queue.MergePass
  alias Oneiroi.Brain.Queue.MergePassRetryWorker
  alias Oneiroi.Brain.Queue.MergePassWorker
  alias Oneiroi.Brain.Queue.Pulls.Fake, as: Pulls
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.MergePass.Pass
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Queue.Service

  @green [%{"name" => "ci", "status" => "completed", "conclusion" => "success"}]
  @failed [%{"name" => "ci", "status" => "completed", "conclusion" => "failure"}]
  @running [%{"name" => "ci", "status" => "in_progress", "conclusion" => nil}]

  setup do
    Pulls.clear()
    on_exit(&Pulls.clear/0)

    witness = Fixtures.account!()
    lily = Fixtures.resident!(witness)
    scarlett = Fixtures.resident!(witness)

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
    :ok = Service.open_project(witness.id, %{slug: "q", name: "Q"}, andrew)

    ctx = %{
      h: witness.id,
      andrew: andrew,
      lily: Actor.new(:resident, lily.id),
      scarlett: Actor.new(:resident, scarlett.id),
      a_andrew: "witness:#{witness.id}",
      a_lily: "resident:#{lily.id}",
      cc_lily: "coder:#{lily.id}"
    }

    :ok = Service.define_template(ctx.h, "build", %{title: "Build", layers: layers(true)}, andrew)
    :ok = Service.define_template(ctx.h, "old", %{title: "Old", layers: layers(false)}, andrew)
    ctx
  end

  # The build, resolve-conflicts (on the new version), the as-built and
  # peer reviews with the witness's merge review, then the release.
  defp layers(resolve?) do
    [
      [%{name: "Build it", type: "implement", role: "builder", artifact: "pr"}],
      if(resolve?,
        do: [%{name: "Resolve", type: "resolve-conflicts", role: "builder", artifact: "pr"}]
      ),
      [
        %{name: "As-built", type: "review", role: "author", artifact: "pr"},
        %{name: "Peer", type: "review", role: "peer", artifact: "pr"},
        %{
          name: "PR review",
          type: "review",
          role: "witness",
          artifact: "pr",
          destination: "staging",
          action: "merge"
        }
      ],
      [
        %{
          name: "Release",
          type: "release",
          role: "witness",
          artifact: "pr",
          destination: "main"
        }
      ]
    ]
    |> Enum.reject(&is_nil/1)
  end

  defp pull(n, head, extra \\ %{}, checks \\ @green) do
    Pulls.put(
      n,
      Map.merge(
        %{
          "title" => "A build",
          "state" => "open",
          "merged" => false,
          "mergeable" => true,
          "mergeable_state" => "clean",
          "head" => %{"ref" => "claude/b#{n}", "sha" => head},
          "base" => %{"ref" => "staging"}
        },
        extra
      ),
      [],
      checks
    )
  end

  defp pr(n), do: "github:pr/#{n}"

  defp open(ctx, n, template \\ "build") do
    {:ok, t} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "q",
          slug: "b#{n}",
          title: "Build #{n}",
          outcome: "merged",
          owner: ctx.a_lily,
          template: template,
          slots: %{"pr" => pr(n)},
          start_layer: 2
        },
        ctx.lily
      )

    t
  end

  defp act(ctx, t, name),
    do:
      ctx.h
      |> Reads.task(t)
      |> Map.fetch!(:layers)
      |> List.flatten()
      |> Enum.find(&(&1.name == name))

  defp finish_resolve(ctx, t, note \\ "nothing to fix") do
    a = act(ctx, t, "Resolve")
    _ = Brain.queue_take(ctx.h, t, a.act_id, ctx.lily)
    :ok = Brain.queue_finish(ctx.h, t, a.act_id, %{note: note}, ctx.lily)
  end

  defp decide(ctx, t, name, outcome, by) do
    Brain.queue_decide(
      ctx.h,
      t,
      act(ctx, t, name).act_id,
      %{outcome: outcome, note: "#{outcome} by test"},
      by
    )
  end

  defp approve_all(ctx, t) do
    :ok = decide(ctx, t, "As-built", "approved", ctx.lily)
    :ok = decide(ctx, t, "Peer", "approved", ctx.scarlett)
    :ok = decide(ctx, t, "PR review", "approved", ctx.andrew)
  end

  # A pull request on the new version, its resolve-conflicts finished
  # and every review approved at `head`.
  defp ready(ctx, n, head) do
    pull(n, head)
    t = open(ctx, n)
    finish_resolve(ctx, t)
    approve_all(ctx, t)
    t
  end

  defp page(ctx, t), do: Reads.task(ctx.h, t)
  defp facts(ctx, t), do: page(ctx, t).merge.facts
  defp pass(ctx), do: MergePass.run(ctx.h, retry: fn _ -> :ok end)

  test "a questionable task leaves the merge candidates", ctx do
    t = ready(ctx, 601, "69915ea")
    assert [%{task: ^t}] = Sunna.queue_merge_pass_eligible(ctx.h)

    assert {:ok, _} =
             Sunna.queue_action(ctx.h, "mark", %{"task" => t, "question" => "Why?"}, ctx.andrew)

    assert [] == Sunna.queue_merge_pass_eligible(ctx.h)
    refute ctx.h in Pass.households()
  end

  test "a task opened from a template with resolve-conflicts records its version and is on the new flow; one without is not",
       ctx do
    pull(1, "h1")
    t = open(ctx, 1)
    old = open(ctx, 2, "old")
    assert %{template_version: 1, resolve_conflicts: true, bounces: 0} = page(ctx, t).task
    assert %{resolve_conflicts: false} = page(ctx, old).task
    assert page(ctx, old).merge == nil
    assert act(ctx, t, "Resolve").status == "active" or act(ctx, t, "Resolve").view == "ready"
  end

  test "E9: a transfer approval cannot put a taken as-built merge review in the pass", ctx do
    [build, resolve, _, _] = layers(true)
    transfer = [%{name: "Transfer", type: "review", role: "peer", artifact: "pr"}]

    merge = [
      %{
        name: "As built review",
        type: "review",
        role: "author",
        artifact: "pr",
        destination: "staging",
        action: "merge"
      }
    ]

    :ok =
      Service.define_template(
        ctx.h,
        "transfer",
        %{title: "Transfer then build", layers: [transfer, build, resolve, merge]},
        ctx.andrew
      )

    pull(347, "65d1f4a")

    {:ok, t} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "q",
          slug: "transfer",
          title: "Build",
          outcome: "merged",
          owner: ctx.a_lily,
          template: "transfer",
          slots: %{"pr" => pr(347)}
        },
        ctx.lily
      )

    :ok = decide(ctx, t, "Transfer", "approved", ctx.scarlett)
    assert act(ctx, t, "Transfer").approved_pin == "65d1f4a"
    pull(347, "69915ea")
    id = act(ctx, t, "Build it").act_id
    :ok = Brain.queue_take(ctx.h, t, id, ctx.lily)
    :ok = Brain.queue_finish(ctx.h, t, id, %{note: "Built", result: pr(347)}, ctx.lily)
    finish_resolve(ctx, t)
    review = act(ctx, t, "As built review")
    :ok = Brain.queue_take(ctx.h, t, review.act_id, ctx.lily)
    assert act(ctx, t, "As built review").view == "active"
    assert [] = Sunna.queue_merge_pass_eligible(ctx.h)

    :ok = decide(ctx, t, "As built review", "approved", ctx.lily)
    assert [%{task: ^t, pins: ["69915ea"]}] = Sunna.queue_merge_pass_eligible(ctx.h)
  end

  test "example 1: two pull requests, no conflict, merge in order at their approved heads, each settling its review and setting the dirty flag",
       ctx do
    a = ready(ctx, 11, "ha")
    b = ready(ctx, 12, "hb")
    Pulls.status("staging", "ha", "ahead")
    Pulls.status("staging", "hb", "ahead")

    assert [{^a, {:merged, "ha"}}, {^b, {:merged, "hb"}}] = pass(ctx)
    assert {:merge, 11, "ha", "ghp_write"} in Pulls.writes()
    assert {:merge, 12, "hb", "ghp_write"} in Pulls.writes()
    assert act(ctx, a, "PR review").status == "done"
    assert act(ctx, a, "Release").status == "active"

    assert Enum.any?(
             page(ctx, a).history,
             &(&1.what == "merged by the platform" and &1.note =~ "merge pass")
           )

    # Each merge set the flag: the pass after finds nothing eligible.
    assert :ok = Sunna.queue_merge_pass_claim(ctx.h)
    assert :done = Sunna.queue_merge_pass_finish(ctx.h)
    assert [] = pass(ctx)
  end

  # sunna/queue#61 example 19 (sunna/merge_pass#4): a pull request of a
  # task that waits on another task, of either kind, is not eligible, and
  # the pass calls nothing for it; at the clear it is eligible again.
  test "61 example 19: a waiting task's pull request is not eligible for the pass, until the wait clears",
       ctx do
    t = ready(ctx, 11, "ha")
    Pulls.tip("staging", "b1")
    Pulls.status("staging", "ha", "behind")
    assert :triggered = MergePass.watch(ctx.h)

    {:ok, other} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "q",
          slug: "other",
          title: "Other",
          outcome: "done",
          layers: [[%{name: "Do it", type: "draft", assignee: ctx.a_andrew}]]
        },
        ctx.andrew
      )

    :ok = Service.set_task_wait(ctx.h, t, other, "needs it", ctx.andrew)
    assert [] = pass(ctx)
    refute Enum.any?(Pulls.writes(), &match?({:merge, 11, _, _}, &1))
    assert act(ctx, t, "PR review").status == "active"

    # The wait landed after the watch. Clearing it must trigger another
    # pass even with the same head, checks and staging tip (sunna/merge_pass#5).
    :ok = Service.clear_task_wait(ctx.h, t, other, "not needed after all", ctx.andrew)
    assert :triggered = MergePass.watch(ctx.h)
    assert :same = MergePass.watch(ctx.h)
    assert [{^t, {:merged, "ha"}}] = pass(ctx)
    assert {:merge, 11, "ha", "ghp_write"} in Pulls.writes()
    refute Enum.any?(facts(ctx, t), &(&1.kind == "return"))
  end

  test "example 2: a conflict returns the pull request to resolve-conflicts, the reviews back to waiting, a bounce counted",
       ctx do
    t = ready(ctx, 21, "h1")
    Pulls.tip("staging", "b1")
    pull(21, "h1", %{"mergeable" => false, "mergeable_state" => "dirty"})

    assert [{^t, {:returned, "conflict"}}] = MergePass.run(ctx.h, ahead: nil)
    p = page(ctx, t)
    assert act(ctx, t, "Resolve").view in ["ready", "active"]
    assert act(ctx, t, "As-built").status == "pending"
    assert act(ctx, t, "PR review").approved_pin == nil
    assert p.task.bounces == 1

    assert %{kind: "return", reason: "conflict", head: "h1", failed_base: "b1", bounces: 1} =
             p.merge.latest

    # No longer eligible: resolve-conflicts is open again.
    assert Sunna.queue_merge_pass_eligible(ctx.h) == []
  end

  test "example 3 and example 19: resolve-conflicts finishes on a new head, the range-diff names four endpoints, and the reviews approving it re-enter the pass",
       ctx do
    t = ready(ctx, 31, "h1")
    Pulls.tip("staging", "b1")
    pull(31, "h1", %{"mergeable" => false, "mergeable_state" => "dirty"})
    assert [{^t, {:returned, "conflict"}}] = pass(ctx)

    pull(31, "h2")
    finish_resolve(ctx, t, "merged staging in, resolved")
    rd = page(ctx, t).merge.range_diff
    assert %{old_head: "h1", new_head: "h2", new_base: "b1"} = rd
    assert rd.command =~ "..h1"
    assert rd.command =~ "b1..h2"

    approve_all(ctx, t)
    # A decision triggers a pass (sunna#199).
    assert_enqueued(worker: MergePassWorker, args: %{"household_id" => ctx.h})
    Pulls.status("staging", "h2", "ahead")
    assert [{^t, {:merged, "h2"}}] = pass(ctx)
  end

  test "example 4: a head moved by more than a clean merge of staging is a head mismatch; the approvals lapse, nothing returns, no bounce",
       ctx do
    t = ready(ctx, 41, "h2")
    pull(41, "h3")
    Pulls.commits("staging", "h3", [{"h3", 1}])

    assert [{^t, :lapsed}] = pass(ctx)
    p = page(ctx, t)
    assert p.task.bounces == 0
    assert Enum.any?(p.merge.facts, &(&1.reason == "head_mismatch"))
    assert act(ctx, t, "As-built").status == "pending"
    assert act(ctx, t, "Resolve").status == "done"
    refute Enum.any?(Pulls.writes(), &match?({:merge, 41, _, _}, &1))
  end

  test "example 5 and example 18: the merge names the approved head, so a push in the window is refused by GitHub and recorded as a head mismatch",
       ctx do
    t = ready(ctx, 51, "h2")
    # The read says h2; GitHub's own head is h3 by the merge call.
    Pulls.status("staging", "h2", "ahead")
    Pulls.refuse_writes(409)

    assert [{^t, {:held, "head_mismatch"}}] = pass(ctx)
    p = page(ctx, t)
    assert %{kind: "refusal", reason: "head_mismatch", head: "h2"} = p.merge.latest
    assert p.task.bounces == 0
    assert Enum.empty?(for {:merge, _, _, _} = w <- Pulls.writes(), do: w)
  end

  test "example 6: a trigger during a pass sets the dirty flag, and the pass runs again when it ends",
       ctx do
    _t = ready(ctx, 61, "h1")
    assert :ok = Sunna.queue_merge_pass_claim(ctx.h)
    # A trigger while it runs: the flag set, and another pass is busy.
    :ok = Sunna.queue_merge_pass_dirty(ctx.h)
    assert :busy = MergePassWorker.pass(ctx.h)
    assert :again = Sunna.queue_merge_pass_finish(ctx.h)
    # The second claims, clearing the flag as it starts.
    assert :ok = Sunna.queue_merge_pass_claim(ctx.h)
    assert :done = Sunna.queue_merge_pass_finish(ctx.h)
  end

  test "example 7: a pass that died leaves its marker, recovered with no trigger once it is stale; a merged pull request is passed over",
       ctx do
    t = ready(ctx, 71, "h1")
    Pulls.status("staging", "h1", "ahead")
    assert :ok = Sunna.queue_merge_pass_claim(ctx.h)
    assert [] = Sunna.queue_merge_pass_recover()

    Oneiroi.Apsu.Clock.Fake.advance(11 * 60)
    assert ctx.h in Sunna.queue_merge_pass_recover()
    assert [{^t, {:merged, "h1"}}] = MergePassWorker.pass(ctx.h)
    # Safe to repeat: merged, it is no longer eligible.
    assert [] = MergePassWorker.pass(ctx.h)
  end

  test "example 8: the third counted return escalates to the witness instead of reopening resolve-conflicts; his answer releases it",
       ctx do
    t = ready(ctx, 81, "h1")
    Pulls.tip("staging", "b1")

    for {head, i} <- [{"h1", 1}, {"h2", 2}] do
      pull(81, head, %{"mergeable" => false, "mergeable_state" => "dirty"})
      assert [{^t, {:returned, "conflict"}}] = pass(ctx)
      assert page(ctx, t).task.bounces == i
      pull(81, "h#{i + 1}")
      finish_resolve(ctx, t, "resolved")
      approve_all(ctx, t)
    end

    pull(81, "h3", %{"mergeable" => false, "mergeable_state" => "dirty"})
    assert [{^t, {:returned, "conflict"}}] = pass(ctx)
    p = page(ctx, t)
    assert p.task.escalated
    assert %{escalated: true, escalation: q} = p.merge
    assert is_binary(q)
    assert q =~ ~r{/q1$}
    question = Enum.find(p.questions, &(&1.citation == q))
    assert question.answerer == ctx.a_andrew
    assert question.asker == "platform"
    assert question.decision =~ "github:pr/81"
    assert question.lean =~ "by hand"
    # Resolve-conflicts stays done, and the pass leaves it alone.
    assert act(ctx, t, "Resolve").status == "done"
    assert Sunna.queue_merge_pass_eligible(ctx.h) == []

    # His answer releases it for another try: the count reset, a return made.
    :ok =
      Sunna.queue_answer_question(
        ctx.h,
        t,
        q,
        "Release it for another try; it changes no maintained document.",
        ctx.andrew
      )

    p = page(ctx, t)
    refute p.task.escalated
    assert p.task.bounces == 0
    assert act(ctx, t, "Resolve").view in ["ready", "active"]
  end

  test "example 9: mergeability not yet computed is held and retried alone with backoff, then held unresolved; never a return, never the flag",
       ctx do
    t = ready(ctx, 91, "h1")
    pull(91, "h1", %{"mergeable" => nil, "mergeable_state" => "unknown"})

    assert [{^t, :retry}] = MergePass.run(ctx.h, retry: &MergePassRetryWorker.first/1)
    assert_enqueued(worker: MergePassRetryWorker, args: %{"task" => t, "try" => 1})
    assert MergePassRetryWorker.delay(1) == 15
    assert MergePassRetryWorker.delay(10) == 240

    act_id = act(ctx, t, "PR review").act_id
    _ = MergePassRetryWorker.retry(ctx.h, t, act_id, MergePassRetryWorker.tries())
    p = page(ctx, t)
    assert Enum.any?(p.merge.facts, &(&1.reason == "mergeability_unresolved"))
    assert p.task.bounces == 0
    refute Enum.any?(p.merge.facts, &(&1.kind == "return"))
    assert :ok = Sunna.queue_merge_pass_claim(ctx.h)
    assert :done = Sunna.queue_merge_pass_finish(ctx.h)
  end

  test "example 10: a pull request on a task from the older version, approved with green checks, is not walked, merged or returned, and no event is written on its task",
       ctx do
    pull(101, "h1")
    t = open(ctx, 101, "old")
    approve_all(ctx, t)
    history = length(page(ctx, t).history)

    assert [] = pass(ctx)
    :ok = Sunna.queue_merge_pass_dirty(ctx.h)
    assert [] = MergePassWorker.pass(ctx.h)
    assert Pulls.writes() == []
    assert length(page(ctx, t).history) == history
    assert page(ctx, t).merge == nil
    assert act(ctx, t, "PR review").status == "active"
  end

  test "example 15: failing checks take the head's one re-run of its Actions jobs, a queue fact; failed again, a failing-checks return with a bounce",
       ctx do
    t = ready(ctx, 151, "h1")
    Pulls.status("staging", "h1", "ahead")
    pull(151, "h1", %{}, @failed)
    Pulls.runs("h1", [{7001, "completed", "failure"}, {7002, "completed", "success"}])

    assert [{^t, :rerun}] = pass(ctx)
    assert {:rerun, 7001, "ghp_write"} in Pulls.writes()
    rerun = page(ctx, t).merge.latest
    assert %{kind: "rerun", head: "h1", runs: [7001]} = rerun
    assert rerun.words =~ "h1"
    assert rerun.words =~ "one re-run"
    assert page(ctx, t).task.bounces == 0

    assert [{^t, {:returned, "failing_checks"}}] = pass(ctx)
    assert page(ctx, t).task.bounces == 1
  end

  test "example 15, no Actions run: checks that are not an Actions run count their one re-run as spent, so the return follows at once",
       ctx do
    t = ready(ctx, 152, "h1")
    Pulls.status("staging", "h1", "ahead")
    pull(152, "h1", %{}, @failed)

    assert [{^t, {:returned, "failing_checks"}}] = pass(ctx)

    assert [%{kind: "rerun", runs: []}, %{kind: "return", reason: "failing_checks"}] =
             facts(ctx, t)
  end

  test "a re-run the token may not make is held blocked, naming the refusal site; nothing is spent",
       ctx do
    t = ready(ctx, 153, "h1")
    Pulls.status("staging", "h1", "ahead")
    pull(153, "h1", %{}, @failed)
    Pulls.runs("h1", [{7003, "completed", "failure"}])
    Pulls.refuse_reruns(403)

    assert [{^t, {:held, "blocked"}}] = pass(ctx)
    assert page(ctx, t).merge.latest.words =~ "brain_merge_pass_rerun_refused"
    refute Sunna.queue_rerun_spent?(ctx.h, t, "h1")
  end

  test "example 16: a branch rule is not a conflict: held blocked, no return, no bounce", ctx do
    t = ready(ctx, 161, "h1")
    Pulls.status("staging", "h1", "ahead")
    pull(161, "h1", %{"mergeable" => false, "mergeable_state" => "blocked"})

    assert [{^t, {:held, "blocked"}}] = pass(ctx)
    assert page(ctx, t).task.bounces == 0
    # The same refusal again records nothing new.
    assert [{^t, {:held, "blocked"}}] = pass(ctx)
    assert length(facts(ctx, t)) == 1
  end

  test "a 405 is never read as a conflict: the mergeability is read again and classified by that",
       ctx do
    t = ready(ctx, 162, "h1")
    Pulls.status("staging", "h1", "ahead")
    Pulls.refuse_writes(405)

    assert [{^t, {:held, "blocked"}}] = pass(ctx)
    refute Enum.any?(facts(ctx, t), &(&1.kind == "return"))
  end

  test "sunna/merge_pass#5: a head behind staging, green and not conflicting, merges as it is at its approved head",
       ctx do
    t = ready(ctx, 171, "h1")
    Pulls.tip("staging", "b1")
    Pulls.status("staging", "h1", "behind")

    assert [{^t, {:merged, "h1"}}] = pass(ctx)
    assert {:merge, 171, "h1", "ghp_write"} in Pulls.writes()
    refute Enum.any?(facts(ctx, t), &(&1.kind == "return"))
    assert page(ctx, t).task.bounces == 0
    assert act(ctx, t, "PR review").status == "done"
    assert act(ctx, t, "Release").status == "active"
  end

  test "sunna/merge_pass#5: behind staging and in conflict is a conflict return; behind and failing is a failing-checks return after its re-run",
       ctx do
    c = ready(ctx, 174, "h1")
    Pulls.tip("staging", "b1")
    Pulls.status("staging", "h1", "behind")
    pull(174, "h1", %{"mergeable" => false, "mergeable_state" => "dirty"})

    assert [{^c, {:returned, "conflict"}}] = pass(ctx)
    assert page(ctx, c).task.bounces == 1

    f = ready(ctx, 175, "f1")
    Pulls.status("staging", "f1", "behind")
    pull(175, "f1", %{}, @failed)
    Pulls.runs("f1", [{7501, "completed", "failure"}])

    assert [{^f, :rerun}] = pass(ctx)
    assert [{^f, {:returned, "failing_checks"}}] = pass(ctx)
    assert page(ctx, f).task.bounces == 1
  end

  test "sunna/merge_pass#5: a behind-staging return written before still folds as written, its approvals carried across a clean merge of staging",
       ctx do
    t = ready(ctx, 176, "h1")
    review = act(ctx, t, "PR review")
    rc = act(ctx, t, "Resolve")

    # A return as the pass wrote one before sunna/merge_pass#5, appended
    # as it was: resolve-conflicts reopened, nothing cleared, no bounce.
    :ok =
      Oneiroi.EventStore.append_to_stream(
        "task-#{ctx.h}-#{t}",
        :any_version,
        [
          %EventStore.EventData{
            event_type: Atom.to_string(E.PrReturned),
            data: %E.PrReturned{
              actor: MergePass.actor(),
              at: Clock.now(),
              id: ctx.h,
              task: t,
              act: review.act_id,
              pr: review.artifact,
              reason: "behind_staging",
              head: "h1",
              approved_base: nil,
              failed_base: "b1",
              ahead: nil,
              bounces: 0,
              reopened: rc.act_id,
              returned: [],
              cleared: [],
              escalated: false,
              question: nil,
              words:
                "Returned to #{rc.act_id} for its head behind staging's tip: h1 keeps its approvals for the carry to judge, approved on an unknown commit, failed against b1; no bounce, the count stays 0 (sunna#202)."
            },
            metadata: %{}
          }
        ]
      )

    assert %{reason: "behind_staging", kind: "return"} =
             eventually(fn -> List.last(facts(ctx, t)) end, &match?(%{kind: "return"}, &1))

    assert page(ctx, t).task.bounces == 0
    assert act(ctx, t, "PR review").approved_pin == "h1"
    assert act(ctx, t, "Resolve").status != "done"

    # The builder merges staging in: h2, a clean merge of h1 and b1.
    pull(176, "h2")
    Pulls.commits("staging", "h2", [{"h2", ["h1", "b1"]}])
    Pulls.commits("staging", "h1", [])
    Pulls.changed("h1", "b1", [{"lib/a.ex", "modified", "x1"}])
    Pulls.changed("b1", "h1", [{"lib/b.ex", "modified", "y1"}])
    Pulls.changed("h1", "h2", [{"lib/a.ex", "modified", "x1"}])
    Pulls.changed("b1", "h2", [{"lib/b.ex", "modified", "y1"}])
    finish_resolve(ctx, t, "merged staging in")
    Pulls.status("staging", "h2", "ahead")

    assert [{^t, {:merged, "h2"}}] = pass(ctx)
    assert page(ctx, t).merge.range_diff == nil
  end

  test "a merge of staging that changed a file both sides changed is not clean: the approvals lapse",
       ctx do
    t = ready(ctx, 172, "h1")
    pull(172, "h2")
    Pulls.commits("staging", "h2", [{"h2", ["h1", "b1"]}])
    Pulls.commits("staging", "h1", [])
    Pulls.changed("h1", "b1", [{"lib/a.ex", "modified", "x1"}])
    Pulls.changed("b1", "h1", [{"lib/a.ex", "modified", "y1"}])
    Pulls.changed("h1", "h2", [{"lib/a.ex", "modified", "z1"}])
    Pulls.changed("b1", "h2", [{"lib/a.ex", "modified", "z1"}])

    assert [{^t, :lapsed}] = pass(ctx)
  end

  test "checks still running are a refusal, never a return, and set no flag", ctx do
    t = ready(ctx, 173, "h1")
    Pulls.status("staging", "h1", "ahead")
    pull(173, "h1", %{}, @running)

    assert [{^t, {:held, "checks_not_green"}}] = pass(ctx)
    refute Enum.any?(facts(ctx, t), &(&1.kind == "return"))
  end

  test "example 17: a standing waiver carries across a return; the review approved goes back to waiting",
       ctx do
    pull(181, "h1")
    t = open(ctx, 181)
    finish_resolve(ctx, t)
    :ok = Sunna.queue_stand_waiver(ctx.h, t, "standing", ctx.lily)
    :ok = decide(ctx, t, "Peer", "approved", ctx.scarlett)
    :ok = decide(ctx, t, "PR review", "approved", ctx.andrew)
    assert act(ctx, t, "As-built").waived_by == ctx.a_lily

    Pulls.tip("staging", "b1")
    pull(181, "h1", %{"mergeable" => false, "mergeable_state" => "dirty"})
    assert [{^t, {:returned, "conflict"}}] = pass(ctx)
    assert act(ctx, t, "Peer").status == "pending"
    assert ctx.a_lily in page(ctx, t).waivers
  end

  test "example 20: a conflict fixed on the first pass counts no bounce and lapses nothing",
       ctx do
    pull(201, "h1")
    t = open(ctx, 201)
    pull(201, "h2")
    finish_resolve(ctx, t, "resolved the conflict with staging")
    assert page(ctx, t).task.bounces == 0
    assert page(ctx, t).merge.facts == []
    assert act(ctx, t, "As-built").view in ["ready", "active"]
  end

  test "a merge by hand at a head other than the approvals' pins asks the witness beside the merge's review",
       ctx do
    t = ready(ctx, 211, "h1")
    review = act(ctx, t, "PR review")

    :ok =
      Sunna.queue_settle_merge(
        ctx.h,
        t,
        review.act_id,
        "hX",
        Actor.new(:job, "brain_merge_watch"),
        "staging"
      )

    assert [q] = Enum.filter(page(ctx, t).questions, &(&1.asks == review.act_id))
    assert q.citation == "#{review.act_id}/q1"
    assert q.answerer == ctx.a_andrew
    assert q.status == "open"
    assert q.decision =~ "merged by hand"
  end

  test "the minute's watch triggers a pass when a head, its checks or staging's tip changed, and not otherwise",
       ctx do
    _t = ready(ctx, 221, "h1")
    assert :triggered = MergePass.watch(ctx.h)
    assert :same = MergePass.watch(ctx.h)
    pull(221, "h1", %{}, @running)
    assert :triggered = MergePass.watch(ctx.h)
    Pulls.tip("staging", "b9")
    assert :triggered = MergePass.watch(ctx.h)
  end
end

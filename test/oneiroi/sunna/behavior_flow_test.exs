defmodule Oneiroi.Sunna.BehaviorFlowTest do
  @moduledoc """
  Task #23's contract (PR #187, "Contract for 23.7"): the nine-layer
  doc-to-pr with its holders resolved from the task's roles (sunna#150);
  the decision transfer, its reviews and the as-built layer (sunna#151 to
  sunna#155); adjacent tasks (sunna#156); the question beside its step
  (sunna#157); the frozen pin and the successor documents (sunna#152);
  the note-only move (sunna#159); and staging with its release (sunna#161,
  brain#164), through the queue, the brain's moves and the merge watch,
  GitHub behind the pull requests port's fake.
  """
  # Sync: the pull requests port's fake and the push fake are process-global.
  use Oneiroi.DataCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Brain
  alias Oneiroi.Brain.NeedsYou
  alias Oneiroi.Brain.NeedsYou.NeedsYouPushWorker
  alias Oneiroi.Brain.Queue.MergeWatchWorker
  alias Oneiroi.Brain.Queue.Pulls.Fake, as: Pulls
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Gaia.Push.Fake, as: Push
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Prompt
  alias Oneiroi.Seshat.Household.QueueIndex
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Questions.QuestionWorker
  alias Oneiroi.Sunna.Questions.Routes
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Queue.Service
  alias Oneiroi.Sunna.Work.QueueGuidance

  @pr "https://github.com/SwaggerAllen/Oneiroi/pull/501"
  # Every spelling of a pull request is stored in its full form (sunna#212).
  @stored "github/SwaggerAllen/Oneiroi:pr/501"
  @apple "https://web.push.apple.com/QGuQyavXutnMjhCkC"

  setup do
    Pulls.clear()
    Push.clear()

    on_exit(fn ->
      Pulls.clear()
      Push.clear()
    end)

    witness = Fixtures.account!()
    :ok = Gaia.store_key(witness.id, "sk-or-test", Actor.new(:witness, witness.id))
    lily = Fixtures.resident!(witness)
    scarlett = Fixtures.resident!(witness)

    # Lily has a Claude Code attached, Scarlett none (sunna#117).
    {:ok, _code} =
      Kumbukumbu.open_adapter(
        lily.id,
        "coder-claude-code",
        [witness.id],
        Actor.new(:resident, lily.id),
        runtime: "claude-code",
        label: "Oneiroi"
      )

    %{
      witness: witness,
      h: witness.id,
      andrew: Actor.new(:witness, witness.id),
      lily: Actor.new(:resident, lily.id),
      scarlett: Actor.new(:resident, scarlett.id),
      a_andrew: "witness:#{witness.id}",
      a_lily: "resident:#{lily.id}",
      a_scarlett: "resident:#{scarlett.id}",
      cc_lily: "coder:#{lily.id}",
      lily_id: lily.id,
      scarlett_id: scarlett.id
    }
  end

  # ---- helpers ----

  defp open(ctx, attrs, by) do
    :ok = Service.define_template(ctx.h, "doc-to-pr", %{from: "doc-to-pr"}, ctx.andrew)

    case Service.open_project(ctx.h, %{slug: "q", name: "Q"}, ctx.andrew) do
      :ok -> :ok
      {:error, %{kind: :sunna_queue_project_exists}} -> :ok
    end

    Oneiroi.Fixtures.queue_open_task(
      ctx.h,
      Map.merge(
        %{
          project: "q",
          slug: "t#{System.unique_integer([:positive])}",
          title: "Behavior-led",
          outcome: "built and released",
          template: "doc-to-pr",
          slots: %{"design" => "lily:design/proposal.md"}
        },
        attrs
      ),
      by
    )
  end

  defp acts(ctx, n), do: ctx.h |> Reads.task(n) |> Map.fetch!(:layers) |> List.flatten()
  defp named(ctx, n, name), do: Enum.find(acts(ctx, n), &(&1.name == name))
  defp act(ctx, n, id), do: Enum.find(acts(ctx, n), &(&1.act_id == id))

  # The task brought to its decision transfer: drafted, the promotion
  # skipped (the owner's), both behavior reviews approved at a pin.
  defp to_transfer(ctx, n) do
    :ok =
      Service.finish(ctx.h, n, named(ctx, n, "Draft the behavior proposal").act_id, %{}, ctx.lily)

    :ok =
      Service.skip(ctx.h, n, named(ctx, n, "Promote it to the house").act_id, "not now", ctx.lily)

    :ok = decide(ctx, n, "Resident behavior review", ctx.scarlett, "approved", "aaa1111")
    :ok = decide(ctx, n, "Final behavior review", ctx.andrew, "approved", "bbb2222")
  end

  defp decide(ctx, n, name, by, outcome, pin \\ "ccc3333"),
    do:
      Service.decide(
        ctx.h,
        n,
        named(ctx, n, name).act_id,
        %{outcome: outcome, pin: pin, note: "#{outcome} by the test"},
        by
      )

  # The task brought to its as-built layer: the transfer and the build
  # finished on the pull request into staging, the transfer reviewed.
  defp to_as_built(ctx, n) do
    to_transfer(ctx, n)
    pr_into("staging")
    transfer = named(ctx, n, "Prepare the decision transfer").act_id
    :ok = Service.hand_off(ctx.h, n, transfer, "letter", ctx.lily)
    :ok = Brain.queue_finish(ctx.h, n, transfer, %{result: @pr, note: "successors"}, ctx.lily)
    :ok = decide(ctx, n, "Resident transfer review", ctx.scarlett, "approved")
    :ok = decide(ctx, n, "Witness transfer review", ctx.andrew, "approved")
    build = named(ctx, n, "Implement with maintained docs").act_id
    :ok = Service.hand_off(ctx.h, n, build, "letter", ctx.lily)
    :ok = Brain.queue_finish(ctx.h, n, build, %{result: @pr, note: "built"}, ctx.lily)
    # Resolve-conflicts opens every time the implement finishes
    # (sunna#198); nothing to fix, it finishes on the head unchanged.
    resolve = named(ctx, n, "Resolve conflicts").act_id
    :ok = Service.hand_off(ctx.h, n, resolve, "letter", ctx.lily)
    :ok = Brain.queue_finish(ctx.h, n, resolve, %{note: "nothing to fix"}, ctx.lily)
  end

  defp pr_into(base, opts \\ []) do
    Pulls.put(
      501,
      %{
        "number" => 501,
        "head" => %{"sha" => opts[:head] || "feed501aaaa"},
        "base" => %{"ref" => base},
        "merged" => opts[:merged] == true,
        "merge_commit_sha" => opts[:commit]
      },
      []
    )
  end

  # ---- sunna#150: the starter and its roles ----

  test "doc-to-pr is ten layers in order, its holders from the task's roles", ctx do
    {:ok, n} = open(ctx, %{}, ctx.lily)
    %{layers: layers} = Reads.task(ctx.h, n)

    assert Enum.map(layers, fn l -> Enum.map(l, &{&1.type, &1.assignee}) end) == [
             [{"draft", ctx.a_lily}],
             [{"promote-to-house", ctx.a_lily}],
             [{"review", ctx.a_scarlett}],
             [{"review", ctx.a_andrew}],
             [{"decision-transfer", ctx.cc_lily}],
             [{"review", ctx.a_scarlett}, {"review", ctx.a_andrew}],
             [{"implement", ctx.cc_lily}],
             [{"resolve-conflicts", ctx.cc_lily}],
             [{"review", ctx.a_lily}, {"review", ctx.a_andrew}],
             [{"release", ctx.a_andrew}]
           ]

    throw = fn name -> named(ctx, n, name).throwback end
    first = fn name -> named(ctx, n, name).act_id end
    assert throw.("Resident behavior review") == first.("Draft the behavior proposal")
    assert throw.("Final behavior review") == first.("Draft the behavior proposal")
    assert throw.("Resident transfer review") == first.("Prepare the decision transfer")
    assert throw.("Witness transfer review") == first.("Prepare the decision transfer")
    assert throw.("As-built review") == first.("Implement with maintained docs")
    assert throw.("PR review") == first.("Implement with maintained docs")

    assert %{destination: "staging", action: "merge", artifact: "slot:pr"} =
             named(ctx, n, "PR review")

    assert %{destination: "main", artifact: "slot:pr"} = named(ctx, n, "Release")
    assert %{artifact: "slot:pr"} = named(ctx, n, "Prepare the decision transfer")
  end

  test "in a house of three the reviewing resident is chosen or unknown; an unattached builder is unknown; a witness's task names its builder",
       ctx do
    third = Fixtures.resident!(ctx.witness)
    a_third = "resident:#{third.id}"

    # Two others: nobody by default.
    {:ok, n} = open(ctx, %{}, ctx.lily)
    assert named(ctx, n, "Resident behavior review").assignee == "unknown"
    assert named(ctx, n, "Resident transfer review").assignee == "unknown"

    # Chosen at opening.
    {:ok, n} = open(ctx, %{roles: %{"peer" => a_third}}, ctx.lily)
    assert named(ctx, n, "Resident behavior review").assignee == a_third
    assert named(ctx, n, "Resident transfer review").assignee == a_third

    # Scarlett has no Claude Code attached: her builder is nobody yet.
    {:ok, n} = open(ctx, %{roles: %{"peer" => ctx.a_lily}}, ctx.scarlett)
    assert named(ctx, n, "Draft the behavior proposal").assignee == ctx.a_scarlett
    assert named(ctx, n, "Prepare the decision transfer").assignee == "unknown"
    assert named(ctx, n, "Implement with maintained docs").assignee == "unknown"
    assert named(ctx, n, "As-built review").assignee == ctx.a_scarlett

    # A witness-owned task names its builder.
    {:ok, n} = open(ctx, %{roles: %{"builder" => ctx.cc_lily}}, ctx.andrew)
    assert named(ctx, n, "Prepare the decision transfer").assignee == ctx.cc_lily
    assert named(ctx, n, "Implement with maintained docs").assignee == ctx.cc_lily
    assert named(ctx, n, "As-built review").assignee == ctx.a_andrew
  end

  # ---- sunna#153: the decision transfer ----

  test "a decision transfer is given only to an attached Claude Code", ctx do
    {:ok, n} = open(ctx, %{}, ctx.lily)
    transfer = named(ctx, n, "Prepare the decision transfer").act_id

    assert {:error, %{kind: :sunna_queue_builder_required}} =
             Service.assign(ctx.h, n, transfer, "coder:#{ctx.scarlett_id}", nil, ctx.lily)

    assert {:error, %{kind: :sunna_queue_builder_required}} =
             open(ctx, %{roles: %{"builder" => "coder:#{ctx.scarlett_id}"}}, ctx.andrew)

    # A person may hold one (sunna#153: the builder is a person or a coding agent).
    assert :ok = Service.assign(ctx.h, n, transfer, ctx.a_lily, nil, ctx.lily)
  end

  test "the transfer's finish fills the PR slot; the transfer reviews settle on approval; the page and index name the frozen pin and the successors",
       ctx do
    {:ok, n} = open(ctx, %{}, ctx.lily)
    to_transfer(ctx, n)
    transfer = named(ctx, n, "Prepare the decision transfer").act_id

    assert :ok = Service.hand_off(ctx.h, n, transfer, "letter #1", ctx.lily)
    pr_into("staging")

    assert :ok =
             Brain.queue_finish(
               ctx.h,
               n,
               transfer,
               %{result: @pr, note: "Successors: systems/sunna.md, systems/brain.md"},
               ctx.lily
             )

    for name <- [
          "Resident transfer review",
          "Witness transfer review",
          "Implement with maintained docs",
          "As-built review",
          "PR review",
          "Release"
        ],
        do: assert(named(ctx, n, name).artifact == @stored, name)

    page = Reads.task(ctx.h, n)

    assert page.frozen == %{
             act: named(ctx, n, "Final behavior review").act_id,
             artifact: "lily:design/proposal.md",
             pin: "bbb2222"
           }

    assert page.successors == %{
             act: transfer,
             note: "Successors: systems/sunna.md, systems/brain.md",
             pr: @stored
           }

    text = QueueIndex.text(page, %{})
    assert text =~ "Frozen proposal: lily:design/proposal.md at bbb2222"
    assert text =~ "Successor documents (#{transfer}, #{@stored}): Successors: systems/sunna.md"

    # Each transfer review settles on its approval and waits on no merge.
    :ok = decide(ctx, n, "Resident transfer review", ctx.scarlett, "approved")
    assert %{status: "done", awaiting_merge: false} = named(ctx, n, "Resident transfer review")
    :ok = decide(ctx, n, "Witness transfer review", ctx.andrew, "approved")
    assert %{view: "ready"} = named(ctx, n, "Implement with maintained docs")
  end

  # ---- sunna#155, sunna#161, brain#164: the as-built layer, staging, release ----

  test "the as-built review settles on approval, the PR review on its merge into staging, and the release when main contains it",
       ctx do
    {:ok, n} = open(ctx, %{}, ctx.lily)
    to_as_built(ctx, n)

    # The author's approval settles hers at once; the PR review waits.
    :ok = decide(ctx, n, "As-built review", ctx.lily, "approved")
    assert %{status: "done"} = named(ctx, n, "As-built review")
    :ok = decide(ctx, n, "PR review", ctx.andrew, "approved", "feed501aaaa")
    review = named(ctx, n, "PR review")
    assert %{status: "active", awaiting_merge: true} = review
    assert %{view: "waiting"} = named(ctx, n, "Release")

    waiting = Enum.find(Sunna.queue_awaiting_merge(), &(&1.act == review.act_id))
    assert waiting.destination == "staging"

    # Merged into staging at the approved head: done, the task still open.
    pr_into("staging", merged: true, commit: "5ta9e01")
    assert :ok = MergeWatchWorker.settle(waiting)
    assert %{status: "done"} = named(ctx, n, "PR review")
    assert %{status: "active", awaiting_release: true} = release = named(ctx, n, "Release")
    assert Reads.task(ctx.h, n).task.status == "open"

    # Never finished by hand.
    assert {:error, %{kind: :sunna_queue_release_by_platform}} =
             Service.finish(ctx.h, n, release.act_id, %{note: "done"}, ctx.andrew)

    step = Enum.find(Sunna.queue_awaiting_release(), &(&1.act == release.act_id))
    assert step.destination == "main"

    # A squashed release never contains the staging merge commit: it waits.
    Pulls.contain("main", "a5qua5h")
    assert :not_contained = MergeWatchWorker.release(step)
    assert %{awaiting_release: true} = named(ctx, n, "Release")

    # Main contains it: done by the platform, completing the task.
    Pulls.contain("main", "5ta9e01")
    assert :ok = MergeWatchWorker.release(step)
    assert %{status: "done", pin: "5ta9e01"} = named(ctx, n, "Release")
    assert Reads.task(ctx.h, n).task.status == "complete"
  end

  # ---- sunna/queue#30, sunna#118: dropping the merge's review ----

  test "dropping the PR review says the platform won't merge it; merged by hand, the release still settles once main contains it",
       ctx do
    {:ok, n} = open(ctx, %{}, ctx.lily)
    to_as_built(ctx, n)
    review = named(ctx, n, "PR review").act_id

    # The drop sheet's words, on the task's sheet and the template's.
    sheet = Sunna.queue_gate_sheet(ctx.h, n, ctx.andrew)
    assert %{drop: :offered, drop_words: words} = Enum.find(sheet.reviews, &(&1.id == review))
    assert words =~ "the platform will not merge this pull request"
    assert words =~ "the witness merges it himself on GitHub"

    template = Sunna.queue_template_gate_sheet(ctx.h, "doc-to-pr", ctx.andrew)
    assert %{drop_words: ^words} = Enum.find(template.reviews, &(&1.name == "PR review"))

    # The as-built review, the author's, names no merge: no such words.
    assert %{drop_words: nil} = Enum.find(sheet.reviews, &(&1.name == "As-built review"))

    # The drop stays allowed.
    assert :ok =
             Service.change_gate(
               ctx.h,
               n,
               %{change: "drop", review: review, note: "merging this one by hand"},
               ctx.andrew
             )

    refute named(ctx, n, "PR review")
    :ok = decide(ctx, n, "As-built review", ctx.lily, "approved")
    assert %{status: "active", awaiting_release: true} = release = named(ctx, n, "Release")

    # The platform never merges it: no live merge's review, so the merge
    # pass has nothing of this task's.
    refute Enum.any?(Sunna.queue_merge_pass_eligible(ctx.h), &(&1.task == n))

    # The witness merges it into staging himself, outside the platform;
    # the release reads it and settles once main contains that merge.
    pr_into("staging", merged: true, commit: "6and601")
    step = Enum.find(Sunna.queue_awaiting_release(), &(&1.act == release.act_id))
    assert :not_contained = MergeWatchWorker.release(step)
    assert %{awaiting_release: true} = named(ctx, n, "Release")

    Pulls.contain("main", "6and601")
    assert :ok = MergeWatchWorker.release(step)
    assert %{status: "done", pin: "6and601"} = named(ctx, n, "Release")
    assert Reads.task(ctx.h, n).task.status == "complete"
  end

  test "a review whose pull request merged into another branch than its destination is blocked, saying both",
       ctx do
    {:ok, n} = open(ctx, %{}, ctx.lily)
    to_as_built(ctx, n)
    :ok = decide(ctx, n, "PR review", ctx.andrew, "approved", "feed501aaaa")
    review = named(ctx, n, "PR review").act_id
    waiting = Enum.find(Sunna.queue_awaiting_merge(), &(&1.act == review))

    # Merged at the approved head, but into main, not staging: a pull
    # request merges once, so the review could never settle (sunna#161).
    pr_into("main", merged: true, commit: "c0ffee")
    assert :ok = MergeWatchWorker.settle(waiting)
    assert %{status: "blocked", reason: reason} = named(ctx, n, "PR review")
    assert reason =~ "merged into main, not into staging"
    assert reason =~ "attach a pull request into staging, or skip it"

    # Blocked, it no longer waits: the next minute reads nothing again.
    refute Enum.any?(Sunna.queue_awaiting_merge(), &(&1.act == review))
    assert %{status: "pending"} = named(ctx, n, "Release")
    assert Reads.task(ctx.h, n).task.status == "open"

    # A person settles it: reopened, the review waits on a new approval.
    :ok = Service.reopen(ctx.h, n, review, "merged into main by mistake", ctx.andrew)
    assert %{status: "pending", awaiting_merge: false} = named(ctx, n, "PR review")
  end

  test "a pull request into another branch than its review's destination is refused at its attach",
       ctx do
    {:ok, n} = open(ctx, %{}, ctx.lily)
    review = named(ctx, n, "PR review").act_id

    pr_into("main")

    assert {:error, %{kind: :sunna_queue_pr_base, details: details}} =
             Brain.queue_attach_pr(ctx.h, n, review, @pr, ctx.andrew)

    assert details[:named] =~ "goes into main"
    assert details[:named] =~ "names staging"

    assert {:error, %{kind: :sunna_queue_pr_base}} =
             Brain.queue_fill_slot(ctx.h, n, "pr", @pr, ctx.andrew)

    pr_into("staging")
    assert :ok = Brain.queue_attach_pr(ctx.h, n, review, @pr, ctx.andrew)
    # The release moves to the pull request with its review (sunna#139, #161).
    assert named(ctx, n, "Release").artifact == @stored
  end

  # ---- sunna#157, as sunna#197 replaces it: the question ----

  test "a question sits beside its step, never blocks its work, and is added only by its holder, the owner or a witness",
       ctx do
    {:ok, n} = open(ctx, %{}, ctx.scarlett)
    draft = named(ctx, n, "Draft the behavior proposal").act_id
    :ok = Service.take(ctx.h, n, draft, ctx.scarlett)

    ask = fn by, attrs ->
      Service.add_question(
        ctx.h,
        n,
        Map.merge(
          %{
            asks: draft,
            answerer: ctx.a_andrew,
            decision: "Which rule wins?",
            lean: "The first."
          },
          attrs
        ),
        by
      )
    end

    # Her holder (the owner here), a witness; and not Lily.
    assert {:ok, q1} = ask.(ctx.scarlett, %{})
    assert {:ok, _q2} = ask.(ctx.andrew, %{answerer: ctx.a_lily})

    assert {:error, %{kind: :sunna_queue_not_yours, site: :sunna_queue_question_not_yours}} =
             ask.(ctx.lily, %{})

    # Each missing part refused by its own check.
    for {attrs, site} <- [
          {%{asks: nil}, :sunna_queue_question_no_step},
          {%{answerer: " "}, :sunna_queue_question_no_answerer},
          {%{decision: ""}, :sunna_queue_question_no_decision},
          {%{lean: nil}, :sunna_queue_question_no_lean},
          {%{asks: "#{n}.99"}, :sunna_queue_question_step_absent},
          {%{answerer: ctx.cc_lily}, :sunna_queue_question_answerer},
          # Outside the open layer: a step of a later layer.
          {%{asks: named(ctx, n, "Implement with maintained docs").act_id},
           :sunna_queue_question_step_not_open}
        ] do
      assert {:error, %{kind: :sunna_queue_question_refused, site: ^site}} =
               ask.(ctx.scarlett, attrs),
             inspect(site)
    end

    # Beside the asking step, in no layer; the step unchanged, its close
    # waiting on it.
    q = Reads.question(ctx.h, n, q1)
    assert %{asks: ^draft, decision: "Which rule wins?", lean: "The first.", status: "open"} = q
    refute act(ctx, n, q1)
    assert %{status: "active"} = act(ctx, n, draft)

    assert {:error, %{site: :sunna_queue_step_question_open}} =
             Service.finish(ctx.h, n, draft, %{note: "drafted"}, ctx.scarlett)

    # An edit cannot name it, nor add one.
    layers = Reads.task(ctx.h, n).layers

    moved =
      layers
      |> Enum.map(fn l -> Enum.map(l, &%{id: &1.act_id}) end)
      |> List.update_at(1, &(&1 ++ [%{id: q1}]))

    assert {:error,
            %{kind: :sunna_queue_question_refused, site: :sunna_queue_edit_names_question}} =
             Service.edit_layers(ctx.h, n, moved, "move it", ctx.andrew)

    # Answered by its answerer alone, with its answer.
    assert {:error, %{site: :sunna_queue_question_not_answerer}} =
             Service.answer_question(ctx.h, n, q1, "this one", ctx.scarlett)

    assert {:error, %{site: :sunna_queue_question_answer_required}} =
             Service.answer_question(ctx.h, n, q1, " ", ctx.andrew)

    :ok =
      Service.answer_question(ctx.h, n, q1, "The first. Changes systems/sunna.md.", ctx.andrew)

    # The other, asked of Lily, withdrawn by its asker: the step may close.
    :ok = Service.withdraw_question(ctx.h, n, "#{draft}/q2", "Settled by the first.", ctx.andrew)
    :ok = Service.finish(ctx.h, n, draft, %{note: "drafted"}, ctx.scarlett)
    assert %{view: "ready"} = named(ctx, n, "Promote it to the house")

    # Onto the asking step's record, and read by its next run.
    page = Reads.task(ctx.h, n)

    assert Enum.any?(
             page.history,
             &(&1.act_id == draft and &1.what == "#{q1} answered" and &1.note =~ "The first.")
           )

    assert QueueGuidance.questions(page, act(ctx, n, draft)) =~
             "#{q1} to #{ctx.a_andrew}: Which rule wins? (lean: The first.) — answered by #{ctx.a_andrew}: The first."
  end

  test "a question wakes a resident answerer's task session once, and a witness's bell with one push; the answer reaches her Claude Code",
       ctx do
    {:ok, n} = open(ctx, %{}, ctx.lily)
    to_transfer(ctx, n)
    transfer = named(ctx, n, "Prepare the decision transfer").act_id
    :ok = Service.hand_off(ctx.h, n, transfer, "letter", ctx.lily)

    # Her Claude Code asks, through her (sunna#117): Scarlett answers.
    {:ok, q} =
      Service.add_question(
        ctx.h,
        n,
        %{
          asks: transfer,
          answerer: ctx.a_scarlett,
          decision: "Keep the old name?",
          lean: "Keep it."
        },
        ctx.lily
      )

    args = %{"direction" => "asked", "household_id" => ctx.h, "task" => n, "act" => q}
    assert_enqueued([worker: QuestionWorker, args: args], 2_000)
    # The job's work, run here to see what it answers: her task session
    # woken (sunna/questions#6).
    assert {:ok, :session} = Routes.asked(ctx.h, n, q)

    asked =
      for w <- Sunna.wakes([ctx.scarlett_id]),
          w.channel == "question",
          do: w

    assert [%{causes: [cause]} = wake] = asked
    assert cause["task"] == n and cause["act"] == q and cause["asks"] == transfer
    assert wake.read_at

    # The transfer goes on, unblocked.
    assert %{status: "pending", view: "ready"} = act(ctx, n, transfer)

    # Answered: a letter to her coder's bound conversation, from the house queue.
    :ok = Service.answer_question(ctx.h, n, q, "Yes; changes no documents.", ctx.scarlett)
    back = %{"direction" => "answered", "household_id" => ctx.h, "task" => n, "act" => q}
    assert_enqueued([worker: QuestionWorker, args: back], 2_000)
    assert :ok = perform_job(QuestionWorker, back)

    assert [letter] =
             for(l <- Kumbukumbu.letters(ctx.lily_id), l.from_name == "the house queue", do: l)

    # To her coder, at the conversation the handoff bound the step to (sunna#219).
    assert %{state: :live, session_key: key} = Sunna.binding(ctx.h, n, transfer)
    assert letter.to_name == "coder"
    assert letter.to_session == key
    assert letter.text =~ "Yes; changes no documents."
    assert letter.text =~ "Keep the old name?"

    # A witness answerer: his bell lists it, and one push goes for it.
    :ok = Gaia.subscribe_push(ctx.h, @apple, ctx.andrew)
    # Whatever was on the bell before is pushed for first, so the push
    # counted below is the question's alone.
    case NeedsYouPushWorker.push(ctx.lily_id, ctx.h) do
      {:ok, []} -> :ok
      {:ok, _before} -> assert eventually(fn -> Push.sent() != [] end)
    end

    Push.clear()

    {:ok, q2} =
      Service.add_question(
        ctx.h,
        n,
        %{asks: transfer, answerer: ctx.a_andrew, decision: "Staging now?", lean: "Yes."},
        ctx.lily
      )

    assert Enum.any?(NeedsYou.Queue.entries(ctx.lily_id), &(&1.ref == q2))
    asked2 = %{"direction" => "asked", "household_id" => ctx.h, "task" => n, "act" => q2}
    assert_enqueued([worker: QuestionWorker, args: asked2], 2_000)
    assert :ok = perform_job(QuestionWorker, asked2)
    assert {:ok, :bell} = Routes.asked(ctx.h, n, q2)

    # The bell's minute pushes for the new entry, once (brain#77); the
    # question's own route sent none, so that is his one push for it.
    assert {:ok, [%{"kind" => "activity", "ref" => ^q2}]} =
             NeedsYouPushWorker.push(ctx.lily_id, ctx.h)

    assert eventually(&Push.sent/0) == [@apple]
    assert {:ok, []} = NeedsYouPushWorker.push(ctx.lily_id, ctx.h)
    assert Push.sent() == [@apple]
  end

  # ---- sunna#156: adjacent tasks ----

  test "a task opened with a source sits closed in the backlog and moves nothing in its origin",
       ctx do
    {:ok, origin} = open(ctx, %{}, ctx.lily)
    draft = named(ctx, origin, "Draft the behavior proposal").act_id
    :ok = Service.take(ctx.h, origin, draft, ctx.lily)
    before = acts(ctx, origin)

    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "q",
          slug: "adjacent",
          title: "Found beside",
          outcome: "fixed",
          layers: [[%{name: "Fix it", type: "draft", assignee: ctx.a_lily}]],
          source: %{task: origin, act: draft}
        },
        ctx.lily
      )

    page = Reads.task(ctx.h, n)
    assert %{source_task: ^origin, source_act: ^draft, open: false} = page.task
    assert Enum.any?(page.history, &(&1.what == "opened" and &1.note =~ "Found while working"))

    assert Sunna.queue_lineage(page) == [
             "Found while working on task ##{origin}, #{draft} (sunna#156)"
           ]

    assert acts(ctx, origin) == before

    assert {:error, %{kind: :sunna_queue_source_absent}} =
             Oneiroi.Fixtures.queue_open_task(
               ctx.h,
               %{
                 project: "q",
                 slug: "adjacent-2",
                 title: "Found beside",
                 outcome: "fixed",
                 layers: [[%{name: "Fix it", type: "draft", assignee: ctx.a_lily}]],
                 source: %{task: origin, act: "#{origin}.99"}
               },
               ctx.lily
             )
  end

  # ---- sunna#159: the note-only move ----

  test "a note-only move is in the history and on the page, forks nothing, and is the owner's or a witness's",
       ctx do
    {:ok, n} = open(ctx, %{}, ctx.lily)
    layers = Reads.task(ctx.h, n).layers

    assert :ok = Service.note_task(ctx.h, n, "Migration: drafting or in review.", ctx.lily)
    assert :ok = Service.note_task(ctx.h, n, "Noted by the witness too.", ctx.andrew)

    assert {:error, %{kind: :sunna_queue_not_yours, site: :sunna_queue_note_not_yours}} =
             Service.note_task(ctx.h, n, "Not mine to note.", ctx.scarlett)

    page = Reads.task(ctx.h, n)
    assert page.task.forked == false
    assert page.layers == layers

    assert [%{note: "Migration: drafting or in review."}, %{note: "Noted by the witness too."}] =
             Enum.filter(page.history, &(&1.what == "noted"))

    assert QueueIndex.text(page, %{}) =~ ~r/noted \(witness:[^)]+\): Noted by the witness too\./
  end

  # ---- sunna#151, #153 to #155, #158: the prompts ----

  test "each run's prompt carries its type's guidance, the three actions and the copy-back's mark, and no block waits on a task",
       ctx do
    {:ok, n} = open(ctx, %{}, ctx.lily)
    page = Reads.task(ctx.h, n)
    a = fn name -> named(ctx, n, name) end

    assert QueueGuidance.guidance(page, a.("Draft the behavior proposal")) =~
             "This draft is a behavior proposal"

    assert QueueGuidance.guidance(page, a.("Prepare the decision transfer")) =~
             "This is a decision transfer"

    assert QueueGuidance.guidance(page, a.("Witness transfer review")) =~
             "This review is of a decision transfer"

    assert QueueGuidance.guidance(page, a.("As-built review")) =~ "This is the as-built review"
    assert QueueGuidance.guidance(page, a.("PR review")) == ""

    # A review throwing back nowhere, as hand-edited layers leave one
    # (the 25.9 crash, 12-06): no guidance, and no raise.
    loose = a.("Resident behavior review") |> Map.merge(%{throwback: nil, action: nil})
    assert QueueGuidance.guidance(page, loose) == ""

    assert QueueGuidance.guidance(page, a.("Implement with maintained docs")) =~
             "This build carries its documents"

    # apsu#62: the transfer lists a setting it names before it is built,
    # and the build takes the entry off.
    assert QueueGuidance.guidance(page, a.("Prepare the decision transfer")) =~
             "`oneiroi:proposed-settings` block, one name and the decision that proposes it"

    assert QueueGuidance.guidance(page, a.("Implement with maintained docs")) =~
             "off once a `config/0` declares its setting"

    transfer = a.("Prepare the decision transfer")

    rendered =
      for prompt <- ["queue_work", "queue_handoff", "queue_work_wrap"] do
        Prompt.render!(prompt, %{
          brief: "",
          authority: "",
          name: "Lily",
          coder: "Claude Code",
          act: transfer.act_id,
          type: transfer.type,
          task: n,
          title: "T",
          project: "q",
          outcome: "o",
          artifact: "slot:pr",
          note: "none",
          layers: "",
          before: "",
          waiting: "",
          gap: "",
          resting: "",
          turns: 3,
          left: "plenty",
          guidance: QueueGuidance.guidance(page, transfer),
          questions: "",
          asking: QueueGuidance.asking(n, transfer.act_id),
          conversations: "",
          worker_brief: "",
          reads: ""
        })
      end

    for text <- rendered do
      assert text =~ "`block` this activity with a reason naming the answerer"
      assert text =~ "post the same question in the thread of the document"
      assert text =~ "send the answerer a direct letter"
      assert text =~ "`recorded by the builder; subject to the decider's correction`"
      assert text =~ ~s|queue (action: "question")|
      assert text =~ "source_task #{n}"
      assert text =~ "never file it as a new task to do later"
      refute text =~ "waits_on"
    end

    assert Enum.at(rendered, 0) =~ "This is a decision transfer"
    assert Enum.at(rendered, 1) =~ "This is a decision transfer"

    # A task with no transfer: no behavior-proposal text on its draft.
    {:ok, plain} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "q",
          slug: "plain",
          title: "Plain",
          outcome: "o",
          layers: [[%{name: "Draft", type: "draft", assignee: ctx.a_lily}]]
        },
        ctx.lily
      )

    plain_page = Reads.task(ctx.h, plain)
    assert QueueGuidance.guidance(plain_page, hd(List.flatten(plain_page.layers))) == ""
  end

  # ---- agathos-daimon#72 ----

  test "the rendered AGENTS.md carries the builder's rules", ctx do
    {:ok, %{content: content}} = AgathosDaimon.file(ctx.lily_id, "AGENTS.md")
    assert content =~ "Work beside the outcome is a task of its own"
    assert content =~ "What feedback asks for is done in the task"
    assert content =~ "source_task"
    assert content =~ "block the activity with a reason"
    assert content =~ "post the same question in the thread"
    assert content =~ "direct letter"
    assert content =~ "`recorded by the builder; subject to the decider's correction`"
  end
end

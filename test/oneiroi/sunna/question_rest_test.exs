defmodule Oneiroi.Sunna.QuestionRestTest do
  @moduledoc """
  A step whose run ended with one of its own questions open rests
  (sunna#225): her line neither offers nor wakes it again until the
  question is answered or withdrawn, or something else arrives for it.
  Task #173's evidence: 163.1 was woken three times after 163.1/q1 went
  to the witness, and each run ended with words only.
  """
  # The brain's session process runs her turn and its tools outside the
  # test process, against the shared sandbox; the question wakes' jobs
  # are counted.
  use Oneiroi.DataCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Events.TurnClosed
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Coder.Coders
  alias Oneiroi.Sunna.Coder.Reactions
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Commands.WorkRouter
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Questions.QuestionWakes
  alias Oneiroi.Sunna.Questions.QuestionWorker
  alias Oneiroi.Sunna.Questions.Routes
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Wakes.TaskWakes
  alias Oneiroi.Sunna.Work.Loop

  @lean "(a), keep the current wording"

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    Fixtures.agreed!(resident.id, witness.id)
    andrew = Actor.new(:witness, witness.id)
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", andrew)
    {:ok, dir} = Oneiroi.SimaQian.repository_dir(resident.id)
    on_exit(fn -> File.rm_rf!(dir) end)
    on_exit(fn -> Fake.clear(for: resident.id) end)
    me = Actor.new(:resident, resident.id, "fake/model")
    h = witness.id
    :ok = Sunna.queue_open_project(h, %{slug: "p", name: "P"}, me)

    %{
      id: resident.id,
      h: h,
      me: me,
      andrew: andrew,
      a_andrew: "witness:#{witness.id}",
      witness_id: witness.id
    }
  end

  # ---- helpers ----

  # Her draft, alone in its task, the task's entry open.
  defp open_draft(ctx, assignee \\ nil) do
    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: "t#{System.unique_integer([:positive])}",
          title: "The brief",
          outcome: "drafted",
          layers: [[%{type: "draft", assignee: assignee || "resident:#{ctx.id}"}]]
        },
        ctx.me
      )

    :ok = Sunna.queue_arrange(ctx.h, [%{"task" => n, "open" => true}], ctx.andrew)
    {n, "#{n}.1"}
  end

  defp ask(ctx, n, act, by, attrs \\ %{}) do
    Sunna.queue_add_question(
      ctx.h,
      n,
      Map.merge(
        %{asks: act, answerer: ctx.a_andrew, decision: "Which wording ships?", lean: @lean},
        attrs
      ),
      by
    )
  end

  # A run of her step that asks with `asking` while it is live, then
  # wraps and ends: the run's own end, as her line ends it, her last turn
  # ended as she ended it (`cause`, the turn's recorded end, else
  # `"other"`) before the wrap.
  defp run_asking(ctx, n, act, asking, cause \\ "other") do
    clear_jobs()
    assert {:started, ^act} = Loop.check(ctx.id)
    [%{"run_id" => run_id}] = jobs(ctx.id)
    result = asking.()
    turn_ended!(ctx, run_id, 1, cause)
    Fake.script(fn _request -> {:ok, "Done."} end, for: ctx.id)
    assert :ok = Loop.activity_wrap(ctx.id, run_id, ctx.h, n, act)
    clear_jobs()
    result
  end

  # A turn of the run ended, and why (sunna#210), as the line records it:
  # started first, as the session starts it (sunna/work#13), unless it was.
  defp turn_ended!(ctx, run_id, turn, cause) do
    case WorkRouter.dispatch_sited(%Commands.TurnActivityRun{
           actor: Actor.platform(),
           at: Clock.now(),
           id: ctx.id,
           run_id: run_id,
           turn: turn,
           turn_ref: "t-#{System.unique_integer([:positive])}"
         }) do
      {:ok, _} -> :ok
      {:error, %{kind: :sunna_work_turn_started}} -> :ok
    end

    assert {:ok, _} =
             WorkRouter.dispatch_sited(%Commands.EndActivityRunTurn{
               actor: Actor.platform(),
               at: Clock.now(),
               id: ctx.id,
               run_id: run_id,
               turn: turn,
               cause: cause
             })
  end

  defp card(ctx, act) do
    ctx.h
    |> Reads.activities(%{who: "resident:#{ctx.id}"})
    |> Enum.find(&(&1.act == act))
  end

  defp history(ctx, n), do: Sunna.queue_task(ctx.h, n).history

  defp jobs(id) do
    Oneiroi.Scope.platform(fn ->
      Oneiroi.Repo.all(
        from(j in Oban.Job, where: j.worker == "Oneiroi.Sunna.Work.Worker", select: j.args)
      )
    end)
    |> Enum.filter(&(&1["resident_id"] == id and &1["turn"] != "check"))
  end

  defp clear_jobs do
    Oneiroi.Scope.platform(fn ->
      Oneiroi.Repo.delete_all(from(j in Oban.Job, where: j.worker == "Oneiroi.Sunna.Work.Worker"))
    end)
  end

  # Rested: her line offers it to nobody and names why.
  defp assert_resting(ctx, act, questions) do
    assert %{view: view, rest: %{questions: ^questions}} = card(ctx, act)
    assert view in ["ready", "active"]
    assert {:rested, words} = Loop.check(ctx.id)
    assert words =~ "nothing of yours is ready"
    assert words =~ "#{act} waits on #{Enum.join(questions, ", ")}"
    refute Loop.due?(ctx.id)
  end

  # ---- the rest ----

  describe "a run ends with its question open" do
    test "asked mid-run with her own tool, the run ends: the step is not offered, nor due", ctx do
      {n, act} = open_draft(ctx)

      clear_jobs()
      assert {:started, ^act} = Loop.check(ctx.id)
      [%{"run_id" => run_id}] = jobs(ctx.id)

      Fake.script(
        fn request ->
          last = List.last(request.messages)[:content] || ""

          cond do
            request.tool_choice == "none" ->
              {:ok, "Asked; going on on the lean."}

            last =~ "#{act}/q1" ->
              {:ok, "Asked; going on on the lean."}

            true ->
              {:calls,
               [
                 %{
                   name: "queue",
                   arguments: %{
                     action: "question",
                     task: n,
                     asks: act,
                     answerer: ctx.a_andrew,
                     decision: "Which wording ships?",
                     lean: @lean
                   }
                 }
               ]}
          end
        end,
        for: ctx.id
      )

      assert :ok = Loop.activity_turn(ctx.id, run_id, ctx.h, n, act, 1)
      assert %{status: "open"} = Reads.question(ctx.h, n, "#{act}/q1")

      # The run goes on, on the lean, to its wrap; its end rests the step.
      Fake.script(fn _request -> {:ok, "Done."} end, for: ctx.id)
      assert :ok = Loop.activity_wrap(ctx.id, run_id, ctx.h, n, act)

      assert_resting(ctx, act, ["#{act}/q1"])
      assert Enum.any?(history(ctx, n), &(&1.what == "rests" and &1.act_id == act))

      # Its status is unchanged: no block, no new status.
      assert %{status: "active"} = card(ctx, act)
    end

    test "a run that crashed with its question open is not rested: offered again after the retry wait",
         ctx do
      {n, act} = open_draft(ctx)
      clear_jobs()
      assert {:started, ^act} = Loop.check(ctx.id)
      [%{"run_id" => run_id}] = jobs(ctx.id)
      {:ok, _} = ask(ctx, n, act, ctx.me)

      assert :ok = Loop.turn_crashed(ctx.id, run_id, act, "boom")
      assert %{rest: nil} = card(ctx, act)
      refute Enum.any?(history(ctx, n), &(&1.what == "rests"))

      # The retry wait passed, the step is hers to run again.
      clear_jobs()
      now = Clock.now()
      on_exit(fn -> Clock.Fake.put(now) end)
      Clock.Fake.put(DateTime.add(now, Oneiroi.Config.fetch!(:sunna, :work_retry_seconds) + 1))
      assert {:started, ^act} = Loop.check(ctx.id)
    end

    test "a run wrapped at the turn cap with its question open is not rested: offered again",
         ctx do
      {n, act} = open_draft(ctx)
      run_asking(ctx, n, act, fn -> ask(ctx, n, act, ctx.me) end, "rounds_spent")

      assert %{rest: nil} = card(ctx, act)
      refute Enum.any?(history(ctx, n), &(&1.what == "rests"))
      assert {:started, ^act} = Loop.check(ctx.id)
    end

    test "a run she ended early with its question open rests, and the wrap names the rest",
         ctx do
      {n, act} = open_draft(ctx)
      clear_jobs()
      assert {:started, ^act} = Loop.check(ctx.id)
      [%{"run_id" => run_id}] = jobs(ctx.id)
      {:ok, _} = ask(ctx, n, act, ctx.me)
      turn_ended!(ctx, run_id, 1, "other")
      test = self()

      Fake.script(
        fn request ->
          send(test, {:wrap, List.last(request.messages)[:content] || ""})
          {:ok, "Done."}
        end,
        for: ctx.id
      )

      assert :ok = Loop.activity_wrap(ctx.id, run_id, ctx.h, n, act)
      assert_received {:wrap, words}
      assert words =~ "This step rests once this turn ends"
      assert words =~ "#{act}/q1 is open"
      assert words =~ "If work on the lean remains, say so in your record now"
      assert_resting(ctx, act, ["#{act}/q1"])
    end

    test "a run that ends with no question open leaves the step offered", ctx do
      {n, act} = open_draft(ctx)
      run_asking(ctx, n, act, fn -> :none end)

      assert %{rest: nil} = card(ctx, act)
      assert {:started, ^act} = Loop.check(ctx.id)
    end

    test "the queue list and the waiting view list it by its question's citation, later and uncounted",
         ctx do
      {n, act} = open_draft(ctx)
      run_asking(ctx, n, act, fn -> ask(ctx, n, act, ctx.me) end)

      w = Sunna.queue_waiting_on(ctx.h, "resident:#{ctx.id}")
      refute Enum.any?(w.now, &(&1.act == act))
      refute Enum.any?(w.ready, &(&1.act == act))
      assert %{until: until, explanation: explanation} = Enum.find(w.later, &(&1.act == act))
      assert explanation == "waits on #{act}/q1"
      assert %{scheduling_holds: %{^act => ^explanation}} = Sunna.queue_task(ctx.h, n)
      assert until =~ "#{act}/q1 is answered or withdrawn"

      {:ok, key} = Kumbukumbu.main_session(ctx.id, ctx.witness_id, ctx.andrew)

      turn = %{
        resident_id: ctx.id,
        session_key: key,
        turn_ref: "t-rest",
        started_at: Clock.now(),
        resident: ctx.me
      }

      {text, _turn} = Tools.execute("queue", ~s({"action":"list"}), turn)
      sections = String.split(text, "\n\n")
      waiting = Enum.find(sections, &String.starts_with?(&1, "Waiting on you"))
      later = Enum.find(sections, &String.starts_with?(&1, "Yours, not ready yet"))
      refute waiting =~ act
      assert later =~ "#{act} draft"
      assert later =~ "waits on #{act}/q1"
    end
  end

  describe "what lifts it" do
    test "the answer: offered again, and her line takes it", ctx do
      {n, act} = open_draft(ctx)
      {:ok, q1} = run_asking(ctx, n, act, fn -> ask(ctx, n, act, ctx.me) end)
      assert_resting(ctx, act, [q1])

      :ok = Sunna.queue_answer_question(ctx.h, n, q1, "(a); changes no documents.", ctx.andrew)

      assert %{rest: nil} = card(ctx, act)

      assert Enum.any?(
               history(ctx, n),
               &(&1.what == "rest lifted" and &1.outcome == "questions closed")
             )

      assert {:started, ^act} = Loop.check(ctx.id)
    end

    test "a withdrawal: offered again, and the withdrawal goes to the step's holder", ctx do
      {n, act} = open_draft(ctx)
      {:ok, q1} = run_asking(ctx, n, act, fn -> ask(ctx, n, act, ctx.me) end)
      assert_resting(ctx, act, [q1])

      :ok =
        Sunna.queue_withdraw_question(ctx.h, n, q1, "Not needed; the lean stands.", ctx.andrew)

      assert %{rest: nil} = card(ctx, act)
      assert {:started, ^act} = Loop.check(ctx.id)
    end

    test "a supersession keeps it resting, on the new question", ctx do
      {n, act} = open_draft(ctx)
      {:ok, q1} = run_asking(ctx, n, act, fn -> ask(ctx, n, act, ctx.me) end)

      {:ok, q2} =
        ask(ctx, n, act, ctx.andrew, %{decision: "Which wording, put better?", supersedes: q1})

      assert_resting(ctx, act, [q2])

      :ok = Sunna.queue_answer_question(ctx.h, n, q2, "(b); changes no documents.", ctx.andrew)
      assert {:started, ^act} = Loop.check(ctx.id)
    end

    test "two open questions, one answered: it keeps resting until the other closes", ctx do
      {n, act} = open_draft(ctx)

      {q1, q2} =
        run_asking(ctx, n, act, fn ->
          {:ok, q1} = ask(ctx, n, act, ctx.me)
          {:ok, q2} = ask(ctx, n, act, ctx.me, %{decision: "Which title ships?"})
          {q1, q2}
        end)

      assert_resting(ctx, act, [q1, q2])

      :ok = Sunna.queue_answer_question(ctx.h, n, q1, "(a); changes no documents.", ctx.andrew)
      assert_resting(ctx, act, [q2])

      :ok = Sunna.queue_answer_question(ctx.h, n, q2, "(a); changes no documents.", ctx.andrew)
      assert {:started, ^act} = Loop.check(ctx.id)
    end

    test "a person's post on the task, the question still open: lifted, and a run starts",
         ctx do
      {n, act} = open_draft(ctx)
      {:ok, _q1} = run_asking(ctx, n, act, fn -> ask(ctx, n, act, ctx.me) end)
      assert_resting(ctx, act, ["#{act}/q1"])

      # The post reaches her though her step rests (sunna#189).
      assert "resident:#{ctx.id}" in TaskWakes.actionable(ctx.h, n)

      assert {:ok, :started} =
               TaskWakes.deliver(%{
                 "household_id" => ctx.h,
                 "task" => n,
                 "ref" => "post:t##{System.unique_integer([:positive])}",
                 "recipient" => "resident:#{ctx.id}",
                 "kind" => "post",
                 "about" => %{"thread" => "t", "reply" => 1, "poster" => ctx.a_andrew}
               })

      assert %{rest: nil} = card(ctx, act)

      assert Enum.any?(
               history(ctx, n),
               &(&1.what == "rest lifted" and &1.outcome == "post")
             )
    end

    test "a move on it lifts it: a block, then its reopen offers it again", ctx do
      {n, act} = open_draft(ctx)
      {:ok, _q1} = run_asking(ctx, n, act, fn -> ask(ctx, n, act, ctx.me) end)

      :ok = Sunna.queue_block(ctx.h, n, act, "waiting on a source", nil, ctx.andrew)
      assert %{rest: nil, view: "blocked"} = card(ctx, act)

      assert Enum.any?(
               history(ctx, n),
               &(&1.what == "rest lifted" and &1.outcome == "move")
             )

      :ok = Sunna.queue_reopen(ctx.h, n, act, "the source came", ctx.andrew)
      assert %{rest: nil, view: "ready"} = card(ctx, act)
      assert {:started, ^act} = Loop.check(ctx.id)
    end
  end

  describe "the withdrawal's delivery" do
    test "a member's withdrawal is carried to the holder; the platform's is not", ctx do
      e = %E.QuestionWithdrawn{
        actor: ctx.andrew,
        at: Clock.now(),
        id: ctx.h,
        task: 7,
        question: "7.1/q1",
        by: ctx.a_andrew,
        note: "not needed"
      }

      :ok = QuestionWakes.handle(e, %{})

      assert_enqueued(
        worker: QuestionWorker,
        args: %{"direction" => "withdrawn", "act" => "7.1/q1", "holder" => ctx.a_andrew}
      )

      :ok = QuestionWakes.handle(%{e | question: "7.1/q2", by: "platform"}, %{})
      refute_enqueued(worker: QuestionWorker, args: %{"act" => "7.1/q2"})
    end
  end

  describe "a step her coder holds" do
    setup ctx do
      {:ok, _token} = AgathosDaimon.register_adapter(ctx.id, "coder-codex", "brain", ctx.andrew)

      {:ok, key} =
        Kumbukumbu.open_adapter(ctx.id, "coder-codex", [ctx.witness_id], ctx.me,
          label: "lily-code",
          runtime: "codex"
        )

      {n, act} = open_draft(ctx, "coder:#{ctx.id}")
      :ok = Sunna.queue_hand_off(ctx.h, n, act, "build it", ctx.me, session_key: key)
      %{key: key, n: n, act: act, coder: "coder:#{ctx.id}"}
    end

    defp coder_card(ctx) do
      ctx.h
      |> Reads.activities(%{who: ctx.coder})
      |> Enum.find(&(&1.act == ctx.act))
    end

    defp closed(ctx, how) do
      %TurnClosed{
        actor: Actor.platform(),
        at: Clock.now(),
        id: ctx.key,
        resident_id: ctx.id,
        session_key: ctx.key,
        turn_ref: "turn-#{System.unique_integer([:positive])}",
        how: how
      }
    end

    test "its bound conversation's turn ends with the question open: it rests, by its citation",
         ctx do
      {:ok, q1} = ask(ctx, ctx.n, ctx.act, ctx.me)

      # The next turn starting closes a turn but ends no run.
      :ok = Reactions.handle(closed(ctx, "next_turn"), %{})
      assert %{rest: nil} = coder_card(ctx)

      :ok = Reactions.handle(closed(ctx, "stop"), %{})
      assert %{rest: %{questions: [^q1]}, explanation: explanation} = coder_card(ctx)
      assert explanation == "waits on #{q1}"

      w = Sunna.queue_waiting_on(ctx.h, ctx.coder)
      refute Enum.any?(w.ready, &(&1.act == ctx.act))
      assert Enum.any?(w.later, &(&1.act == ctx.act))

      # The answer lifts it.
      :ok =
        Sunna.queue_answer_question(ctx.h, ctx.n, q1, "(a); changes no documents.", ctx.andrew)

      assert %{rest: nil} = coder_card(ctx)
    end

    test "a letter citing the step from her lifts it; the platform's own letters do not", ctx do
      {:ok, _q1} = ask(ctx, ctx.n, ctx.act, ctx.me)
      :ok = Coders.turn_closed(ctx.id, ctx.key, "t1")
      assert %{rest: %{}} = coder_card(ctx)

      step = %{"household" => ctx.h, "task" => ctx.n, "act" => ctx.act}
      :ok = Coders.letter_for_step(step, Actor.new(:job, "house_queue"))
      assert %{rest: %{}} = coder_card(ctx)

      :ok = Coders.letter_for_step(step, ctx.me)
      assert %{rest: nil} = coder_card(ctx)
    end

    test "a withdrawal is carried to her coder by a letter at the binding", ctx do
      {:ok, q1} = ask(ctx, ctx.n, ctx.act, ctx.me)
      :ok = Coders.turn_closed(ctx.id, ctx.key, "t1")

      :ok = Sunna.queue_withdraw_question(ctx.h, ctx.n, q1, "The lean stands.", ctx.andrew)
      assert %{rest: nil} = coder_card(ctx)

      assert {:ok, :letter} = Routes.withdrawn(ctx.h, ctx.n, q1, ctx.a_andrew)

      assert Enum.any?(
               Kumbukumbu.letters(ctx.id),
               &(&1.to_session == ctx.key and &1.text =~ "#{q1}" and &1.text =~ "withdrawn")
             )

      # Withdrawn by the holder herself: nothing to carry.
      assert {:ok, :nobody} = Routes.withdrawn(ctx.h, ctx.n, q1, ctx.coder)
    end
  end
end

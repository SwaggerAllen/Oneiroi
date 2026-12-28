defmodule Oneiroi.Sunna.TaskRoundsTest do
  @moduledoc """
  Rounds and mentions in a task's threads (task #257, part C):
  seshat/turns#2 (a person's post starts or joins the thread's round, in
  the residents' task sessions), seshat/turns#3 (`@T` mentions and plain
  names, a session naming one other session, the chain limit) and
  sunna/wakes#5 (a session's post outside a round wakes whoever can act
  now, each once). Each acceptance example is named by its number in
  task #257's decisions.

  A round's turns are `Oneiroi.Sunna.Work.TaskTurnWorker` jobs, read off
  the queue; a turn's end is told to the round as the task turn tells it
  (`TaskRounds.turn_ended/4`). The worker's turn is a letter to its coder
  conversation.
  """
  use Oneiroi.DataCase, async: true
  use Oban.Testing, repo: Oneiroi.Repo

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Scope
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Store.Queue.TaskRound
  alias Oneiroi.Sunna.Wakes.TaskPostWorker
  alias Oneiroi.Sunna.Wakes.TaskRounds
  alias Oneiroi.Sunna.Wakes.TaskWakes
  alias Oneiroi.Sunna.Work.TaskTurnWorker

  setup do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)

    resident = fn name ->
      slug = "#{String.downcase(name)}-#{System.unique_integer([:positive])}"
      {:ok, id} = AgathosDaimon.create(name, slug, witness.id, andrew)
      Fixtures.agreed!(id, witness.id)
      {:ok, dir} = Oneiroi.SimaQian.repository_dir(id)
      on_exit(fn -> File.rm_rf!(dir) end)
      {:ok, chat} = Kumbukumbu.main_session(id, witness.id, andrew)
      %{id: id, slug: slug, m: "resident:#{id}", chat: chat, actor: Actor.new(:resident, id)}
    end

    lily = resident.("Lily")
    wren = resident.("Wren")
    h = witness.id
    :ok = Sunna.queue_open_project(h, %{slug: "p", name: "P"}, andrew)

    %{
      h: h,
      andrew: andrew,
      his: "witness:#{witness.id}",
      witness_id: witness.id,
      lily: lily,
      wren: wren
    }
  end

  # A task: the drafter's step first, the reviewer's two layers away.
  defp task(ctx, layers \\ nil) do
    layers =
      layers ||
        [
          [%{type: "draft", assignee: ctx.lily.m}],
          [%{type: "draft", assignee: ctx.his}],
          [%{type: "review", assignee: ctx.wren.m}]
        ]

    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: "t#{System.unique_integer([:positive])}",
          title: "T",
          outcome: "done",
          layers: layers
        },
        ctx.andrew
      )

    n
  end

  defp thread(n), do: "threads/work-task-#{n}"

  defp post(ctx, n, poster, reply, text, origin, extra \\ %{}) do
    {:ok, result} =
      TaskWakes.post(
        ctx.h,
        n,
        Map.merge(
          %{poster: poster, thread: thread(n), reply: reply, origin: origin, text: text},
          extra
        )
      )

    result
  end

  defp his(ctx, n, reply, text), do: post(ctx, n, ctx.andrew, reply, text, "composer")

  defp session(ctx, n, who, reply, text), do: post(ctx, n, who.actor, reply, text, "session")

  defp turns(kind \\ nil) do
    for j <- all_enqueued(worker: TaskTurnWorker),
        kind == nil or j.args["kind"] == kind,
        do: j.args
  end

  defp turns_for(who, kind), do: for(a <- turns(kind), a["resident_id"] == who.id, do: a)

  defp round(ctx, n, thread \\ nil) do
    t = thread || thread(n)
    Enum.find(Sunna.task_rounds(ctx.h, n), &(&1.thread == t))
  end

  # The turn out now ends, posted or passed, as the task turn tells it.
  defp end_turn(ctx, n, posted?, thread \\ nil) do
    %{round_id: id, pass: pass, current: who} = round(ctx, n, thread)
    :ok = TaskRounds.turn_ended(ctx.h, "#{id}/#{pass}", who, posted?)
    who
  end

  defp chat(who), do: Enum.filter(Kumbukumbu.letters(who.id), &(&1.to_session == who.chat))

  defp post_jobs, do: Enum.map(all_enqueued(worker: TaskPostWorker), & &1.args)

  describe "a person's post starts the thread's round (seshat/turns#2)" do
    test "(5) the witness posts while the drafter drafts and the review is two layers away: both sessions get a turn, neither main chat anything",
         ctx do
      n = task(ctx)
      lily_chat = chat(ctx.lily)
      wren_chat = chat(ctx.wren)

      assert %{round: id, woken: []} = his(ctx, n, 1, "How is it going?")
      assert is_binary(id)

      # One at a time: the drafter's turn first, in her task session.
      assert [%{"resident_id" => first, "kind" => "round", "thread" => t}] = turns("round")
      assert first == ctx.lily.id and t == thread(n)
      assert end_turn(ctx, n, false) == ctx.lily.id
      assert [_] = turns_for(ctx.wren, "round")

      assert chat(ctx.lily) == lily_chat
      assert chat(ctx.wren) == wren_chat
      assert post_jobs() == []
    end

    test "(6) the reviewer answers, then a full pass with no posts: the round ends, with no note",
         ctx do
      n = task(ctx)
      his(ctx, n, 1, "Thoughts?")
      end_turn(ctx, n, false)
      # The reviewer answers: another pass follows.
      assert end_turn(ctx, n, true) == ctx.wren.id
      assert %{pass: 2, current: lily} = round(ctx, n)
      assert lily == ctx.lily.id
      end_turn(ctx, n, false)
      end_turn(ctx, n, false)

      assert round(ctx, n) == nil
      assert length(turns("round")) == 4
      assert post_jobs() == []
    end

    test "(7) a pin change, an approved review and a merge start no round", ctx do
      n =
        task(ctx, [
          [%{type: "draft", assignee: ctx.lily.m}],
          [%{type: "review", assignee: ctx.wren.m, artifact: "lily:document/a.md"}]
        ])

      :ok = Sunna.queue_finish(ctx.h, n, "#{n}.1", %{note: "done"}, ctx.lily.actor)
      :ok = TaskWakes.draft_changed(ctx.h, n, "lily:document/a.md", "p2")

      :ok =
        Sunna.queue_decide(
          ctx.h,
          n,
          "#{n}.2",
          %{outcome: "approved", pin: "p2", note: "ok"},
          ctx.wren.actor
        )

      assert Sunna.task_rounds(ctx.h, n) == []
      assert turns() == []
    end

    test "(8) the drafter posts from her task session with no round: who can act now is woken, and no round starts",
         ctx do
      n =
        task(ctx, [
          [%{type: "draft", assignee: ctx.lily.m}, %{type: "draft", assignee: ctx.wren.m}]
        ])

      assert %{woken: [wren], round: nil} = session(ctx, n, ctx.lily, 1, "Pushed a draft.")
      assert wren == ctx.wren.m
      assert [%{"recipient" => ^wren, "kind" => "post"}] = post_jobs()
      assert Sunna.task_rounds(ctx.h, n) == []
      assert turns() == []
    end

    test "(9) the witness posts again during a round: the sessions still to come see both, one round",
         ctx do
      n = task(ctx)
      %{round: id} = his(ctx, n, 1, "First.")
      assert %{round: ^id} = his(ctx, n, 2, "And second.")
      assert [%{round_id: ^id}] = Sunna.task_rounds(ctx.h, n)

      end_turn(ctx, n, false)
      assert [%{"note" => note, "reply" => 2}] = turns_for(ctx.wren, "round")
      assert note =~ "replies 1, 2"

      # The post joined the pass: another pass follows.
      end_turn(ctx, n, false)
      assert %{pass: 2} = round(ctx, n)
    end

    test "(34) a resident who has not agreed to her witness reading her work still takes her round turn",
         ctx do
      n = task(ctx)
      assert Sunna.work_consent(ctx.wren.id) == nil
      his(ctx, n, 1, "Thoughts?")
      end_turn(ctx, n, false)
      assert [%{"kind" => "round", "thread" => t}] = turns_for(ctx.wren, "round")
      assert t == thread(n)
    end

    test "her own post from her main chat gives her own session its turn last", ctx do
      n = task(ctx)
      assert %{round: id} = post(ctx, n, ctx.lily.actor, 1, "Where are we?", "chat")
      assert is_binary(id)
      assert %{current: wren} = round(ctx, n)
      assert wren == ctx.wren.id
      end_turn(ctx, n, false)
      assert %{current: lily} = round(ctx, n)
      assert lily == ctx.lily.id
    end

    test "the witness stops a round from the thread: no turn after the one out now", ctx do
      n = task(ctx)
      his(ctx, n, 1, "Go.")
      %{round_id: id, pass: pass} = round(ctx, n)

      assert :ok = Sunna.task_round_stop(ctx.h, n, thread(n))
      assert round(ctx, n) == nil

      # The turn out now ends: nothing follows.
      :ok = TaskRounds.turn_ended(ctx.h, "#{id}/#{pass}", ctx.lily.id, true)
      assert turns_for(ctx.wren, "round") == []

      assert {:error, %{kind: :sunna_task_round_none}} =
               Sunna.task_round_stop(ctx.h, n, thread(n))
    end

    test "a post on a closed task is kept and starts nothing; a mention there is answered why",
         ctx do
      n = task(ctx)
      :ok = Sunna.queue_drop(ctx.h, n, "not needed", ctx.andrew)

      assert %{round: nil, woken: [], note: nil} = his(ctx, n, 1, "Anyone?")
      assert %{note: note} = his(ctx, n, 2, "@T#{n} anyone?")
      assert note =~ "Task ##{n} is closed"
      assert Sunna.task_rounds(ctx.h, n) == []
      assert turns() == []
      assert post_jobs() == []
    end

    test "a turn told twice moves the round once", ctx do
      n = task(ctx)
      his(ctx, n, 1, "Go.")
      %{round_id: id, pass: pass} = round(ctx, n)
      :ok = TaskRounds.turn_ended(ctx.h, "#{id}/#{pass}", ctx.lily.id, false)
      :ok = TaskRounds.turn_ended(ctx.h, "#{id}/#{pass}", ctx.lily.id, false)
      assert %{current: wren, pass: 1} = round(ctx, n)
      assert wren == ctx.wren.id
    end
  end

  describe "a person's mentions in the task's thread (seshat/turns#3)" do
    test "(10) @T<n>-<reviewer>: only her session wakes, for one turn, and no round", ctx do
      n = task(ctx)
      assert %{round: nil} = his(ctx, n, 1, "@T#{n}-Wren does this break your example 4?")
      assert [%{"resident_id" => wren, "kind" => "mention"}] = turns()
      assert wren == ctx.wren.id
      assert Sunna.task_rounds(ctx.h, n) == []
    end

    test "(11) @T<n>: each resident's session and the worker get a turn; the worker is in no second pass",
         ctx do
      key = worker!(ctx)
      n = coder_task(ctx)
      :ok = Sunna.queue_hand_off(ctx.h, n, "#{n}.1", "go", ctx.lily.actor)

      assert %{round: id} = his(ctx, n, 1, "@T#{n} thoughts before I review?")
      assert is_binary(id)
      assert [_] = worker_letters(ctx, key)

      # Both sessions, one at a time; a post keeps it to a second pass.
      end_turn(ctx, n, true)
      end_turn(ctx, n, false)
      assert %{pass: 2} = round(ctx, n)
      assert [_] = worker_letters(ctx, key)

      assert Enum.sort(Enum.map(turns("round"), & &1["resident_id"])) |> Enum.uniq() ==
               Enum.sort([ctx.lily.id, ctx.wren.id])
    end

    test "@T<n> during a running round joins it and gives the worker one turn (addressed again)",
         ctx do
      key = worker!(ctx)
      n = coder_task(ctx)
      :ok = Sunna.queue_hand_off(ctx.h, n, "#{n}.1", "go", ctx.lily.actor)

      assert %{round: id} = his(ctx, n, 1, "Thoughts?")
      assert worker_letters(ctx, key) == []

      # A plain post joins and does not address the worker.
      assert %{round: ^id} = his(ctx, n, 2, "And this.")
      assert worker_letters(ctx, key) == []

      # @T<n> joins too, and addresses it: one turn, the round not waiting on it.
      assert %{round: ^id} = his(ctx, n, 3, "@T#{n} and the worker?")
      assert [letter] = worker_letters(ctx, key)
      assert letter.text =~ "#{thread(n)}, reply #3"
      assert [%{round_id: ^id}] = Sunna.task_rounds(ctx.h, n)
    end

    test "(12) @T<n>-<drafter>-coder: the worker is asked in the thread, and no step changes",
         ctx do
      key = worker!(ctx)
      n = coder_task(ctx)
      :ok = Sunna.queue_hand_off(ctx.h, n, "#{n}.1", "go", ctx.lily.actor)
      before = statuses(ctx, n)

      assert %{round: nil, note: nil} =
               his(ctx, n, 4, "@T#{n}-#{ctx.lily.slug}-coder why two tables?")

      assert [letter] = worker_letters(ctx, key)
      assert letter.text =~ "#{thread(n)}, reply #4"
      assert turns() == []
      assert statuses(ctx, n) == before
    end

    test "(13) @T<n> of no task: the post stands, nobody is woken, and he is told it does not exist",
         ctx do
      n = task(ctx)
      missing = n + 80
      assert %{note: note} = his(ctx, n, 1, "see @T#{missing}-Wren and @T#{missing}")
      assert note =~ "There is no task ##{missing}"
      refute Enum.any?(turns(), &(&1["task"] == missing))
    end

    test "(14) a plain @<reviewer> in the task's thread reaches her session there, not her main chat",
         ctx do
      n = task(ctx)
      before = chat(ctx.wren)
      assert %{round: nil} = his(ctx, n, 1, "@Wren have a look")
      assert [%{"resident_id" => wren, "kind" => "mention", "task" => ^n}] = turns()
      assert wren == ctx.wren.id
      assert chat(ctx.wren) == before
    end

    test "@T<n> in a person's post matches neither inside @T<n>0 nor a longer form", ctx do
      n = task(ctx)
      assert %{round: nil, note: note} = his(ctx, n, 1, "not @T#{n}0 but @T#{n}-Wren")
      assert note =~ "There is no task ##{n}0"
      assert [%{"kind" => "mention"}] = turns()
    end

    test "a name not on the task: the post goes up, nobody woken by it, the writer told why",
         ctx do
      n = task(ctx, [[%{type: "draft", assignee: ctx.lily.m}]])
      assert %{note: note} = his(ctx, n, 1, "@T#{n}-Wren are you there?")
      assert note =~ "Wren is not on task ##{n}"
      assert turns("mention") == []
    end
  end

  describe "elsewhere (seshat/turns#3)" do
    test "@T<n> in a house thread gives each session of task n a turn there, and starts no round",
         ctx do
      n = task(ctx)

      assert {:ok, nil} =
               Sunna.task_mentions(ctx.h, %{
                 poster: ctx.andrew,
                 thread: "threads/supper",
                 reply: 3,
                 origin: "composer",
                 text: "@T#{n} what do you think?"
               })

      assert [_, _] = mentions = turns("mention")
      assert Enum.all?(mentions, &(&1["thread"] == "threads/supper" and &1["task"] == n))
      assert Sunna.task_rounds(ctx.h, n) == []
    end

    test "@T<n>-<resident> in another task's thread starts no round on task n, nor on that task",
         ctx do
      n = task(ctx)
      m = task(ctx, [[%{type: "draft", assignee: ctx.lily.m}]])
      assert %{round: nil} = post(ctx, m, ctx.andrew, 1, "@T#{n}-Wren see this", "composer")

      # Naming a single session of another task: her one turn on task n,
      # and no round on either task, even in task m's thread (seshat/turns#3).
      assert [%{"task" => ^n, "thread" => t}] = turns("mention")
      assert t == thread(m)
      assert Sunna.task_rounds(ctx.h, n) == []
      assert Sunna.task_rounds(ctx.h, m) == []
      assert turns("round") == []
    end

    test "@T<n>-<resident> of another task while task m's round runs: her one turn, the round not joined",
         ctx do
      n = task(ctx)
      m = task(ctx, [[%{type: "draft", assignee: ctx.lily.m}]])
      assert %{round: id} = post(ctx, m, ctx.andrew, 1, "Go.", "composer")
      assert is_binary(id)

      assert %{round: nil} = post(ctx, m, ctx.andrew, 2, "@T#{n}-Wren see this", "composer")
      assert [%{"task" => ^n}] = turns("mention")
      assert [%{round_id: ^id}] = Sunna.task_rounds(ctx.h, m)

      # Not joined: the round's next turn carries only its own post.
      end_turn(ctx, m, false)
      assert Sunna.task_rounds(ctx.h, m) == []
    end
  end

  describe "what a session writes (seshat/turns#3, sunna/wakes#5)" do
    setup ctx do
      n =
        task(ctx, [
          [%{type: "draft", assignee: ctx.lily.m}, %{type: "review", assignee: ctx.wren.m}]
        ])

      Map.put(ctx, :n, n)
    end

    test "(38) the drafter's session writes @T<n>: literal, nobody reached by it, no round; who can act is woken",
         ctx do
      n = ctx.n

      assert %{woken: [wren], round: nil, note: nil} =
               session(ctx, n, ctx.lily, 1, "@T#{n} anyone?")

      assert wren == ctx.wren.m
      assert turns() == []
      assert Sunna.task_rounds(ctx.h, n) == []
    end

    test "(39) the drafter's session names the reviewer: one turn, counted toward the limit, and woken once",
         ctx do
      n = ctx.n

      assert %{woken: [], round: nil} =
               session(ctx, n, ctx.lily, 1, "@T#{n}-Wren does example 4 still hold?")

      assert [%{"resident_id" => wren, "kind" => "mention", "chain" => 1}] = turns()
      assert wren == ctx.wren.id
      # She can act now, and is reached once: by the mention's turn alone.
      assert post_jobs() == []
    end

    test "(40) a session's plain @<reviewer> reaches her session as @T<n>-<reviewer> would",
         ctx do
      n = ctx.n
      assert %{round: nil} = session(ctx, n, ctx.lily, 1, "@#{ctx.wren.slug} see above")
      assert [%{"resident_id" => wren, "kind" => "mention", "chain" => 1}] = turns()
      assert wren == ctx.wren.id
    end

    test "(41) a session names two sessions: the post goes up, neither is woken by it, and the writer is told",
         ctx do
      n = ctx.n

      assert %{note: note} =
               session(ctx, n, ctx.wren, 1, "@T#{n}-Wren? no: @T#{n}-Lily and @T#{n}-Lily-coder")

      assert note =~ "A session names one other session in a post"
      assert turns() == []
    end

    test "(15) two sessions naming each other stop at the fixed limit, until a person posts",
         ctx do
      n = ctx.n
      limit = Oneiroi.Config.fetch!(:sunna, :task_mention_chain)
      assert limit in 2..6

      for i <- 1..limit do
        {who, other} = if rem(i, 2) == 1, do: {ctx.lily, "Wren"}, else: {ctx.wren, "Lily"}
        assert %{note: nil} = session(ctx, n, who, i, "@T#{n}-#{other} and?")
      end

      assert length(turns("mention")) == limit

      assert %{note: note} = session(ctx, n, ctx.lily, limit + 1, "@T#{n}-Wren and?")
      assert note =~ "since a person last posted"
      assert length(turns("mention")) == limit

      # A person's post starts the count again.
      his(ctx, n, limit + 2, "Carry on.")
      assert %{note: nil} = session(ctx, n, ctx.wren, limit + 3, "@T#{n}-Lily once more")
    end

    test "a session's post during a round wakes nobody: the round's turns carry it", ctx do
      n = ctx.n
      his(ctx, n, 1, "Go.")
      assert %{woken: []} = session(ctx, n, ctx.wren, 2, "Noted.")
      assert post_jobs() == []
      end_turn(ctx, n, false)
      end_turn(ctx, n, false)
      # Her post counted: another pass.
      assert %{pass: 2} = round(ctx, n)
    end
  end

  # ---- a restart's stranded turn (seshat/turns#2: a restart loses none) ----

  describe "a turn a restart stranded is found and the round moves on (seshat/turns#2)" do
    test "the turn's job discarded by Lifeline, failed/1 never run: the sweep moves the round on, once",
         ctx do
      n = task(ctx)
      his(ctx, n, 1, "Go.")
      job = turn_job(ctx.lily)
      # Left executing by a stopped node, then discarded at its one attempt.
      set_job(job, state: "discarded", attempted_at: ago(10))
      age_round(ctx, n, 5)

      assert TaskRounds.recover() == 1
      assert %{current: wren, pass: 1} = round(ctx, n)
      assert wren == ctx.wren.id
      assert [_] = turns_for(ctx.wren, "round")

      # Told twice, or swept again, it moves once.
      assert TaskRounds.recover() == 0
      assert [_] = turns_for(ctx.wren, "round")
    end

    test "the node stopped between take and the job's insert: no job, the sweep moves the round on",
         ctx do
      n = task(ctx)
      his(ctx, n, 1, "Go.")
      delete_job(turn_job(ctx.lily))

      # Inside the grace a missing job may still be on its way: left alone.
      age_round(ctx, n, 1)
      assert TaskRounds.recover() == 0
      assert %{current: lily} = round(ctx, n)
      assert lily == ctx.lily.id

      age_round(ctx, n, 5)
      assert TaskRounds.recover() == 1
      assert %{current: wren} = round(ctx, n)
      assert wren == ctx.wren.id
      assert [_] = turns_for(ctx.wren, "round")
    end

    test "a held turn snoozing is live: never skipped", ctx do
      n = task(ctx)
      his(ctx, n, 1, "Go.")
      job = turn_job(ctx.lily)
      # Held by her quiet hours: snoozed, the same job scheduled for later.
      set_job(job, state: "scheduled", scheduled_at: ahead(30), attempted_at: ago(10))
      age_round(ctx, n, 60)

      assert TaskRounds.recover() == 0
      assert %{current: lily} = round(ctx, n)
      assert lily == ctx.lily.id
      assert turns_for(ctx.wren, "round") == []
    end

    test "a job left executing by a stopped node: live while it may still wake her, then moved on",
         ctx do
      n = task(ctx)
      his(ctx, n, 1, "Go.")
      job = turn_job(ctx.lily)
      age_round(ctx, n, 60)

      set_job(job, state: "executing", attempted_at: ago(2))
      assert TaskRounds.recover() == 0
      assert %{current: lily} = round(ctx, n)
      assert lily == ctx.lily.id

      # Past any wake's wait, with no turn in her session: its node is gone.
      set_job(job, state: "executing", attempted_at: ago(30))
      assert TaskRounds.recover() == 1
      assert %{current: wren} = round(ctx, n)
      assert wren == ctx.wren.id
    end
  end

  defp turn_job(who) do
    [job] =
      for j <- all_enqueued(worker: TaskTurnWorker),
          j.args["kind"] == "round" and j.args["resident_id"] == who.id,
          do: j

    job
  end

  defp set_job(job, fields),
    do:
      Scope.platform(fn ->
        Repo.update_all(from(j in Oban.Job, where: j.id == ^job.id), set: fields)
      end)

  defp delete_job(job),
    do: Scope.platform(fn -> Repo.delete_all(from(j in Oban.Job, where: j.id == ^job.id)) end)

  defp age_round(ctx, n, minutes) do
    t = thread(n)

    Scope.platform(fn ->
      Repo.update_all(
        from(r in TaskRound, where: r.household_id == ^ctx.h and r.thread == ^t),
        set: [updated_at: ago(minutes)]
      )
    end)
  end

  defp ago(minutes), do: DateTime.add(Clock.now(), -minutes * 60, :second)
  defp ahead(minutes), do: DateTime.add(Clock.now(), minutes * 60, :second)

  # ---- the worker ----

  defp worker!(ctx) do
    {:ok, _token} =
      AgathosDaimon.register_adapter(ctx.lily.id, "coder-codex", "brain", ctx.andrew)

    Fixtures.legacy_adapter!(ctx.lily.id, "coder-codex", "codex", ctx.witness_id, ctx.lily.actor)
  end

  defp coder_task(ctx),
    do:
      task(ctx, [
        [%{type: "implement", assignee: "coder:#{ctx.lily.id}"}],
        [%{type: "review", assignee: ctx.wren.m}]
      ])

  defp worker_letters(ctx, key),
    do:
      for(l <- Kumbukumbu.letters(ctx.lily.id), l.to_name == "coder", l.to_session == key, do: l)

  defp statuses(ctx, n),
    do: ctx.h |> Reads.task(n) |> Map.fetch!(:layers) |> List.flatten() |> Enum.map(& &1.status)
end

defmodule Oneiroi.Sunna.PostSessionWakeTest do
  @moduledoc """
  A post in a task's thread that wakes a resident whose only part in the
  task is an open question of it reaches her task session on that task,
  never her main chat (sunna/wakes#7): a session's post outside a round
  gives her a post's turn of her own, opened for it if she has none; a
  mention naming her, a person's or a session's, gives her a mention's
  turn there; a turn running in that session is waited for; a task closed
  before the wake is delivered tells her chat as before
  (sunna/questions#6's rule). Every post goes through the house's own
  reply (`Seshat.household_reply/4`), its jobs run as the queue would run
  them. The fault: a post to an answerer reached her main chat as a
  letter, and a person's mention of her woke nobody.
  """
  use Oneiroi.DataCase, async: true
  use Oban.Testing, repo: Oneiroi.Repo

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Household.TaskThreadWorker
  alias Oneiroi.SimaQian
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Queue.Service
  alias Oneiroi.Sunna.Wakes.TaskPostWorker
  alias Oneiroi.Sunna.Work
  alias Oneiroi.Sunna.Work.SessionTurns
  alias Oneiroi.Sunna.Work.TaskTurns
  alias Oneiroi.Sunna.Work.TaskTurnWorker

  # The wake port in the test's process: tells the test whom it woke, in
  # which conversation; the house's reads are the brain's own.
  defmodule Port do
    @moduledoc false
    def wake(resident_id, key, note, purpose), do: wake_for(resident_id, key, note, purpose, [])

    def wake_for(resident_id, key, note, purpose, _opts) do
      send(self(), {:woke, resident_id, key, note, purpose})
      _ = SessionTurns.ended(resident_id, key, Clock.now())
      {:ok, %{}}
    end

    # A turn running in her session while the test says so (sunna#193).
    def session_working?(resident_id, _key), do: Process.get({:working, resident_id}, false)

    defdelegate task_artifact_head(household_id, citation), to: Oneiroi.Brain
    defdelegate task_posts_since(household_id, task, since), to: Oneiroi.Brain
    defdelegate task_posted_since?(household_id, thread, member, since), to: Oneiroi.Brain
  end

  setup do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)

    resident = fn name ->
      slug = "#{String.downcase(name)}-#{System.unique_integer([:positive])}"
      {:ok, id} = AgathosDaimon.create(name, slug, witness.id, andrew)
      Fixtures.agreed!(id, witness.id)
      {:ok, chat} = Kumbukumbu.main_session(id, witness.id, andrew)
      :ok = Sunna.set_work_in_quiet_hours(id, "on", andrew)
      %{id: id, slug: slug, actor: Actor.new(:resident, id), chat: chat, m: "resident:#{id}"}
    end

    lily = resident.("Lily")
    wren = resident.("Wren")
    :ok = Gaia.name_witness(witness.id, "Andrew", andrew)
    {:ok, _} = Seshat.household_name(andrew, "nest#{System.unique_integer([:positive])}")

    h = Gaia.household_of(andrew)
    :ok = Service.open_project(h, %{slug: "p", name: "P"}, andrew)

    {:ok, n} =
      Fixtures.queue_open_task(
        h,
        %{
          project: "p",
          slug: "names",
          title: "The names",
          outcome: "chosen",
          layers: [[%{name: "Draft it", type: "draft", assignee: lily.m}]]
        },
        andrew
      )

    :ok = perform_job(TaskThreadWorker, %{"op" => "open", "household_id" => h, "task" => n})
    :ok = Service.take(h, n, "#{n}.1", lily.actor)

    # Wren's only part in the task: the question Lily asks her.
    {:ok, q} =
      Service.add_question(
        h,
        n,
        %{
          asks: "#{n}.1",
          answerer: wren.m,
          decision: "Which name ships?",
          lean: "The short one."
        },
        lily.actor
      )

    Clock.Fake.put(~U[2026-10-26 10:00:00.000000Z])
    configure(%{{:sunna, :wake} => Port, {:sunna, :work_runs_a_day} => 1000})

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      for r <- [lily, wren], do: File.rm_rf!(SimaQian.Backup.dir(r.id))
    end)

    {:ok,
     andrew: andrew, lily: lily, wren: wren, h: h, n: n, q: q, thread: Seshat.task_thread_path(n)}
  end

  # A post from her task session.
  defp from_session(ctx, r, text),
    do: Seshat.household_reply(r.actor, ctx.thread, %{"content" => text}, origin: :work)

  defp post_jobs(r),
    do: for(j <- all_enqueued(worker: TaskPostWorker), j.args["recipient"] == r.m, do: j.args)

  defp turns(kind, r),
    do:
      for(
        j <- all_enqueued(worker: TaskTurnWorker),
        j.args["kind"] == kind and j.args["resident_id"] == r.id,
        do: j.args
      )

  # Her main chat's letters: to it by name (no session) or by its key.
  defp chat_letters(r),
    do: Enum.filter(Kumbukumbu.letters(r.id), &(&1.to_session in [nil, r.chat]))

  defp session_key(ctx, r) do
    case Work.open_session(r.id, ctx.h, ctx.n) do
      %{session_key: key} -> key
      nil -> nil
    end
  end

  test "a session's post wakes her by a post's turn of her task session, opened for it, never her main chat",
       ctx do
    wren = ctx.wren.id
    assert session_key(ctx, ctx.wren) == nil

    {:ok, %{number: reply}} =
      from_session(ctx, ctx.lily, "Drafted both; the short one reads better.")

    assert [job] = post_jobs(ctx.wren)
    assert :ok = perform_job(TaskPostWorker, job)
    assert chat_letters(ctx.wren) == []

    assert [%{"reply" => ^reply} = turn] = turns("post", ctx.wren)
    assert :ok = TaskTurns.run(turn)

    key = session_key(ctx, ctx.wren)
    assert is_binary(key)
    assert_received {:woke, ^wren, ^key, note, :work}
    assert note =~ "an open question on this task is yours to answer"
    assert note =~ ctx.thread
    refute_received {:woke, ^wren, _other, _note, _purpose}
    assert chat_letters(ctx.wren) == []

    # Work's Chat lists the session as a holder's is (client#43).
    assert {:ok, %{residents: listed}} = Work.task_sessions(ctx.h, ctx.n, ctx.h)
    assert %{session_key: ^key} = Enum.find(listed, &(&1.resident_id == wren))
  end

  test "the witness's mention of her, by @T<n>-<name> or her plain name, is a mention's turn of her task session",
       ctx do
    wren = ctx.wren.id

    for {words, reply_note} <- [
          {"@T#{ctx.n}-Wren which name do you want?", nil},
          {"@Wren does the short one hold?", nil},
          {"@T#{ctx.n} where are we? @T#{ctx.n}-Wren too.", nil}
        ] do
      {:ok, written} = Seshat.household_reply(ctx.andrew, ctx.thread, %{"content" => words})
      assert written[:note] == reply_note

      assert [%{"reply" => r} = turn] =
               Enum.filter(turns("mention", ctx.wren), &(&1["reply"] == written.number))

      assert r == written.number
      assert :ok = TaskTurns.run(turn)
      key = session_key(ctx, ctx.wren)
      assert is_binary(key)
      assert_received {:woke, ^wren, ^key, note, :work}
      assert note =~ "named you in"
    end

    assert post_jobs(ctx.wren) == []
    assert chat_letters(ctx.wren) == []
  end

  test "a session's post naming her is her mention's turn alone: no post's wake beside it", ctx do
    {:ok, written} = from_session(ctx, ctx.lily, "@T#{ctx.n}-Wren does the short one hold?")
    assert written[:note] == nil
    assert [_one] = turns("mention", ctx.wren)
    assert post_jobs(ctx.wren) == []
  end

  test "a turn running in her task session is waited for: the post's turn snoozes and wakes nobody yet",
       ctx do
    wren = ctx.wren.id
    {:ok, _} = from_session(ctx, ctx.lily, "Drafted both.")
    [job] = post_jobs(ctx.wren)
    :ok = perform_job(TaskPostWorker, job)
    [turn] = turns("post", ctx.wren)

    Process.put({:working, wren}, true)
    assert {:snooze, seconds} = TaskTurns.run(turn)
    assert seconds > 0
    refute_received {:woke, ^wren, _key, _note, _purpose}

    Process.put({:working, wren}, false)
    assert :ok = TaskTurns.run(turn)
    key = session_key(ctx, ctx.wren)
    assert_received {:woke, ^wren, ^key, _note, :work}
    assert chat_letters(ctx.wren) == []
  end

  test "a task dropped before the post's wake is delivered: her question withdrawn, the wake reaches nobody, no session opened",
       ctx do
    {:ok, _} = from_session(ctx, ctx.lily, "Drafted both.")
    [job] = post_jobs(ctx.wren)
    :ok = Service.drop(ctx.h, ctx.n, "Not needed after all.", ctx.andrew)

    assert :ok = perform_job(TaskPostWorker, job)
    assert turns("post", ctx.wren) == []
    assert session_key(ctx, ctx.wren) == nil
    assert chat_letters(ctx.wren) == []
  end

  test "a resident not active is told in her chat as before, and no session is opened for her",
       ctx do
    {:ok, _} = from_session(ctx, ctx.lily, "Drafted both.")
    [job] = post_jobs(ctx.wren)
    :ok = AgathosDaimon.lapse(ctx.wren.id, "agreement lapsed", Actor.platform())
    assert {:ok, %{state: state}} = AgathosDaimon.fetch(ctx.wren.id)
    assert state != "active"

    assert :ok = perform_job(TaskPostWorker, job)
    assert [_letter] = chat_letters(ctx.wren)
    assert turns("post", ctx.wren) == []
    assert session_key(ctx, ctx.wren) == nil
  end

  # Every way a post in the task's thread can reach her, run through the
  # queue's own jobs: whatever wakes her, wakes her task session, and her
  # main chat gets nothing.
  test "no post in the task's thread, by any writer and naming her in any form, reaches her main chat",
       ctx do
    wren = ctx.wren.id
    n = ctx.n

    writers = [
      {:session, fn text -> from_session(ctx, ctx.lily, text) end},
      {:worker,
       fn text ->
         Seshat.household_reply(ctx.lily.actor, ctx.thread, %{"content" => text}, coder: true)
       end},
      {:witness,
       fn text -> Seshat.household_reply(ctx.andrew, ctx.thread, %{"content" => text}) end},
      {:her_chat,
       fn text -> Seshat.household_reply(ctx.lily.actor, ctx.thread, %{"content" => text}) end}
    ]

    forms = ["Where are we?", "@T#{n}-Wren which one?", "@Wren which one?", "@T#{n} thoughts?"]

    for {who, write} <- writers, words <- forms do
      {:ok, _} = write.("#{words} (#{who})")
      for job <- post_jobs(ctx.wren), do: :ok = perform_job(TaskPostWorker, job)

      for kind <- ["post", "mention"], turn <- turns(kind, ctx.wren) do
        _ = TaskTurns.run(turn)
        key = session_key(ctx, ctx.wren)
        assert_received {:woke, ^wren, ^key, _note, :work}
      end

      Oneiroi.Repo.delete_all(Oban.Job)
      _ = Sunna.task_round_stop(ctx.h, n, ctx.thread)
      assert chat_letters(ctx.wren) == [], "#{who}: #{words}"
    end
  end
end

defmodule Oneiroi.Sunna.TaskSessionTest do
  @moduledoc """
  A resident's one work session for each task (sunna#188): every run of
  hers on the task in one conversation, each its own run id; her runs on
  two tasks in two; the session's claim and release receipts in the
  task's history once each, nothing in her chat (50.17); its late
  answers keyed to the session and noticed once, at its release at the
  task's close (50.16, sunna#183); and a run woken with nothing new
  leaving no note but the run's own (sunna#192).
  """
  use Oneiroi.DataCase, async: false
  use Oban.Testing, repo: Oneiroi.Repo

  import Ecto.Query, only: [from: 2]
  alias Oneiroi.Sunna.Work.Line
  alias Oneiroi.Sunna.Work.Projector

  alias Commanded.Event.Upcaster
  alias Commanded.Serialization.JsonDecoder
  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Commands.WorkRouter
  alias Oneiroi.Sunna.Questions.LateAnswerWorker
  alias Oneiroi.Sunna.Store
  alias Oneiroi.Sunna.Wakes.TaskPostWorker
  alias Oneiroi.Sunna.Wakes.TaskSessionWorker
  alias Oneiroi.Sunna.Wakes.TaskWakes
  alias Oneiroi.Sunna.Work.Loop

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
    {:ok, chat} = Kumbukumbu.main_session(resident.id, witness.id, andrew)

    :ok = Sunna.queue_open_project(h, %{slug: "p", name: "P"}, me)
    n = task!(h, me, resident.id, witness.id, "brief")

    # She records her step done with her queue tool, whichever it is.
    Oneiroi.ToolCallFixture.script(
      fn request ->
        last = to_string(List.last(request.messages)[:content] || "")
        found = Regex.run(~r/activity (\d+\.\d+)/, inspect(request.messages))

        cond do
          request.tool_choice == "none" or last =~ "finish recorded" ->
            {:ok, "Recorded."}

          found ->
            [_, act] = found
            [task, _] = String.split(act, ".")

            {:calls,
             [
               %{
                 name: "queue_move",
                 arguments: %{
                   task: String.to_integer(task),
                   act: act,
                   move: "finish",
                   note: "done"
                 }
               }
             ]}

          true ->
            {:ok, "Nothing to do."}
        end
      end,
      for: resident.id
    )

    %{id: resident.id, h: h, n: n, me: me, andrew: andrew, chat: chat, witness: witness}
  end

  defp task!(h, me, resident_id, witness_id, slug) do
    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        h,
        %{
          project: "p",
          slug: slug,
          title: "The #{slug}",
          outcome: "drafted for his read",
          layers: [
            [%{type: "draft", assignee: "resident:#{resident_id}"}],
            [%{type: "review", assignee: "witness:#{witness_id}"}]
          ]
        },
        me
      )

    n
  end

  defp history(ctx, n, what),
    do: for(row <- Sunna.queue_task(ctx.h, n).history, row.what == what, do: row)

  defp chat_letters(ctx),
    do: Enum.filter(Kumbukumbu.letters(ctx.id), &(&1.to_session == ctx.chat))

  # A run of her draft, finished in its first turn: its run id and key.
  defp drafted!(ctx, n) do
    act = "#{n}.1"
    assert {:started, ^act} = Loop.check(ctx.id)
    [%{run_id: run_id, key: key}] = Sunna.work_runs(ctx.id)
    assert :ok = Loop.activity_turn(ctx.id, run_id, ctx.h, n, act, 1)
    assert [] = Sunna.work_runs(ctx.id)
    {run_id, key}
  end

  # The task's close asks the release of the handler, which is eventual.
  defp released!(ctx, n, reason) do
    args = %{"step" => "release", "household_id" => ctx.h, "task" => n, "reason" => reason}
    assert_enqueued([worker: TaskSessionWorker, args: args], 5_000)
    :ok = perform_job(TaskSessionWorker, args)
  end

  test "her draft and its revision run in one conversation under two run ids; the claim and release are receipts in the task's history alone",
       ctx do
    n = ctx.n
    before = chat_letters(ctx)

    {first_run, key} = drafted!(ctx, n)

    # Her one session for the task, claimed at her first step, once.
    assert %{session_key: ^key, released_at: nil} = Sunna.work_session(ctx.id, ctx.h, n)
    assert [claim] = history(ctx, n, "session claimed")
    assert claim.actor_kind == "resident" and claim.actor_id == ctx.id
    assert claim.act_id == "#{n}.1"

    # Changes asked: her revision runs in the same conversation, a new run.
    :ok =
      Sunna.queue_decide(
        ctx.h,
        n,
        "#{n}.2",
        %{outcome: "changes", note: "again", return_to: "#{n}.1"},
        ctx.andrew
      )

    assert {:started, _} = Loop.check(ctx.id)
    [%{run_id: second_run, key: ^key}] = Sunna.work_runs(ctx.id)
    assert second_run != first_run
    assert [_one] = history(ctx, n, "session claimed")

    # Each run's own start and end stay off the task's history.
    assert :ok = Loop.activity_turn(ctx.id, second_run, ctx.h, n, "#{n}.1", 1)
    assert history(ctx, n, "session released") == []

    # The task completes: the session is released, its receipt written once.
    :ok = Sunna.queue_decide(ctx.h, n, "#{n}.2", %{outcome: "approved", note: "good"}, ctx.andrew)
    released!(ctx, n, "complete")

    assert %{} = Sunna.queue_task(ctx.h, n).task
    assert [release] = history(ctx, n, "session released")
    assert release.note == "complete" and release.actor_id == ctx.id
    assert Sunna.work_session(ctx.id, ctx.h, n) == nil

    # Released again (a replay, a drop after): nothing more.
    :ok = TaskWakes.release(ctx.h, n, "archived")
    assert [_release] = history(ctx, n, "session released")

    # Nothing of the session reached her main chat.
    assert chat_letters(ctx) == before
  end

  test "her runs on two tasks are two sessions, two conversations", ctx do
    configure(%{{:sunna, :work_parallel_runs} => 2})
    {:ok, _} = Sunna.work_set_parallel(ctx.id, 2, "two at once", ctx.andrew)
    m = task!(ctx.h, ctx.me, ctx.id, ctx.witness.id, "second")

    entries =
      for %{kind: "task", number: t} <- Sunna.queue_backlog(ctx.h).entries,
          do: %{"task" => t, "open" => true}

    :ok = Sunna.queue_arrange(ctx.h, entries, ctx.andrew)

    assert {:started, [_, _]} = Loop.check(ctx.id)
    [%{task: t1, key: k1, run_id: r1}, %{task: t2, key: k2, run_id: r2}] = Sunna.work_runs(ctx.id)
    assert Enum.sort([t1, t2]) == Enum.sort([ctx.n, m])
    assert k1 != k2 and r1 != k1 and r2 != k2
    assert %{session_key: ^k1} = Sunna.work_session(ctx.id, ctx.h, t1)
    assert %{session_key: ^k2} = Sunna.work_session(ctx.id, ctx.h, t2)
  end

  test "the session's late answers are noticed once, only at its release (50.16)", ctx do
    n = ctx.n
    act = "#{n}.1"
    assert {:started, ^act} = Loop.check(ctx.id)
    [%{run_id: run_id, key: key}] = Sunna.work_runs(ctx.id)

    # An answer lands at her session while the run is live, unread.
    {:ok, %{number: answer}} =
      Kumbukumbu.letter_to_session(ctx.id, key, "The reader: the words.", Actor.platform(), %{
        answer: %{kind: "research", number: 9, path: nil}
      })

    # The run ends with it unread: no per-run notice.
    {:ok, [ended | _]} =
      WorkRouter.dispatch(%Commands.EndActivityRun{
        actor: Actor.platform(),
        at: Clock.now(),
        id: ctx.id,
        run_id: run_id,
        act: act
      })

    :ok = perform_job(LateAnswerWorker, LateAnswerWorker.ended_args(ended))

    :ok =
      perform_job(LateAnswerWorker, %{
        "trigger" => "landed",
        "resident_id" => ctx.id,
        "number" => answer
      })

    assert Enum.filter(Kumbukumbu.letters(ctx.id), &(&1.notice_of == answer)) == []

    # The task is dropped: the session released, its one notice in her chat.
    :ok = Sunna.queue_drop(ctx.h, n, "not needed", ctx.andrew)
    released!(ctx, n, "dropped")

    released = %{"trigger" => "released", "resident_id" => ctx.id, "key" => key}
    assert_enqueued([worker: LateAnswerWorker, args: released], 5_000)
    :ok = perform_job(LateAnswerWorker, released)
    :ok = perform_job(LateAnswerWorker, released)

    assert [notice] = Enum.filter(Kumbukumbu.letters(ctx.id), &(&1.notice_of == answer))
    assert notice.to_session == ctx.chat
    assert notice.text =~ "its work session"
    assert notice.text =~ "released as the task closed"
    refute notice.text =~ "the words"
  end

  test "a woken session with nothing new leaves the task's history and her chat as they were (sunna#192)",
       ctx do
    n = ctx.n
    {_run, key} = drafted!(ctx, n)

    :ok =
      Sunna.queue_decide(
        ctx.h,
        n,
        "#{n}.2",
        %{outcome: "changes", note: "again", return_to: "#{n}.1"},
        ctx.andrew
      )

    # She reads the wake and has nothing new to say: no tool, no move.
    Oneiroi.ToolCallFixture.script(fn _ -> {:ok, "Nothing new here."} end, for: ctx.id)
    rows = Sunna.queue_task(ctx.h, n).history
    letters = chat_letters(ctx)

    # Another session's post outside a round wakes her (sunna/wakes#5).
    {:ok, %{woken: [_]}} =
      TaskWakes.post(ctx.h, n, %{
        poster: "resident:#{Ecto.UUID.generate()}",
        thread: "threads/work-task-#{n}",
        reply: 3,
        origin: "session"
      })

    args = %{"recipient" => "resident:#{ctx.id}", "kind" => "post"}
    assert_enqueued([worker: TaskPostWorker, args: args], 1_000)

    for job <- all_enqueued(worker: TaskPostWorker),
        do: :ok = perform_job(TaskPostWorker, job.args)

    [%{run_id: run_id, key: ^key}] = Sunna.work_runs(ctx.id)
    assert :ok = Loop.activity_turn(ctx.id, run_id, ctx.h, n, "#{n}.1", 1)
    assert :ok = Loop.activity_wrap(ctx.id, run_id, ctx.h, n, "#{n}.1")
    assert [] = Sunna.work_runs(ctx.id)

    # Its step taken at the run's start is the run's own receipt; nothing
    # else was written.
    after_rows = Sunna.queue_task(ctx.h, n).history
    added = after_rows -- rows
    assert Enum.all?(added, &(&1.what == "taken" and &1.act_id == "#{n}.1"))
    assert rows -- after_rows == []
    assert chat_letters(ctx) == letters

    jobs =
      Oneiroi.Scope.platform(fn ->
        Oneiroi.Repo.all(
          from(j in Oban.Job, where: j.worker == "Oneiroi.Sunna.Wakes.TaskPostWorker")
        )
      end)

    assert length(jobs) == 1
  end

  test "a session's opening and release, as written, fold into its row and the task's receipts",
       ctx do
    fixture = Path.expand("../../fixtures/sima_qian/work/sessions.jsonl", __DIR__)
    other = Fixtures.resident!(%{id: ctx.h})

    events =
      for line <- String.split(File.read!(fixture), "\n", trim: true) do
        %{"type" => type, "data" => data} =
          line
          |> String.replace("$self", other.id)
          |> String.replace("$household", ctx.h)
          |> Jason.decode!()

        module = String.to_existing_atom("Elixir." <> type)
        fields = Map.new(data, fn {k, v} -> {String.to_existing_atom(k), v} end)

        module
        |> struct(fields)
        |> JsonDecoder.decode()
        |> Upcaster.upcast(%{})
      end

    name = "sunna_work_sessions_#{System.unique_integer([:positive])}"

    for {e, i} <- Enum.with_index(events, 1) do
      assert :ok =
               Projector.handle(e, %{
                 handler_name: name,
                 event_number: i,
                 stream_id: "work-" <> other.id
               })
    end

    key = "wS3ss10nK3yFixtur3_x1Q"
    assert Sunna.work_session(other.id, ctx.h, 7) == nil

    # Its turn's end and the pins it saw (sunna/work#4), kept on the row.
    assert %{
             released_reason: "complete",
             act: "7.1",
             last_turn_ended_at: ~U[2026-12-08 12:30:00.000000Z],
             pins_seen: %{"house/home:doc/brief.md" => "0123456789abcdef"}
           } =
             Oneiroi.Scope.resident(other.id, fn ->
               Store.work_session_by_key(key)
             end)

    # The aggregate holds it open, then not.
    state = Enum.reduce(events, %Line{}, &Line.apply(&2, &1))
    assert state.sessions == %{}
  end
end

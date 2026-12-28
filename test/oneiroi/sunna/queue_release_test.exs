defmodule Oneiroi.Sunna.QueueReleaseTest do
  @moduledoc """
  What waits across tasks is a whole task's (sunna#144), cleared by the
  release manager (sunna#125) when the task waited on completes or is
  dropped, each on its own stream, with its words (sunna#146); a block
  naming a task is refused (sunna#145), and one recorded before folds as
  written and is released by nothing.
  """
  # Sync: reads or writes the event store across streams, one log for every test, never rolled back.
  use Oneiroi.DataCase, async: false

  alias Commanded.Serialization.JsonDecoder
  alias Oneiroi.Actor
  alias Oneiroi.Apsu
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Sunna.Commands.Queue.ClearTaskWait
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Queue.Release, as: QueueRelease
  alias Oneiroi.Sunna.Queue.Service

  defp read(stream) do
    {:ok, events} = Oneiroi.EventStore.read_stream_forward(stream, 0, 10_000)
    events
  end

  # sunna#129: a clearing the manager could not write is the operator's
  # to see, once, not only the log's.
  test "a clearing not written is raised on the operator's queue, once while open" do
    h = Ecto.UUID.generate()

    command = %ClearTaskWait{
      actor: Actor.platform(),
      at: Clock.now(),
      id: h,
      task: 4,
      on: 2,
      how: "done",
      note: "Task #2 is complete (done), so task #4 no longer waits on it."
    }

    e = Error.new(:sunna_queue_dispatch_failed, :sunna_task_router_dispatch)
    :ok = QueueRelease.failed(command, e)
    :ok = QueueRelease.failed(command, e)

    raised =
      Enum.filter(Apsu.operator_queue().open, &(&1.key == "sunna-release-wait-#{h}-4-2"))

    assert [%{what: what, raised_by: "platform"}] = raised
    assert what =~ "task #4 still waits on task #2"
  end

  test "a state stored before task waits decodes, its old waits left out" do
    s =
      JsonDecoder.decode(struct(QueueRelease, %{completed: [1], dropped: [2]}))

    assert s.task_waits == %{}
    assert QueueRelease.how(s, 1) == "done"
    assert QueueRelease.how(s, 2) == "dropped"
    assert s.releasing == []
  end

  describe "across tasks" do
    setup do
      witness = Fixtures.account!()
      lily = Fixtures.resident!(witness)
      scarlett = Fixtures.resident!(witness)
      h = witness.id
      l = Actor.new(:resident, lily.id)
      :ok = Service.open_project(h, %{slug: "q", name: "Q"}, l)

      open = fn slug ->
        {:ok, n} =
          Oneiroi.Fixtures.queue_open_task(
            h,
            %{
              project: "q",
              slug: slug,
              title: slug,
              outcome: "done",
              layers: [
                [%{name: "One", type: "draft", assignee: "resident:#{lily.id}"}],
                [%{name: "Two", type: "draft", assignee: "resident:#{lily.id}"}]
              ]
            },
            l
          )

        n
      end

      %{
        h: h,
        l: l,
        s: Actor.new(:resident, scarlett.id),
        w: Actor.new(:witness, witness.id),
        a_lily: "resident:#{lily.id}",
        open: open
      }
    end

    defp act(h, n, id),
      do: Reads.task(h, n).layers |> List.flatten() |> Enum.find(&(&1.act_id == id))

    defp finish_all(ctx, n) do
      :ok = Service.finish(ctx.h, n, "#{n}.1", %{}, ctx.l)
      :ok = Service.finish(ctx.h, n, "#{n}.2", %{}, ctx.l)
    end

    defp cleared(ctx, n),
      do: for(r <- read("task-#{ctx.h}-#{n}"), match?(%E.TaskWaitCleared{}, r.data), do: r.data)

    # Offered: scheduled, or ready in a closed entry (sunna#265), never
    # held back by a wait (sunna#144).
    defp offered?(ctx, n) do
      w = Reads.waiting_on(ctx.h, ctx.a_lily)
      Enum.any?(w.ready ++ w.not_scheduled, &(&1.task == n))
    end

    test "the owner and a witness set a wait; anyone else is refused", ctx do
      [a, b] = Enum.map(~w(a b), ctx.open)

      assert {:error, %{kind: :sunna_queue_not_yours, site: :sunna_queue_wait_not_yours}} =
               Service.set_task_wait(ctx.h, b, a, "after a", ctx.s)

      :ok = Service.set_task_wait(ctx.h, b, a, "after a", ctx.w)

      assert [%{number: ^a, reason: "after a"}] = Reads.task(ctx.h, b).waits_on
      assert [%{number: ^b, reason: "after a"}] = Reads.task(ctx.h, a).waiting_tasks

      assert {:error, %{kind: :sunna_queue_not_yours}} =
               Service.clear_task_wait(ctx.h, b, a, "mine?", ctx.s)

      :ok = Service.clear_task_wait(ctx.h, b, a, "not after all", ctx.l)
      assert Reads.task(ctx.h, b).waits_on == []
      assert [%E.TaskWaitCleared{how: "removed", note: "not after all"}] = cleared(ctx, b)

      assert {:error, %{kind: :sunna_queue_not_waiting}} =
               Service.clear_task_wait(ctx.h, b, a, "again", ctx.l)
    end

    test "a missing task, the task itself and a loop are refused, each by its check", ctx do
      [a, b, c] = Enum.map(~w(a b c), ctx.open)
      :ok = Service.set_task_wait(ctx.h, b, a, "after a", ctx.l)
      :ok = Service.set_task_wait(ctx.h, c, b, "after b", ctx.l)

      assert {:error, %{kind: :sunna_queue_wait_refused, site: :sunna_queue_wait_cycle} = e} =
               Service.set_task_wait(ctx.h, a, c, "after c", ctx.l)

      assert e.details[:shown] == %{task: a, on: c}

      assert {:error, %{site: :sunna_queue_wait_self}} =
               Service.set_task_wait(ctx.h, a, a, "after itself", ctx.l)

      assert {:error, %{site: :sunna_queue_wait_missing}} =
               Service.set_task_wait(ctx.h, a, 99, "after none", ctx.l)
    end

    test "a completion clears every task waiting on it, each on its own stream", ctx do
      [a, b, c] = Enum.map(~w(a b c), ctx.open)
      :ok = Service.set_task_wait(ctx.h, b, a, "after a", ctx.l)
      :ok = Service.set_task_wait(ctx.h, c, a, "after a", ctx.l)
      refute offered?(ctx, b) or offered?(ctx, c)

      finish_all(ctx, a)

      # Read at once: the move returns once the clearings are folded.
      for n <- [b, c] do
        assert Reads.task(ctx.h, n).waits_on == []
        assert offered?(ctx, n)

        assert [%E.TaskWaitCleared{how: "done", note: note, actor: actor}] = cleared(ctx, n)
        assert note == "Task ##{a} is complete (done), so task ##{n} no longer waits on it."
        assert actor == ctx.l
      end
    end

    test "a drop clears, saying it was dropped; a wait on a task already closed clears at once",
         ctx do
      [a, b, c, d] = Enum.map(~w(a b c d), ctx.open)
      :ok = Service.set_task_wait(ctx.h, b, a, "after a", ctx.l)
      :ok = Service.drop(ctx.h, a, "not needed", ctx.l)

      assert [%E.TaskWaitCleared{how: "dropped", note: note}] = cleared(ctx, b)
      assert note == "Task ##{a} was dropped, so task ##{b} no longer waits on it."

      finish_all(ctx, c)
      :ok = Service.set_task_wait(ctx.h, d, c, "after c", ctx.l)
      assert Reads.task(ctx.h, d).waits_on == []

      :ok = Service.set_task_wait(ctx.h, d, a, "after a", ctx.l)
      assert Reads.task(ctx.h, d).waits_on == []

      assert Enum.map(cleared(ctx, d), &{&1.on, &1.how}) == [{c, "done"}, {a, "dropped"}]
    end

    # sunna#208: a release reached frees its waiters, so a release can be
    # composed of work that depends on other work in it.
    test "a task reaching its release clears what waits on it; a wait set after clears at once",
         ctx do
      {:ok, a} =
        Oneiroi.Fixtures.queue_open_task(
          ctx.h,
          %{
            project: "q",
            slug: "rel",
            title: "rel",
            outcome: "done",
            layers: [
              [%{name: "Build", type: "draft", assignee: ctx.a_lily}],
              [
                %{
                  name: "Release",
                  type: "release",
                  assignee: "witness:#{ctx.h}",
                  artifact: "github:pr/9",
                  destination: "main"
                }
              ]
            ]
          },
          ctx.l
        )

      [b, c] = Enum.map(~w(b c), ctx.open)
      :ok = Service.set_task_wait(ctx.h, b, a, "after a", ctx.l)
      refute offered?(ctx, b)

      :ok = Service.finish(ctx.h, a, "#{a}.1", %{}, ctx.l)
      assert %{status: "active"} = act(ctx.h, a, "#{a}.2")

      assert Reads.task(ctx.h, b).waits_on == []
      assert offered?(ctx, b)
      assert [%E.TaskWaitCleared{how: "release", note: note}] = cleared(ctx, b)
      assert note == "Task ##{a} has reached its release, so task ##{b} no longer waits on it."

      :ok = Service.set_task_wait(ctx.h, c, a, "after a", ctx.l)
      assert Reads.task(ctx.h, c).waits_on == []
      assert [%E.TaskWaitCleared{how: "release"}] = cleared(ctx, c)
    end

    test "with two waits a task waits until both clear", ctx do
      [a, b, c] = Enum.map(~w(a b c), ctx.open)
      :ok = Service.set_task_wait(ctx.h, c, a, "after a", ctx.l)
      :ok = Service.set_task_wait(ctx.h, c, b, "after b", ctx.l)

      finish_all(ctx, a)
      assert [%{number: ^b}] = Reads.task(ctx.h, c).waits_on
      refute offered?(ctx, c)

      :ok = Service.drop(ctx.h, b, "not needed", ctx.l)
      assert Reads.task(ctx.h, c).waits_on == []
      assert offered?(ctx, c)
    end

    test "a task reopened is waited on again, and its next completion clears", ctx do
      [a, b] = Enum.map(~w(a b), ctx.open)
      finish_all(ctx, a)
      :ok = Service.reopen(ctx.h, a, "#{a}.2", "one more pass", ctx.l)

      :ok = Service.set_task_wait(ctx.h, b, a, "after a again", ctx.l)
      assert [%{number: ^a}] = Reads.task(ctx.h, b).waits_on

      :ok = Service.finish(ctx.h, a, "#{a}.2", %{}, ctx.l)
      assert Reads.task(ctx.h, b).waits_on == []
    end

    # sunna#127: two waits set at once that close a loop are checked in
    # turn, across streams.
    test "two waits set at once that close a loop: one stands, the other is refused", ctx do
      for round <- 1..5 do
        [a, b] = Enum.map(~w(a#{round} b#{round}), ctx.open)

        results =
          [{a, b}, {b, a}]
          |> Enum.map(fn {from, on} ->
            Task.async(fn -> Service.set_task_wait(ctx.h, from, on, "loop", ctx.l) end)
          end)
          |> Task.await_many(30_000)

        assert Enum.count(results, &(&1 == :ok)) == 1

        assert [{:error, %{kind: :sunna_queue_wait_refused, site: :sunna_queue_wait_cycle}}] =
                 Enum.reject(results, &(&1 == :ok))
      end
    end

    # sunna#145: a hard cutover. A block naming a task is refused by name;
    # one recorded before folds as written, and nothing releases it.
    test "a block naming a task is refused; one recorded before folds and is released by nothing",
         ctx do
      [a, b] = Enum.map(~w(a b), ctx.open)

      assert {:error, %{kind: :sunna_queue_activity_wait_retired} = e} =
               Service.block(ctx.h, b, "#{b}.1", "after a", a, ctx.l)

      assert e.details[:shown] == %{waits_on: a}
      assert act(ctx.h, b, "#{b}.1").status == "pending"

      :ok = Service.block(ctx.h, b, "#{b}.2", "a word", nil, ctx.l)
      assert act(ctx.h, b, "#{b}.2").status == "blocked"

      # A block as recorded before the cutover, appended as it was written.
      :ok =
        Oneiroi.EventStore.append_to_stream(
          "task-#{ctx.h}-#{b}",
          :any_version,
          [
            %EventStore.EventData{
              event_type: Atom.to_string(E.ActivityBlocked),
              data: %E.ActivityBlocked{
                actor: ctx.l,
                at: Clock.now(),
                id: ctx.h,
                task: b,
                act: "#{b}.1",
                reason: "after a",
                waits_on: a
              },
              metadata: %{}
            }
          ]
        )

      assert %{status: "blocked", waits_on: ^a} =
               eventually(fn -> act(ctx.h, b, "#{b}.1") end, &(&1.status == "blocked"))

      finish_all(ctx, a)

      assert %{status: "blocked", waits_on: ^a} = act(ctx.h, b, "#{b}.1")

      refute Enum.any?(
               read("task-#{ctx.h}-#{b}"),
               &match?(%E.ActivityReopened{released: true}, &1.data)
             )
    end
  end
end

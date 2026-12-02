defmodule Oneiroi.Sunna.QueueReleaseTest do
  @moduledoc """
  Releases across tasks after the split (sunna#124, #125): the walk that
  recorded the one-stream queue's log (`test/fixtures/sima_qian/queue/`)
  run again writes, task by task, the events the one stream wrote, the
  releases among them in the same place, with the same actor, instant
  and words, and across the house in the same order; and the release
  manager's own cases, the cross-task ones the one aggregate decided in
  a single command.
  """
  # Sync: reads or writes the event store across streams, one log for every test, never rolled back.
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.Apsu
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Fixtures.QueueScenario
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.QueueCommands.ReleaseActivity
  alias Oneiroi.Sunna.QueueReads
  alias Oneiroi.Sunna.QueueRelease
  alias Oneiroi.Sunna.Queues

  @fixture Path.expand("../../fixtures/sima_qian/queue/events.jsonl", __DIR__)

  # An event as a plain map, its ids as the recording wrote them.
  defp plain(event, ids) do
    json = Jason.encode!(%{"type" => inspect(event.__struct__), "data" => event})
    json = Enum.reduce(ids, json, fn {id, name}, json -> String.replace(json, id, name) end)
    Jason.decode!(json)
  end

  defp fixture,
    do: @fixture |> File.read!() |> String.split("\n", trim: true) |> Enum.map(&Jason.decode!/1)

  defp key(%{"type" => type, "data" => data}) do
    cond do
      type == inspect(E.TaskOpened) -> data["number"]
      is_integer(data["task"]) -> data["task"]
      true -> :house
    end
  end

  defp read(stream) do
    {:ok, events} = Oneiroi.EventStore.read_stream_forward(stream, 0, 10_000)
    events
  end

  defp released?(%{"type" => type, "data" => data}),
    do: type == inspect(E.ActivityReopened) and data["released"] == true

  test "the walk writes, task by task, what the one stream wrote, releases in place and order" do
    %{h: h, ids: ids} = QueueScenario.run()
    old = Enum.map(fixture(), &Map.take(&1, ["type", "data"]))

    house =
      for r <- read("queue-" <> h),
          not match?(%E.TaskNumbered{}, r.data),
          not match?(%E.QueueRestreamed{}, r.data),
          do: plain(r.data, ids)

    numbers = old |> Enum.map(&key/1) |> Enum.filter(&is_integer/1) |> Enum.uniq()

    tasks =
      Map.new(numbers, fn n -> {n, Enum.map(read("task-#{h}-#{n}"), &plain(&1.data, ids))} end)

    expected = Enum.group_by(old, &key/1)
    assert length(numbers) == 10
    assert length(house) == 11
    assert house == expected[:house]

    for n <- numbers do
      assert tasks[n] == expected[n], "task #{n}'s stream differs from the one stream's"
    end

    # Across the house, the releases come in the order the one stream
    # wrote them: by the event that caused each, then by act id.
    ours = "task-#{h}-"

    releases =
      -1
      |> Oneiroi.EventStore.stream_all_backward(read_batch_size: 500)
      |> Enum.take(2_000)
      |> Enum.filter(&String.starts_with?(&1.stream_uuid, ours))
      |> Enum.reverse()
      |> Enum.map(&plain(&1.data, ids))
      |> Enum.filter(&released?/1)

    assert releases == Enum.filter(old, &released?/1)
    assert length(releases) == 4
  end

  # sunna#129: a release the manager could not write is the operator's
  # to see, once, not only the log's.
  test "a release not written is raised on the operator's queue, once while open" do
    h = Ecto.UUID.generate()

    command = %ReleaseActivity{
      actor: Actor.platform(),
      at: Clock.now(),
      id: h,
      task: 4,
      act: "4.1",
      of: 2,
      how: "done"
    }

    e = Error.new(:sunna_queue_dispatch_failed, :sunna_task_router_dispatch)
    :ok = QueueRelease.failed(command, e)
    :ok = QueueRelease.failed(command, e)

    raised =
      Enum.filter(Apsu.operator_queue().open, &(&1.key == "sunna-release-#{h}-4.1-2"))

    assert [%{what: what, raised_by: "platform"}] = raised
    assert what =~ "activity 4.1 still waits on task #2"
  end

  describe "across tasks" do
    setup do
      witness = Fixtures.account!()
      lily = Fixtures.resident!(witness)
      h = witness.id
      l = Actor.new(:resident, lily.id)
      :ok = Queues.open_project(h, %{slug: "q", name: "Q"}, l)

      open = fn slug ->
        {:ok, n} =
          Queues.open_task(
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

      %{h: h, l: l, open: open}
    end

    defp act(h, n, id),
      do: QueueReads.task(h, n).layers |> List.flatten() |> Enum.find(&(&1.act_id == id))

    defp finish_all(ctx, n) do
      :ok = Queues.finish(ctx.h, n, "#{n}.1", %{}, ctx.l)
      :ok = Queues.finish(ctx.h, n, "#{n}.2", %{}, ctx.l)
    end

    test "a completion releases every waiter in every task, each on its own stream", ctx do
      [a, b, c] = Enum.map(~w(a b c), ctx.open)
      :ok = Queues.block(ctx.h, b, "#{b}.1", "after a", a, ctx.l)
      :ok = Queues.block(ctx.h, c, "#{c}.1", "after a", a, ctx.l)
      :ok = Queues.block(ctx.h, c, "#{c}.2", "a word", nil, ctx.l)

      finish_all(ctx, a)

      # Read at once: the move returns once the releases are folded.
      assert act(ctx.h, b, "#{b}.1").view == "ready"
      assert act(ctx.h, c, "#{c}.1").view == "ready"
      assert act(ctx.h, c, "#{c}.2").view == "blocked"

      for n <- [b, c] do
        assert [%E.ActivityReopened{released: true, note: note, actor: actor}] =
                 for(
                   r <- read("task-#{ctx.h}-#{n}"),
                   match?(%E.ActivityReopened{}, r.data),
                   do: r.data
                 )

        assert note == "Task ##{a} is complete (done), so this is no longer blocked."
        assert actor == ctx.l
      end
    end

    test "a block on a task already complete, or dropped, is released at once", ctx do
      [a, b, c] = Enum.map(~w(a b c), ctx.open)
      finish_all(ctx, a)
      :ok = Queues.drop(ctx.h, b, "not needed", ctx.l)

      :ok = Queues.block(ctx.h, c, "#{c}.1", "after a", a, ctx.l)
      assert act(ctx.h, c, "#{c}.1").view == "ready"

      :ok = Queues.block(ctx.h, c, "#{c}.1", "after b", b, ctx.l)
      assert %{view: "ready", note: note} = act(ctx.h, c, "#{c}.1")
      assert note == "Task ##{b} is complete (dropped), so this is no longer blocked."
    end

    test "a waiter a person moved first is not released again", ctx do
      [a, b] = Enum.map(~w(a b), ctx.open)
      :ok = Queues.block(ctx.h, b, "#{b}.1", "after a", a, ctx.l)
      :ok = Queues.reopen(ctx.h, b, "#{b}.1", "not waiting after all", ctx.l)
      :ok = Queues.take(ctx.h, b, "#{b}.1", ctx.l)

      finish_all(ctx, a)

      assert act(ctx.h, b, "#{b}.1").status == "active"

      refute Enum.any?(
               read("task-#{ctx.h}-#{b}"),
               &match?(%E.ActivityReopened{released: true}, &1.data)
             )
    end

    test "a task reopened is waited on again, and its next completion releases", ctx do
      [a, b] = Enum.map(~w(a b), ctx.open)
      finish_all(ctx, a)
      :ok = Queues.reopen(ctx.h, a, "#{a}.2", "one more pass", ctx.l)

      :ok = Queues.block(ctx.h, b, "#{b}.1", "after a again", a, ctx.l)
      assert act(ctx.h, b, "#{b}.1").view == "blocked"

      :ok = Queues.finish(ctx.h, a, "#{a}.2", %{}, ctx.l)
      assert act(ctx.h, b, "#{b}.1").view == "ready"
    end

    # sunna#127: one stream refused the second of two blocks closing a
    # loop, whenever they came; across streams they are checked in turn.
    test "two blocks made at once that close a loop: one stands, the other is refused", ctx do
      for round <- 1..5 do
        [a, b] = Enum.map(~w(a#{round} b#{round}), ctx.open)

        results =
          [{a, b}, {b, a}]
          |> Enum.map(fn {from, on} ->
            Task.async(fn -> Queues.block(ctx.h, from, "#{from}.1", "loop", on, ctx.l) end)
          end)
          |> Task.await_many(30_000)

        assert Enum.count(results, &(&1 == :ok)) == 1

        assert [{:error, %{kind: :sunna_queue_block_refused, site: :sunna_queue_block_cycle}}] =
                 Enum.reject(results, &(&1 == :ok))
      end
    end

    test "a loop across three tasks is still refused, read across their streams", ctx do
      [a, b, c] = Enum.map(~w(a b c), ctx.open)
      :ok = Queues.block(ctx.h, b, "#{b}.1", "after a", a, ctx.l)
      :ok = Queues.block(ctx.h, c, "#{c}.1", "after b", b, ctx.l)

      assert {:error, %{kind: :sunna_queue_block_refused, site: :sunna_queue_block_cycle}} =
               Queues.block(ctx.h, a, "#{a}.1", "after c", c, ctx.l)

      assert {:error, %{site: :sunna_queue_block_missing}} =
               Queues.block(ctx.h, a, "#{a}.1", "after none", 99, ctx.l)
    end
  end
end

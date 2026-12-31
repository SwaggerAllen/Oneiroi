defmodule Oneiroi.Sunna.QueueSnapshotTest do
  @moduledoc """
  The house queue loads from a snapshot (sunna#123), the household's
  aggregate and each task's (sunna#124): the state written through the
  store's JSON serializer reads back the same, integer keys and all, and
  an aggregate stopped mid-life starts again from its snapshot and the
  events after it, in the state it had.
  """
  # Sync: reads or writes the event store across streams, one log for every test, never rolled back.
  use Oneiroi.DataCase, async: false

  alias Commanded.Aggregates.Aggregate
  alias Commanded.EventStore.SnapshotData
  alias Commanded.Serialization.JsonSerializer
  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.Sunna.Queue.Household
  alias Oneiroi.Sunna.Queue.Service
  alias Oneiroi.Sunna.Queue.Task, as: QueueTask

  setup do
    witness = Fixtures.account!()
    lily = Fixtures.resident!(witness)
    h = witness.id
    andrew = Actor.new(:witness, witness.id)
    l = Actor.new(:resident, lily.id)
    a_lily = "resident:#{lily.id}"

    :ok = Service.open_project(h, %{slug: "queue", name: "The house queue"}, l)

    open = fn slug ->
      Oneiroi.Fixtures.queue_open_task(
        h,
        %{
          project: "queue",
          slug: slug,
          title: slug,
          outcome: "done",
          layers: [
            [%{name: "Draft", type: "draft", assignee: a_lily}],
            [%{name: "Look", type: "review", assignee: "witness:#{witness.id}"}]
          ]
        },
        l
      )
    end

    {:ok, a} = open.("a")
    {:ok, b} = open.("b")
    :ok = Service.set_task_wait(h, b, a, "after a", l)
    :ok = Service.attach_document(h, a, "lily:design/x", nil, l)
    :ok = Service.take(h, a, "#{a}.1", l)
    {:ok, batch} = Service.make_batch(h, "First", andrew)
    :ok = Service.arrange(h, [%{"batch" => batch, "tasks" => [a, b], "open" => true}], andrew)

    %{h: h, a: a, b: b, l: l, andrew: andrew}
  end

  defp state(h), do: Aggregate.aggregate_state(Oneiroi.Commanded, Household, "queue-" <> h)

  defp task(h, n),
    do: Aggregate.aggregate_state(Oneiroi.Commanded, QueueTask, "task-#{h}-#{n}")

  test "the state round-trips the serializer, integer keys and all", ctx do
    state = state(ctx.h)
    assert Enum.sort(Map.keys(state.tasks)) == [ctx.a, ctx.b]
    assert %{1 => %{name: "First", kind: "hand", deleted: false}} = state.batches
    assert state.orders[1].ranks == [[ctx.a, 0], [ctx.b, 1]]
    assert state.orders[1].actor == "witness:#{ctx.h}"
    assert {:ok, _uuid} = Ecto.UUID.cast(state.backlog_revision)

    assert JsonSerializer.deserialize(JsonSerializer.serialize(state),
             type: "Elixir.Oneiroi.Sunna.Queue.Household"
           ) == state

    task = task(ctx.h, ctx.a)
    assert task.tasks[ctx.a].documents == %{"lily:design/x.md" => "source"}
    json = JsonSerializer.serialize(task)
    refute json =~ ~s("lily:design/x.md":)
    assert JsonSerializer.deserialize(json, type: Atom.to_string(QueueTask)) == task

    # A task's waits (sunna#144) round-trip too.
    waiting = task(ctx.h, ctx.b)
    assert waiting.tasks[ctx.b].waits_on == [ctx.a]

    assert JsonSerializer.deserialize(JsonSerializer.serialize(waiting),
             type: Atom.to_string(QueueTask)
           ) == waiting
  end

  test "a snapshot written before backlog revisions reads with an empty revision", ctx do
    old =
      ctx.h
      |> state()
      |> JsonSerializer.serialize()
      |> Jason.decode!()
      |> Map.drop(~w(backlog_revision labels migrated project_moves occurrences))
      |> Map.put("batches", [[1, "First"]])
      |> Jason.encode!()

    assert %Household{
             backlog_revision: "",
             project_moves: %{},
             occurrences: %{},
             batches: %{1 => %{name: "First", deleted: false}},
             labels: %{"bug" => false}
           } =
             JsonSerializer.deserialize(old, type: Atom.to_string(Household))
  end

  test "a stopped aggregate starts again from its snapshot, in the state it had", ctx do
    before = state(ctx.h)

    assert {:ok, %SnapshotData{source_version: version, data: %Household{} = snapped}} =
             Commanded.EventStore.read_snapshot(Oneiroi.Commanded, "queue-" <> ctx.h)

    assert version > 0
    assert map_size(snapped.tasks) > 0

    :ok = Aggregate.shutdown(Oneiroi.Commanded, Household, "queue-" <> ctx.h)
    assert state(ctx.h) == before

    assert {:error, %{kind: :sunna_queue_invalid}} =
             Service.resume(ctx.h, "stale resume", ctx.andrew, "")

    assert :ok = Service.resume(ctx.h, "current resume", ctx.andrew, before.backlog_revision)

    task_before = task(ctx.h, ctx.a)

    assert {:ok, %SnapshotData{data: %QueueTask{}}} =
             Commanded.EventStore.read_snapshot(Oneiroi.Commanded, "task-#{ctx.h}-#{ctx.a}")

    :ok = Aggregate.shutdown(Oneiroi.Commanded, QueueTask, "task-#{ctx.h}-#{ctx.a}")
    assert task(ctx.h, ctx.a) == task_before

    # And it goes on from there.
    :ok = Service.drop(ctx.h, ctx.a, "not needed", ctx.l)
    assert task(ctx.h, ctx.a).tasks[ctx.a].status == "dropped"
    assert task(ctx.h, ctx.b).tasks[ctx.b].waits_on == []
  end
end

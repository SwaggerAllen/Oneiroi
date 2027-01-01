defmodule Oneiroi.Sunna.QueueRestreamTest do
  @moduledoc """
  The house queue's move to a stream per task (sunna#126), proven on the
  log the one-stream queue wrote (`test/fixtures/sima_qian/queue/`): the
  old stream replayed, then moved, then the projections rebuilt from the
  new streams alone come out row for row as the old stream folded them;
  every task's aggregate, read from its copies, is the one its original
  events fold to; the move is idempotent, a dry run writes nothing, and a
  block the old stream left naming a task folds as written and is a
  person's to reopen (sunna#145).
  """
  # Sync: reads or writes the event store across streams, one log for every test, never rolled back.
  use Oneiroi.DataCase, async: false

  import Ecto.Query, only: [from: 2]
  alias Oneiroi.Sunna.Queue.Projector

  alias Commanded.Aggregates.Aggregate
  alias Commanded.Event.Upcaster
  alias Commanded.Serialization.JsonSerializer
  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.PubSub
  alias Oneiroi.Fixtures
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Events
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Events.Restream
  alias Oneiroi.Sunna.Queue.Household
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Queue.Restream, as: QueueRestream
  alias Oneiroi.Sunna.Queue.Service
  alias Oneiroi.Sunna.Queue.Task, as: QueueTask
  alias Oneiroi.Sunna.Store.Queue, as: S
  @fixture Path.expand("../../fixtures/sima_qian/queue/events.jsonl", __DIR__)
  @tables [S.Project, S.Template, S.Task, S.Activity, S.History, S.Document, S.Batch, S.State]

  setup do
    witness = Fixtures.account!()
    lily = Fixtures.resident!(witness)
    scarlett = Fixtures.resident!(witness)
    h = witness.id
    ids = [{"$household", h}, {"$lily", lily.id}, {"$scarlett", scarlett.id}]

    %{
      h: h,
      ids: ids,
      l: Actor.new(:resident, lily.id),
      s: Actor.new(:resident, scarlett.id)
    }
  end

  # The recorded log appended to the household's stream as the one-stream
  # queue wrote it, and folded by the projections as it was then.
  defp replay_old(ctx) do
    data =
      for line <- @fixture |> File.read!() |> String.split("\n", trim: true),
          Jason.decode!(line)["stream"] == "queue" do
        line =
          Enum.reduce(ctx.ids, line, fn {name, id}, line -> String.replace(line, name, id) end)

        %{"type" => type, "data" => data} = Jason.decode!(line)
        %EventStore.EventData{event_type: "Elixir." <> type, data: data, metadata: %{}}
      end

    :ok = Oneiroi.EventStore.append_to_stream("queue-" <> ctx.h, 0, data)
    await_projection("queue-" <> ctx.h, length(data))
    length(data)
  end

  # The queue's projection has handled a stream through `version`.
  defp await_projection(stream, version) do
    assert :ok =
             Commanded.Subscriptions.wait_for(Oneiroi.Commanded, stream, version,
               consistency: ["sunna_queue"],
               timeout: 10_000
             )
  end

  # Every Sunna read model of the house queue, for this household, as
  # comparable rows.
  defp rows(h) do
    Scope.platform(fn ->
      for t <- @tables, into: %{} do
        rows =
          from(r in t, where: r.household_id == ^h)
          |> Repo.all()
          |> Enum.map(&(&1 |> Map.from_struct() |> Map.drop([:__meta__, :id, :event_number])))
          |> Enum.sort()

        {t, rows}
      end
    end)
  end

  defp read(stream) do
    case Oneiroi.EventStore.read_stream_forward(stream, 0, 10_000) do
      {:ok, events} -> events
      {:error, :stream_not_found} -> []
    end
  end

  defp numbers(ctx), do: for(%{data: %E.TaskOpened{number: n}} <- read("queue-" <> ctx.h), do: n)

  test "unknown task and batch numbers leave the strong projector running", ctx do
    at = ~U[2026-12-19 00:00:00.000000Z]

    events = [
      %E.BatchDeleted{
        actor: Actor.platform(),
        at: at,
        id: ctx.h,
        number: 99,
        note: "gone",
        revision: "one"
      },
      %E.TaskLabelsChanged{
        actor: ctx.l,
        at: at,
        id: ctx.h,
        task: 99,
        add: ["bug"],
        remove: [],
        revision: "two"
      },
      %E.LabelDefined{
        actor: Actor.new(:witness, ctx.h),
        at: at,
        id: ctx.h,
        name: "new",
        meaning: "new work",
        note: "define",
        revision: "three"
      }
    ]

    name = "sunna_queue_unknown_#{System.unique_integer([:positive])}"

    for {event, i} <- Enum.with_index(events, 1) do
      assert :ok =
               Projector.handle(event, %{
                 handler_name: name,
                 event_number: i,
                 stream_id: "queue-" <> ctx.h
               })
    end

    assert [%{what: "label defined"}] = rows(ctx.h)[S.History]
  end

  test "the post-split task fixtures decode and fold through the task stream", ctx do
    events =
      for line <- File.stream!(@fixture),
          %{"stream" => "task-1", "type" => type, "data" => data, "version" => version} <- [
            Jason.decode!(String.replace(line, "$household", ctx.h))
          ] do
        event =
          JsonSerializer.deserialize(Jason.encode!(data),
            type: "Elixir." <> type
          )

        assert event.__struct__.__version__() == version
        event
      end

    assert [%E.MarkChanged{} = mark, %E.OutcomeChanged{} = change] = events
    replay_old(ctx)

    opened =
      Enum.find_value(read("queue-" <> ctx.h), fn
        %{data: %E.TaskOpened{number: 1} = e} -> e
        _ -> nil
      end)

    task = Enum.reduce([opened, mark], %QueueTask{}, &QueueTask.apply(&2, &1))
    assert task.tasks[1].mark.question == "Still needed?"
    task = QueueTask.apply(task, change)
    refute task.tasks[1].mark
    assert task.tasks[1].outcome == "New draft"
  end

  test "replayed, moved and projected again from the new streams alone, row for row", ctx do
    replay_old(ctx)
    before = rows(ctx.h)
    assert length(before[S.Task]) == 10
    # The household's M, its witness's (sunna#179).
    assert [%{work_runs: 2}] = before[S.State]
    assert length(before[S.History]) > 40

    assert Enum.any?(
             before[S.Batch],
             &(&1.number == 3 and &1.deleted["note"] == "Previously listed as finished")
           )

    old = read("queue-" <> ctx.h)

    # A dry run says what it would do and writes nothing.
    assert {:ok, %{marked: false, seeded: false, tasks: planned}} =
             QueueRestream.run(ctx.h, dry_run: true)

    assert length(planned) == 10
    assert Enum.all?(planned, &(&1.stream == :to_copy))
    assert read("task-#{ctx.h}-1") == []
    assert length(read("queue-" <> ctx.h)) == length(old)

    assert {:ok, %{marked: true, seeded: true, tasks: moved}} = QueueRestream.run(ctx.h)
    assert Enum.all?(moved, &(&1.stream == :copied))
    assert Enum.sum(Enum.map(moved, & &1.events)) == 77 - 11
    assert {:ok, _report} = QueueRestream.verify(ctx.h)

    # The old stream is as it was, the mark after it.
    assert Enum.map(read("queue-" <> ctx.h), & &1.data) |> Enum.drop(-1) ==
             Enum.map(old, & &1.data)

    assert %E.QueueRestreamed{tasks: tasks} = List.last(read("queue-" <> ctx.h)).data
    assert tasks == Enum.sort(numbers(ctx))

    # The projections did not fold a copy: nothing moved.
    for n <- numbers(ctx),
        do: await_projection("task-#{ctx.h}-#{n}", length(read("task-#{ctx.h}-#{n}")))

    assert rows(ctx.h) == before

    # Each task's aggregate, read from its copies, is what its original
    # events fold to; the household's, what the old stream folds to.
    for n <- numbers(ctx) do
      # As the log hands them back: upcast (the coder's old spelling, sunna#217).
      originals =
        for %{data: e} <- old,
            e.__struct__ in Household.task_events(),
            task_of(e) == n,
            do: Upcaster.upcast(e, %{})

      expected = Enum.reduce(originals, %QueueTask{}, &QueueTask.apply(&2, &1))

      assert Aggregate.aggregate_state(Oneiroi.Commanded, QueueTask, "task-#{ctx.h}-#{n}") ==
               expected

      assert [%Restream.Copied{} | _] = Enum.map(read("task-#{ctx.h}-#{n}"), & &1.data)
    end

    house = Enum.reduce(old, %Household{}, &Household.apply(&2, Upcaster.upcast(&1.data, %{})))

    assert Aggregate.aggregate_state(Oneiroi.Commanded, Household, "queue-" <> ctx.h) ==
             %{house | restreamed: true}

    # Projected again from the new streams alone, in the order the events
    # were first written: the household's own events, and each task's
    # copies folded as their originals.
    rebuild(ctx)
    assert rows(ctx.h) == before
  end

  defp task_of(%E.TaskOpened{number: n}), do: n
  defp task_of(e), do: e.task

  defp rebuild(ctx) do
    house =
      for r <- read("queue-" <> ctx.h),
          r.data.__struct__ not in Household.task_events(),
          not match?(%E.QueueRestreamed{}, r.data),
          do: {r.stream_version, r.data}

    copies =
      for n <- numbers(ctx),
          r <- read("task-#{ctx.h}-#{n}"),
          do: {r.data.position, Restream.original(r.data)}

    Scope.platform(fn ->
      for t <- Enum.reverse(@tables),
          do: Repo.delete_all(from(r in t, where: r.household_id == ^ctx.h))
    end)

    assert Enum.all?(rows(ctx.h), fn {_table, rows} -> rows == [] end)

    name = "sunna_queue_restream_proof_#{System.unique_integer([:positive])}"

    (house ++ copies)
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.with_index(1)
    |> Enum.each(fn {{_position, event}, i} ->
      assert :ok =
               Projector.handle(event, %{
                 handler_name: name,
                 event_number: i,
                 stream_id: "queue-" <> ctx.h
               })
    end)
  end

  test "moved twice writes nothing more; a block left naming a task folds and is a person's",
       ctx do
    replay_old(ctx)
    {:ok, _report} = QueueRestream.run(ctx.h)
    lengths = Map.new(numbers(ctx), &{&1, length(read("task-#{ctx.h}-#{&1}"))})
    house = length(read("queue-" <> ctx.h))

    assert {:ok, %{tasks: again}} = QueueRestream.run(ctx.h)
    assert Enum.all?(again, &(&1.stream == :kept))
    assert Map.new(numbers(ctx), &{&1, length(read("task-#{ctx.h}-#{&1}"))}) == lengths
    assert length(read("queue-" <> ctx.h)) == house

    # In the log, c.1 waits on b, a block recorded naming a task before
    # sunna#145: it folds as written. None was live at the cutover, so
    # nothing releases it any more: b finished, c.1 stays blocked for a
    # person to reopen.
    [b, c] = [2, 3]
    assert %{status: "blocked", waits_on: ^b} = act(ctx, c, "#{c}.1")

    :ok = Service.finish(ctx.h, b, "#{b}.1", %{}, ctx.l)
    :ok = Service.decide(ctx.h, b, "#{b}.2", %{outcome: "approved", note: "fine"}, ctx.s)

    assert %{view: "blocked"} = act(ctx, c, "#{c}.1")
    :ok = Service.reopen(ctx.h, c, "#{c}.1", "b is done", ctx.l)
    assert %{view: "ready"} = act(ctx, c, "#{c}.1")
  end

  test "the first move on a task after the deploy moves its household first", ctx do
    replay_old(ctx)
    assert {:error, %{marked: false}} = QueueRestream.verify(ctx.h)

    # c.2 is pending; a note from its owner's side: its documents.
    :ok = Service.attach_document(ctx.h, 3, "lily:design/later", nil, ctx.l)

    assert {:ok, %{marked: true, seeded: true}} = QueueRestream.verify(ctx.h)
    assert Enum.any?(Reads.task(ctx.h, 3).history, &(&1.what == "document attached"))

    # A task opened now is numbered on from the log's.
    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{project: "queue", slug: "after", title: "After", outcome: "ok", template: "two-step"},
        ctx.l
      )

    assert n == 11
  end

  test "each history replay reproduces its own fold through the split and leaves the other writer alone",
       ctx do
    alias Oneiroi.Sunna.Commands
    alias Oneiroi.Sunna.Work.Projector, as: WorkProjector

    replay_before_rebuild(ctx)
    :ok = Service.attach_document(ctx.h, 3, "lily:design/later", nil, ctx.l)

    assert {:ok, _} =
             Oneiroi.Sunna.queue_action(
               ctx.h,
               "task_labels",
               %{"task" => 3, "add" => ["bug", "feature"]},
               Actor.new(:witness, ctx.h)
             )

    session = %{
      id: ctx.l.id,
      actor: Actor.new(:job, "sunna_work"),
      at: Clock.now(),
      space: ctx.h,
      task: 3,
      session_key: "test-session"
    }

    assert {:ok, _} =
             Commands.work_dispatch(
               struct!(Commands.OpenWorkSession, Map.put(session, :act, "3.1"))
             )

    assert {:ok, _} =
             Commands.work_dispatch(
               struct!(Commands.ReleaseWorkSession, Map.put(session, :reason, "complete"))
             )

    assert {:ok, _} =
             Commands.work_dispatch(%Commands.ChangeCheckinRun{
               id: ctx.l.id,
               household: ctx.h,
               actor: session.actor,
               at: session.at,
               task: 3,
               act: "3.1",
               action: "claim"
             })

    log = Oneiroi.EventStore.stream_all_forward() |> Enum.to_list()
    opened = log_number(log, "queue-" <> ctx.h, E.TaskOpened, &(&1.number == 3))

    attached =
      log_number(
        log,
        "task-#{ctx.h}-3",
        E.DocumentAttached,
        &(&1.citation == "lily:design/later")
      )

    claim =
      log_number(log, "work-" <> ctx.l.id, Events.CheckinRunChanged, &(&1.action == "claim"))

    receipt = log_number(log, "work-" <> ctx.l.id, Events.WorkSessionOpened, &(&1.task == 3))

    history = from(r in S.History, where: r.household_id == ^ctx.h)

    snapshot = fn ->
      Scope.platform(fn ->
        history |> Repo.all() |> Enum.map(&Map.drop(&1, [:id, :__meta__])) |> Enum.sort()
      end)
    end

    expected = snapshot.()
    count = length(expected)
    assert count > 40
    assert Enum.all?(expected, &(is_integer(&1.event_number) and is_integer(&1.ordinal)))
    assert Enum.any?(expected, &(&1.ordinal > 0))

    # Write the legacy fixture without either field. The only source
    # for the replacement rows is the original log, including task-3.
    Scope.platform(fn ->
      Repo.delete_all(history)

      Repo.insert_all(
        S.History,
        Enum.map(expected, &Map.drop(&1, [:__struct__, :event_number, :ordinal]))
      )
    end)

    assert %{unnumbered: 2, rows: queue} = Projector.replay_history(ctx.h)
    assert queue == length(expected) - 2
    rebuilt = snapshot.()
    assert_row(rebuilt, "opened", opened)
    assert_row(rebuilt, "document attached", attached)
    assert_row(rebuilt, "run claim", claim)
    copies = for %{data: %Restream.Copied{id: h}, event_number: n} <- log, h == ctx.h, do: n
    assert copies != []
    refute Enum.any?(rebuilt, &(&1.event_number in copies))

    assert Enum.sort(for r <- snapshot.(), is_nil(r.event_number), do: r.what) ==
             ["session claimed", "session released"]

    assert %{unnumbered: 0, rows: 2} = WorkProjector.replay_history(ctx.h)
    assert_row(snapshot.(), "session claimed", receipt)
    assert snapshot.() == expected
    assert %{unnumbered: 0} = Projector.replay_history(ctx.h)
    assert %{unnumbered: 0} = WorkProjector.replay_history(ctx.h)
    assert snapshot.() == expected
  end

  test "replay refuses to replace a history with an extra indistinguishable row", ctx do
    replay_before_rebuild(ctx)
    history = from(r in S.History, where: r.household_id == ^ctx.h, order_by: r.id)

    before =
      Scope.platform(fn ->
        [%S.History{} = row | _] = Repo.all(history)

        Repo.insert!(
          %{row | id: nil, event_number: nil, ordinal: nil}
          |> Ecto.put_meta(state: :built)
        )

        Repo.all(history, prefix: "public")
      end)

    assert_raise RuntimeError, ~r/history replay differs/, fn ->
      Projector.replay_history(ctx.h)
    end

    assert Scope.platform(fn -> Repo.all(history, prefix: "public") end) == before
  end

  # The rebuild holds the shared sandbox connection for the whole fold.
  # Let the eventual indexer finish its writes from the old log first.
  defp replay_before_rebuild(ctx) do
    :ok = PubSub.subscribe(:apsu, :handled)
    stream = "queue-" <> ctx.h
    version = replay_old(ctx)
    assert_receive {:oneiroi, _, {"seshat_queue_index", ^stream, ^version}, _}, 10_000
  end

  defp log_number(log, stream, type, matches?) do
    [entry] =
      for %{stream_uuid: ^stream, data: %^type{} = data} = entry <- log,
          matches?.(data),
          do: entry

    refute entry.event_number == entry.stream_version
    entry.event_number
  end

  defp assert_row(rows, what, number) do
    assert Enum.any?(
             rows,
             &(&1.task == 3 and &1.what == what and &1.event_number == number and &1.ordinal == 0)
           )
  end

  defp act(ctx, n, id),
    do: Reads.task(ctx.h, n).layers |> List.flatten() |> Enum.find(&(&1.act_id == id))
end

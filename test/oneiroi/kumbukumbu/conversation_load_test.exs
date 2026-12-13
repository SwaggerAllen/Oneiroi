defmodule Oneiroi.Kumbukumbu.ConversationLoadTest do
  @moduledoc """
  A conversation's cold load is bounded (apsu#68, kumbukumbu#169): a
  long session whose events carry large contexts and messages loads
  from its first event within a heap bound, because no forward read
  decodes more than `APSU_EVENT_READ_BATCH` events at once; the state it
  builds holds refs and keys, never a word of what was said or given;
  and it snapshots, so a restarted aggregate loads from its snapshot.
  """
  # Sync: reads and writes the event store across streams, one log for every test, never rolled back.
  use Oneiroi.DataCase, async: false

  alias Commanded.Aggregates.Aggregate
  alias Commanded.Aggregates.AggregateStateBuilder
  alias Commanded.Serialization.JsonSerializer
  alias Commanded.Snapshotting
  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Conversation
  alias Oneiroi.Kumbukumbu.TraversalLog

  @app Oneiroi.Commanded
  @marker "PAYLOAD-WORDS"
  # Each turn: a context of four injections and a capture of two
  # messages, about 0.5 MB of text between them.
  @turns 80
  @injection 100_000
  @message 50_000
  # A load's heap, binaries it references included. A batch of the
  # store's default thousand would hold every event here at once, about
  # 40 MB of text and its decoding; a capped batch holds 25 events.
  @bound_bytes 32 * 1024 * 1024

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    actor = Actor.new(:resident, resident.id, "fake/model")
    {:ok, key} = Kumbukumbu.main_session(resident.id, witness.id, actor)
    uuid = "conversation-" <> resident.id <> "-" <> key
    {:ok, witness: witness, resident: resident, actor: actor, key: key, uuid: uuid}
  end

  defp text(n, size), do: @marker <> " #{n} " <> :binary.copy(Integer.to_string(rem(n, 10)), size)

  defp turn(ctx, n) do
    ref = "t#{n}"
    at = Clock.now()

    injections =
      for i <- 1..4,
          do: %{label: "part#{i}", tokens: 1, reason: "test", text: text(n * 10 + i, @injection)}

    :ok = Kumbukumbu.record_context(ctx.resident.id, ctx.key, ref, injections, ctx.actor)

    :ok =
      Kumbukumbu.capture(
        ctx.resident.id,
        ctx.key,
        ref,
        at,
        [
          %{
            role: :user,
            content: text(n, @message),
            sent_at: at,
            actor: Actor.new(:witness, ctx.witness.id)
          },
          %{role: :assistant, content: text(-n, @message), sent_at: at, actor: ctx.actor}
        ],
        ctx.actor
      )
  end

  # Folds the stream from its first event, no snapshot, in a process
  # killed past `bound`: answers the state, or `:killed`.
  defp cold_load(uuid, bound) do
    words = div(bound, :erlang.system_info(:wordsize))

    {pid, ref} =
      spawn_monitor(fn ->
        Process.flag(:max_heap_size, %{
          size: words,
          kill: true,
          error_logger: false,
          include_shared_binaries: true
        })

        aggregate = %Aggregate{
          application: @app,
          aggregate_module: Conversation,
          aggregate_uuid: uuid,
          aggregate_state: struct(Conversation),
          snapshotting: Snapshotting.new(@app, uuid, [])
        }

        exit({:loaded, AggregateStateBuilder.populate(aggregate).aggregate_state})
      end)

    receive do
      {:DOWN, ^ref, :process, ^pid, {:loaded, state}} -> state
      {:DOWN, ^ref, :process, ^pid, :killed} -> :killed
    after
      60_000 -> flunk("the load did not finish")
    end
  end

  test "a long conversation loads cold within a heap bound, into a state with no words", ctx do
    for n <- 1..@turns, do: turn(ctx, n)

    live = Aggregate.aggregate_state(@app, Conversation, ctx.uuid)
    assert MapSet.size(live.captured) == @turns

    assert %Conversation{} = loaded = cold_load(ctx.uuid, @bound_bytes)
    assert loaded == live

    # The state is refs and keys: nothing said or given is in it.
    bytes = :erlang.term_to_binary(loaded)
    refute bytes =~ @marker
    assert byte_size(bytes) < 64 * 1024

    # Snapshotted: the restarted aggregate starts from its snapshot, in
    # the state it had.
    assert {:ok, snapshot} = Commanded.EventStore.read_snapshot(@app, ctx.uuid)
    assert snapshot.source_version > 0
    refute JsonSerializer.serialize(snapshot.data) =~ @marker
    :ok = Aggregate.shutdown(@app, Conversation, ctx.uuid)
    assert :ok = turn(ctx, @turns + 1)
    again = Aggregate.aggregate_state(@app, Conversation, ctx.uuid)
    assert MapSet.size(again.captured) == @turns + 1
    assert MapSet.subset?(live.turns, again.turns)
  end

  test "every field of the state, and the traversal log's, round-trips the snapshot's serializer" do
    state = %Conversation{
      id: "r-k",
      session_key: "k",
      kind: "adapter",
      state: :open,
      turns: MapSet.new([{"2026-12-13T10:00:00.000000Z", "ab12"}]),
      started: MapSet.new(["t1", "t2"]),
      failures: %{"t3" => "provider failed"},
      compacted_through: 7,
      claims: %{"t4" => ~U[2026-12-13 10:00:01.123456Z]},
      captured: MapSet.new(["t1"])
    }

    round = fn s ->
      JsonSerializer.deserialize(JsonSerializer.serialize(s), type: Atom.to_string(Conversation))
    end

    assert round.(state) == state
    assert round.(%Conversation{}) == %Conversation{}
    # No ref becomes a JSON key, so none becomes an atom.
    refute JsonSerializer.serialize(state) =~ ~s("t3":)

    # The traversal log's state is its next number alone.
    log = %TraversalLog{next: 42}

    assert JsonSerializer.deserialize(JsonSerializer.serialize(log),
             type: Atom.to_string(TraversalLog)
           ) == log
  end
end

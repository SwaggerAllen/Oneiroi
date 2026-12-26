defmodule Oneiroi.Kumbukumbu.MessageCountTest do
  @moduledoc """
  A session's message count reads its index alone, and a turn's start
  counts the session only where its answer needs the total
  (kumbukumbu#139).
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Turn.Notices
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia.Boots
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.ConversationStore
  alias Oneiroi.Kumbukumbu.ConversationStore.Message
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    {:ok, resident: resident, witness: witness}
  end

  defp put(ctx, key, n) do
    at = Clock.now()

    rows =
      for i <- 1..n do
        %{
          resident_id: ctx.resident.id,
          account_id: ctx.witness.id,
          session_key: key,
          sent_at: DateTime.add(at, i, :second),
          hash: "h#{i}",
          turn_ref: "t#{div(i + 1, 2)}",
          sequence: div(i + 1, 2),
          position: rem(i + 1, 2),
          role: if(rem(i, 2) == 1, do: "user", else: "assistant"),
          content: "m#{i}"
        }
      end

    Scope.resident(ctx.resident.id, fn -> Repo.insert_all(Message, rows) end)
  end

  test "the migration built the count index, valid" do
    %{rows: rows} =
      Repo.query!(
        """
        SELECT c.relname FROM pg_index i JOIN pg_class c ON c.oid = i.indexrelid
        WHERE c.relname = 'kumbukumbu_message_session_count_index' AND i.indisvalid
        """,
        []
      )

    assert rows == [["kumbukumbu_message_session_count_index"]]
  end

  test "the count and the latest read are the session's alone, under her scope and his", ctx do
    put(ctx, "long", 7)
    put(ctx, "other", 3)

    assert Scope.resident(ctx.resident.id, fn -> ConversationStore.message_count("long") end) == 7

    assert Scope.run({:account, ctx.witness.id}, fn -> ConversationStore.message_count("long") end) ==
             7

    assert Scope.resident(ctx.resident.id, fn -> ConversationStore.message_count("absent") end) ==
             0

    {rows, total} = Kumbukumbu.latest(ctx.resident.id, "long", 3)
    assert total == 7
    assert Enum.map(rows, & &1.content) == ~w(m5 m6 m7)

    assert Enum.map(Kumbukumbu.latest_messages(ctx.resident.id, "long", 3), & &1.content) ==
             ~w(m5 m6 m7)

    assert [%{content: "m3"}] = Kumbukumbu.latest_messages(ctx.resident.id, "other", 1)
    assert [] == Kumbukumbu.latest_messages(ctx.resident.id, "absent", 1)
  end

  test "another resident's scope counts none of them", ctx do
    put(ctx, "long", 4)
    stranger = Fixtures.resident!(Fixtures.account!())

    assert Scope.resident(stranger.id, fn -> ConversationStore.message_count("long") end) == 0
    assert [] == Kumbukumbu.latest_messages(stranger.id, "long", 1)
  end

  test "the restart notice reads the last message and tells of a boot after it", ctx do
    # A stream of its own: the event store outlives the test.
    Process.put(Oneiroi.Gaia.Door, "count-test-" <> Kumbukumbu.turn_ref())
    assert [] == Notices.restart_notice(ctx.resident.id, "long")

    put(ctx, "long", 2)
    assert [] == Notices.restart_notice(ctx.resident.id, "long")

    Clock.Fake.advance(60)
    :ok = Boots.record("ddddddd4")

    assert [%{role: :system, content: content}] =
             Notices.restart_notice(ctx.resident.id, "long")

    assert content =~ "Since this conversation last spoke"
    assert content =~ "ddddddd"
  end
end

defmodule Oneiroi.SimaQian.ExportContextMemoryTest do
  @moduledoc """
  The context a night carries (sima-qian#99): the digests the history
  cites are held once each, never on every citing entry.
  """
  # Sync: reads or writes the event store across streams, one log for every test, never rolled back.
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Events.ContextAssembled
  alias Oneiroi.Kumbukumbu.ConversationStore.ContextRecord
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.SimaQian.Backup
  alias Oneiroi.SimaQian.Export

  @turns 50

  setup do
    a = Fixtures.account!()
    r = Fixtures.resident!(a)
    on_exit(fn -> File.rm_rf!(Backup.dir(r.id)) end)
    {:ok, r: r, a: a}
  end

  # sima-qian#99: a turn cites its texts by digest, the same ones turn
  # after turn; each entry held its own list of them for the whole run.
  test "the texts the history cites are held once each, never on every citing entry", %{
    r: r,
    a: a
  } do
    actor = Actor.new(:witness, a.id)
    {:ok, key} = Kumbukumbu.main_session(r.id, a.id, actor)
    digests = for n <- 1..20, do: ContextRecord.hash("section #{n}")

    for part <- Enum.chunk_every(1..@turns, 25) do
      events =
        for n <- part do
          %EventStore.EventData{
            event_type: "Elixir.Oneiroi.Kumbukumbu.Events.ContextAssembled",
            data: %ContextAssembled{
              actor: actor,
              at: Clock.now(),
              id: "#{r.id}-#{key}-#{n}",
              resident_id: r.id,
              session_key: key,
              turn_ref: "t#{n}",
              injections:
                for(
                  d <- digests,
                  do: %{label: "memory", digest: d, cites: [ContextRecord.cite(d)]}
                )
            },
            metadata: %{}
          }
        end

      :ok =
        Oneiroi.EventStore.append_to_stream("conversation-#{r.id}-#{key}", :any_version, events)
    end

    Clock.Fake.advance(120)
    {index, cited} = Export.index(r.id, Clock.now())
    assert Enum.sort(cited) == Enum.sort(digests)

    # The citing entries alone: each one held its own list of the twenty.
    turns = Enum.filter(index, &String.starts_with?(&1.name, "conversation-"))
    assert length(turns) > @turns
    words = div(:erts_debug.size(turns), length(turns))
    assert words < 40, "a citing entry costs #{words} words"

    # Folded before the test ends, so no fold outlives its sandbox and
    # holds the next test's dispatch past its timeout.
    folded = @turns * length(digests)

    assert [[^folded]] =
             eventually(
               fn ->
                 Scope.resident(r.id, fn ->
                   Repo.query!(
                     "SELECT count(*) FROM kumbukumbu_context_injection WHERE resident_id = $1::uuid",
                     [Ecto.UUID.dump!(r.id)]
                   ).rows
                 end)
               end,
               &(&1 == [[folded]])
             )
  end
end

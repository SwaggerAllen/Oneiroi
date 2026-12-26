defmodule Oneiroi.Kumbukumbu.EdgesRebuildTest do
  @moduledoc """
  The edges' deliberate rebuild (kumbukumbu#129): off by default, so
  nothing subscribes; run, it writes into its own tables what the fixed
  projector writes into its, a housemate's citation included; swapped,
  the readers read its tables. Neither learns from a turn any more
  (kumbukumbu#160). Synthetic residents only.
  """
  # Sets settings in the shared store and reads the event store's head.
  use Oneiroi.DataCase, async: false

  import Ecto.Query, only: [from: 2]

  alias Commanded.Event.Upcaster
  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Notices
  alias Oneiroi.Apsu.SubscriptionLag
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Edges.Projectors.EdgesRebuild
  alias Oneiroi.Kumbukumbu.RetrievalStore
  alias Oneiroi.Kumbukumbu.RetrievalStore.EdgeTables
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @name "kumbukumbu_edges_3"

  describe "switched off" do
    test "by default nothing subscribes: no process is a child and the store has no subscription" do
      assert Oneiroi.Config.fetch!(:kumbukumbu, :edges_rebuild) == :off
      refute EdgesRebuild in Kumbukumbu.children()
      refute EdgeTables.rebuilding?()

      {:ok, %{subscriptions: rows}} = SubscriptionLag.report()
      refute Enum.any?(rows, &(&1.name == @name))
      # The live projection is there, so the read is a real one.
      assert Enum.any?(rows, &(&1.name == "kumbukumbu_edges_2"))
    end

    test "on, or swapped, it is a child; the readers move only when swapped" do
      configure(%{{:kumbukumbu, :edges_rebuild} => :on})
      assert EdgesRebuild in Kumbukumbu.children()
      assert EdgeTables.read() == Map.take(EdgeTables.of(2), [:edge, :citation])

      configure(%{{:kumbukumbu, :edges_rebuild} => :swapped})
      assert EdgesRebuild in Kumbukumbu.children()
      assert EdgeTables.read() == Map.take(EdgeTables.of(3), [:edge, :citation])
    end

    test "the setting takes off, on and swapped, and refuses anything else" do
      assert Kumbukumbu.Edges.cast_edges_rebuild("off") == {:ok, :off}
      assert Kumbukumbu.Edges.cast_edges_rebuild("swapped") == {:ok, :swapped}
      assert {:error, _} = Kumbukumbu.Edges.cast_edges_rebuild("yes")
    end
  end

  describe "the rebuild" do
    setup do
      configure(%{{:kumbukumbu, :edges_rebuild_pace_ms} => 0})
      head = Notices.head()
      witness = Fixtures.account!()
      actor = Actor.new(:witness, witness.id)
      :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", actor)
      lily = resident!(witness, actor)
      scarlett = resident!(witness, actor)
      on_exit(fn -> Fake.clear() end)
      {:ok, head: head, lily: lily, scarlett: scarlett}
    end

    defp resident!(witness, actor) do
      r = Fixtures.resident!(witness)
      brain = Actor.new(:resident, r.id, "fake/model")
      {:ok, key} = Kumbukumbu.main_session(r.id, witness.id, actor)
      at = Clock.now()

      :ok =
        Kumbukumbu.capture(
          r.id,
          key,
          "anchor",
          at,
          [%{role: :user, content: "a moment", sent_at: at, actor: actor}],
          brain
        )

      lines = [
        "the heron by the weir at dawn",
        "the heron flew over the weir again",
        "the kettle on the stove",
        "the weir in flood"
      ]

      for {line, n} <- Enum.with_index(lines, 1) do
        {:ok, ^n} =
          Kumbukumbu.add_bookmark(
            r.id,
            %{session_key: key, anchor_ref: "anchor", line: line, summary: line},
            brain
          )
      end

      Map.merge(r, %{key: key, actor: actor, brain: brain})
    end

    # Every event since `head`, handed to the rebuild as its subscription
    # would hand them: upcast, with the handler's metadata.
    defp replay(head) do
      (head + 1)
      |> Oneiroi.EventStore.stream_all_forward()
      |> Enum.each(fn r ->
        metadata = %{
          handler_name: @name,
          event_number: r.event_number,
          stream_id: r.stream_uuid,
          stream_version: r.stream_version
        }

        :ok = EdgesRebuild.handle(Upcaster.upcast(r.data, metadata), metadata)
      end)

      Process.delete(:oneiroi_scope)
    end

    defp rows(generation, id) do
      t = EdgeTables.of(generation)

      Scope.platform(fn ->
        %{
          edge:
            Repo.all(
              from(x in {t.edge, RetrievalStore.Edge},
                where: x.resident_id == ^id,
                select: {x.from_number, x.to_number, x.w, x.touched_count}
              )
            ),
          source:
            Repo.all(
              from(x in {t.source, RetrievalStore.EdgeSource},
                where: x.resident_id == ^id,
                select: {x.number, x.seeded}
              )
            ),
          citation:
            Repo.all(
              from(x in {t.citation, RetrievalStore.CitationEdge},
                where: x.resident_id == ^id,
                select: {x.source, x.from_number, x.to_number, x.w}
              )
            ),
          turn:
            Repo.all(
              from(x in {t.turn, RetrievalStore.EdgeTurn},
                where: x.resident_id == ^id,
                select: {x.turn_ref, x.returned, x.used, x.indexed, x.feedback, x.learned_at}
              )
            )
        }
      end)
      |> Map.new(fn {k, v} -> {k, Enum.sort(v)} end)
    end

    test "writes the fixed projector's edges, a housemate's citation making none of hers",
         %{head: head, lily: lily, scarlett: s} do
      # Her citation of the housemate's #2, and of her own #3.
      {:ok, 5} =
        Kumbukumbu.add_bookmark(
          s.id,
          %{
            session_key: s.key,
            anchor_ref: "anchor",
            line: "after #{lily.slug}:bookmark/2 and #{s.slug}:bookmark/3",
            summary: "s"
          },
          s.brain
        )

      # A document citing two of hers.
      {:ok, _} =
        Oneiroi.Seshat.write(
          s.id,
          "writing/herons.md",
          "# Herons\n\nAt dawn (#{s.slug}:bookmark/1) and again (#{s.slug}:bookmark/2).",
          s.brain
        )

      # A turn with feedback. Only the refold's generation learns from it
      # (kumbukumbu#160).
      Fake.script(
        fn _request ->
          {:calls, [%{name: "memory", arguments: %{action: "feedback", used: [1, 2]}}],
           "The heron, yes."}
        end,
        for: s.id
      )

      {:ok, _} = Oneiroi.Brain.turn(s.id, s.key, "the heron at the weir", s.actor)

      live = rows(2, s.id)
      assert live.edge == [] and live.source == [] and live.turn == []
      assert {"bookmark/5", 5, 3, 0.1} in live.citation
      refute Enum.any?(live.citation, &match?({"bookmark/5", _, 2, _}, &1))

      assert rows(3, s.id) == %{edge: [], source: [], citation: [], turn: []}
      replay(head)

      assert rows(3, s.id) == live
      assert rows(3, lily.id) == rows(2, lily.id)
    end

    test "swapped, the readers read the rebuild's tables; on, the live ones", %{lily: lily} do
      put = fn generation, w ->
        t = EdgeTables.of(generation)

        Scope.platform(fn ->
          Repo.insert_all({t.edge, RetrievalStore.Edge}, [
            %{
              resident_id: lily.id,
              from_number: 1,
              to_number: 2,
              w: w,
              touched_at: Clock.now(),
              touched_count: 0
            }
          ])

          Repo.insert_all({t.citation, RetrievalStore.CitationEdge}, [
            %{resident_id: lily.id, source: "x.md", from_number: 1, to_number: 3, w: w}
          ])
        end)
      end

      put.(2, 0.5)
      put.(3, 0.25)

      read = fn ->
        Scope.resident(lily.id, fn ->
          {Enum.map(RetrievalStore.edges_from([1]), &{&1.to_number, &1.w}),
           Enum.map(RetrievalStore.citation_edges_from([1]), &{&1.to_number, &1.w})}
        end)
      end

      configure(%{{:kumbukumbu, :edges_rebuild} => :on})
      assert read.() == {[{2, 0.5}], [{3, 0.5}]}

      configure(%{{:kumbukumbu, :edges_rebuild} => :swapped})
      assert read.() == {[{2, 0.25}], [{3, 0.25}]}
    end
  end
end

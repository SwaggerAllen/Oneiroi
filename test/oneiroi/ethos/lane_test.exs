defmodule Oneiroi.Ethos.LaneTest do
  @moduledoc "The trigger lane's vector index: refreshed on change alone, read beside the deterministic match, bounded, and silent when the provider fails."
  use Oneiroi.DataCase, async: true

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Config
  alias Oneiroi.Ethos
  alias Oneiroi.Ethos.Store
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba
  alias Oneiroi.Nisaba.Provider.Fake, as: Model
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    brain = Actor.new(:resident, resident.id, "fake/model")
    witness_actor = Actor.new(:witness, witness.id)
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", witness_actor)
    {:ok, key} = Kumbukumbu.main_session(resident.id, witness.id, brain)
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        resident.id,
        key,
        "t1",
        at,
        [%{role: :assistant, content: "The garden again.", sent_at: at, actor: brain}],
        brain
      )

    Model.clear()
    on_exit(fn -> Model.clear(for: resident.id) end)
    {:ok, id: resident.id, brain: brain, witness: witness_actor}
  end

  defp spent(id) do
    id
    |> Nisaba.budgets(:witness)
    |> Enum.find(&(&1.purpose == :embeddings))
    |> Map.fetch!(:spent_nanos)
  end

  test "the lane is refreshed on change alone, read beside the trigger match, bounded, and empty when the provider fails",
       ctx do
    id = ctx.id
    noon = ~U[2026-10-26 12:00:00Z]

    assert {:ok, %{embedded: 0, removed: 0}} = Ethos.refresh_lane(id, ctx.brain)

    # An empty lane answers empty with no model call.
    assert %{count: 0, near: []} =
             Ethos.how_i_act(id, %{
               text: "the garden is dry",
               tags: [],
               at: noon,
               actor: ctx.brain
             })

    assert %{spent_nanos: 0} =
             Enum.find(Nisaba.budgets(id, :witness), &(&1.purpose == :embeddings))

    {:ok, 1} =
      Ethos.define_habit(
        id,
        %{name: "waters the garden", trigger: %{"words" => ["hose"]}, stance: "keep"},
        ctx.witness
      )

    {:ok, 1} =
      Ethos.plant_seed(id, "I might be becoming someone who tends the garden.", ctx.brain)

    {:ok, 2} = Ethos.plant_seed(id, "I might be becoming quieter.", ctx.brain)

    # A read refreshes the lane itself: nearness, not the trigger, finds
    # the habit (no "hose" in the words, but the garden is), and the rows
    # are embedded on the way, so the explicit refresh after has nothing.
    assert %{count: 0, near: []} =
             Ethos.how_i_act(id, %{text: "the garden is dry", tags: [], at: noon})

    assert %{count: 1, numbers: [1], near: [1], near_seeds: [1], text: text} =
             Ethos.how_i_act(id, %{
               text: "the garden is dry",
               tags: [],
               at: noon,
               actor: ctx.brain
             })

    spent = spent(id)
    assert spent > 0
    assert {:ok, %{embedded: 0, removed: 0}} = Ethos.refresh_lane(id, ctx.brain)
    assert spent(id) == spent

    assert text =~ "#1 waters the garden (keep) (near this, by the lane)"
    assert text =~ "Near this: #1 I might be becoming someone who tends the garden."
    refute text =~ "quieter"

    # The trigger's own match is not marked as the lane's, and a word nothing shares finds nothing.
    assert %{count: 1, near: [], text: text} =
             Ethos.how_i_act(id, %{text: "the hose leaks", tags: [], at: noon, actor: ctx.brain})

    refute text =~ "near this, by the lane"

    assert %{count: 0, near_seeds: []} =
             Ethos.how_i_act(id, %{text: "hello", tags: [], at: noon, actor: ctx.brain})

    # A changed habit re-embeds its row alone; a wilted seed leaves the lane.
    :ok =
      Ethos.change_habit(
        id,
        1,
        %{name: "waters the roses", trigger: %{"words" => ["hose"]}, stance: "keep"},
        ctx.brain
      )

    assert {:ok, %{embedded: 1, removed: 0}} = Ethos.refresh_lane(id, ctx.brain)
    :ok = Ethos.wilt_seed(id, 2, ctx.brain)
    assert {:ok, %{embedded: 0, removed: 1}} = Ethos.refresh_lane(id, ctx.brain)

    # The provider failing leaves the deterministic match standing, and raises nothing.
    Model.embed_fail(:transport)

    assert %{count: 1, numbers: [1], near: []} =
             Ethos.how_i_act(id, %{text: "the hose leaks", tags: [], at: noon, actor: ctx.brain})

    :ok =
      Ethos.change_habit(
        id,
        1,
        %{name: "waters the tulips", trigger: %{"words" => ["hose"]}, stance: "keep"},
        ctx.brain
      )

    assert {:error, _} = Ethos.refresh_lane(id, ctx.brain)

    # A model answering another width fails the refresh rather than the table.
    Model.embed_width(3)

    assert {:error, %{kind: :ethos_embedding_mismatched, site: :ethos_lane_vector_width} = e} =
             Ethos.refresh_lane(id, ctx.brain)

    assert e.details == [width: 1536]
    Model.clear()
    assert {:ok, %{embedded: 1, removed: 0}} = Ethos.refresh_lane(id, ctx.brain)
  end

  # The lane's text and hash as ethos#16 defines them, the definition the
  # refresh compared in memory until ethos#33.
  defp text("habit", %{name: name, trigger: trigger}),
    do: Enum.join([name | Enum.flat_map(~w(words tags times), &Map.get(trigger, &1, []))], " ")

  defp hash(text), do: :sha256 |> :crypto.hash(text) |> Base.encode16(case: :lower)

  test "the refresh's comparison in the statement embeds the text and hash the lane is defined by",
       ctx do
    id = ctx.id
    at = Clock.now()

    habits = [
      %{number: 1, name: "Über café", trigger: %{"words" => ["naïve", "日本"], "tags" => ["x"]}},
      %{number: 2, name: "counts", trigger: %{"words" => [3, 1.5, true], "times" => ["night"]}},
      %{number: 3, name: "gaps", trigger: %{"words" => ["a", nil, "b"], "other" => ["c"]}},
      %{number: 4, name: "bare", trigger: %{}},
      %{number: 5, name: "", trigger: %{"tags" => ["", "t"], "times" => ["morning", "evening"]}}
    ]

    seeds = [
      %{number: 1, text: "I might be becoming 🌱 again", state: "open"},
      %{number: 2, text: "closed", state: "wilted"}
    ]

    Scope.resident(id, fn ->
      Repo.insert_all(
        Store.Habit,
        Enum.map(habits, &Map.merge(&1, %{resident_id: id, stance: "keep", defined_at: at}))
      )

      Repo.insert_all(
        Store.Seed,
        Enum.map(seeds, &Map.merge(&1, %{resident_id: id, planted_at: at}))
      )
    end)

    assert {:ok, %{embedded: 6, removed: 0}} = Ethos.refresh_lane(id, ctx.brain)

    expected =
      Enum.map(habits, &{"habit", &1.number, text("habit", &1)}) ++
        [{"seed", 1, "I might be becoming 🌱 again"}]

    rows = Scope.resident(id, fn -> Store.vectors() end)
    assert Enum.map(rows, &{&1.kind, &1.number, &1.text}) == expected
    assert Enum.map(rows, & &1.hash) == Enum.map(expected, &hash(elem(&1, 2)))
    assert {"habit", 3, "gaps a  b"} in expected

    # Nothing changed, nothing read for it; a changed text re-embeds its
    # row, a gone habit and a closed seed leave the lane.
    assert {:ok, %{embedded: 0, removed: 0}} = Ethos.refresh_lane(id, ctx.brain)

    assert Scope.resident(id, fn ->
             Store.lane_changes(Config.fetch!(:ethos, :embedding_model))
           end) == {[], []}

    Scope.resident(id, fn ->
      Repo.update_all(from(h in Store.Habit, where: h.number == 2), set: [name: "recounts"])
      Repo.delete_all(from(h in Store.Habit, where: h.number == 4))
      Repo.update_all(from(s in Store.Seed, where: s.number == 1), set: [state: "wilted"])
    end)

    assert {:ok, %{embedded: 1, removed: 2}} = Ethos.refresh_lane(id, ctx.brain)

    assert Enum.map(Scope.resident(id, fn -> Store.vectors() end), &{&1.kind, &1.number}) ==
             [{"habit", 1}, {"habit", 2}, {"habit", 3}, {"habit", 5}]

    # Another model re-embeds every row.
    configure(%{{:ethos, :embedding_model} => "fake/other-embedding"})
    assert {:ok, %{embedded: 4, removed: 0}} = Ethos.refresh_lane(id, ctx.brain)
  end
end

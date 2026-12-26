defmodule Oneiroi.Brain.TurnRecallBoundedTest do
  @moduledoc """
  A turn's recall costs the same however many records she has
  (kumbukumbu#242, seshat#196): each guard seeds a size and twice it and
  holds the cost still. On 2026-12-22, on a seed of the longest history,
  a coder's turn start ran 3,048 statements, about 2,500 of them one read
  for each record she had, and wrote a considered fact for every one.
  """
  # Sync: the probe counts the node's statements from this process, and
  # the turn folds on the test's connection.
  use Oneiroi.DataCase, async: false

  import Ecto.Query, only: [from: 2]
  import Oneiroi.StatementBudget

  alias Oneiroi.{Actor, Fixtures, Kumbukumbu, Repo, Scope, Seshat, SimaQian}
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Eunomia.Store.Position
  alias Oneiroi.Kumbukumbu.ConversationStore
  alias Oneiroi.Kumbukumbu.Memory.Memories
  alias Oneiroi.Kumbukumbu.MemoryStore.{Bookmark, HouseLetter}
  alias Oneiroi.Kumbukumbu.Retrieval.CommonRecall
  alias Oneiroi.Kumbukumbu.RetrievalStore.RetrievalUse
  alias Oneiroi.Nisaba.Provider.Fake, as: Model
  alias Oneiroi.Seshat.Library.NounBook
  alias Oneiroi.Seshat.Library.Nouns
  alias Oneiroi.Seshat.Store.JournalEntry

  @common [%{"kind" => "common_room"}]

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    id = resident.id
    actor = Actor.new(:witness, witness.id)
    brain = Actor.new(:resident, id)
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", actor)
    {:ok, main} = Kumbukumbu.main_session(id, witness.id, actor)
    {:ok, dir} = SimaQian.repository_dir(id)
    on_exit(fn -> File.rm_rf!(dir) end)
    Model.clear()
    on_exit(fn -> Model.clear(for: id) end)
    Model.reply("I hear you.", for: id)
    {:ok, %{turn_ref: ref}} = Oneiroi.Brain.turn(id, main, "hello from the garden", actor)

    {:ok, key} =
      Kumbukumbu.open_adapter(id, "coder-claude", [witness.id], brain,
        runtime: "claude-code",
        label: "lily-code"
      )

    {:ok, id: id, brain: brain, key: key, main: main, ref: ref}
  end

  # Journal rows, letters and positions from \`from\` to \`to\`, each from
  # the one captured turn, every one admissible to her own context.
  defp records(c, from, to) do
    at = Clock.now()

    Scope.resident(c.id, fn ->
      Repo.insert_all(
        JournalEntry,
        for n <- from..to do
          %{
            resident_id: c.id,
            day: "2020-02-01",
            number: n,
            kind: "note",
            at: at,
            text: "a note about the orchard #{n}",
            turn_ref: c.ref,
            labels: @common
          }
        end
      )

      Repo.insert_all(
        HouseLetter,
        for n <- from..to do
          %{
            resident_id: c.id,
            number: n,
            from_name: "Lily",
            from_session: c.main,
            to_name: "Sunna",
            text: "a letter about the orchard #{n}",
            turn_ref: c.ref,
            labels: @common,
            sent_at: at,
            by_kind: "resident"
          }
        end
      )

      Repo.insert_all(
        Position,
        for n <- from..to do
          %{
            resident_id: c.id,
            number: n,
            statement: "a position on orchards #{n}",
            session_key: c.main,
            turn_ref: c.ref,
            taken_at: at
          }
        end
      )
    end)
  end

  defp turn(c, text),
    do: Oneiroi.Brain.adapter_turn(c.id, c.key, text, c.brain, runtime: "claude-code")

  defp measured(c) do
    {{:ok, turn}, count} = count_statements(fn -> turn(c, "the heron by the water") end)
    {turn, count}
  end

  defp considered(c, turn_ref) do
    Scope.resident(c.id, fn ->
      Repo.one(
        from(u in RetrievalUse,
          where: u.resident_id == ^c.id and u.turn_ref == ^turn_ref and u.stage == "considered",
          select: count()
        )
      )
    end)
  end

  test "a turn start makes the same statements and considers the same records at twice her records",
       c do
    records(c, 1, 40)
    {:ok, _} = turn(c, "the first, which embeds what it finds")
    {first, small} = measured(c)

    records(c, 41, 80)
    {:ok, _} = turn(c, "the first at the larger size")
    {second, large} = measured(c)

    assert small == large,
           "a turn start ran #{small} statements at 40 records of each kind and #{large} at 80"

    assert considered(c, first.turn_ref) == considered(c, second.turn_ref)
  end

  test "the records a turn names are answered a kind a statement, however many there are", c do
    records(c, 1, 120)

    targets = fn n ->
      for k <- 1..n,
          t <- ["journal/2020-02-01/#{k}", "letter/#{k}", "position/#{k}"],
          do: t
    end

    {small, few} = count_statements(fn -> CommonRecall.metadata_many(c.id, targets.(20)) end)
    {large, many} = count_statements(fn -> CommonRecall.metadata_many(c.id, targets.(120)) end)

    assert few == many, "#{few} statements for 60 targets, #{many} for 360"
    assert map_size(small) == 60 and map_size(large) == 360

    # Each answers as its own read did.
    assert %{labels: [_ | _], revision: _} = large["journal/2020-02-01/120"]
    assert %{labels: [_ | _]} = large["letter/120"]
    assert %{labels: [_ | _]} = large["position/120"]
    assert large["journal/2020-02-01/999"] == nil
  end

  test "a turn's labels come back one row a turn, not one a message", c do
    rows = Scope.resident(c.id, fn -> ConversationStore.recall_labels([c.ref]) end)
    assert length(rows) == 1
    assert %{} = CommonRecall.labels(c.id, [c.ref, c.ref, nil])
  end

  test "the timeline reads what it can show, never every weighed bookmark", c do
    old = DateTime.add(Clock.now(), -400 * 86_400, :second)

    weigh = fn from, to ->
      Scope.resident(c.id, fn ->
        Repo.insert_all(
          Bookmark,
          for n <- from..to do
            %{
              resident_id: c.id,
              number: n,
              session_key: c.main,
              anchor_ref: c.ref,
              anchor_at: DateTime.add(old, n, :second),
              line: "a weighed moment #{n}",
              importance: 3,
              pinned_at: if(rem(n, 25) == 0, do: old),
              created_at: old,
              added_by_kind: "resident"
            }
          end
        )
      end)
    end

    since = DateTime.add(Clock.now(), -30 * 86_400, :second)
    weigh.(1, 100)
    small = Kumbukumbu.timeline_bookmarks(c.id, since, 10)
    weigh.(101, 200)
    large = Kumbukumbu.timeline_bookmarks(c.id, since, 10)

    # The ten latest weighed and every pin: 4 pins, then 8.
    assert length(small) == 14
    assert length(large) == 18
    assert Enum.map(large, & &1.at) == Enum.sort(Enum.map(large, & &1.at), DateTime)
    assert Enum.take(large, -10) |> Enum.reject(& &1.pinned) |> length() == 9
  end

  test "the report faces are read once for every paragraph of the turn", c do
    vectors = for n <- 1..3, do: Enum.map(1..1536, &(&1 * n / 1536))

    {matches, statements} =
      statements(fn ->
        Memories.face_matches_many(
          c.id,
          nil,
          vectors ++ [nil],
          nil,
          nil,
          nil
        )
      end)

    assert length(matches) == 4
    assert Enum.count(statements, &(&1 =~ "seshat_memory_filing")) <= 1
  end

  test "a noun write rewrites only the side files it changes", c do
    for n <- 1..4 do
      assert {:ok, _} =
               Nouns.write(
                 c.id,
                 %{
                   "op" => "create",
                   "text" => "Marta #{n}",
                   "kind" => "person",
                   "source" => "transcript/#{c.main}/#{c.ref}"
                 },
                 c.brain
               )
    end

    {:ok, files} = SimaQian.Repos.list({:resident, c.id}, "nouns")
    sides = for %{path: p} <- files, p != "nouns/history.json", do: p
    assert length(sides) == 4

    # Each noun's file was written once, by its own create, never again
    # by the creates after it.
    for path <- sides do
      {:ok, commits} = SimaQian.Repos.log({:resident, c.id}, path, 10)
      assert length(commits) == 1, "#{path} written #{length(commits)} times"
    end

    {:ok, history} = SimaQian.Repos.log({:resident, c.id}, "nouns/history.json", 10)
    assert length(history) == 4
    assert {docs, _} = NounBook.read(c.id, :resident, :outside)
    assert length(docs) == 4
  end
end

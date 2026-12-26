defmodule Oneiroi.Kumbukumbu.SceneFactsTest do
  # A scene's labels and restating check, derived (kumbukumbu#240,
  # seshat#195, apsu#79): folded with the scene and with every label
  # change, equal to the turn's own reads, and read at a cost that does
  # not grow with her history.
  use Oneiroi.DataCase, async: true
  use Oban.Testing, repo: Oneiroi.Repo
  use ExUnitProperties

  import Ecto.Query, only: [from: 2]
  import ExUnit.CaptureLog
  import Oneiroi.StatementBudget

  alias Commanded.Event.FailureContext
  alias Oneiroi.{Actor, Derived, Fixtures, Kumbukumbu, Repo, Scope, Seshat, SimaQian}
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.DerivedSeedWorker
  alias Oneiroi.Derived.{Cache, Head}
  alias Oneiroi.Kumbukumbu.Domains.SceneFacts
  alias Oneiroi.Kumbukumbu.Events
  alias Oneiroi.Kumbukumbu.MemoryStore.SceneFact
  alias Oneiroi.Kumbukumbu.Retrieval.CommonRecall
  alias Oneiroi.Seshat.Store.Scene
  alias Oneiroi.Seshat.Store.SceneDay

  @day "2020-02-01"

  setup do
    resident()
  end

  defp resident do
    a = Fixtures.account!()
    w = Actor.new(:witness, a.id)
    r = Fixtures.resident!(a)
    me = Actor.new(:resident, r.id, "fake/model")
    :ok = Oneiroi.Gaia.store_key(a.id, "sk-or-test", w)
    {:ok, key} = Kumbukumbu.main_session(r.id, a.id, w)
    {:ok, dir} = SimaQian.repository_dir(r.id)
    on_exit(fn -> File.rm_rf!(dir) end)
    %{id: r.id, account: a.id, key: key, witness: w, me: me}
  end

  defp capture(c, ref, words, key \\ nil) do
    at = Clock.now()
    message = %{role: :user, content: words, sent_at: at, actor: c.witness}
    :ok = Kumbukumbu.capture(c.id, key || c.key, ref, at, [message], c.me)
  end

  defp write_scene(c, from, to, summary, extra \\ %{}) do
    args =
      Map.merge(
        %{
          "day" => @day,
          "title" => "A scene",
          "from_turn" => from,
          "to_turn" => to,
          "from_time" => "08:00",
          "to_time" => "08:40",
          "summary" => summary,
          "register" => "his"
        },
        extra
      )

    {:ok, %{number: n}} = Seshat.scene_write(c.id, args, c.me)
    "#{@day}/#{n}"
  end

  defp facts(c),
    do: Scope.resident(c.id, fn -> Repo.all(from(f in SceneFact, order_by: f.owner)) end)

  defp fact(c, owner), do: Enum.find(facts(c), &(&1.owner == owner))

  defp head(c),
    do:
      Scope.resident(c.id, fn ->
        Repo.get_by(Head, model: SceneFacts.name(), resident_id: c.id)
      end)

  defp scenes(c),
    do: Seshat.scenes(c.id, "1970-01-01", "2100-01-01") |> Enum.flat_map(& &1.scenes)

  # What the turn computed before the model: its batched reads over the
  # rows it holds.
  defp earlier(c) do
    rows = scenes(c)
    ranges = Enum.map(rows, &SceneFacts.range(c.id, &1))
    SceneFacts.compute_ranges(c.id, ranges)
  end

  test "a written scene's facts commit with it and equal the turn's own reads", c do
    capture(c, "t1", "orchard apples at dusk")
    capture(c, "t2", "the bells rang at midnight")
    owner = write_scene(c, "t1", "t2", "Orchard apples, at dusk.")
    other = write_scene(c, "t1", "t2", "a stranger arrived", %{"people" => ["Ana"]})

    assert %SceneFact{restated: true, session_key: key, labels: [_ | _]} = fact(c, owner)
    assert key == c.key
    # Annotated: never a restatement, whatever its words.
    assert %SceneFact{restated: false} = fact(c, other)

    labels = CommonRecall.scene_labels(c.id, [%{from_turn: "t1", to_turn: "t2"}])
    assert fact(c, owner).labels == Enum.sort(labels[{"t1", "t2"}])
    assert Derived.verify_page(SceneFacts, c.id, nil, 100) == {:ok, :done}
    assert SceneFacts.for_scenes(c.id, scenes(c)) == earlier(c)
  end

  test "a range resolves when its end turn is captured, in the capture's commit", c do
    capture(c, "s1", "a river in spring")
    owner = write_scene(c, "s1", "s2", "the river, later")
    assert %SceneFact{labels: [], session_key: nil} = fact(c, owner)

    capture(c, "s2", "the river, later, in summer")
    assert %SceneFact{labels: [_ | _], session_key: key, restated: true} = fact(c, owner)
    assert key == c.key
  end

  test "a domain tag folded in the same commit: the next read never shows the old label", c do
    configure(%{{:apsu, :derived_cache_bytes} => 67_108_864})
    Fixtures.declare_domains!(c.id, c.account, ["health"])
    capture(c, "d1", "the garden at noon")
    capture(c, "d2", "the garden at dusk")
    owner = write_scene(c, "d1", "d2", "a garden day")

    # Warm the memory layer at the old labels.
    before = SceneFacts.for_scenes(c.id, scenes(c))
    assert before[owner].labels == [%{"kind" => "common_room"}]
    assert {:ok, _} = {:ok, Cache.entry(SceneFacts.name(), c.id)}

    person = "account:#{c.account}"
    :ok = Kumbukumbu.tag_domain(c.id, c.key, "d1", person, "health", c.witness)

    after_tag = SceneFacts.for_scenes(c.id, scenes(c))
    assert %{"domain" => "health", "person" => person} in after_tag[owner].labels
    refute %{"kind" => "common_room"} in after_tag[owner].labels
    assert after_tag == earlier(c)
  end

  test "an event that moves every label marks her scenes dirty: they read by the earlier path until the reseed",
       c do
    capture(c, "e1", "a quiet morning")
    owner = write_scene(c, "e1", "e1", "quiet morning words")
    Derived.dirty(SceneFacts, c.id)
    assert %Head{dirty_at: %DateTime{}} = head(c)

    me = self()

    fallback = fn keys ->
      send(me, {:fell_back, keys})
      []
    end

    assert Derived.fetch(SceneFacts, c.id, [owner], fallback) == %{}
    assert_received {:fell_back, [^owner]}
    assert_enqueued(worker: DerivedSeedWorker, args: %{"resident_id" => c.id})

    assert :ok =
             perform_job(DerivedSeedWorker, %{
               "model" => inspect(SceneFacts),
               "resident_id" => c.id
             })

    assert %Head{dirty_at: nil, seeded_at: %DateTime{}} = head(c)
    assert %{^owner => _} = Derived.fetch(SceneFacts, c.id, [owner], fallback)
    refute_received {:fell_back, _}
  end

  test "a stale model version recomputes that key alone, and queues the reseed", c do
    capture(c, "v1", "first light")
    capture(c, "v2", "second light")
    a = write_scene(c, "v1", "v1", "first light")
    b = write_scene(c, "v2", "v2", "second light")

    Scope.resident(c.id, fn ->
      Repo.update_all(from(f in SceneFact, where: f.owner == ^a), set: [model_version: 0])
    end)

    me = self()

    values =
      Derived.fetch(SceneFacts, c.id, [a, b], fn keys ->
        send(me, {:fell_back, keys})
        for k <- keys, do: {k, :recomputed}
      end)

    assert_received {:fell_back, [^a]}
    assert values[a] == :recomputed
    assert %{labels: [_ | _]} = values[b]
    assert_enqueued(worker: DerivedSeedWorker, args: %{"resident_id" => c.id})
  end

  test "a warm read costs the same at N scenes and at 2N; held in memory, nothing", c do
    for n <- 1..10, do: capture(c, "n#{n}", "stone river #{n}")

    insert = fn range ->
      at = Clock.now()

      Scope.resident(c.id, fn ->
        Repo.insert(%SceneDay{resident_id: c.id, day: @day}, on_conflict: :nothing)

        for n <- range do
          t = "n#{rem(n, 10) + 1}"

          Repo.insert!(%Scene{
            resident_id: c.id,
            day: @day,
            number: n,
            kind: "scene",
            at: at,
            summary: "a walk by the water #{n}",
            from_turn: t,
            to_turn: t,
            people: []
          })
        end
      end)

      :ok =
        perform_job(DerivedSeedWorker, %{"model" => inspect(SceneFacts), "resident_id" => c.id})
    end

    insert.(1..40)
    rows = scenes(c)
    {small, n_small} = count_statements(fn -> SceneFacts.for_scenes(c.id, rows) end)
    insert.(41..80)
    rows = scenes(c)
    {large, n_large} = count_statements(fn -> SceneFacts.for_scenes(c.id, rows) end)

    assert map_size(small) == 40 and map_size(large) == 80
    assert large == earlier(c)
    # The head and the rows, in one resident-scoped transaction.
    assert n_small == n_large
    {_, listed} = statements(fn -> SceneFacts.for_scenes(c.id, rows) end)
    assert length(listed) == 2

    configure(%{{:apsu, :derived_cache_bytes} => 67_108_864})
    SceneFacts.for_scenes(c.id, rows)
    assert {^large, 0} = count_statements(fn -> SceneFacts.for_scenes(c.id, rows) end)
  end

  test "a parked host event marks her scenes dirty and queues the reseed", c do
    event = %Events.SessionShared{
      id: c.id,
      resident_id: c.id,
      session_key: c.key,
      actor: c.me,
      at: Clock.now(),
      note: "shared"
    }

    context = %FailureContext{context: %{}, metadata: %{event_number: 1, stream_id: "s"}}

    capture_log(fn ->
      assert :skip =
               Oneiroi.Projection.failed(
                 "kumbukumbu_conversations",
                 {:error, :boom},
                 event,
                 context,
                 [SceneFacts]
               )
    end)

    assert %Head{dirty_at: %DateTime{}} = head(c)
    assert_enqueued(worker: DerivedSeedWorker, args: %{"resident_id" => c.id})
  end

  test "every fold of the conversation projection that moves a message's label is a SceneFacts input" do
    path = "lib/oneiroi/kumbukumbu/conversations/projectors/conversations.ex"
    {:ok, ast} = path |> File.read!() |> Code.string_to_quoted()
    {_, privates} = Macro.prewalk(ast, %{}, &collect_defp/2)
    {_, folds} = Macro.prewalk(ast, [], &collect_fold/2)

    moving =
      for {event, body} <- folds, moves_labels?(body, privates, MapSet.new()), do: event

    inputs = MapSet.new(SceneFacts.inputs())
    assert moving != []

    for event <- moving do
      assert event in inputs, "#{inspect(event)} moves a message's label and is not an input"
    end
  end

  @label_columns [:account_id, :sealed, :domain_person, :domain]

  defp collect_defp({:defp, _, [{name, _, _} | _]} = node, acc),
    do: {node, Map.update(acc, name, [node], &[node | &1])}

  defp collect_defp(node, acc), do: {node, acc}

  defp collect_fold({:fold, _, [pattern, _metadata, body]} = node, acc) do
    case event_of(pattern) do
      nil -> {node, acc}
      event -> {node, [{event, body} | acc]}
    end
  end

  defp collect_fold(node, acc), do: {node, acc}

  defp event_of({:=, _, [left, _]}), do: event_of(left)

  defp event_of({:%, _, [{:__aliases__, _, [:Events | rest]}, _]}),
    do: Module.concat([Oneiroi.Kumbukumbu.Events | rest])

  defp event_of({:%, _, [{:__aliases__, _, parts}, _]}), do: Module.concat(parts)
  defp event_of(_), do: nil

  # Whether `body`, or a private function it calls, writes a message's
  # label column: it names `Message` and one of the columns.
  defp moves_labels?(body, privates, seen) do
    {_, found} =
      Macro.prewalk(body, %{message: false, column: false, calls: []}, fn
        {:__aliases__, _, [:Message]} = n, acc ->
          {n, %{acc | message: true}}

        {col, _} = n, acc when col in @label_columns ->
          {n, %{acc | column: true}}

        {name, _, args} = n, acc when is_atom(name) and is_list(args) ->
          {n, %{acc | calls: [name | acc.calls]}}

        n, acc ->
          {n, acc}
      end)

    (found.message and found.column) or
      Enum.any?(found.calls, fn name ->
        name in Map.keys(privates) and name not in seen and
          Enum.any?(privates[name], &moves_labels?(&1, privates, MapSet.put(seen, name)))
      end)
  end

  property "a fold of every event equals a seed from the tables, and refolding changes nothing" do
    check all(
            ops <-
              list_of(
                one_of([
                  tuple({constant(:capture), integer(1..4)}),
                  tuple({constant(:scene), integer(1..4), integer(1..4)}),
                  tuple({constant(:tag), integer(1..4)})
                ]),
                min_length: 1,
                max_length: 8
              ),
            max_runs: 6
          ) do
      c = resident()

      for op <- ops do
        case op do
          {:capture, i} ->
            capture(c, "p#{i}", "words of turn #{i}")

          {:scene, i, j} ->
            write_scene(c, "p#{min(i, j)}", "p#{max(i, j)}", "words of turn #{i}")

          {:tag, i} ->
            Kumbukumbu.tag_domain(c.id, c.key, "p#{i}", "account:#{c.account}", "work", c.witness)
        end
      end

      folded = Map.new(facts(c), &SceneFacts.from_row/1)
      assert Derived.verify_page(SceneFacts, c.id, nil, 100) == {:ok, :done}
      assert map_size(folded) == length(scenes(c))

      # A seed from the middle, then the rest: the same rows.
      :ok =
        perform_job(DerivedSeedWorker, %{"model" => inspect(SceneFacts), "resident_id" => c.id})

      assert Map.new(facts(c), &SceneFacts.from_row/1) == folded
    end
  end
end

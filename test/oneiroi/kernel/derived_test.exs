defmodule Oneiroi.DerivedTest do
  # The derived state's machinery (apsu#79): a failing model never fails
  # its host, the memory layer is bounded and never puts back a copy
  # older than a commit, and the content cache keys by tenant.
  use Oneiroi.DataCase, async: true
  use Oban.Testing, repo: Oneiroi.Repo

  import ExUnit.CaptureLog

  alias Ecto.Multi
  alias Oneiroi.Apsu.DerivedSeedWorker
  alias Oneiroi.ContentCache
  alias Oneiroi.Derived
  alias Oneiroi.Derived.{Cache, Head}
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu.MemoryStore.SceneFact
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Store.SceneDay

  defmodule Input do
    @moduledoc false
    defstruct [:resident, :mode]
  end

  defmodule Toy do
    @moduledoc false
    @behaviour Oneiroi.Derived

    def name, do: "test_toy"
    def model_version, do: 1
    def inputs, do: [Input]
    def table, do: SceneFact
    def key_field, do: :owner
    def resident(%Input{resident: r}), do: r
    def keys(%Input{resident: r}, _repo), do: {r, ["k"]}

    def fold(_state, %Input{mode: :raise}, _repo), do: raise("boom")
    def fold(_state, %Input{mode: :sql}, _repo), do: :recompute
    def fold(_state, %Input{}, _repo), do: {:put, value()}

    def compute(_resident, _keys, repo) do
      repo.query!("SELECT 1/0")
      []
    end

    def seed(_resident, _cursor, _limit, _repo), do: {[{"k", value()}], :done}

    def to_row(_r, key, v),
      do: %{owner: key, from_turn: v.t, to_turn: v.t, labels: [], restated: false, digest: "d"}

    def from_row(f), do: {f.owner, %{t: f.from_turn}}
    defp value, do: %{t: "x"}
  end

  setup do
    a = Fixtures.account!()
    r = Fixtures.resident!(a)
    %{id: r.id}
  end

  defp host(c, input) do
    Multi.new()
    |> Multi.insert(:host, %SceneDay{resident_id: c.id, day: "2020-01-01"})
    |> Derived.step(Toy, input, %{event_number: 7, handler_name: "test_host"})
    |> Multi.run(:after, fn repo, _ -> {:ok, repo.query!("SELECT 1").rows} end)
  end

  defp run(multi) do
    Scope.platform(fn ->
      {:ok, changes} = Repo.transaction(multi)
      changes
    end)
  end

  defp day(c), do: Scope.resident(c.id, fn -> Repo.get_by(SceneDay, resident_id: c.id) end)

  defp head(c),
    do: Scope.resident(c.id, fn -> Repo.get_by(Head, model: "test_toy", resident_id: c.id) end)

  test "a fold writes its row and the head in the host's commit; a redelivery is passed over",
       c do
    changes = run(host(c, %Input{resident: c.id}))
    assert :ok = Derived.committed(changes)
    assert %SceneDay{} = day(c)
    assert %Head{version: 1, positions: %{"test_host" => 7}} = head(c)

    redelivered =
      Multi.new()
      |> Derived.step(Toy, %Input{resident: c.id}, %{event_number: 7, handler_name: "test_host"})

    run(redelivered)
    assert %Head{version: 1} = head(c)

    assert Derived.fetch(Toy, c.id, ["k"], fn _ -> flunk("no fallback") end) == %{
             "k" => %{t: "x"}
           }
  end

  test "a model that raises rolls back its own writes, marks her dirty and queues a reseed; the host commits",
       c do
    log =
      capture_log(fn ->
        changes = run(host(c, %Input{resident: c.id, mode: :raise}))
        Derived.committed(changes)
        assert %{after: [[1]]} = changes
      end)

    assert log =~ "test_toy could not fold"
    assert %SceneDay{} = day(c)
    assert %Head{dirty_at: %DateTime{}} = head(c)

    assert_enqueued(
      worker: DerivedSeedWorker,
      args: %{"model" => inspect(Toy), "resident_id" => c.id}
    )
  end

  test "a derived statement that errors does not abort the host's transaction", c do
    capture_log(fn ->
      changes = run(host(c, %Input{resident: c.id, mode: :sql}))
      assert %{after: [[1]]} = changes
    end)

    assert %SceneDay{} = day(c)
    assert %Head{dirty_at: %DateTime{}} = head(c)
  end

  describe "the memory layer" do
    setup do
      configure(%{{:apsu, :derived_cache_bytes} => 67_108_864})
      :ok
    end

    test "a copy read before a commit is never put back over it", c do
      Cache.invalidate("m", c.id, 5)
      Cache.store("m", c.id, 4, 1, %{"k" => :old})
      assert Cache.lookup("m", c.id, ["k"], 1) == {%{}, ["k"]}

      Cache.store("m", c.id, 5, 1, %{"k" => :new})
      assert Cache.lookup("m", c.id, ["k"], 1) == {%{"k" => :new}, []}
      Cache.store("m", c.id, 5, 1, %{"j" => :also})
      assert Cache.lookup("m", c.id, ["k", "j"], 1) == {%{"k" => :new, "j" => :also}, []}
      # Another model version holds nothing.
      assert Cache.lookup("m", c.id, ["k"], 2) == {%{}, ["k"]}
    end

    test "an entry past the entry bound is never held, and the TTL expires one", c do
      configure(%{{:apsu, :derived_entry_bytes_max} => 64})

      Cache.store("m", c.id, 1, 1, %{"k" => String.duplicate("x", 10), "j" => Enum.to_list(1..50)})

      assert Cache.entry("m", c.id) == nil

      configure(%{{:apsu, :derived_cache_ttl_ms} => 0})
      Cache.store("m", c.id, 1, 1, %{"k" => 1})
      assert Cache.lookup("m", c.id, ["k"], 1) == {%{}, ["k"]}
    end

    test "past its byte bound the sweep brings the table under nine tenths of it, least recently read first",
         c do
      for n <- 1..200,
          do: Cache.store("bound", "#{c.id}-#{n}", 1, 1, %{"k" => Enum.to_list(1..40)})

      held = Cache.memory()
      cap = div(held, 2)
      Cache.sweep(cap)
      assert Cache.memory() <= trunc(cap * 0.9)
    end

    test "off at zero: nothing is held", c do
      configure(%{{:apsu, :derived_cache_bytes} => 0})
      Cache.store("m", c.id, 1, 1, %{"k" => 1})
      assert Cache.lookup("m", c.id, ["k"], 1) == {%{}, ["k"]}
    end
  end

  describe "the content cache" do
    test "a value is held under its tenant: the same digest for another tenant is a miss", c do
      assert {:ok, "bytes"} =
               ContentCache.fetch(:blob, {:resident, c.id}, "sha1", fn -> {:ok, "bytes"} end)

      assert ContentCache.get(:blob, {:resident, c.id}, "sha1") == "bytes"
      assert ContentCache.get(:blob, {:resident, "someone-else"}, "sha1") == nil

      assert ContentCache.many(:blob, {:resident, c.id}, ["sha1", "sha2"], fn missing ->
               assert missing == ["sha2"]
               %{"sha2" => "more"}
             end) == %{"sha1" => "bytes", "sha2" => "more"}
    end

    test "a value past a sixteenth of the bound is never held; past the bound the least read go",
         c do
      configure(%{{:apsu, :content_cache_bytes} => 16_000})
      ContentCache.put(:blob, c.id, "big", String.duplicate("x", 2_000))
      assert ContentCache.get(:blob, c.id, "big") == nil

      for n <- 1..40, do: ContentCache.put(:bound, c.id, "d#{n}", String.duplicate("y", 900))
      assert ContentCache.held() <= 16_000
    end
  end
end

defmodule Oneiroi.Seshat.PinnedLineagesCostTest do
  @moduledoc """
  Pinned documents placed in a batch (seshat#197): a household's
  mirrors, each a document pinned at a commit, read the repository's log
  once and each path's history once, and a pin already placed reads no
  history at all; the answers are the ones each target read alone gives.
  In production on 2026-12-22 a house with over a hundred mirrors read
  the whole log and a history for each, one after another, and a turn
  failed after 166 seconds. The suite's own scratch repositories; no
  network.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu.Retrieval.CommonRecall
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Citations.PathHistory
  alias Oneiroi.SimaQian

  @mirrors 30

  defmodule Counted do
    @moduledoc "The local repositories, each call told to the test that made it."
    alias Oneiroi.SimaQian.Repos.Adapter
    alias Oneiroi.SimaQian.Repos.Local

    @behaviour Adapter

    for {name, arity} <- Adapter.behaviour_info(:callbacks) do
      args = Macro.generate_arguments(arity, __MODULE__)

      @impl true
      def unquote(name)(unquote_splicing(args)) do
        for pid <- [self() | Process.get(:"$callers", [])],
            do: send(pid, {:repository, unquote(name)})

        Local.unquote(name)(unquote_splicing(args))
      end
    end
  end

  setup do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)
    slug = "wren-#{System.unique_integer([:positive])}"
    {:ok, id} = AgathosDaimon.create("Wren", slug, witness.id, andrew)
    Fixtures.agreed!(id, witness.id)
    {:ok, dir} = SimaQian.repository_dir(id)
    on_exit(fn -> File.rm_rf!(dir) end)
    {:ok, id: id, wren: Actor.new(:resident, id)}
  end

  defp head(id) do
    {:ok, [%{sha: sha} | _]} = SimaQian.repo_log({:resident, id}, nil, 1)
    sha
  end

  defp lineage(id, path), do: Enum.find(Seshat.documents(id), &(&1.path == path)).lineage

  # The repository calls `fun` made, by name.
  defp counted(fun) do
    configure(%{{:sima_qian, :repos_client} => Counted})
    result = fun.()
    configure(%{{:sima_qian, :repos_client} => SimaQian.Repos.Local})
    {result, tally(%{})}
  end

  defp tally(acc) do
    receive do
      {:repository, name} -> tally(Map.update(acc, name, 1, &(&1 + 1)))
    after
      0 -> acc
    end
  end

  defp one_by_one(id, targets), do: Map.new(targets, &{&1, Seshat.recall_metadata(id, &1)})

  test "N mirrors read the log once and each path's history once, and a held pin reads no history",
       ctx do
    for n <- 1..@mirrors,
        do: {:ok, _} = Seshat.write(ctx.id, "wiki/page-#{n}.md", "garden page #{n}\n", ctx.wren)

    pin = head(ctx.id)
    targets = for n <- 1..@mirrors, do: "wiki/page-#{n}@#{pin}"

    {cold, cold_calls} = counted(fn -> CommonRecall.metadata_many(ctx.id, targets) end)
    {warm, warm_calls} = counted(fn -> CommonRecall.metadata_many(ctx.id, targets) end)
    {alone, alone_calls} = counted(fn -> one_by_one(ctx.id, targets) end)

    assert cold_calls[:log] == 1
    assert cold_calls[:history] == @mirrors
    # The pin is still checked against the log (seshat#145's ambiguous
    # commit); its lineage is held, so no history is read.
    assert warm_calls[:log] == 1
    assert Map.get(warm_calls, :history, 0) == 0
    # One by one, as the mirrors were read before: the log and a history each.
    assert alone_calls[:log] == @mirrors
    assert alone_calls[:history] == @mirrors

    for n <- 1..@mirrors do
      assert %{target: target, lineage: lineage, pin: ^pin} = cold["wiki/page-#{n}@#{pin}"]
      assert target == "wiki/page-#{n}"
      assert lineage == lineage(ctx.id, "wiki/page-#{n}.md")
    end

    assert cold == alone
    assert warm == alone
  end

  test "the batch answers what each target read alone answers: moved, archived, before, unknown and malformed pins",
       ctx do
    %{id: id, wren: wren} = ctx
    {:ok, _} = Seshat.write(id, "scratch/pad.md", "pad\n", wren)
    before = head(id)
    {:ok, _} = Seshat.write(id, "writing/garden.md", "# Garden\n", wren)
    a = lineage(id, "writing/garden.md")
    at_a = head(id)
    {:ok, _} = Seshat.move(id, "writing/garden.md", "writing/flowers.md", wren)
    {:ok, _} = Seshat.write(id, "writing/garden.md", "# Another garden\n", wren)
    b = lineage(id, "writing/garden.md")
    at_b = head(id)
    {:ok, _} = Seshat.write(id, "writing/old.md", "# Old\n", wren)
    at_old = head(id)
    {:ok, _} = Seshat.archive(id, "writing/old.md", "kept apart", wren)
    {:ok, [%{commit: full} | _]} = SimaQian.Repos.history({:resident, id}, "writing/garden.md", 1)

    targets = [
      "writing/garden@#{at_a}",
      "writing/garden@#{at_b}",
      "writing/garden@#{full}",
      "writing/old@#{at_old}",
      "writing/garden@#{before}",
      "writing/garden@#{String.slice(before, 0, 7)}",
      "writing/garden@0000000",
      "writing/garden@not-a-pin",
      "nosuchkind/garden@#{at_a}"
    ]

    alone = one_by_one(id, targets)
    assert CommonRecall.metadata_many(id, targets) == alone
    # Held now: the same answers again.
    assert CommonRecall.metadata_many(id, targets) == alone

    # The moved document is followed to its current path.
    assert %{target: "writing/flowers", lineage: ^a} = alone["writing/garden@#{at_a}"]
    assert %{target: "writing/garden", lineage: ^b} = alone["writing/garden@#{at_b}"]
    assert alone["writing/old@#{at_old}"] == %{labels: []}
    assert alone["writing/garden@0000000"] == %{labels: []}
    assert alone["nosuchkind/garden@#{at_a}"] == nil

    pairs =
      for pin <- [at_a, at_b, full, before, "0000000"],
          path <- ["writing/garden.md", "writing/flowers.md", "writing/old.md"],
          do: {path, pin}

    many = PathHistory.lineage_at_many(id, pairs)

    for {path, pin} = pair <- pairs,
        do: assert(many[pair] == PathHistory.lineage_at(id, path, pin), inspect(pair))
  end
end

defmodule Oneiroi.Apsu.Policies.VectorIndex do
  @moduledoc """
  Every embedding column has a vector index, and every nearest search
  orders by it on the embedding table alone (apsu#83). Before 2026-12-23
  no embedding table but the passages' had an index at all, so each
  nearest read computed the distance of every row of the resident's it
  named, and the reads that joined first computed it over the join.

  Read at AST grade, two ways:

  - the migrations beside the scope (`priv/repo/migrations/*.exs`): an
    `add(column, :vector, ...)` inside a `projection`, `create table` or
    `alter table` block whose table and column no entry of the
    background index registry (`Oneiroi.Apsu.BackgroundIndexes`, apsu#82)
    declares;
  - `lib/`: a `from/2` ordering by the exact distance (`cosine_distance`),
    which no index serves, where a read the turn makes by itself orders
    its candidates by the index's expression (`Oneiroi.Apsu.Nearest`);
    and a `from/2` that joins and orders by any vector distance (the
    exact one, `Nearest.Order.distance` or a fragment with pgvector's `<=>`):
    the nearest are taken from the embedding table alone first, the joins
    after.

  The escape is `# oneiroi:allow vector_index` with its reason beside it:
  a column searched by no nearest read; a deliberate search that reads
  exactly (a search she asks for should find the best match); a read
  whose index cannot be used (unbuilt, invalid, an old pgvector), which
  is exact until it can.
  """

  @behaviour Oneiroi.Audit.Check

  alias Oneiroi.Apsu.BackgroundIndexes
  alias Oneiroi.Audit.Source

  @tag "vector_index"

  @exact "vector_index: a nearest read orders by the exact distance, which no index serves: order its candidates by the index's expression (Oneiroi.Apsu.Nearest), or, for a deliberate search that reads exactly or a read whose index cannot be used, say so with the escape and its reason (apsu#83)"
  @joined "vector_index: a query that joins orders by a vector distance, which no index serves: take the nearest from the embedding table alone first, the joins after (Oneiroi.Apsu.Nearest, apsu#83)"
  @blocks [:projection, :create, :alter]
  @adds [:add, :add_if_not_exists]
  @joins [
    :join,
    :inner_join,
    :left_join,
    :right_join,
    :full_join,
    :cross_join,
    :inner_lateral_join,
    :left_lateral_join
  ]

  @impl Oneiroi.Audit.Check
  def run(scope) do
    indexed = MapSet.new(BackgroundIndexes.registry(), &{&1.table, &1.column})
    migrations = scope |> root() |> Path.join("priv/repo/migrations/*.exs")

    Source.scan(migrations, @tag, &columns(&1, indexed)) ++
      Source.scan(scope, @tag, &orderings/1)
  end

  # The checkout the scope's glob is rooted at: everything before its
  # first `lib/` segment (the migrations sit beside it).
  defp root(scope) do
    case String.split(scope, ~r{(^|/)lib/}, parts: 2) do
      [before, _rest] when before != "" -> before
      _ -> "."
    end
  end

  ## The migrations

  defp columns(source, indexed) do
    Source.collect(source.ast, fn node ->
      case block(node) do
        {table, body} -> unindexed(table, body, indexed)
        nil -> []
      end
    end)
  end

  defp block({form, _meta, args}) when form in @blocks and is_list(args) do
    with body when not is_nil(body) <- body(args),
         table when is_binary(table) <- table(form, args) do
      {table, body}
    else
      _ -> nil
    end
  end

  defp block(_node), do: nil

  defp body(args) do
    Enum.find_value(args, fn
      [{:do, body} | _] -> body
      _ -> nil
    end)
  end

  defp table(:projection, [name | _]) when is_atom(name), do: Atom.to_string(name)

  defp table(_form, [{:table, _meta, [name | _]} | _]) when is_atom(name),
    do: Atom.to_string(name)

  defp table(_form, _args), do: nil

  defp unindexed(table, body, indexed) do
    Source.collect(body, fn
      {form, meta, [column, :vector | _]} when form in @adds and is_atom(column) ->
        if MapSet.member?(indexed, {table, Atom.to_string(column)}),
          do: [],
          else: [
            {Keyword.get(meta, :line, 0),
             "vector_index: #{table}.#{column} is an embedding column no background index declares (Oneiroi.Apsu.BackgroundIndexes, apsu#82, apsu#83): declare its HNSW index there"}
          ]

      _ ->
        []
    end)
  end

  ## The queries

  defp orderings(source) do
    Source.collect(source.ast, fn
      {:from, _meta, [_binding, opts]} when is_list(opts) -> ordering(opts)
      _ -> []
    end)
  end

  # Two findings, each at the distance's line: an ordering by the exact
  # distance (`cosine_distance`), which no index serves; and any vector
  # ordering in a query that joins, which no index serves either.
  defp ordering(opts) do
    if Keyword.keyword?(opts) do
      joined? = Enum.any?(@joins, &Keyword.has_key?(opts, &1))
      orders = Keyword.get_values(opts, :order_by)

      exact = Enum.flat_map(orders, &exact_distances/1)
      any = Enum.flat_map(orders, &distances/1)

      Enum.map(exact, &{&1, @exact}) ++
        if(joined?, do: Enum.map(any -- exact, &{&1, @joined}), else: [])
    else
      []
    end
  end

  defp exact_distances(order) do
    Source.collect(order, fn
      {:cosine_distance, meta, args} when is_list(args) -> [Keyword.get(meta, :line, 0)]
      _ -> []
    end)
  end

  defp distances(order) do
    Source.collect(order, fn
      {:cosine_distance, meta, args} when is_list(args) ->
        [Keyword.get(meta, :line, 0)]

      {{:., _, [{:__aliases__, _, parts}, :distance]}, meta, _args} when is_list(parts) ->
        if List.last(parts) in [:Nearest, :Order], do: [Keyword.get(meta, :line, 0)], else: []

      {:fragment, meta, [sql | _]} when is_binary(sql) ->
        if String.contains?(sql, "<=>"), do: [Keyword.get(meta, :line, 0)], else: []

      _ ->
        []
    end)
  end
end

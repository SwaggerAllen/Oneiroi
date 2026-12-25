defmodule Oneiroi.Brain.Queue.Pulls.Diff do
  @moduledoc """
  A unified diff of two texts, built here for a file GitHub sends no
  patch for (brain#181): lines compared by `List.myers_difference/2`,
  hunks of `@@ -a,b +c,d @@` with three lines of context, as GitHub's
  own patches are written (no `---`/`+++` header). A last line without
  a newline is its own line, marked as git marks it, so a newline added
  or taken away at the end is a change.

  The comparison costs about the lines between the common head and tail
  times the lines that change, so that product is bounded
  (`@most_work`, about a second at its worst), `changes` being the count
  of changed lines GitHub gives, which no shortest edit exceeds; past it
  the answer is `:too_large`, never a slow turn.
  """

  @context 3
  @most_work 16_000_000

  @doc "The bound on the lines compared times the lines changed."
  @spec most_work() :: pos_integer()
  def most_work, do: @most_work

  @doc """
  The unified diff from `old` to `new`, with the lines it adds and
  deletes: `{:ok, patch, {additions, deletions}}`, the patch empty when
  the two are the same. `changes` is the count of changed lines GitHub
  gives for the file, which bounds the comparison's cost.
  """
  @spec unified(String.t(), String.t(), non_neg_integer()) ::
          {:ok, String.t(), {non_neg_integer(), non_neg_integer()}} | :too_large
  def unified(old, new, changes) do
    a = lines(old)
    b = lines(new)
    {head, a_rest, b_rest} = common_head(a, b, [])
    {tail, a_mid, b_mid} = common_tail(a_rest, b_rest)

    with {:ok, middle} <- middle(a_mid, b_mid, max(changes, 1)) do
      ops =
        Enum.map(head, &{:eq, &1}) ++
          Enum.flat_map(middle, fn {op, ls} -> Enum.map(ls, &{op, &1}) end) ++
          Enum.map(tail, &{:eq, &1})

      {:ok, render(ops), {count(ops, :ins), count(ops, :del)}}
    end
  end

  # A text's lines; the last, when no newline ends it, marked so that it
  # differs from the same words with one.
  defp lines(""), do: []

  defp lines(text) do
    parts = String.split(text, "\n")

    case List.last(parts) do
      "" -> Enum.drop(parts, -1)
      last -> Enum.drop(parts, -1) ++ [{:no_eol, last}]
    end
  end

  defp common_head([x | a], [x | b], acc), do: common_head(a, b, [x | acc])
  defp common_head(a, b, acc), do: {Enum.reverse(acc), a, b}

  defp common_tail(a, b) do
    {tail, ra, rb} = common_head(Enum.reverse(a), Enum.reverse(b), [])
    {Enum.reverse(tail), Enum.reverse(ra), Enum.reverse(rb)}
  end

  defp middle([], [], _changes), do: {:ok, []}
  defp middle([], b, _changes), do: {:ok, [ins: b]}
  defp middle(a, [], _changes), do: {:ok, [del: a]}

  defp middle(a, b, changes) do
    if (length(a) + length(b)) * changes > @most_work,
      do: :too_large,
      else: {:ok, List.myers_difference(a, b)}
  end

  defp count(ops, op), do: Enum.count(ops, &(elem(&1, 0) == op))

  # Each op with the old and new line numbers before it, then the hunks:
  # runs of changes no more than twice the context apart, each with its
  # context around it.
  defp render(ops) do
    {numbered, _} =
      Enum.map_reduce(ops, {0, 0}, fn {op, _line} = o, {old, new} ->
        next =
          case op do
            :eq -> {old + 1, new + 1}
            :del -> {old + 1, new}
            :ins -> {old, new + 1}
          end

        {{o, old, new}, next}
      end)

    all = List.to_tuple(numbered)
    last = tuple_size(all) - 1

    numbered
    |> Enum.with_index()
    |> Enum.reject(fn {{{op, _}, _, _}, _i} -> op == :eq end)
    |> Enum.map(&elem(&1, 1))
    |> groups()
    |> Enum.map_join("\n", fn {first, final} ->
      hunk(all, max(first - @context, 0), min(final + @context, last))
    end)
  end

  defp groups([]), do: []

  defp groups([i | rest]) do
    {done, {first, final}} =
      Enum.reduce(rest, {[], {i, i}}, fn j, {done, {first, final}} ->
        if j - final - 1 <= 2 * @context,
          do: {done, {first, j}},
          else: {[{first, final} | done], {j, j}}
      end)

    Enum.reverse([{first, final} | done])
  end

  defp hunk(all, from, to) do
    rows = for i <- from..to, do: elem(all, i)
    {_, old_before, new_before} = hd(rows)
    old_count = Enum.count(rows, fn {{op, _}, _, _} -> op != :ins end)
    new_count = Enum.count(rows, fn {{op, _}, _, _} -> op != :del end)

    "@@ -#{range(old_before, old_count)} +#{range(new_before, new_count)} @@\n" <>
      Enum.map_join(rows, "\n", fn {{op, line}, _, _} -> mark(op) <> text(line) end)
  end

  # Unified diff's ranges: the first line and the count, the count left
  # out when it is one, and an empty range named by the line before it.
  defp range(before, 0), do: "#{before},0"
  defp range(before, 1), do: "#{before + 1}"
  defp range(before, n), do: "#{before + 1},#{n}"

  defp mark(:eq), do: " "
  defp mark(:del), do: "-"
  defp mark(:ins), do: "+"

  defp text({:no_eol, line}), do: line <> "\n\\ No newline at end of file"
  defp text(line), do: line
end

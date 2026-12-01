defmodule Oneiroi.Brain.Page do
  @moduledoc """
  The read contract every paging tool keeps (brain#135; the residents'
  ask, relayed by the witness 2026-11-30): a page opens with one header
  in one shape, and a page that stops short of the end ends with the
  exact call that reads on; an offset that does not read is refused by
  name, never answered with something else.

  The header, one line:

      [household_read · path: threads/x · at: <commit> · from: 0 · next_from: 4000 · total: 48211 characters]

  `at` is there only for a tool that reads at a commit, and
  `next_from` is `end` on the last page. The cut line:

      (Not the end: 44211 characters remain. The next page: household_read with path: "threads/x", at: "<commit>", from: 4000.)

  A tool whose `from` already means something else (a day) pages by
  another argument, named as `key` (brain#138): `bookmark_list` by
  `before`, `transcript_search` by `page`; the header names it in
  place of `from` (`before: 90 · next_before: 60`) and the next call
  carries it. Where the total is not counted, the header leaves it out
  and the cut line says more remain; where what remains is not the
  total less the next offset (a cursor), the page says so as `remain`.
  """

  @type t :: %{
          required(:tool) => String.t(),
          required(:from) => non_neg_integer() | nil,
          required(:next) => non_neg_integer() | nil,
          required(:total) => non_neg_integer() | nil,
          required(:call) => [{String.t(), term()}],
          optional(:key) => String.t(),
          optional(:remain) => non_neg_integer(),
          optional(:path) => String.t() | nil,
          optional(:at) => String.t() | nil,
          optional(:extra) => [{String.t(), String.t()}],
          optional(:unit) => String.t()
        }

  @doc """
  The page's header: the tool, the path (when it has one), the commit it
  read at (when it reads at one), any extra fields, from, the exact
  next_from or `end`, and the total.
  """
  @spec header(t()) :: String.t()
  def header(page) do
    key = key(page)

    fields =
      [{"path", page[:path]}, {"at", page[:at]}] ++
        Map.get(page, :extra, []) ++
        [
          {key, page.from},
          {"next_" <> key, page.next || "end"},
          {"total", page.total && "#{page.total} #{unit(page)}"}
        ]

    shown = for {k, v} <- fields, v not in [nil, ""], do: "#{k}: #{v}"
    "[" <> Enum.join([page.tool | shown], " · ") <> "]"
  end

  @doc """
  The words after a page that stops short of the end: how much remains
  and the whole call that reads the next page; nothing on the last.
  """
  @spec cut(t()) :: String.t()
  def cut(%{next: nil}), do: ""

  def cut(page),
    do: "\n\n(Not the end: #{remain(page)} remain. The next page: #{next_call(page)}.)"

  @doc "The call that reads the next page, every argument it needs spelled."
  @spec next_call(t()) :: String.t()
  def next_call(%{tool: tool, call: args, next: next} = page) do
    args = args ++ [{key(page), next}]
    "#{tool} with " <> Enum.map_join(args, ", ", fn {k, v} -> "#{k}: #{value(v)}" end)
  end

  @doc """
  An offset past the end, refused by name: the offset, what it was into,
  and the total, so the right one is plain.
  """
  @spec past_end(integer(), String.t(), non_neg_integer(), String.t()) :: String.t()
  def past_end(from, what, total, unit \\ "characters"),
    do:
      "Not done: from #{from} is past the end of #{what}: it has #{total} #{unit}, so from runs from 0 to #{max(total - 1, 0)}."

  @doc "Whether `from` is past the end of `total` (from 0 always reads, even an empty text)."
  @spec past_end?(non_neg_integer(), non_neg_integer()) :: boolean()
  def past_end?(from, total), do: from > 0 and from >= total

  @doc "An offset that is not one, refused by name: what was given and what from is."
  @spec bad_from(term(), String.t()) :: String.t()
  def bad_from(given, unit \\ "characters"),
    do:
      "Not done: from #{inspect(given)} is not an offset: from counts #{unit} from 0, a whole number, as a page's next_from says."

  @doc "Where a slice of `size` from `from` of `total` leaves the next page: its start, or nil at the end."
  @spec next_from(non_neg_integer(), non_neg_integer(), non_neg_integer()) ::
          non_neg_integer() | nil
  def next_from(from, size, total), do: if(from + size < total, do: from + size)

  defp unit(page), do: Map.get(page, :unit, "characters")

  defp key(page), do: Map.get(page, :key, "from")

  defp remain(%{remain: n} = page), do: "#{n} #{unit(page)}"
  defp remain(%{total: nil} = page), do: "more #{unit(page)}"
  defp remain(%{total: total, next: next} = page), do: "#{total - next} #{unit(page)}"

  defp value(v) when is_binary(v), do: inspect(v)
  defp value(v) when is_list(v), do: "[" <> Enum.map_join(v, ", ", &value/1) <> "]"
  defp value(v) when is_map(v), do: Jason.encode!(v)
  defp value(v), do: to_string(v)
end

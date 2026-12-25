defmodule Oneiroi.Brain.Toolkit.Page do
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

  alias Oneiroi.Brain.Toolkit.Action
  alias Oneiroi.Brain.Toolkit.Delivery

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
    "[" <> Enum.join([display_tool(page.tool) | shown], " · ") <> "]"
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
    {tool, args} = page_call(tool, args ++ [{key(page), next}])
    "#{tool} with " <> Enum.map_join(args, ", ", fn {k, v} -> "#{k}: #{value(v)}" end)
  end

  defp display_tool(key) do
    case Action.handler(key) do
      nil -> key
      action -> action.family <> " " <> action.action
    end
  end

  defp page_call(key, args) do
    case Action.handler(key) do
      nil ->
        {key, args}

      action ->
        args =
          Enum.map(args, fn {name, value} ->
            {if(name == "action", do: "operation", else: name), value}
          end)

        {action.family, [{"action", action.action} | args]}
    end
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

  @room 2_000

  @doc """
  A pager's page size, so that the page, its header and its cut line
  fit the bound on one answer (`BRAIN_TOOL_RESULT_CHARS`, brain#139):
  its own size, or less where that bound is tighter, keeping room for
  the header and the cut line.
  """
  @spec size(pos_integer()) :: pos_integer()
  def size(own),
    do: min(own, max(Oneiroi.Config.fetch!(:brain, :tool_result_chars) - @room, 1_000))

  @doc """
  A tool's whole answer read a page at a time (brain#139), for a read
  that has no `from` of its own: within the bound it is the answer
  itself; past it, the page from `from` (0 when none was asked) with
  the header and, short of the end, the exact call that reads on, the
  same call with `from`. The page is sized so header, words and cut line
  together keep to `bound`.
  """
  @spec answer(
          String.t(),
          [{String.t(), term()}],
          String.t(),
          non_neg_integer() | nil,
          pos_integer()
        ) ::
          String.t()
  def answer(tool, call, text, from, bound),
    do: answer_window(tool, call, text, from, bound).text

  @doc "The rendered answer and the source character interval it delivered."
  def answer_window(tool, call, text, from, bound) do
    total = String.length(Delivery.text(text))
    start = from || 0

    cond do
      is_nil(from) and total <= bound ->
        %{text: text, start: 0, length: total}

      past_end?(start, total) ->
        %{
          text: past_end(start, "this answer of #{tool}", total),
          start: start,
          length: 0,
          past_end: true
        }

      true ->
        page = %{tool: tool, from: start, next: nil, total: total, call: call}

        room =
          bound - String.length(header(%{page | next: total})) -
            String.length(cut(%{page | next: start})) - 1 - String.length(to_string(total))

        size = max(room, 1)
        page = %{page | next: next_from(start, size, total)}

        body = slice(text, start, size)

        %{
          text: framed(page, body),
          start: start,
          length: String.length(Delivery.text(body))
        }
    end
  end

  defp slice(%Delivery{} = text, start, size), do: Delivery.slice(text, start, size)
  defp slice(text, start, size), do: String.slice(text, start, size)

  defp framed(page, %Delivery{} = body), do: Delivery.join([header(page), "\n", body, cut(page)])
  defp framed(page, body), do: header(page) <> "\n" <> body <> cut(page)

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

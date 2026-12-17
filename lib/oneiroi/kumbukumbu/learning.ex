defmodule Oneiroi.Kumbukumbu.Learning do
  @moduledoc """
  What one turn teaches its learned connections (kumbukumbu#158 to
  #160), pure: from the turn's returns with their origins and recorded
  paths, its feedback's reading, what it used and its citable identity,
  the steps each connection takes, in the decision's order, and what
  they do to a weight.

  A connection is named by its two ends in citation form without the
  slug, `<from>><to>`: `bookmark/1>bookmark/2` is a learned edge
  between bookmarks, `bookmark/1>transcript/<key>/<ref>` and its reverse
  are a used record's two turn connections.

  The steps of one connection, always in this order (kumbukumbu#160):

  - `tick`: it lay on the recorded return path of something returned
    this turn (with no feedback call, of something her outputs cite),
    once however many paths cross it; `w · r`.
  - `bonus`: walked, and something used was reached through it; B.
  - `co-use`: both its ends are bookmarks used this turn, walked or not,
    created if none exists; D.
  - `turn`: it is one of a used bookmark's two turn connections, created
    at A.
  - `charge`: walked, a list was given, nothing used and something
    returned and unused was reached through it; E. Never under the flag
    or with no call.

  A walked connection is judged by everything reached through it:
  everything returned at its to-end or beyond it on a recorded path
  that crosses it, judged once over every such path this turn.
  Citation hops are on a path and never ticked; a path missing (a
  reached return with no recorded path) ticks nothing.
  """

  alias Oneiroi.Kumbukumbu.Edges

  @type step :: String.t()
  @type turn :: %{
          returned: %{String.t() => String.t()},
          paths: %{String.t() => [[map()]]},
          indexed: boolean(),
          reading: String.t() | nil,
          used: [String.t()],
          text: [String.t()],
          identity: String.t() | nil
        }
  @type numbers :: %{a: float(), b: float(), d: float(), e: float(), r: float()}

  @order ~w(tick bonus co-use turn charge)

  @doc "Each connection's steps this turn, in order: `%{key => [step]}`; a connection with none is absent."
  @spec steps(turn()) :: %{String.t() => [step()]}
  def steps(t) do
    used = MapSet.new(t.used)

    walked(t)
    |> Enum.map(fn {key, reached} -> {key, ["tick" | outcome(reached, used, t)]} end)
    |> Map.new()
    |> add(co_use(t.used), "co-use")
    |> add(turn_connections(t.used, t.identity), "turn")
    |> Map.new(fn {key, steps} ->
      {key, Enum.sort_by(steps, &Enum.find_index(@order, fn s -> s == &1 end))}
    end)
  end

  # The walked learned connections, each with what was reached through
  # it. Nothing is walked before the retrieval record has arrived; with
  # the reading a list or the flag, the paths of everything returned;
  # with no call, only the paths that reached what her outputs cite.
  defp walked(%{indexed: false}), do: %{}

  defp walked(t) do
    considered =
      case t.reading do
        nil -> t.text
        _given -> Map.keys(t.returned)
      end

    for target <- Enum.uniq(considered),
        Map.get(t.returned, target) == "reached",
        path <- Map.get(t.paths, target, []),
        {hop, i} <- Enum.with_index(path),
        key = edge(hop),
        key != nil,
        reduce: %{} do
      acc ->
        beyond =
          path
          |> Enum.drop(i)
          |> Enum.map(&hop_to/1)
          |> Enum.filter(&(&1 == target or Map.has_key?(t.returned, &1)))

        Map.update(acc, key, MapSet.new(beyond), &MapSet.union(&1, MapSet.new(beyond)))
    end
  end

  defp outcome(reached, used, t) do
    cond do
      Enum.any?(reached, &MapSet.member?(used, &1)) -> ["bonus"]
      t.reading == "list" and Enum.any?(reached, &Map.has_key?(t.returned, &1)) -> ["charge"]
      true -> []
    end
  end

  defp co_use(used) do
    bookmarks = Enum.filter(used, &String.starts_with?(&1, "bookmark/"))
    for u <- bookmarks, v <- bookmarks, u != v, uniq: true, do: key(u, v)
  end

  defp turn_connections(_used, nil), do: []

  defp turn_connections(used, turn) do
    for u <- used, String.starts_with?(u, "bookmark/"), k <- [key(u, turn), key(turn, u)], do: k
  end

  defp add(map, keys, step),
    do:
      Enum.reduce(keys, map, fn k, acc -> Map.update(acc, k, [step], &Enum.uniq([step | &1])) end)

  @doc "A connection's name, its two ends in citation form without the slug."
  @spec key(String.t(), String.t()) :: String.t()
  def key(from, to), do: from <> ">" <> to

  @doc "A connection's two ends: `{from, to}`."
  @spec ends(String.t()) :: {String.t(), String.t()}
  def ends(key) do
    [from, to] = String.split(key, ">", parts: 2)
    {from, to}
  end

  # A recorded hop's stored learned connection, nil for a citation:
  # followed backwards, a learned connection is stored from its to-end.
  defp edge(%{"type" => "memory", "label" => "learned (in)"} = hop),
    do: key(hop["to"], hop["from"])

  defp edge(%{"type" => "memory"} = hop), do: key(hop["from"], hop["to"])
  defp edge(_citation), do: nil

  defp hop_to(hop), do: hop["to"]

  @doc """
  A weight taken through its steps: the weight after, and each step's
  `{step, before, after}`. `nil` is no connection: only co-use and a
  turn connection create one; a tick, bonus or charge on a connection
  that no longer exists does nothing.
  """
  @spec run(float() | nil, [step()], numbers()) ::
          {float() | nil, [{step(), float() | nil, float() | nil}]}
  def run(w, steps, n) do
    Enum.reduce(steps, {w, []}, fn step, {w, trail} ->
      case apply_step(step, w, n) do
        ^w -> {w, trail}
        after_ -> {after_, trail ++ [{step, w, after_}]}
      end
    end)
  end

  defp apply_step("co-use", w, n), do: Edges.bump(w || 0.0, n.d)
  defp apply_step("turn", nil, n), do: n.a
  defp apply_step("turn", w, _n), do: w
  defp apply_step(_step, nil, _n), do: nil
  defp apply_step("tick", w, n), do: w * n.r
  defp apply_step("bonus", w, n), do: Edges.bump(w, n.b)
  defp apply_step("charge", w, n), do: Edges.bump(w, -n.e)
end

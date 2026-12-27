defmodule Oneiroi.Brain.Tools.Verbs.Rules do
  @moduledoc """
  The hand-kept list of rules handlers keep in their own code
  (brain/tools#7, brain/tools#8): no spec constraint states them, so each
  is written into the verb definition, on the field it concerns, and each
  carries a refused call that shows it and a valid one, which the round
  trip runs against the old handler.

  The list lives in `priv/brain/verb_code_rules.json`: made by reading
  every handler's refusals, the files read named in its `handlers_read`.
  A rule nobody put there is not caught: the author's as-built review
  reads the list again (sunna#155).
  """

  @source Path.expand("../../../../../priv/brain/verb_code_rules.json", __DIR__)
  @external_resource @source
  @list @source |> File.read!() |> Jason.decode!()

  @rules Enum.map(@list["rules"], fn r ->
           %{
             key: r["key"],
             rule: r["rule"],
             source: r["source"],
             words: r["words"],
             call: r["call"],
             valid: r["valid"],
             state?: String.starts_with?(r["rule"], "STATE:")
           }
         end)

  @doc "Every hand-kept rule: its handler key, rule, source line, a refused call and a valid one (noun arguments)."
  def all, do: Enum.map(@rules, &expand_calls/1)

  @doc "The handler files read to make the list."
  def handlers_read, do: @list["handlers_read"]

  @doc """
  The rule sentences one verb tool shows, by field: `entries` are the
  tool's compiled mapping entries; a rule goes on each field whose old
  name it names, in the verb's name for it, and a rule naming none goes
  on `target`, else on the first field every entry needs, else on the
  tool's description (`:tool`), so none sits past a description's cut. A rule about the state
  of the world (`STATE:`) is no rule of the call's shape, and shows
  nowhere.
  """
  def lines(entries) do
    entries
    |> placements()
    |> Enum.group_by(& &1.field, & &1.text)
    |> Map.new(fn {f, ls} -> {f, Enum.uniq(ls)} end)
  end

  @doc "Each rule's place in a tool's definition: the rule, the field (or `:tool`) and the sentence."
  def placements(entries) do
    cache =
      {__MODULE__,
       entries |> Enum.map(&{&1.key, &1.tool, &1.at, &1.kind, &1.match}) |> Enum.sort()}

    case :persistent_term.get(cache, nil) do
      nil ->
        placed = place_all(entries)
        :persistent_term.put(cache, placed)
        placed

      placed ->
        placed
    end
  end

  defp place_all(entries) do
    home = home(entries)

    for e <- entries,
        r <- @rules,
        r.key == e.key,
        not r.state?,
        {field, text} <- placed(r, e, home),
        do: %{rule: r, field: field, text: text}
  end

  # Where a rule naming no field goes: target, else the first field every
  # entry needs, else the tool's description.
  defp home(entries) do
    if Enum.any?(entries, &Map.has_key?(&1.verb.params, :target)) do
      "target"
    else
      entries
      |> Enum.map(&MapSet.new(&1.verb.required))
      |> Enum.reduce(&MapSet.intersection/2)
      |> Enum.sort()
      |> case do
        [f | _] -> to_string(f)
        [] -> :tool
      end
    end
  end

  defp placed(r, e, home) do
    named =
      e.old.params
      |> Map.keys()
      |> Enum.filter(&Regex.match?(~r/(?<![\w.])#{Regex.escape(&1)}(?!\w)/, r.rule))

    carriers = Map.take(e.carriers, named)
    text = "For " <> e.selector <> ": " <> respelled(r.rule, carriers)

    fields =
      carriers
      |> Map.values()
      |> Enum.filter(&(&1 in Enum.map(Map.keys(e.verb.params), fn k -> to_string(k) end)))
      |> Enum.uniq()

    case fields do
      [] -> [{home, text}]
      fs -> Enum.map(fs, &{&1, text})
    end
  end

  # The rule in the verb's own names: a renamed field by its new name; a
  # field an address carries named with the field that carries it.
  defp respelled(rule, carriers) do
    Enum.reduce(carriers, rule, fn
      {same, same}, acc ->
        acc

      {old, carrier}, acc ->
        Regex.replace(~r/(?<![\w.])#{Regex.escape(old)}(?!\w)/, acc, fn _ ->
          spelled(old, carrier)
        end)
    end)
  end

  defp spelled(old, carrier) when carrier in ~w(target item into about),
    do: "#{old} (in #{carrier})"

  defp spelled(_old, carrier), do: carrier

  # A long value is kept in the list as {"$repeat": c, "n": n}.
  defp expand_calls(r), do: %{r | call: expand(r.call), valid: expand(r.valid)}

  defp expand(%{"$repeat" => c, "n" => n}), do: String.duplicate(c, n)
  defp expand(%{} = m), do: Map.new(m, fn {k, v} -> {k, expand(v)} end)
  defp expand(l) when is_list(l), do: Enum.map(l, &expand/1)
  defp expand(v), do: v
end

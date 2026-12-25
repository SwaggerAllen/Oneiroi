defmodule Oneiroi.Brain.Tools.Family do
  @moduledoc "Family presentation and the shared action help contract (brain#192)."

  alias Oneiroi.Brain.Toolkit.Action
  alias Oneiroi.Brain.Toolkit.Spec
  alias Oneiroi.Brain.Toolkit.Structure

  @doc "Render the available families and the turn notices from an action snapshot."
  def render(rows, expanded, kind, transport \\ :native) do
    {held, available} = Enum.split_with(rows, &held_family?/1)

    {definitions, folded} =
      Enum.map_reduce(available, [], fn {family, entries}, folded ->
        expanded? = expanded?(expanded, kind, family, entries)
        folded = if expanded?, do: folded, else: [family | folded]
        {definition(family, entries, expanded?, transport), folded}
      end)

    held = held |> Enum.reverse() |> Enum.map(&held_notice/1)
    {definitions, notices(folded, held, kind)}
  end

  defp held_family?({_family, entries}),
    do: Enum.all?(entries, fn {_, _, status} -> is_binary(status) end)

  defp held_notice({family, [{_, _, reason} | _]}), do: family <> " — " <> reason

  defp definition(family, entries, expanded?, transport) do
    %{
      type: "function",
      function: %{
        name: family,
        description: description(family, entries, expanded?),
        parameters: schema(entries, expanded?, transport)
      }
    }
  end

  defp expanded?(:all, _kind, _family, _entries), do: true

  defp expanded?(expanded, kind, family, entries) do
    family in expanded or
      (kind == :oracle and Enum.any?(entries, fn {_, spec, _} -> spec.kind == :read end))
  end

  defp description(family, entries, true), do: family <> " actions:\n" <> list(entries)

  defp description(family, _entries, false),
    do: family <> " tools. Call action: help to list actions."

  defp schema(entries, _expanded?, :mcp), do: merged_schema(entries)
  defp schema(entries, true, :native), do: merged_schema(entries)

  defp schema(_entries, false, :native),
    do: %{type: "object", properties: %{action: %{type: "string"}}, required: [:action]}

  defp merged_schema(entries) do
    schema = action_schema(entries)

    # Clients and providers may build argument fields from root properties alone.
    # Keep the action-specific branches for the complete contract.
    properties =
      schema.oneOf
      |> Enum.flat_map(fn variant -> Map.delete(variant.properties, :action) |> Map.to_list() end)
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Map.new(fn {field, schemas} -> {field, property_union(Enum.uniq(schemas))} end)

    %{schema | properties: Map.merge(schema.properties, properties)}
  end

  defp property_union([one]), do: one

  defp property_union(schemas) do
    case schemas |> Enum.map(&Map.get(&1, :type)) |> Enum.uniq() do
      [type] when is_binary(type) -> %{type: type, anyOf: schemas}
      _ -> %{anyOf: schemas}
    end
  end

  defp action_schema(entries) do
    variants = for {action, spec, _status} <- entries, do: variant(action.action, spec)

    help = %{
      type: "object",
      properties: %{
        action: %{type: "string", const: "help"},
        for_action: %{type: "string", description: "The action to explain, if any."}
      },
      required: [:action]
    }

    %{
      type: "object",
      properties: %{action: %{type: "string"}},
      required: [:action],
      oneOf: [help | variants]
    }
  end

  defp variant(action, spec) do
    params = Spec.definition(spec).function.parameters

    %{
      params
      | properties: Map.put(params.properties, :action, %{type: "string", const: action}),
        required: [:action | params.required]
    }
  end

  defp list(entries), do: Enum.map_join(entries, "\n", &summary/1)

  defp summary({action, spec, status}) do
    "- " <>
      action.action <>
      ": " <> Action.operational_names(spec.description) <> status_words(status)
  end

  defp status_words(:offered), do: ""
  defp status_words(:oracle_write), do: " [Refused in the oracle]"
  defp status_words(:runner_write), do: " [Refused by the runner rule]"
  defp status_words(reason), do: " [Held: " <> reason <> "]"

  @doc "The action descriptions and exact argument details shared with refusal."
  def help(entries, nil), do: list(entries)

  def help(entries, operation) do
    case Enum.find(entries, fn {action, _, _} -> action.action == operation end) do
      nil ->
        Structure.opening() <>
          "\nThere is no action named " <> inspect(operation) <> ".\n" <> list(entries)

      {action, spec, _status} = entry ->
        summary(entry) <> "\n" <> details(action, spec)
    end
  end

  def details(action, spec) do
    action_spec(action, spec) |> Structure.details()
  end

  def action_spec(action, spec) do
    %{spec | name: action.family <> " (action: " <> inspect(action.action) <> ")"}
  end

  defp notices(folded, held, kind) do
    notice =
      if folded == [] do
        []
      else
        [
          "Folded families: " <>
            Enum.join(Enum.reverse(folded), ", ") <>
            ". Call action: help on a family to list its actions."
        ]
      end

    unknown = if kind == :unclassified, do: ["The tool surface kind was not named."], else: []
    Enum.join(unknown ++ notice ++ Enum.reverse(held), "\n")
  end
end

defmodule Oneiroi.Brain.Tools.Family do
  @moduledoc "Family presentation and the shared action help contract (brain#192)."

  alias Oneiroi.Brain.Tools.Action
  alias Oneiroi.Brain.Tools.Spec
  alias Oneiroi.Brain.Tools.Structure

  @doc "Render the available families and the turn notices from an action snapshot."
  def render(rows, expanded, kind) do
    {definitions, folded, held} =
      Enum.reduce(rows, {[], [], []}, fn {family, entries}, {definitions, folded, held} ->
        if Enum.all?(entries, fn {_, _, status} -> is_binary(status) end) do
          {_, _, reason} = hd(entries)
          {definitions, folded, [family <> " — " <> reason | held]}
        else
          expanded? = expanded?(expanded, kind, family, entries)

          definition = %{
            type: "function",
            function: %{
              name: family,
              description: description(family, entries, expanded?),
              parameters: schema(entries, expanded?)
            }
          }

          {[definition | definitions], if(expanded?, do: folded, else: [family | folded]), held}
        end
      end)

    {Enum.reverse(definitions), notices(folded, held, kind)}
  end

  defp expanded?(:all, _kind, _family, _entries), do: true

  defp expanded?(expanded, kind, family, entries) do
    family in expanded or
      (kind == :oracle and Enum.any?(entries, fn {_, spec, _} -> spec.kind == :read end))
  end

  defp description(family, entries, true), do: family <> " actions:\n" <> list(entries)

  defp description(family, _entries, false),
    do: family <> " tools. Call action: help to list actions."

  defp schema(entries, true) do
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

  defp schema(_entries, false),
    do: %{type: "object", properties: %{action: %{type: "string"}}, required: [:action]}

  defp variant(action, spec) do
    params = Spec.definition(wire_spec(spec)).function.parameters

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
      ": " <> Action.operational_names(wire_spec(spec).description) <> status_words(status)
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
    wire = wire_spec(spec)
    %{wire | name: action.family <> " (action: " <> inspect(action.action) <> ")"}
  end

  @doc "The original operation is a separate argument for actions that used that key."
  def wire_spec(%Spec{params: %{action: operation}} = spec) do
    %{
      spec
      | description: Regex.replace(~r/\baction\b/, spec.description, "operation"),
        params: spec.params |> Map.delete(:action) |> Map.put(:operation, operation),
        required:
          Enum.map(spec.required, fn key -> if key == :action, do: :operation, else: key end),
        constraints: Enum.map(spec.constraints, &rename_rule/1),
        coerce: Map.new(spec.coerce, fn {path, how} -> {rename_path(path), how} end)
    }
  end

  def wire_spec(spec), do: spec

  def handler_args(%Spec{params: %{action: _}}, %{"operation" => operation} = args),
    do: args |> Map.delete("operation") |> Map.put("action", operation)

  def handler_args(_spec, args), do: args

  defp rename_rule(rule) do
    Map.new(rule, fn
      {:when, {key, values}} -> {:when, {rename_path(key), values}}
      {key, names} -> {key, Enum.map(names, &rename_path/1)}
    end)
  end

  defp rename_path("action"), do: "operation"
  defp rename_path(path), do: path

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

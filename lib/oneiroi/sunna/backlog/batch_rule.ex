defmodule Oneiroi.Sunna.Backlog.BatchRule do
  @moduledoc "The grammar and predicate of a computed batch (sunna#229, #233)."
  alias Oneiroi.Sunna.Rules

  def name("questionable"), do: {:invalid, "questionable is a state, mark the task instead"}

  def name(value) when is_binary(value) do
    suggestion = value |> String.trim() |> String.downcase() |> String.replace(~r/[ _]+/, "-")

    cond do
      Rules.slug?(value) ->
        :ok

      Rules.slug?(suggestion) ->
        {:invalid, "Invalid label #{inspect(value)}, use #{suggestion}"}

      true ->
        invalid()
    end
  end

  def name(_), do: invalid()

  defp invalid,
    do:
      {:invalid,
       "Label names use 1–64 lowercase letters, digits or hyphens and start with a letter or digit"}

  def parse(text) when is_binary(text) do
    tokens = Regex.scan(~r/!=|[()=!]|[^()=!\s]+/, text) |> List.flatten()

    case group(tokens) do
      {:ok, tree, []} -> {:ok, tree}
      {:ok, _, rest} -> {:invalid, "Unexpected rule text #{Enum.join(rest, " ")}"}
      error -> error
    end
  end

  def parse(_), do: {:invalid, "Supply rule as text"}

  defp group(tokens) do
    with {:ok, term, rest} <- term(tokens), do: more(rest, nil, [term])
  end

  defp more([op | rest], prior, terms) when op in ["AND", "OR"] do
    if prior && prior != op do
      {:invalid, "Add parentheses before #{op} where AND and OR mix"}
    else
      with {:ok, term, tail} <- term(rest), do: more(tail, op, [term | terms])
    end
  end

  defp more(rest, op, terms), do: {:ok, {op, terms}, rest}

  defp term(["(" | rest]) do
    case group(rest) do
      {:ok, tree, [")" | tail]} -> {:ok, tree, tail}
      {:ok, _, _} -> {:invalid, "Close the rule's parentheses"}
      error -> error
    end
  end

  defp term([field, op | rest]) when field in ["label", "project"] and op in ["=", "!="] do
    {words, tail} = Enum.split_while(rest, &(&1 not in ["(", ")", "AND", "OR", "=", "!=", "!"]))
    value = Enum.join(words, " ")
    with :ok <- check_name(field, value), do: {:ok, {field, op, value}, tail}
  end

  # A priority term (sunna/backlog#7): a level 1 to 5, or none.
  defp term(["priority", op, value | tail]) when op in ["=", "!="] do
    case Integer.parse(value) do
      {n, ""} when n in 1..5 -> {:ok, {"priority", op, n}, tail}
      _ when value == "none" -> {:ok, {"priority", op, nil}, tail}
      _ -> {:invalid, "Invalid priority #{value}, use 1 to 5 or none"}
    end
  end

  defp term(["priority", op]) when op in ["=", "!="],
    do: {:invalid, "Invalid priority, use 1 to 5 or none"}

  defp term(tokens),
    do:
      {:invalid, "Expected label, project or priority with = or != at #{Enum.join(tokens, " ")}"}

  defp check_name("label", value), do: name(value)

  defp check_name("project", value),
    do: if(Rules.slug?(value), do: :ok, else: {:invalid, "Invalid project #{value}"})

  def terms({_, children}), do: Enum.flat_map(children, &terms/1)
  def terms(term), do: [term]

  def validate(tree, labels, projects, previous) do
    kept = if previous, do: terms(previous), else: []

    Enum.find_value(terms(tree), :ok, fn
      {"priority", _, _} ->
        nil

      {"project", _, p} ->
        unless p in projects, do: {:invalid, "Unknown project #{p}"}

      {"label", op, l} = term ->
        case labels[l] do
          nil -> {:invalid, "Unknown label #{l}"}
          %{"retired" => true} -> retired(term, kept, op, l)
          _ -> nil
        end
    end)
  end

  defp retired(term, kept, op, l),
    do: unless(term in kept, do: {:invalid, "label #{op} #{l} is retired"})

  def matches?({"OR", terms}, task), do: Enum.any?(terms, &matches?(&1, task))
  def matches?({_, terms}, task), do: Enum.all?(terms, &matches?(&1, task))
  def matches?({"label", op, name}, task), do: name in task.labels == (op == "=")
  def matches?({"project", op, name}, task), do: task.project == name == (op == "=")

  # `!=` is the plain complement of `=` (sunna/backlog#7): `priority != 5`
  # matches a task with no priority.
  def matches?({"priority", op, level}, task),
    do: Map.get(task, :priority) == level == (op == "=")
end

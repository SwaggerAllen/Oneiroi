defmodule Oneiroi.WakeNotes.Check do
  @moduledoc """
  The check of a wake note's words (task #225, the design's section 5.2).

  First every call: a word, a space and parentheses that open with
  action:, checked as the dispatcher checks a real call
  (Structure.validate/3 with Family.action_spec/2). Then retired flat
  names as whole words, setting aside only the action value of a call
  that resolved. Retired names come from the registry, never typed out.
  """

  alias Oneiroi.Brain.Tools
  alias Oneiroi.Brain.Toolkit.Action
  alias Oneiroi.Brain.Tools.Family
  alias Oneiroi.Brain.Toolkit.Spec
  alias Oneiroi.Brain.Toolkit.Structure

  @call ~r/([a-z][a-z0-9_]*) \(\s*action:/
  @name ~r/\A([a-z_][a-z0-9_]*)\z/
  @pair ~r/\A([a-z_][a-z0-9_]*)\s*:\s*(.+)\z/s

  @doc "Every retired flat name: a registry key whose Action.previous/1 is not nil."
  def retired, do: for(a <- Action.all(), Action.previous(a.key) != nil, do: a.key)

  @doc "The retired names as one whole-word pattern."
  def retired_pattern do
    case :persistent_term.get({__MODULE__, :retired}, nil) do
      nil ->
        names = retired() |> Enum.sort_by(&(-byte_size(&1))) |> Enum.map(&Regex.escape/1)
        re = Regex.compile!("\\b(?:" <> Enum.join(names, "|") <> ")\\b")
        :persistent_term.put({__MODULE__, :retired}, re)
        re

      re ->
        re
    end
  end

  @doc """
  Every problem in a text, as words. Options: placeholder, a regex for a
  template's placeholder, counted as an argument without a value; and
  calls: false, which drops the call faults (a source literal, where an
  interpolation may split a call: it is judged whole where it renders)
  and keeps the retired-name step.
  """
  def problems(text, opts \\ []) do
    {spans, faults} = calls(text, opts)
    faults = if Keyword.get(opts, :calls, true), do: faults, else: []
    faults ++ retired_in(text, spans)
  end

  @doc "Whether a text names a tool at all: a retired name, or action:."
  def names_tool?(text),
    do: Regex.match?(retired_pattern(), text) or String.contains?(text, "action:")

  # ---- the first step: every call ----

  defp calls(text, opts) do
    found =
      for [{start, len}, {_fs, fl} = family] <- Regex.scan(@call, text, return: :index) do
        {binary_part(text, elem(family, 0), fl), start + fl + 1, start + len - 7}
      end

    opened = MapSet.new(found, fn {_family, _paren, at} -> at end)

    stray =
      for {at, _} <- :binary.matches(text, "action:"),
          not MapSet.member?(opened, at),
          do: "action: outside a call: " <> excerpt(text, at)

    Enum.reduce(found, {[], stray}, fn {family, paren, _at}, {spans, faults} ->
      case call(text, family, paren, opts) do
        {:ok, span, more} -> {[span | spans], faults ++ more}
        {:error, more} -> {spans, faults ++ more}
      end
    end)
  end

  defp call(text, family, paren, opts) do
    case close(text, paren + 1, 0, false) do
      nil ->
        {:error, ["a call that does not close: " <> excerpt(text, paren)]}

      close ->
        inner = binary_part(text, paren + 1, close - paren - 1)
        rest = binary_part(text, close + 1, byte_size(text) - close - 1)
        args(text, family, paren + 1, inner, rest, opts)
    end
  end

  # The index of the parenthesis closing the call, past quoted text.
  defp close(text, i, _depth, _quoted) when i >= byte_size(text), do: nil

  defp close(text, i, depth, quoted) do
    case {:binary.at(text, i), quoted} do
      {?\\, true} -> close(text, i + 2, depth, true)
      {?", q} -> close(text, i + 1, depth, not q)
      {_c, true} -> close(text, i + 1, depth, true)
      {?(, false} -> close(text, i + 1, depth + 1, false)
      {?), false} when depth == 0 -> i
      {?), false} -> close(text, i + 1, depth - 1, false)
      {_c, false} -> close(text, i + 1, depth, false)
    end
  end

  defp args(_text, family, offset, inner, rest, opts) do
    shown = family <> " (" <> inner <> ")"
    [{first, first_at} | more] = split(inner)

    with {:ok, "action", {action, value_at, value_len}} <- arg(first, first_at, opts),
         true <- is_binary(action) || {:error, ["a call whose action is not given: " <> shown]},
         %{} = resolved <-
           Action.resolve(family, action) || {:error, ["no such action: " <> shown]} do
      span = {offset + value_at, value_len}
      spec = Tools.action_spec(family, Jason.encode!(%{"action" => action}))
      parsed = Enum.map(more, fn {piece, at} -> arg(piece, at, opts) end)
      {:ok, span, faults(resolved, spec, parsed, rest, shown)}
    else
      {:ok, _other, _} -> {:error, ["a call that does not open with action: " <> shown]}
      {:error, words} when is_list(words) -> {:error, words}
      {:error, words} -> {:error, [words <> ": " <> shown]}
    end
  end

  defp faults(action, spec, parsed, rest, shown) do
    bad = for {:error, words} <- parsed, do: words <> ": " <> shown
    pairs = for {:ok, name, value} <- parsed, do: {name, value}
    known = known(spec)

    unknown =
      for {name, _} <- pairs,
          name not in known,
          do:
            "an argument #{action.family} (action: #{inspect(action.action)}) does not take, #{name}: #{shown}"

    bad ++ unknown ++ refused(action, spec, pairs, shown) ++ second(rest, known, shown)
  end

  # A call that names only its action passes on its action alone; one
  # with every argument valued is validated whole; one naming some
  # arguments without a value is validated on its values alone.
  defp refused(_action, _spec, [], _shown), do: []

  defp refused(action, spec, pairs, shown) do
    given = for {name, {value, _at, _len}} <- pairs, value != :none, into: %{}, do: {name, value}
    named_only = Enum.any?(pairs, fn {_, {value, _, _}} -> value == :none end)
    checked = if named_only, do: %{spec | required: [], constraints: []}, else: spec
    context = %{action: action, wake_refs: %{}}

    case Structure.validate(Family.action_spec(action, checked), given, context) do
      {:ok, _} ->
        []

      {:refused, words, _} ->
        ["a call the dispatcher refuses (" <> first_fault(words) <> "): " <> shown]
    end
  end

  # A second pair of parentheses opening with one of the action's own
  # argument names.
  defp second(rest, known, shown) do
    case Regex.run(~r/\A\s*\(\s*([a-z_][a-z0-9_]*)\s*:/, rest) do
      [_, name] ->
        if name in known,
          do: ["a second pair of parentheses holding " <> name <> ": " <> shown],
          else: []

      nil ->
        []
    end
  end

  defp known(%Spec{} = spec),
    do: [
      "turn"
      | Enum.map(Map.keys(Spec.definition(spec).function.parameters.properties), &to_string/1)
    ]

  defp first_fault(words) do
    words |> String.split("\n", trim: true) |> Enum.drop(1) |> Enum.take(2) |> Enum.join(" ")
  end

  # One argument: a name with its value, or a name alone.
  defp arg(piece, at, opts) do
    trimmed = String.trim_leading(piece)
    lead = byte_size(piece) - byte_size(trimmed)
    trimmed = String.trim_trailing(trimmed)

    cond do
      Regex.match?(@name, trimmed) ->
        {:ok, trimmed, {:none, nil, 0}}

      match = Regex.run(@pair, trimmed, return: :index) ->
        [_, {ns, nl}, {vs, vl}] = match
        raw = binary_part(trimmed, vs, vl)
        {:ok, binary_part(trimmed, ns, nl), {value(raw, opts), at + lead + vs, vl}}

      true ->
        {:error, "not an argument, " <> inspect(trimmed)}
    end
  end

  defp value(raw, opts) do
    placeholder = Keyword.get(opts, :placeholder)
    unquoted = unquote_text(raw)

    cond do
      placeholder && (Regex.match?(placeholder, raw) or Regex.match?(placeholder, unquoted || "")) ->
        :none

      unquoted ->
        unquoted

      true ->
        literal(raw)
    end
  end

  # An unquoted value: a boolean, a number, JSON, or a bare word.
  defp literal(raw) when raw in ["true", "false"], do: raw == "true"

  defp literal(raw) do
    cond do
      Regex.match?(~r/\A-?\d+\z/, raw) -> String.to_integer(raw)
      Regex.match?(~r/\A-?\d+\.\d+\z/, raw) -> String.to_float(raw)
      String.starts_with?(raw, ["[", "{"]) -> decoded(raw)
      true -> raw
    end
  end

  defp unquote_text("\"" <> _ = raw) do
    case Jason.decode(raw) do
      {:ok, text} when is_binary(text) -> text
      _ -> nil
    end
  end

  defp unquote_text(_raw), do: nil

  defp decoded(raw) do
    case Jason.decode(raw) do
      {:ok, value} -> value
      _ -> raw
    end
  end

  # Top-level commas, past quotes and brackets; each piece with its offset.
  defp split(inner), do: split(inner, 0, 0, false, 0, [])

  defp split(inner, i, start, _quoted, _depth, acc) when i >= byte_size(inner),
    do: Enum.reverse([{binary_part(inner, start, i - start), start} | acc])

  defp split(inner, i, start, quoted, depth, acc) do
    case {:binary.at(inner, i), quoted} do
      {?\\, true} ->
        split(inner, i + 2, start, true, depth, acc)

      {?", q} ->
        split(inner, i + 1, start, not q, depth, acc)

      {_c, true} ->
        split(inner, i + 1, start, true, depth, acc)

      {c, false} when c in [?[, ?{, ?(] ->
        split(inner, i + 1, start, false, depth + 1, acc)

      {c, false} when c in [?], ?}, ?)] ->
        split(inner, i + 1, start, false, depth - 1, acc)

      {?,, false} when depth == 0 ->
        split(inner, i + 1, i + 1, false, 0, [{binary_part(inner, start, i - start), start} | acc])

      {_c, false} ->
        split(inner, i + 1, start, false, depth, acc)
    end
  end

  # ---- the second step: retired names ----

  defp retired_in(text, spans) do
    for [{at, len}] <- Regex.scan(retired_pattern(), text, return: :index),
        not Enum.any?(spans, fn {s, l} -> at >= s and at + len <= s + l end),
        do: "a retired name, " <> binary_part(text, at, len) <> ": " <> excerpt(text, at)
  end

  defp excerpt(text, at) do
    from = max(at - 40, 0)
    piece = String.replace_invalid(binary_part(text, from, min(byte_size(text) - from, 120)))
    inspect(String.replace(piece, "\n", " "))
  end
end

defmodule Oneiroi.WakeNotes.Scan do
  @moduledoc """
  The scan of the whole tree that decides what the inventory must list
  (task #225, the design's section 5.1). Every file under lib/oneiroi and
  lib/oneiroi_web is parsed with Oneiroi.Audit.Source; module and function
  docs are ignored. A unit (a function by name and arity, all its
  clauses, or a module attribute) must be listed when it calls a wake or
  letter function by name, whatever it is called on, or when one of its
  string literals (joined literals read as one) names a tool: a retired
  name or action:. A flat name that is the first argument of
  Prompt.render! or Prompt.message, or of the Nisaba facade's
  render_prompt! or prompt_message, is a template's file name, not words.
  """

  alias Oneiroi.Audit.Source
  alias Oneiroi.WakeNotes.Check

  @wakes ~w(wake wake_main wake_for_house wake_for_household wake_for_succession succession_wake send_letter letter_to_session)a
  @docs ~w(moduledoc doc typedoc shortdoc impl spec type typep opaque callback macrocallback behaviour deprecated since)a
  @defs ~w(def defp defmacro defmacrop defexport)a
  @hole <<0>>

  @doc "The roots the scan reads."
  def roots, do: ["lib/oneiroi", "lib/oneiroi_web"]

  @doc "Every unit of every file under the roots."
  def tree(roots \\ roots()) do
    roots
    |> Enum.flat_map(&Path.wildcard(Path.join(&1, "**/*.ex")))
    |> Enum.sort()
    |> Enum.flat_map(fn path ->
      {:ok, source} = Source.read(path)
      units(path, source.ast)
    end)
  end

  @doc "The units of one parsed file (or of source text, for the checks that must fail)."
  def units(path, text) when is_binary(text), do: units(path, Code.string_to_quoted!(text))

  def units(path, ast) do
    ast
    |> forms(nil, %{})
    |> Enum.group_by(&{&1.module, &1.unit})
    |> Enum.map(fn {{module, unit}, parts} ->
      %{
        file: path,
        module: module,
        unit: unit,
        line: parts |> Enum.map(& &1.line) |> Enum.min(),
        wakes: Enum.any?(parts, & &1.wakes),
        literals: Enum.flat_map(parts, & &1.literals),
        calls: parts |> Enum.flat_map(& &1.calls) |> Enum.uniq()
      }
    end)
    |> Enum.sort_by(& &1.line)
  end

  @doc "Whether a unit must be listed."
  def required?(unit), do: unit.wakes or Enum.any?(unit.literals, &Check.names_tool?/1)

  @doc "A unit's literals that name a tool."
  def naming(unit), do: Enum.filter(unit.literals, &Check.names_tool?/1)

  @doc "The literal pieces of a unit's literals: what an interpolation splits."
  def pieces(literal), do: literal |> String.split(@hole) |> Enum.filter(&Check.names_tool?/1)

  # ---- modules and their forms ----

  defp forms({:defmodule, _, [name, [do: body]]}, parent, aliases) do
    module = module_name(name, parent, aliases)
    aliases = Map.put(aliases, :__MODULE__, module)
    body |> block() |> walk(module, aliases)
  end

  defp forms({:__block__, _, list}, parent, aliases),
    do: Enum.flat_map(list, &forms(&1, parent, aliases))

  defp forms(_other, _parent, _aliases), do: []

  defp walk(list, module, aliases) do
    {units, _aliases} =
      Enum.reduce(list, {[], aliases}, fn form, {acc, aliases} ->
        case form do
          {:alias, _, _} = a ->
            {acc, add_alias(a, aliases)}

          {:defmodule, _, _} = m ->
            {acc ++ forms(m, module, aliases), aliases}

          {d, meta, [head | rest]} when d in @defs ->
            {acc ++ [def_unit(module, meta, head, rest, aliases)], aliases}

          {:@, meta, [{attr, _, [value]}]} when attr not in @docs ->
            {acc ++ [attr_unit(module, meta, attr, value, aliases)], aliases}

          _other ->
            {acc, aliases}
        end
      end)

    units
  end

  defp block({:__block__, _, list}), do: list
  defp block(one), do: [one]

  defp def_unit(module, meta, head, rest, aliases) do
    {name, arity} = head_name(head)
    body = [head | rest]

    %{
      module: module,
      unit: "#{name}/#{arity}",
      line: Keyword.get(meta, :line, 0),
      wakes: wakes?(body),
      literals: literals(body, aliases),
      calls: calls(body, module, aliases)
    }
  end

  defp attr_unit(module, meta, attr, value, aliases) do
    %{
      module: module,
      unit: "@#{attr}",
      line: Keyword.get(meta, :line, 0),
      wakes: false,
      literals: literals(value, aliases),
      calls: []
    }
  end

  defp head_name({:when, _, [head | _]}), do: head_name(head)
  defp head_name({name, _, args}) when is_atom(name), do: {name, length(List.wrap(args))}

  defp module_name({:__aliases__, _, parts}, nil, _aliases), do: Module.concat(parts)

  defp module_name({:__aliases__, _, parts}, parent, _aliases),
    do: Module.concat([parent | parts])

  defp module_name(atom, _parent, _aliases) when is_atom(atom), do: atom

  defp add_alias({:alias, _, [{:__aliases__, _, parts}]}, aliases),
    do: Map.put(aliases, List.last(parts), expand(parts, aliases))

  defp add_alias({:alias, _, [{:__aliases__, _, parts}, [as: {:__aliases__, _, [as]}]]}, aliases),
    do: Map.put(aliases, as, expand(parts, aliases))

  defp add_alias({:alias, _, [{{:., _, [{:__aliases__, _, base}, :{}]}, _, list}]}, aliases) do
    Enum.reduce(list, aliases, fn {:__aliases__, _, parts}, acc ->
      Map.put(acc, List.last(parts), expand(base ++ parts, aliases))
    end)
  end

  defp add_alias(_other, aliases), do: aliases

  defp expand([{:__MODULE__, _, _} | rest], aliases),
    do: Module.concat([aliases[:__MODULE__] | rest])

  defp expand([first | rest], aliases) do
    case Map.get(aliases, first) do
      nil -> Module.concat([first | rest])
      full -> Module.concat([full | rest])
    end
  end

  # ---- what a unit does ----

  defp wakes?(ast) do
    ast
    |> Source.collect(fn
      {{:., _, [_on, name]}, _, args} when is_atom(name) and is_list(args) ->
        [name in @wakes]

      {:/, _, [{name, _, nil}, arity]} when is_atom(name) and is_integer(arity) ->
        [name in @wakes]

      {name, _, args} when is_atom(name) and is_list(args) ->
        [name in @wakes]

      _ ->
        []
    end)
    |> Enum.any?()
  end

  defp calls(ast, module, aliases) do
    Source.collect(ast, fn
      {:|>, _, [_left, {{:., _, [on, name]}, _, args}]} when is_atom(name) and is_list(args) ->
        remote(on, name, length(args) + 1, module, aliases)

      {:|>, _, [_left, {name, _, args}]} when is_atom(name) and is_list(args) ->
        [{module, name, length(args) + 1}]

      {{:., _, [on, name]}, _, args} when is_atom(name) and is_list(args) ->
        remote(on, name, length(args), module, aliases)

      {:/, _, [{name, _, nil}, arity]} when is_atom(name) and is_integer(arity) ->
        [{module, name, arity}]

      {name, _, args} when is_atom(name) and is_list(args) ->
        [{module, name, length(args)}]

      _ ->
        []
    end)
  end

  defp remote({:__aliases__, _, parts}, name, arity, _module, aliases),
    do: [{expand(parts, aliases), name, arity}]

  defp remote({:__MODULE__, _, _}, name, arity, module, _aliases), do: [{module, name, arity}]
  defp remote(_on, _name, _arity, _module, _aliases), do: []

  @doc false
  def literals(ast, aliases \\ %{}) do
    {_ast, found} =
      Macro.prewalk(ast, [], fn
        {{:., _, [on, fun]}, meta, [key | args]}, acc
        when fun in [:render!, :message, :render_prompt!, :prompt_message] and is_binary(key) ->
          if prompt?(on, fun, aliases),
            do: {{:__keyed__, meta, args}, acc},
            else: {{:__keyed__, meta, [key | args]}, acc}

        {:<>, _, _} = node, acc ->
          {:__joined__, [join(node, aliases) | acc]}

        {:<<>>, _, parts}, acc ->
          {node_parts(parts), [interpolated(parts) | acc]}

        text, acc when is_binary(text) ->
          {text, [text | acc]}

        node, acc ->
          {node, acc}
      end)

    Enum.reverse(found)
  end

  defp node_parts(parts), do: {:__parts__, [], Enum.reject(parts, &is_binary/1)}

  defp prompt?({:__aliases__, _, parts}, fun, aliases)
       when fun in [:render_prompt!, :prompt_message],
       do: List.last(parts) == :Nisaba or Map.get(aliases, hd(parts)) == Oneiroi.Nisaba

  defp prompt?({:__aliases__, _, parts}, _fun, aliases),
    do: List.last(parts) == :Prompt or Map.get(aliases, hd(parts)) == Oneiroi.Nisaba.Prompt

  defp prompt?(_on, _fun, _aliases), do: false

  defp interpolated(parts),
    do: Enum.map_join(parts, fn p -> if is_binary(p), do: p, else: @hole end)

  defp join({:<>, _, [a, b]}, aliases), do: join(a, aliases) <> join(b, aliases)
  defp join(text, _aliases) when is_binary(text), do: text
  defp join({:<<>>, _, parts}, _aliases), do: interpolated(parts)

  defp join(other, aliases) do
    case literals(other, aliases) do
      [] -> @hole
      inner -> @hole <> Enum.join(inner, @hole) <> @hole
    end
  end
end

defmodule Oneiroi.Brain.Tools.Verbs.Rules do
  @moduledoc """
  The hand-kept list of rules handlers keep in their own code
  (brain/tools#7, brain/tools#8): no spec constraint states them, so each
  is written into the verb definition, on the field it concerns, and each
  carries a refused call that shows it and a valid one, which the round
  trip runs against the old handler. A bound a rule states (characters,
  bytes or items) is read off its own sentence and refused by the
  structure check (`bounds/1`, brain/tools#19); a rule whose bound the
  check cannot read or must leave to the handler carries a `structure`
  note saying why.

  The list lives in `priv/brain/verb_code_rules.json`: made by reading
  every handler's refusals, the files read named in its `handlers_read`.
  A rule nobody put there is not caught: the author's as-built review
  reads the list again (sunna#155).

  A rule's sentence marks every field it names: `{path}` is the
  handler's field, written on each verb entry in the name the entry
  gives it, all marks at once (a renamed field by its new name, a field
  an address holds whole by the address's field); `{=term_days}` is a
  verb field by its own name; `{call:noun_record}` is the handler's
  verb tool. Words that are not marked are never changed. A rule about a
  field an address or a shape holds only in part is written for the
  verb surface by hand (`verb`), or not shown there (`verb: false`)
  where the address form already guarantees it. A rule is placed on an
  entry only when the entry offers every field it marks, and only on
  the tools `tools` names when it names any.
  """

  alias Oneiroi.Brain.Tools.Verbs.Mapping

  @source Path.expand("../../../../../priv/brain/verb_code_rules.json", __DIR__)
  @external_resource @source
  @list @source |> File.read!() |> Jason.decode!()

  @mark ~r/\{(=|call:)?([a-z][a-z0-9_]*)\}/

  @rules Enum.map(@list["rules"], fn r ->
           %{
             key: r["key"],
             text: r["rule"],
             verb: Map.get(r, "verb", r["rule"]),
             tools: r["tools"],
             source: r["source"],
             words: r["words"],
             call: r["call"],
             valid: r["valid"],
             state?: String.starts_with?(r["rule"], "STATE:"),
             structure: r["structure"]
           }
         end)

  # ---- the bounds the structure check enforces (brain/tools#19) ----

  # A bound is read off its rule's own sentence, so it is declared once:
  # the sentence the definition shows is the one the check enforces. Only
  # sentences of these forms are read; a rule that states a bound in any
  # other form, or one the structure check must leave to the handler,
  # carries a `structure` note saying why, and the test holds every rule
  # stating a bound of characters, bytes or items to one or the other.
  @n "(\\d[\\d,]*)"
  @unit "(characters|bytes)"
  @tail "(?: long)?(?: \\([^()]*\\))?(?:, its line breaks folded to spaces| and never [^.]*)?\\."
  @is "(?:, when given,)? (?:is|has words in it and is) (?:text of |non-blank and |not blank and |non-blank text of |one line (?:\\(no newline\\) )?of )?"
  @cond_prefix ~r/\A(?:\{([a-z_]+)\}|([a-z_]+)): (.+)\z/s
  @bound_forms [
    {:one,
     Regex.compile!(
       "\\A(?:(?:A|An|The) (?!new )[a-z' ]*?)?\\{([a-z_]+)\\}(?: \\([^()]*\\))?#{@is}at most #{@n} #{@unit}#{@tail}\\z"
     )},
    {:two,
     Regex.compile!(
       "\\A\\{([a-z_]+)\\} and \\{([a-z_]+)\\} are each at most #{@n} #{@unit}#{@tail}\\z"
     )},
    {:three,
     Regex.compile!(
       "\\AEach of \\{([a-z_]+)\\}, \\{([a-z_]+)\\} and \\{([a-z_]+)\\} is at most #{@n} #{@unit}#{@tail}\\z"
     )},
    {:each,
     Regex.compile!(
       "\\AEach \\{([a-z_]+)\\}\\[\\]\\.([a-z_]+) is at most #{@n} #{@unit}#{@tail}\\z"
     )},
    {:count, ~r/\A\{([a-z_]+)\} holds at most (\w+) ([a-z]+)(?:[ ,][a-z ,]*)?\.\z/}
  ]

  @doc """
  Whether a rule's sentence states a bound of characters, bytes or items:
  each such rule is read as a bound the structure check enforces, or
  carries a `structure` note saying why it is the handler's alone.
  """
  def states_bound?(text),
    do: Regex.match?(~r/at most [\d,]+ (characters|bytes)|holds at most /, text)

  @number_words ~w(one two three four five six seven eight nine ten eleven twelve)
                |> Enum.with_index(1)
                |> Map.new()

  # Each rule's bounds as its sentence reads them, its condition still a
  # word: `{field, sub, max, unit, condition}`.
  @bounds (for r <- @rules, r.structure == nil, not r.state?, reduce: %{} do
             acc ->
               {cond_word, sentence} =
                 case Regex.run(@cond_prefix, r.text) do
                   [_, "", word, rest] -> {{:value, word}, rest}
                   [_, mark, _, rest] -> {{:given, mark}, rest}
                   nil -> {nil, r.text}
                 end

               read =
                 Enum.find_value(@bound_forms, [], fn {form, re} ->
                   case Regex.run(re, sentence, capture: :all_but_first) do
                     nil ->
                       nil

                     caps ->
                       {fields, sub, max, unit} =
                         case {form, caps} do
                           {:one, [f, n, u]} ->
                             {[f], nil, n, u}

                           {:two, [a, b, n, u]} ->
                             {[a, b], nil, n, u}

                           {:three, [a, b, c, n, u]} ->
                             {[a, b, c], nil, n, u}

                           {:each, [f, s, n, u]} ->
                             {[f], s, n, u}

                           {:count, [f, n, noun]} ->
                             {[f], nil, n, {:items, noun}}
                         end

                       max =
                         Map.get_lazy(@number_words, max, fn ->
                           case Integer.parse(String.replace(max, ",", "")) do
                             {v, ""} -> v
                             _ -> nil
                           end
                         end)

                       if max,
                         do:
                           for(
                             f <- fields,
                             do: %{
                               field: f,
                               sub: sub,
                               max: max,
                               unit:
                                 case unit do
                                   "characters" -> :characters
                                   "bytes" -> :bytes
                                   items -> items
                                 end,
                               when: cond_word,
                               rule: r.text
                             }
                           ),
                         else: nil
                   end
                 end)

               Map.update(acc, r.key, read, &(&1 ++ read))
           end)

  @doc """
  The bounds the structure check enforces on a handler's call
  (brain/tools#19), in the handler's names, read off the hand-kept rules
  of `spec`'s key: each a field (and, for a list of objects, the key in
  each item), its bound, its unit and the condition it holds under (a
  value of a field the spec lists among its allowed values, or a field
  given), as `Oneiroi.Brain.Toolkit.Structure` reads it. A rule whose
  condition names no such field is not read.
  """
  def bounds(%{name: key, params: params}) do
    for b <- Map.get(@bounds, key, []), {:ok, w} <- [condition(b.when, params)] do
      b |> Map.put(:when, w) |> Map.delete(:rule)
    end
  end

  @doc "Every rule's bounds as read, with its sentence: the test's source."
  def bounds_read, do: @bounds

  defp condition(nil, _params), do: {:ok, nil}

  defp condition({:given, field}, params),
    do: if(has?(params, field), do: {:ok, {field, :any}}, else: :none)

  defp condition({:value, word}, params) do
    Enum.find_value(params, :none, fn {name, schema} ->
      if word in (Map.get(schema, :enum) || Map.get(schema, "enum") || []),
        do: {:ok, {to_string(name), [word]}}
    end)
  end

  defp has?(params, field), do: Enum.any?(Map.keys(params), &(to_string(&1) == field))

  @tool_of Mapping.entries() |> Enum.reverse() |> Map.new(&{&1.key, &1.tool})

  @doc """
  Every hand-kept rule: its handler key, rule (in the handler's names, its
  marks read as plain words), its verb text, source line, a refused call
  and a valid one (noun arguments).
  """
  def all, do: Enum.map(@rules, &(&1 |> Map.put(:rule, plain(&1.text)) |> expand_calls()))

  @doc "The handler files read to make the list."
  def handlers_read, do: @list["handlers_read"]

  @doc """
  The rule sentences one verb tool shows, by field: `entries` are the
  tool's compiled mapping entries; a rule goes on each field it marks,
  in the verb's name for it, and a rule marking none goes on `target`,
  else on the first field every entry needs, else on the tool's
  description (`:tool`), so none sits past a description's cut. A rule
  about the state of the world (`STATE:`) is no rule of the call's
  shape, and shows nowhere.
  """
  def lines(entries) do
    entries
    |> placements()
    |> Enum.group_by(& &1.field, & &1.text)
    |> Map.new(fn {f, ls} -> {f, Enum.uniq(ls)} end)
  end

  @doc "Each rule's place in a tool's definition: the rule, the entry's key, the field (or `:tool`) and the sentence."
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

  @doc """
  The rules a verb entry would show whose sentence names a field an
  address or a shape holds only in part, and which have no sentence
  written for the verb surface: each `{rule, entry key, tool, field}`.
  The list is kept empty (the mapping test).
  """
  def unwritten(entries) do
    for e <- entries,
        r <- @rules,
        r.key == e.key,
        shown?(r, e),
        {:part, field} <- [render(r.verb, e)],
        uniq: true,
        do: {r.text, e.key, e.tool, field}
  end

  defp place_all(entries) do
    home = home(entries)

    for e <- entries,
        r <- @rules,
        r.key == e.key,
        shown?(r, e),
        {:ok, text, fields} <- [render(r.verb, e)] do
      text = "For " <> e.selector <> ": " <> text

      case fields do
        [] -> %{rule: r, key: e.key, id: e.id, field: home, text: text}
        fs -> Enum.map(fs, &%{rule: r, key: e.key, id: e.id, field: &1, text: text})
      end
    end
    |> List.flatten()
  end

  defp shown?(r, e),
    do: not r.state? and is_binary(r.verb) and (r.tools == nil or e.tool in r.tools)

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

  # The sentence on one entry, every mark replaced at once, and the verb
  # fields it names; `:skip` when the entry does not offer a field it
  # marks, `{:part, field}` when an address holds one only in part.
  defp render(text, e) do
    offered = e.verb.params |> Map.keys() |> MapSet.new(&to_string/1)
    marks = Regex.scan(@mark, text)

    with :ok <- check_marks(marks, e, offered) do
      fields =
        for [_, how, name] <- marks, f = verb_field(how, name, e), f != nil, uniq: true, do: f

      {:ok, Regex.replace(@mark, text, fn whole, how, name -> spelled(whole, how, name, e) end),
       fields}
    end
  end

  defp check_marks(marks, e, offered) do
    Enum.reduce_while(marks, :ok, fn [_, how, name], :ok ->
      case mark_state(how, name, e, offered) do
        :ok -> {:cont, :ok}
        other -> {:halt, other}
      end
    end)
  end

  defp mark_state("=", name, _e, offered),
    do: if(MapSet.member?(offered, name), do: :ok, else: :skip)

  defp mark_state("call:", _name, _e, _offered), do: :ok

  defp mark_state("", name, e, offered) do
    cond do
      not Map.has_key?(e.carriers, name) -> :ok
      not MapSet.member?(offered, e.carriers[name]) -> :skip
      e.carried[name] == :part and e.carriers[name] != name -> {:part, name}
      true -> :ok
    end
  end

  defp verb_field("=", name, _e), do: name
  defp verb_field("", name, e), do: Map.get(e.carriers, name)
  defp verb_field(_how, _name, _e), do: nil

  defp spelled(_whole, "=", name, _e), do: name
  defp spelled(_whole, "call:", key, _e), do: Map.get(@tool_of, key, key)

  defp spelled(whole, "", name, e) do
    case e.carriers do
      %{^name => carrier} -> carrier
      _ -> whole
    end
  end

  # A rule in the handler's own names: its marks read as plain words.
  defp plain(text) do
    Regex.replace(@mark, text, fn whole, how, name ->
      if how == "" and not field_like?(name), do: whole, else: name
    end)
  end

  defp field_like?(name), do: String.match?(name, ~r/^[a-z][a-z0-9_]*$/)

  # A long value is kept in the list as {"$repeat": c, "n": n}.
  defp expand_calls(r), do: %{r | call: expand(r.call), valid: expand(r.valid)}

  defp expand(%{"$repeat" => c, "n" => n}), do: String.duplicate(c, n)
  defp expand(%{} = m), do: Map.new(m, fn {k, v} -> {k, expand(v)} end)
  defp expand(l) when is_list(l), do: Enum.map(l, &expand/1)
  defp expand(v), do: v
end

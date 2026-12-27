defmodule Oneiroi.Brain.VerbsMappingTest do
  @moduledoc """
  The verb grammar's mapping (brain/tools#7): the registry test (every
  handler reached by one call, every field with one destination, no name
  meaning two things in one tool) and the round trip, judged by the old
  definitions, their constraints and coercions and the hand-kept list of
  rules in code, never by the new schemas.
  """
  use ExUnit.Case, async: true

  alias Oneiroi.Brain.Toolkit
  alias Oneiroi.Brain.Tools.Family
  alias Oneiroi.Brain.Tools.Runtime
  alias Oneiroi.Brain.Tools.Verbs
  alias Oneiroi.Brain.Tools.Verbs.Address
  alias Oneiroi.Brain.Tools.Verbs.Mapping
  alias Oneiroi.Brain.Tools.Verbs.Rules

  # ---- the registry ----

  test "every action is reached by a verb call, kept as succession's one tool, or named as left out" do
    keys = Enum.map(Toolkit.action_all(), & &1.key)
    mapped = Mapping.entries() |> Enum.map(& &1.key) |> MapSet.new()
    excluded = Map.keys(Mapping.excluded())
    kept = Mapping.succession_kept()

    assert length(keys) == 267
    assert Enum.reject(keys, &(&1 in mapped or &1 in excluded or &1 in kept)) == []
    assert Enum.reject(MapSet.to_list(mapped), &(&1 in keys)) == []
    assert length(kept) == 22
    assert Enum.all?(Mapping.excluded(), fn {_k, why} -> why in [:witness_only, :resting] end)
  end

  test "the mapping holds for the live specs" do
    assert problems(Verbs.compile().entries) == []
  end

  test "a field added to a handler's spec is carried; one whose name already means something else in the tool is not" do
    specs = Runtime.specs()

    added = with_param(specs, "queue_task", :newly_added, %{type: "string"})
    assert problems(Verbs.compile(added).entries) == []

    entry = Enum.find(Verbs.compile(added).entries, &(&1.key == "queue_task"))
    assert Map.has_key?(entry.verb.params, :newly_added)

    # target is the address in read: a field named target means two things.
    clash = with_param(specs, "queue_task", :target, %{type: "integer"})
    assert [{"read", "target", _} | _] = problems(Verbs.compile(clash).entries)

    # A name another of the tool's handlers uses with another type.
    clash = with_param(specs, "queue_task", :after, %{type: "integer"})
    assert Enum.any?(problems(Verbs.compile(clash).entries), &match?({"read", "after", _}, &1))
  end

  defp with_param(specs, name, field, schema) do
    Enum.map(specs, fn
      %{name: ^name} = s -> %{s | params: Map.put(s.params, field, schema)}
      s -> s
    end)
  end

  # Selector fields, and every field one type across a tool's entries.
  defp problems(entries) do
    by_tool = Enum.group_by(entries, & &1.tool)

    for {tool, es} <- by_tool,
        problem <- selector_clashes(tool, es) ++ type_clashes(tool, es),
        do: problem
  end

  defp selector_clashes(tool, es) do
    addressed? = Enum.any?(es, &(&1.at != []))
    kinded? = Enum.any?(es, & &1.kind)

    for e <- es,
        old <- Map.keys(e.old.params) -- (Verbs.filled(e) ++ Verbs.omitted(e)),
        name = Map.get(Map.new(e.rename, fn {n, o} -> {o, n} end), old, old),
        (name == "target" and addressed?) or (name == "kind" and kinded? and e.kind != nil) or
          name in Map.keys(e.addr),
        do: {tool, name, "the handler field #{old} of #{e.key} lands on a selector"}
  end

  defp type_clashes(tool, es) do
    es
    |> Enum.flat_map(fn e ->
      Enum.map(e.verb.params, fn {f, s} -> {to_string(f), s[:type], e.key} end)
    end)
    |> Enum.group_by(&elem(&1, 0))
    |> Enum.flat_map(fn {f, uses} ->
      case uses |> Enum.map(&elem(&1, 1)) |> Enum.uniq() do
        [_] ->
          []

        types ->
          [
            {tool, f,
             "types #{inspect(types)} across #{uses |> Enum.map(&elem(&1, 2)) |> Enum.uniq() |> Enum.join(", ")}"}
          ]
      end
    end)
  end

  # ---- the round trip ----

  # Optional address fields the generated cases never leave out, each
  # with why: the call the old definition takes without it is no call
  # the verbs spell.
  @together %{
    # The handler's own code refuses a call without its turn
    # ("`call` names a call within a turn").
    {"transcript_read", "message"} => "call is read within its turn",
    # Under verbs a conversation is classified one turn at a time; a
    # session alone is refused with the working call (266.8/q1).
    {"domain_tag", "turn"} => "a whole conversation is no classify target"
  }

  test "every generated call reaches its handler as the old definition takes it" do
    assert roundtrip(Verbs.entries()) == []
  end

  test "requiring title in define_template alone fails the round trip" do
    entries =
      Enum.map(Verbs.entries(), fn
        %{key: "queue_template_define"} = e -> put_in(e.verb.required, [:title | e.verb.required])
        e -> e
      end)

    assert Enum.any?(roundtrip(entries), &match?({"queue_template_define", _, _}, &1))
  end

  test "dropping a rule from close fails the round trip" do
    entries =
      Enum.map(Verbs.entries(), fn
        %{key: "intention_close"} = e -> put_in(e.verb.constraints, [])
        e -> e
      end)

    assert Enum.any?(roundtrip(entries), &match?({"intention_close", _, _}, &1))

    # The change rule, in code alone, read in close's definition: taking it
    # out of the definition is caught.
    offered = Map.new(Toolkit.action_all(), &{&1.key, :offered})
    close = Verbs.definitions(offered) |> elem(0) |> Enum.find(&(&1.function.name == "close"))
    assert missing_rules([close]) == []

    cut =
      update_in(
        close.function.parameters.properties["change"].description,
        &String.replace(&1, "needs change", "may give change")
      )

    assert Enum.any?(missing_rules([cut]), &(&1.key == "intention_close"))
  end

  test "every hand-kept rule is read in its tool's definition, and its calls go to the handler unchanged" do
    offered = Map.new(Toolkit.action_all(), &{&1.key, :offered})
    {defs, _} = Verbs.definitions(offered)
    assert missing_rules(defs) == []

    failures =
      for r <- Rules.all(), spellable?(r.key), failure <- rule_calls(r), do: failure

    assert failures == []
  end

  # The rule's valid call reaches the handler as it was sent; its refused
  # call is refused by the verb or reaches the handler as it was sent, so
  # the handler refuses it in its own words.
  defp rule_calls(r) do
    valid = if is_map(r.valid), do: sent_through(r, :valid, r.valid), else: []
    valid ++ sent_through(r, :refused, r.call)
  end

  defp sent_through(r, which, call) do
    call = Map.drop(call, ["action"])

    with {tool, args} <- Verbs.verb_args(r.key, call),
         {:ok, %{key: key}, back} when key == r.key <- Verbs.translate(tool, args) do
      if normalized(r.key, back) == normalized(r.key, call),
        do: [],
        else: [{r.key, r.rule, which, call, back}]
    else
      nil -> []
      _refused when which == :refused -> []
      other -> [{r.key, r.rule, which, call, other |> inspect() |> String.slice(0, 300)}]
    end
  end

  defp spellable?(key), do: Enum.any?(Verbs.entries(), &(&1.key == key))

  # Every hand-kept rule's sentence, on the field it concerns, in the
  # definition the tool is offered with.
  defp missing_rules(defs) do
    for d <- defs,
        entries = Verbs.entries_of(d.function.name),
        entries != [],
        p <- Rules.placements(entries),
        not String.contains?(field_text(d, p.field), p.text),
        uniq: true,
        do: p.rule
  end

  defp field_text(d, :tool), do: d.function.description

  defp field_text(d, field),
    do: get_in(d.function.parameters.properties, [field, :description]) || ""

  # The judge: the old definition as the handler is offered it now.
  defp old_check(key, args) do
    action = Toolkit.action_handler(key)
    spec = Enum.find(Runtime.specs(), &(&1.name == key))
    Toolkit.structure_validate(Family.action_spec(action, spec), args, %{action: action})
  end

  # A fixed false the verb sends is the default the noun call left out.
  defp normalized(key, args) do
    fixed_false = for e <- Verbs.entries(), e.key == key, {f, false} <- e.fixed, do: f
    args = Map.reject(args, fn {k, v} -> v == false and k in fixed_false end)

    case old_check(key, args) do
      {:ok, n} -> {:ok, n}
      {:refused, _w, n} -> {:refused, n}
    end
  end

  # For each entry: the calls its old definition takes and the ones it
  # refuses; the verb side must take and refuse the same, and a call it
  # takes must reach the handler exactly as the old one would.
  defp roundtrip(entries) do
    for e <- entries,
        {label, old} <- cases(e),
        failure = judge(entries, e, label, old),
        failure != nil,
        do: failure
  end

  # The entry the call selects among the (possibly changed) entries.
  defp selected(entries, key, tool, args) do
    Enum.find(entries, fn e ->
      form = if is_binary(args["target"]), do: Address.parse(args["target"]).form

      e.key == key and e.tool == tool and (e.at == [] or Keyword.has_key?(e.at, form)) and
        Enum.all?(e.match, fn {f, v} -> args[f] == v end) and
        Enum.all?(e.given, &Map.has_key?(args, &1)) and
        not Enum.any?(e.absent, &Map.has_key?(args, &1))
    end)
  end

  defp judge(entries, e, label, old) do
    expected = old_check(e.key, old)

    case Verbs.verb_args(e.key, old) do
      nil ->
        if match?({:ok, _}, expected) and spelled?(label),
          do: {e.key, label, "no verb call spells #{inspect(old)}"}

      {tool, args} when tool == e.tool ->
        chosen = selected(entries, e.key, tool, args) || e

        verdict(
          e,
          label,
          old,
          args,
          chosen,
          expected,
          Toolkit.structure_validate(chosen.verb, args, %{})
        )

      {_other, _args} ->
        nil
    end
  end

  defp spelled?(:valid), do: true
  defp spelled?({:without_address, _}), do: true
  defp spelled?(_label), do: false

  defp verdict(e, label, old, args, _chosen, {:ok, _}, {:ok, _}) do
    case Verbs.translate(e.tool, args) do
      {:ok, %{key: k}, back} when k == e.key ->
        if normalized(e.key, back) == normalized(e.key, old),
          do: nil,
          else: {e.key, label, "reaches #{inspect(back)}"}

      other ->
        {e.key, label, "translates to #{other |> inspect() |> String.slice(0, 200)}"}
    end
  end

  defp verdict(_e, _label, _old, _args, _chosen, {:refused, _, _}, {:refused, _, _}), do: nil

  defp verdict(e, label, old, _args, _chosen, {:ok, _}, {:refused, words, _}),
    do:
      {e.key, label,
       "the old definition takes #{inspect(old)}; the verb refuses it: #{String.slice(words, 0, 160)}"}

  # A part the address carries (a thread in correspondence/<n>/<thread>) is
  # read off the target's form, which the definition lists.
  # brain/tools#6's first difference: a reply to a letter may leave out
  # `to`, which the platform fills with whoever the letter came from.
  defp verdict(
         %{key: "letter_send", tool: "reply"},
         _label,
         old,
         _args,
         _chosen,
         {:refused, _, _},
         {:ok, _}
       )
       when not is_map_key(old, "to"),
       do: nil

  defp verdict(e, label, old, args, chosen, {:refused, _, _}, {:ok, _}) do
    unless address_part_missing?(chosen, args),
      do: {e.key, label, "the old definition refuses #{inspect(old)}; the verb takes it"}
  end

  defp address_part_missing?(e, args) do
    caps = for {_form, m} <- e.at, {o, _} <- m, do: o

    case Verbs.translate(e.tool, args) do
      {:ok, _e, back} ->
        match?({:refused, _, _}, old_check(e.key, back)) and
          Enum.any?(caps, &(not Map.has_key?(back, &1)))

      _refused ->
        false
    end
  end

  defp cases(e) do
    base = valid_base(e)
    params = e.old.params

    optional =
      for {f, schema} <- params,
          not Map.has_key?(base, f),
          f not in Verbs.runtime_fields(),
          f not in Verbs.omitted(e),
          f not in Verbs.filled(e),
          f not in ["space", "resident"],
          do: {{:with, f}, Map.put(base, f, value(f, schema))}

    # A required field a shape fills is dropped too: the verb must
    # refuse it in its own names (brain/tools#8).
    dropped =
      for f <- e.old.required,
          Map.has_key?(base, f),
          f not in Verbs.filled(e) or f in shape_filled(e),
          do: {{:without, f}, Map.delete(base, f)}

    # Each optional field an address carries, left out: a call the old
    # definition takes without it has a verb spelling too.
    unaddressed =
      for f <- address_filled(e),
          f not in e.old.required,
          Map.has_key?(base, f),
          not Map.has_key?(@together, {e.key, f}),
          do: {{:without_address, f}, Map.delete(base, f)}

    broken =
      for c <- Enum.find(Runtime.specs(), &(&1.name == e.key)).constraints,
          b = break(c, base, params),
          b != nil,
          do: {{:broken, c}, b}

    [{:valid, base} | optional ++ dropped ++ unaddressed ++ broken]
  end

  # The address fields read off a part of the address the call writes
  # (a capture, not a fixed value or one derived from another part).
  defp address_filled(e) do
    from_at = for {_form, m} <- Enum.take(e.at, 1), {old, src} <- m, is_binary(src), do: old

    from_addr =
      for {_f, forms} <- e.addr, {_form, m} <- forms, {old, src} <- m, is_binary(src), do: old

    Enum.uniq(from_at ++ from_addr)
  end

  defp shape_filled(e) do
    from_at = for {_form, m} <- e.at, {old, _src} <- m, do: old
    from_addr = for {_f, forms} <- e.addr, {_form, m} <- forms, {old, _} <- m, do: old
    Verbs.filled(e) -- (from_at ++ from_addr ++ Map.keys(e.fixed))
  end

  defp valid_base(e) do
    params = e.old.params
    from_address = address_values(e)
    back = Map.new(e.rename, fn {n, o} -> {n, o} end)

    selected =
      Map.new(e.match, fn {f, v} -> {Map.get(back, f, f), v} end)
      |> Map.merge(
        Map.new(e.given, fn f ->
          {Map.get(back, f, f), value(Map.get(back, f, f), params[Map.get(back, f, f)] || %{})}
        end)
      )
      |> Map.take(Map.keys(params))

    base =
      e.old.required
      |> Enum.reject(&Map.has_key?(from_address, &1))
      |> Map.new(&{&1, value(&1, params[&1])})
      |> Map.merge(from_address)
      |> Map.merge(e.fixed)
      |> Map.merge(selected)
      |> Map.merge(shape_values(e))
      |> Map.drop(e.absent |> Enum.map(&Map.get(back, &1, &1)))

    spec = Enum.find(Runtime.specs(), &(&1.name == e.key))
    spec.constraints |> satisfy(base, params) |> satisfy_again(spec.constraints, params)
  end

  defp satisfy_again(base, constraints, params), do: satisfy(constraints, base, params)

  defp satisfy(constraints, base, params) do
    Enum.reduce(constraints, base, fn c, acc ->
      if applies?(c, acc), do: satisfied(c, acc, params), else: acc
    end)
  end

  defp satisfied(%{at_least_one: fs}, acc, params) do
    if Enum.any?(fs, &Map.has_key?(acc, &1)), do: acc, else: put_first(acc, fs, params)
  end

  defp satisfied(%{exactly_one: fs}, acc, params) do
    if Enum.count(fs, &Map.has_key?(acc, &1)) == 1,
      do: acc,
      else: put_first(Map.drop(acc, fs), fs, params)
  end

  defp satisfied(%{all: fs}, acc, params),
    do: Enum.reduce(fs, acc, &Map.put_new(&2, &1, value(&1, params[&1] || %{})))

  defp satisfied(_c, acc, _params), do: acc

  defp put_first(acc, [f | _], params), do: Map.put(acc, f, value(f, params[f] || %{}))

  defp applies?(%{when: {f, :any}}, args), do: Map.has_key?(args, f)
  defp applies?(%{when: {f, values}}, args), do: args[f] in values
  defp applies?(_c, _args), do: true

  defp break(%{when: {f, how}} = c, base, params) do
    trigger =
      case how do
        :any -> value(f, params[f] || %{})
        [v | _] -> v
      end

    break(Map.delete(c, :when), Map.put(base, f, trigger), params)
  end

  defp break(%{all: [f | _]}, base, _params), do: Map.delete(base, f)
  defp break(%{at_least_one: fs}, base, _params), do: Map.drop(base, fs)

  defp break(%{exactly_one: [a, b | _]}, base, params),
    do:
      base
      |> Map.put_new(a, value(a, params[a] || %{}))
      |> Map.put_new(b, value(b, params[b] || %{}))

  defp break(%{at_most_one: [a, b | _]}, base, params),
    do:
      base
      |> Map.put_new(a, value(a, params[a] || %{}))
      |> Map.put_new(b, value(b, params[b] || %{}))

  defp break(_c, _base, _params), do: nil

  defp shape_values(%{shape: :record}), do: %{"path" => "notes/x.md"}
  defp shape_values(%{shape: :feedback}), do: %{"used" => ["bookmark/42"]}
  defp shape_values(%{shape: :writing_slug}), do: %{"slug" => "notes/x"}
  defp shape_values(%{item: :tag}), do: %{"slug" => "x"}
  defp shape_values(%{shape: {:domains, d, _w}}), do: %{d => "x"}
  defp shape_values(%{shape: :ballot}), do: %{"ballot" => %{"bundle" => "x"}}
  defp shape_values(_e), do: %{}

  defp address_values(%{shape: :record}), do: %{}
  defp address_values(%{shape: :writing_slug}), do: %{}
  defp address_values(%{at: []} = e), do: addr_values(e)

  defp address_values(%{at: [{form, m} | _]} = e),
    do: Map.merge(addr_values(e), form_values(e, form, m))

  defp addr_values(e) do
    for {_f, [{form, m} | _]} <- e.addr, reduce: %{} do
      acc -> Map.merge(acc, form_values(e, form, m))
    end
  end

  defp form_values(_e, :reply, _m), do: %{"thread" => "threads/x", "in_reply_to" => 5}
  defp form_values(_e, :url, m), do: Map.new(m, fn {o, _} -> {o, "https://example.org/x"} end)

  defp form_values(e, form, m) do
    caps = template_caps(form)
    params = e.old.params

    Enum.reduce(m, %{}, fn
      {o, {:value, v}}, acc ->
        Map.put(acc, o, v)

      {o, {:join, parts}}, acc ->
        Map.put(acc, o, Enum.map_join(parts, "/", &to_string(caps[&1] || "x")))

      {o, {:task_of, _}}, acc ->
        Map.put(acc, o, 12)

      {o, cap}, acc ->
        Map.put(acc, o, cap_for(params[o], caps[cap], form))
    end)
  end

  defp cap_for(%{enum: [first | _]}, _cap, _form), do: first
  defp cap_for(%{type: "integer"}, cap, _form) when is_integer(cap), do: cap
  defp cap_for(%{type: "integer"}, _cap, _form), do: 3
  defp cap_for(_schema, nil, :house_path), do: "threads/x"
  defp cap_for(_schema, nil, _form), do: "notes/x.md"
  defp cap_for(_schema, cap, _form), do: cap

  defp template_caps(form) do
    case Address.template(form) do
      nil ->
        %{}

      t ->
        ~r/\{([a-z_]+)(?::([a-z]+))?\*?\}/
        |> Regex.scan(t)
        |> Map.new(fn
          [_, n] -> {n, "x"}
          [_, n, k] -> {n, cap_value(k)}
        end)
    end
  end

  defp cap_value("int"), do: 3
  defp cap_value("step"), do: "12.3"
  defp cap_value("question"), do: "12.3/q1"
  defp cap_value("day"), do: "2026-12-01"
  defp cap_value("notice"), do: "write:3"
  defp cap_value(_), do: "x"

  defp value(_f, %{enum: [v | _]}), do: v
  defp value(_f, %{type: "integer"} = s), do: max(Map.get(s, :minimum, 3), 3)
  defp value(_f, %{type: "boolean"}), do: true
  defp value(_f, %{type: "array", items: %{type: "string"}}), do: ["x"]
  defp value(_f, %{type: "array"}), do: []
  defp value(_f, %{type: "object"}), do: %{}
  defp value(_f, _s), do: "x"
end

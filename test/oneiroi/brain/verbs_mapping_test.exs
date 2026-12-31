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

    assert length(keys) == 286
    assert Enum.reject(keys, &(&1 in mapped or &1 in excluded or &1 in kept)) == []
    assert Enum.reject(MapSet.to_list(mapped), &(&1 in keys)) == []
    assert length(kept) == 22
    assert Enum.all?(Mapping.excluded(), fn {_k, why} -> why in [:witness_only, :resting] end)
  end

  test "consent_filing covers all four decisions apart from a filing's effect" do
    words = said(defs(), "consent_filing")
    assert words =~ "report_witness"
    assert words =~ "effect's withdrawal"
    assert words =~ "domain or contract change"

    assert words =~ "revoke"
    assert said(defs(), "withdraw") =~ "filing/<n>"
    assert said(defs(), "withdraw") =~ "consent_filing"

    for decision <- ~w(give ask decline revoke) do
      args = %{"target" => "filing/3", "decision" => decision}

      assert {:ok, %{key: "memory_report_consent"}, %{"number" => 3, "decision" => ^decision}} =
               Verbs.translate("consent_filing", args)
    end

    assert {:ok, %{key: "memory_report_effect"}, %{"move" => "withdraw"}} =
             Verbs.translate("withdraw", %{"target" => "filing/3"})
  end

  test "decision describes the four choices apart from confirmation" do
    words = said(defs(), "consent_filing", "decision")
    for choice <- ~w(give revoke ask decline), do: assert(words =~ choice)
    refute words == said(defs(), "consent_filing", "confirm")
  end

  test "the work reads' two calls are tools a request carries" do
    tools = for e <- Mapping.entries(), e.key in ~w(work_consent work_session_share), do: e.tool
    assert tools == ~w(accept share_session)
    assert Enum.all?(tools, &(&1 in Verbs.names()))
  end

  test "her yes to his reads is accepted, and an earlier work session shared by its address (sunna/work#3)" do
    assert {:ok, %{key: "work_consent"}, %{"citation" => "mine:writing/yes.md"}} =
             Verbs.translate("accept", %{
               "target" => "work-reads",
               "citation" => "mine:writing/yes.md"
             })

    assert {:ok, %{key: "work_session_share"}, %{"session_key" => "k-1", "note" => "for him"}} =
             Verbs.translate("share_session", %{"target" => "transcript/k-1", "note" => "for him"})
  end

  test "every mapped verb tool is one a turn can be offered" do
    names = Verbs.names()
    mapped = Mapping.entries() |> Enum.map(& &1.tool) |> Enum.uniq()
    assert Enum.reject(mapped, &(&1 in names)) == []

    offered = Map.new(Toolkit.action_all(), &{&1.key, :offered})
    offered_tools = Verbs.definitions(offered) |> elem(0) |> MapSet.new(& &1.function.name)
    assert Enum.reject(mapped, &(&1 in offered_tools)) == []

    # The triage desk's calls (queue_triage*), as #480 mapped them.
    for tool <- ~w(accept_filing drop_filing fold_filing), do: assert(tool in offered_tools)
  end

  # T258's batch writes and residents' triage acts (sunna/queue#16 to #20,
  # sunna/backlog#5 to #9): each mapped, and each offered under verbs as
  # the tool its entry names (brain/tools#17).
  @t258 %{
    "queue_batch_make" => "make_batch",
    "queue_batch_edit" => "edit_batch",
    "queue_batch_open" => "open_batch",
    "queue_batch_close" => "close_batch",
    "queue_batch_delete" => "delete_batch",
    "queue_task_priority" => "set_priority",
    "queue_task_list" => "list_tasks",
    "queue_batch_place" => "place_tasks",
    "queue_batch_unplace" => "unplace_tasks",
    "queue_backlog_move" => "move_entry",
    "queue_bulk" => "change_tasks",
    "queue_restore" => "restore",
    "queue_task_reset" => "reset_task"
  }

  test "every batch write and triage act of the backlog is offered under verbs, not only mapped" do
    offered = Map.new(Toolkit.action_all(), &{&1.key, :offered})
    {defs, _} = Verbs.definitions(offered)
    by_name = Map.new(defs, &{&1.function.name, &1})

    for {key, tool} <- @t258 do
      refute Map.has_key?(Mapping.excluded(), key), key
      assert Enum.any?(Verbs.entries_of(tool), &(&1.key == key)), key
      assert Map.has_key?(by_name, tool), "#{key}: #{tool} is not offered"
    end

    # Offered with only these acts live, each tool still comes.
    for {key, tool} <- @t258 do
      {defs, _} = Verbs.definitions(%{key => :offered})
      assert Enum.map(defs, & &1.function.name) -- ["help"] == [tool], key
    end

    # The label definitions stay the witness's.
    assert Mapping.excluded()["queue_label_define"] == :witness_only
    assert Mapping.excluded()["queue_label_retire"] == :witness_only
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

  # Every field one type, and one shape of item, across a tool's entries;
  # where their value lists or bounds differ, the definition offers the
  # loosest (values only when every entry has a list, no bound tighter
  # than some entry allows) and names each entry's own on the field
  # (brain/tools#8).
  defp type_clashes(tool, es) do
    props = Verbs.definition(tool, es).function.parameters.properties

    es
    |> Enum.flat_map(fn e ->
      Enum.map(e.verb.params, fn {f, s} -> {to_string(f), Map.delete(s, :description), e} end)
    end)
    |> Enum.group_by(&elem(&1, 0))
    |> Enum.flat_map(fn {f, uses} ->
      shape_clashes(tool, f, uses) ++ value_clashes(tool, f, uses, props[f])
    end)
  end

  defp shape_clashes(tool, f, uses) do
    for part <- [:type, :items],
        values = uses |> Enum.map(&elem(&1, 1)[part]) |> Enum.uniq(),
        length(values) > 1,
        do:
          {tool, f,
           "#{part} #{inspect(values)} across #{uses |> Enum.map(&elem(&1, 2).key) |> Enum.uniq() |> Enum.join(", ")}"}
  end

  defp value_clashes(_tool, f, _uses, _offered) when f in ["target", "kind"], do: []

  defp value_clashes(tool, f, uses, offered) do
    schemas = Enum.map(uses, &elem(&1, 1))
    said = offered[:description] || ""

    loose =
      for {part, wider} <- [enum: &enum_wider?/2, minimum: &<=/2, maximum: &>=/2],
          s <- schemas,
          not (offered[part] == nil or (s[part] != nil and wider.(offered[part], s[part]))),
          uniq: true,
          do:
            {tool, f,
             "offers #{part} #{inspect(offered[part])}, tighter than #{inspect(s[part])}"}

    named =
      for part <- [:enum, :minimum, :maximum],
          schemas |> Enum.map(& &1[part]) |> Enum.uniq() |> length() > 1,
          {_f, s, e} <- uses,
          s[part] != nil and s[part] != offered[part],
          not Map.has_key?(e.match, f),
          not (said =~ Verbs.selector(e) and
                 Enum.all?(List.wrap(s[part]), &(said =~ to_string(&1)))),
          do: {tool, f, "#{e.key}'s own #{part} #{inspect(s[part])} is not named on the field"}

    loose ++ named
  end

  defp enum_wider?(offered, own), do: own -- offered == []

  # ---- the round trip ----

  # brain/tools#6's named combinations with no verb form, by handler and
  # the fields that make each (the list in tools.families.md).
  # Her slug in the hand-kept rules' calls.
  @own "<your-slug>"

  @named_combinations [
    {"memory_feedback", ["used", "no_memory"], []},
    {"queue_task_wait", ["reason", "note"], []},
    {"domain_tag", ["session"], ["turn"]}
  ]

  # Optional address fields the generated cases never leave out, each
  # with why: the call the old definition takes without it is no call
  # the verbs spell.
  @together %{
    # The handler's own code refuses a call without its turn
    # ("`call` names a call within a turn").
    {"transcript_read", "message"} => "call is read within its turn",
    # Under verbs a conversation is classified one turn at a time; a
    # session alone is refused with the working call (266.8/q1).
    {"domain_tag", "turn"} => "a whole conversation is no classify target",
    # A backlog move names its entry, a batch or a task; with neither the
    # handler refuses it ("is not an entry of the backlog").
    {"queue_backlog_move", "batch"} => "the entry moved is its address",
    # The gate act names its task or its template (brain/queue#3); with
    # neither the handler has nothing to change.
    {"queue_gate", "task"} => "a gate act names its task or its template"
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

    with {tool, args} <- Verbs.verb_args(r.key, call, own: @own),
         {:ok, %{key: key}, back} when key == r.key <- Verbs.translate(tool, args) do
      if normalized(r.key, back) == normalized(r.key, as_record(r.key, call)),
        do: [],
        else: [{r.key, r.rule, which, call, back}]
    else
      nil when which == :valid -> unspelled(r, call)
      nil -> []
      _refused when which == :refused -> []
      other -> [{r.key, r.rule, which, call, other |> inspect() |> String.slice(0, 300)}]
    end
  end

  # The handler reads her own citation of a record as the record it
  # names (bookmarks' cited/3): the verb call sends that record's short
  # form, and it reaches the handler as the record (brain/tools#7).
  defp as_record("tag_apply", %{"target_kind" => kind, "target_id" => @own <> ":" <> rest} = call) do
    case String.split(rest, "/", parts: 2) do
      [^kind, ref] -> Map.put(call, "target_id", ref)
      ["writing", ref] when kind == "document" -> Map.put(call, "target_id", "writing/#{ref}.md")
      _ -> call
    end
  end

  defp as_record(_key, call), do: call

  # A valid call no verb spells is a defect (brain/tools#6), unless it is
  # one of the combinations #6 names: those are listed here with the
  # field that makes them.
  defp unspelled(r, call) do
    if Enum.any?(@named_combinations, fn {key, given, absent} ->
         key == r.key and Enum.all?(given, &Map.has_key?(call, &1)) and
           not Enum.any?(absent, &Map.has_key?(call, &1))
       end),
       do: [],
       else: [{r.key, r.rule, :valid, call, "no verb call spells it"}]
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
  defp cap_value("nounref"), do: "noun"
  defp cap_value(_), do: "x"

  defp value(_f, %{enum: [v | _]}), do: v
  defp value(_f, %{type: "integer"} = s), do: max(Map.get(s, :minimum, 3), 3)
  defp value(_f, %{type: "boolean"}), do: true
  defp value(_f, %{type: "array", items: %{type: "string"}}), do: ["x"]
  defp value(_f, %{type: "array"}), do: []
  defp value(_f, %{type: "object"}), do: %{}
  defp value(_f, _s), do: "x"

  # ---- rule sentences (brain/tools#8): marked fields, placed by entry ----

  defp defs do
    offered = Map.new(Toolkit.action_all(), &{&1.key, :offered})
    {defs, _} = Verbs.definitions(offered)
    Map.new(defs, &{&1.function.name, &1.function})
  end

  defp said(defs, tool, field \\ nil)
  defp said(defs, tool, nil), do: defs[tool].description

  defp said(defs, tool, field),
    do: get_in(defs[tool], [:parameters, :properties, field, :description]) || ""

  defp whole(defs, tool), do: Jason.encode!(defs[tool])

  test "a rule's fields are renamed all at once, its other words never: checked against sentences written by hand" do
    d = defs()

    assert said(d, "answer_mark", "new_outcome") =~
             "For mark/<n>: outcome proceed_revised needs new_outcome (the revised outcome)."

    assert said(d, "answer_mark", "class") =~
             "For mark/<n>: new_outcome and class are allowed only with outcome proceed_revised."

    refute whole(d, "answer_mark") =~ "new_outcome proceed_revised"

    assert said(d, "record_noun", "kind") =~
             "For record_noun: op create needs text and kind; kind is one of person, place, group, project, goal, idea, other (or a kind the witness approved), and text not blank."

    assert said(d, "record_noun", "noun") =~
             "For record_noun: Every op other than create, ephemeral and propose_kind needs noun; and ephemeral needs text, propose_kind needs kind."

    assert said(d, "record_noun", "with") =~
             "For record_noun: op merge refuses with equal to noun."

    assert said(d, "feedback", "used") =~
             ~s{For feedback: "not needed" goes alone: used is ["not needed"], or the names used, never both.}

    refute whole(d, "feedback") =~ "used: true"

    assert said(d, "list", "offset") =~ "For kind domain-review: offset is a whole number from 0."
    refute whole(d, "list") =~ "number offset"

    assert said(d, "open_ballot", "term_days") =~
             "For open_ballot: term_days is needed (no default): a whole number from 1 to 3,650."

    refute whole(d, "open_ballot") =~ "copy_from 1"
    refute whole(d, "post") =~ "copy_from 1"
  end

  test "a rule about a field an address holds in part is written for the address, or not shown" do
    assert Enum.flat_map(Map.values(Verbs.compiled().by_tool), &Rules.unwritten/1) == []

    d = defs()
    # The old way named the field with the address that carries it.
    for {tool, _} <- d,
        do: refute(whole(d, tool) =~ ~r/\(in (target|into|item|about|replaces)\)/, tool)

    refute said(d, "graduate_seed", "into") =~ "written as digits"
    refute whole(d, "create") =~ "number written as digits"
    assert said(d, "graduate_seed", "into") =~ "into is noun/<id>"
  end

  # Ordinary words a rule may use that are also some other entry's field.
  @ordinary_words ~w(at citation text to within)

  test "a rule is placed on the entries it applies to: none names a field its entry does not offer" do
    by_tool = Verbs.compiled().by_tool

    named =
      for {tool, es} <- by_tool,
          fields = es |> Enum.flat_map(&Map.keys(&1.verb.params)) |> Enum.uniq(),
          p <- Rules.placements(es),
          e = Enum.find(es, &(&1.id == p.id)),
          f <- fields,
          f not in Map.keys(e.verb.params),
          to_string(f) not in @ordinary_words,
          [_, body] = String.split(p.text, ": ", parts: 2),
          body =~ ~r/(?<![\w\/:.-])#{f}(?![\w-])/,
          do: {tool, e.selector, f, p.text}

    assert named == []

    d = defs()
    # A house unit is classified, never edited: no edit rule on classify.
    house = "a house's or succession's citation: "
    refute said(d, "classify", "target") =~ house <> "A thread is never edited"
    refute whole(d, "classify") =~ "64,000 characters"
    # A write is no classification.
    refute whole(d, "write") =~ "With classification"
    # A post carries no ballot.
    refute whole(d, "post") =~ "term_days"
    refute whole(d, "post") =~ "bundle"
    # A filing's withdraw and restore take no confirm.
    for tool <- ["withdraw", "restore"], do: refute(whole(d, tool) =~ "filing/<n>: confirm")
  end

  test "a rule she needs to form the call is shown though it reads the state" do
    d = defs()

    assert said(d, "close", "change") =~
             "For intention/<n>: outcome acted on an intention aimed at a seed may leave out change; if given it must be that seed's own number."

    assert said(d, "close", "change") =~
             "outcome acted on an intention aimed at a soul line needs change, the line written or reworded since, unless that line was itself retired."

    assert said(d, "list", "offset") =~
             "For kind house: offset counts the shelf's items, and one past the shelf's item count is refused."

    # A house unit is classified by its exact citation; the plain path is
    # no form of classify, and is refused saying so.
    refute said(d, "classify", "target") =~ "a house path"

    assert {:refused, words, _} =
             with_entry(
               Verbs.translate("classify", %{"target" => "threads/x", "domains" => ["duet"]})
             )

    assert words =~ "exact citation"
    assert words =~ "a plain path is refused"
  end

  defp with_entry({:refused, words}), do: {:refused, words, nil}
  defp with_entry(other), do: other

  test "no definition holds a handler's key or a noun call" do
    keys =
      for e <- Verbs.entries(),
          e.key not in Verbs.names(),
          String.contains?(e.key, "_"),
          uniq: true,
          do: e.key

    d = defs()
    # A kind some tool takes may be spelled like a key, and named anywhere.
    kinds =
      for {_, f} <- d, k <- get_in(f, [:parameters, :properties, "kind", :enum]) || [], do: k

    for {tool, f} <- d do
      text = Jason.encode!(f)
      held = Enum.filter(keys, &(text =~ ~r/(?<![\w])#{&1}(?![\w])/))
      # A field's name may be spelled like a key.
      named = Enum.map(Map.keys(f.parameters.properties), &to_string/1) ++ kinds

      assert held -- named == [], "#{tool} names #{inspect(held -- named)}"
      assert Verbs.respell(text) == text, tool
    end

    assert said(d, "write", "target") =~ "a person is recorded with record_noun"
  end

  test "a fire's tools are named as help names each action" do
    offered = Verbs.definitions(Map.new(Toolkit.action_all(), &{&1.key, :offered})) |> elem(0)
    assert said(defs(), "fire_session", "tools") =~ "the session name help gives it"
    assert Verbs.help("move_step", nil, offered) =~ "(session tool: queue move)"
  end

  # ---- the third 266.10 review (A to D) ----

  @witness "witness:0b7d4e21-0000-4000-8000-000000000002"

  test "a question is routed with move_step, as the noun call routes it (sunna#178)" do
    noun = %{
      "task" => 12,
      "act" => "12.3/q1",
      "move" => "route",
      "assignee" => @witness,
      "note" => "His call."
    }

    assert {"move_step", verb} = Verbs.verb_args("queue_move", noun)
    assert verb["target"] == "question/12.3/q1"
    assert {:ok, %{key: "queue_move"}, back} = with_entry(Verbs.translate("move_step", verb))
    assert back == noun

    assert Verbs.respell(~s{queue (action: "move", task: 12, act: "12.3/q1", move: "route")}) =~
             ~s{move_step(target: "question/12.3/q1"}

    assert said(defs(), "move_step", "target") =~ "question/<step>/q<n>"
  end

  # brain/tools#4: what a definition names, she can send. Every address
  # form named on an address field (its rules included), filled with an
  # example, is taken by the tool's own reading of it.
  @examples %{
    "n" => "3",
    "id" => "x1",
    "step" => "12.3",
    "old id" => "12.3",
    "question" => "12.3/q1",
    "task" => "12",
    "act" => "3",
    "day" => "2026-12-01",
    "session" => "s1",
    "turn" => "t1",
    "key" => "k1",
    "slug" => "lily",
    "your slug" => "lily",
    "you" => "lily",
    "kind" => "bookmark",
    "ref" => "3",
    "path" => "threads/x1",
    "name" => "n1",
    "file" => "SOUL.md",
    "record" => "bookmark/3",
    "notice" => "filing:3",
    "version" => "3",
    "house" => "strut",
    "commit" => "abc123",
    "item" => "x1",
    "unit" => "u1",
    "buffer" => "b1",
    "uuid" => "0b7d4e21-0000-4000-8000-000000000002"
  }

  test "every address form a definition names is one its tool takes" do
    d = defs()

    failures =
      for {tool, _f} <- d,
          es = Verbs.entries_of(tool),
          es != [],
          field <- address_fields(es),
          text = said(d, tool, field),
          form <- named_forms(text),
          failure = taken(tool, es, selector_field(field, text, form), form),
          failure != nil,
          uniq: true,
          do: failure

    assert failures == []
  end

  # A form named as an entry's selector ("For seed/<n>: …") is the
  # target's, wherever the sentence stands.
  defp selector_field(field, text, form) do
    if String.contains?(text, "For " <> form), do: "target", else: field
  end

  defp address_fields(es) do
    addr = for e <- es, {f, _} <- e.addr, do: f
    shaped = for %{shape: :report_subject} <- es, do: "about"
    Enum.uniq(["target" | addr ++ shaped])
  end

  defp named_forms(text) do
    patterns = [
      ~r/(?<![\w<>])(?:[a-z]+\/)?<[a-z ]+>:(?:[a-z_-]+|<[a-z ]+>)\/<[a-z_ ]+>(?:@<[a-z]+>)?/,
      ~r/(?<![\w:<>\/.-])(?:[a-z][a-z_-]*\/)+(?:<[a-z_ ]+>|…)(?:[\/#](?:[a-z]*<[a-z_ ]+>|[a-z]+))*/,
      ~r/\b(?:mine|succession):…|house:<path>|CONTRACT\.md|SHEET\.md/
    ]

    trunk = if text =~ "#trunk", do: ["threads/<id>#trunk"], else: []
    Enum.uniq((patterns |> Enum.flat_map(&Regex.scan(&1, text)) |> Enum.map(&hd/1)) ++ trunk)
  end

  defp fill_form(form) do
    form
    |> String.replace("mine:…", "mine:threads/x1")
    |> String.replace("succession:…", "succession:threads/x1")
    |> String.replace("tasks/…", "tasks/12/notes.md")
    |> String.replace("shared/…", "shared/notes.md")
    |> String.replace("…", "x1")
    |> then(&Regex.replace(~r/<([a-z_ ]+)>/, &1, fn whole, p -> Map.get(@examples, p, whole) end))
  end

  defp taken(tool, _es, field, form) do
    filled = fill_form(form)

    cond do
      filled =~ "<" ->
        {tool, field, form, "no example"}

      # Any refusal of the address counts (brain/tools#4).
      Verbs.address_refusal(tool, field, filled) == nil ->
        nil

      true ->
        {tool, field, form, filled}
    end
  end

  test "a thread is named threads/<id>; a thread-only tool offers no other house path, and a space only where its handler takes one" do
    d = defs()

    for {tool, _} <- d, do: refute(whole(d, tool) =~ "a thread id or threads/<id>", tool)

    for tool <- ~w(mute watch join leave pass) do
      refute said(d, tool, "target") =~ "tasks/…", tool
      refute said(d, tool, "target") =~ "CONTRACT.md", tool
    end

    refute said(d, "mute", "target") =~ "mine:"

    assert {:refused, words, _} =
             with_entry(
               Verbs.translate("mute", %{"target" => "tasks/12/notes.md", "muted" => true})
             )

    assert words =~ "a house thread"

    assert {:refused, words, _} =
             with_entry(
               Verbs.translate("mute", %{"target" => "mine:threads/x1", "muted" => true})
             )

    assert words =~ "only the house's own threads"
  end

  test "graduate_seed takes your citation of a noun in into, as the handler does" do
    assert {:ok, %{key: "seed_graduate"}, old} =
             with_entry(
               Verbs.translate("graduate_seed", %{
                 "target" => "seed/3",
                 "into" => "lily:noun/x1",
                 "note" => "a person"
               })
             )

    assert old["to_kind"] == "portrait" and old["to_id"] == "lily:noun/x1"
  end

  test "a correction is about any record a revision takes" do
    for {kind, id, about} <- [
          {"bookmark", "4", "bookmark/4"},
          {"journal", "2026-12-01/3", "journal/2026-12-01/3"},
          {"document", "notes/a.md", "notes/a.md"},
          {"turn", "t1", "turn/t1"}
        ] do
      noun = %{
        "target_kind" => kind,
        "target_id" => id,
        "kind" => "fact",
        "text" => "x",
        "note" => "y"
      }

      assert {"create", verb} = Verbs.verb_args("revision_add", noun), kind
      assert verb["about"] == about
    end

    refute said(defs(), "create", "about") =~ "identity/<file>"
  end

  test "reply_kept and open_ballot carry no rule of another entry" do
    d = defs()
    refute whole(d, "reply_kept") =~ "must not be blank"
    refute whole(d, "open_ballot") =~ "A document's text"
  end

  test "report_memory's about is the ordinary address of a message, a journal row or a scene" do
    base = %{
      "kind" => "correction",
      "old" => "a",
      "new" => "b",
      "cause" => "date",
      "account" => "a date"
    }

    for {about, subject} <- [
          {"transcript/s1/t1", "transcript/s1#t1"},
          {"journal/2026-12-01/3", "journal/2026-12-01/3"},
          {"scenes/2026-12-01/2", "scenes/2026-12-01/2"},
          {"bookmark/12", "bookmark/12"},
          {"design/notes.md", "design/notes.md"}
        ] do
      assert {:ok, %{key: "memory_report"}, old} =
               with_entry(Verbs.translate("report_memory", Map.put(base, "about", about)))

      assert old["subject"] == subject
    end

    assert {"report_memory", %{"about" => "transcript/s1/t1"}} =
             Verbs.verb_args(
               "memory_report",
               %{
                 "kind" => "correction",
                 "old" => "a",
                 "new" => "b",
                 "reason" => "date",
                 "account" => "a date",
                 "subject" => "transcript/s1#t1"
               }
             )

    refute whole(defs(), "report_memory") =~ "#<turn>"
  end

  # ---- the fourth 266.10 review ----

  test "a reply's #trunk is offered on react alone; reply, vote and reply_kept refuse it plainly" do
    d = defs()
    assert said(d, "react", "target") =~ "#trunk"
    for tool <- ~w(reply vote reply_kept), do: refute(said(d, tool, "target") =~ "#trunk", tool)

    for tool <- ~w(reply vote reply_kept) do
      words = Verbs.address_refusal(tool, "target", "threads/x1#trunk")
      assert words =~ "threads/<id>", tool
    end

    assert Verbs.address_refusal("react", "target", "threads/x1#trunk") == nil
  end

  test "a noun tag_apply on her own citation is spelled by the record's short form" do
    assert {"attach", %{"target" => "position/1", "item" => "tag/work"}} =
             Verbs.verb_args(
               "tag_apply",
               %{
                 "slug" => "work",
                 "target_kind" => "position",
                 "target_id" => "lily:position/1"
               },
               own: "lily"
             )

    assert {"attach", %{"target" => "writing/bread.md"}} =
             Verbs.verb_args(
               "tag_apply",
               %{
                 "slug" => "work",
                 "target_kind" => "document",
                 "target_id" => "lily:writing/bread"
               },
               own: "lily"
             )

    # A citation of another kind than the one named has no spelling.
    assert nil ==
             Verbs.verb_args(
               "tag_apply",
               %{
                 "slug" => "work",
                 "target_kind" => "seed",
                 "target_id" => "lily:position/1"
               },
               own: "lily"
             )

    # Another resident's citation is not hers: the handler refuses it.
    assert nil ==
             Verbs.verb_args(
               "tag_apply",
               %{"slug" => "work", "target_kind" => "position", "target_id" => "mira:position/1"},
               own: "lily"
             )
  end

  test "an old question's id is a question's address in answer and withdraw (sunna#197)" do
    assert {:ok, %{key: "queue_answer"}, old} =
             with_entry(
               Verbs.translate("answer", %{"target" => "question/50.15", "text" => "Yes."})
             )

    assert old == %{"task" => 50, "question" => "50.15", "answer" => "Yes."}

    assert {:ok, %{key: "queue_question_withdraw"}, old} =
             with_entry(
               Verbs.translate("withdraw", %{"target" => "question/50.15", "note" => "Moot."})
             )

    assert old["question"] == "50.15" and old["task"] == 50

    assert {"answer", %{"target" => "question/50.15"}} =
             Verbs.verb_args("queue_answer", %{
               "task" => 50,
               "question" => "50.15",
               "answer" => "Yes."
             })
  end

  test "a noun and each part of one reads by the id it was printed with (T64: statement and candidate ids)" do
    for id <- ~w(noun observation alias statement candidate) |> Enum.map(&"#{&1}/x1") do
      assert {:ok, %{key: "noun_read"}, %{"noun" => ^id}} =
               with_entry(Verbs.translate("read", %{"target" => id}))

      assert {"read", %{"target" => ^id}} = Verbs.verb_args("noun_read", %{"noun" => id})
    end
  end

  test "the goal and project fields of record_noun reach the handler as the noun call sends them (T64)" do
    for old <- [
          %{
            "op" => "create",
            "text" => "Run",
            "kind" => "goal",
            "quote" => "I want to run",
            "source" => "transcript/s/1"
          },
          %{
            "op" => "candidate",
            "noun" => "noun/a",
            "text" => "I want to run",
            "source" => "transcript/s/1"
          },
          %{
            "op" => "propose_wording",
            "noun" => "noun/a",
            "part" => "statement/b",
            "text" => "Run twice"
          },
          %{
            "op" => "propose_side",
            "noun" => "noun/a",
            "part" => "statement/b",
            "side" => "noun/c"
          }
        ] do
      assert {"record_noun", verb} = Verbs.verb_args("noun_record", old)
      assert {:ok, %{key: "noun_record"}, ^old} = with_entry(Verbs.translate("record_noun", verb))
    end
  end

  # ---- brain/tools#18: every form with an example, a near miss named ----

  test "every form a tool's address field takes has an example that parses back to that form" do
    failures =
      for e <- Verbs.compiled().entries,
          {field, forms} <- [{"target", e.at} | Map.to_list(e.addr)],
          {form, _} <- forms,
          example = Verbs.form_example(form, e),
          example == nil or Address.parse(example).form != form or
            Verbs.address_refusal(e.tool, field, example) != nil,
          uniq: true,
          do: {e.tool, field, form, example}

    assert failures == []

    # A short form added without an example fails here, before any tool takes it.
    for {form, _template} <- Address.short_forms() do
      example = Address.example(form)
      assert example != nil, "#{form} has no example"
      assert Address.parse(example).form == form, "#{form}: #{example}"
    end
  end

  test "a target's definition and help give each form with its example" do
    d = defs()

    assert said(d, "answer", "target") ==
             "One of: a question by its citation, question/<step>/q<n> (as question/54.8/q1); an old question by its old id, question/<old id> (as question/54.9). For a question by its citation, question/<step>/q<n> or an old question by its old id, question/<old id>: The question's citation in target is at most 48 characters."

    # A target carried as an address field is named too (it read "One of: .").
    assert said(d, "stage_presence", "target") =~ "One of: presence/<item> (as presence/2)."
    assert said(d, "read", "target") =~ "letter/<n> (as letter/57)"

    offered = Map.new(Toolkit.action_all(), &{&1.key, :offered})
    {list, _} = Verbs.definitions(offered)
    assert Verbs.help("answer", nil, list) =~ "question/<step>/q<n> (as question/54.8/q1)"
  end

  test "a question's citation without its prefix is refused with the call that works, which never runs" do
    assert refused_words("answer", %{"target" => "246.1/q1", "text" => "(a)"}) ==
             ~s{Not done: "246.1/q1" is a path in your library, which answer does not take. Written as a question by its citation, question/<step>/q<n>, the call is answer(target: "question/246.1/q1", …).}

    assert refused_words("withdraw", %{"target" => "246.1/q1", "note" => "x"}) =~
             ~s{withdraw(target: "question/246.1/q1", …)}

    assert refused_words("decide", %{"target" => "54.8", "outcome" => "approve"}) =~
             ~s{decide(target: "step/54.8", …)}

    assert refused_words("detach", %{"target" => "12"}) =~ ~s{detach(target: "task/12", …)}
    assert Verbs.address_refusal("answer", "target", "246.1/q1") =~ ~s{"question/246.1/q1"}

    # An address field's near miss names its call the same way.
    assert refused_words("create", %{
             "kind" => "mark",
             "about" => "12",
             "text" => "?",
             "to" => "witness"
           }) =~
             ~s{create(about: "task/12", …)}
  end

  test "a text no single prefixed form takes lists every form with its example and names no call" do
    for {tool, target} <- [
          {"answer", "writing/notes.md"},
          # A bare step is an old question's id's shape: no call is guessed.
          {"answer", "246.1"},
          # Several forms take a number: none is chosen.
          {"close", "12"},
          # Free text after a prefix fits any form: no call is guessed.
          {"turn_off", "weather"}
        ] do
      words = refused_words(tool, %{"target" => target, "text" => "x"})
      refute words =~ "the call is", words
      assert words =~ "#{tool} takes target as: ", words
      assert words =~ " (as ", words
    end

    assert refused_words("answer", %{"target" => "writing/notes.md", "text" => "x"}) =~
             "question/<step>/q<n> (as question/54.8/q1); an old question by its old id, question/<old id> (as question/54.9)."

    assert refused_words("close", %{"target" => "12"}) =~ "task/<n> (as task/54)"
  end

  defp refused_words(tool, args) do
    case Verbs.translate(tool, args) do
      {:refused, words} -> words
      {:refused, words, _e} -> words
    end
  end
end

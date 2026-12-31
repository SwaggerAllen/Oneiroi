defmodule Oneiroi.Brain.Toolkit.Structure do
  @moduledoc """
  The structural check (brain#182 to #186): one step at the head of the
  one path every call takes (`Oneiroi.Brain.Tools.execute/4`), reading
  the definition the model was offered and the constraints its spec
  declares, and refusing a call with any of five faults before anything
  of it runs:

  1. an unknown key: one the offered definition does not name (`turn` is
     reserved for runtime attribution when the action has no argument of
     that name, brain#183);
  2. a missing required key: absent, null, or text that is blank;
  3. a broken constraint (`together`, `one_of`, `at_most_one`, `when`,
     brain#184, brain#215);
  4. a wrong shape: a type or enum the coercion table (brain#186)
     neither accepts nor normalizes;
  5. a value past its bound (brain/tools#19): text longer, or a list
     holding more, than a hand-kept rule of the definition states, the
     bounds given by the caller in the context (`:bounds`), read off
     those rules (`Oneiroi.Brain.Tools.Verbs.Rules.bounds/1`).

  It descends wherever the schema declares structure: every item of an
  array that declares `items`, and every object that declares
  `properties`; an object declared with none is a free map. Declared
  bounds (`minimum`, `maximum`) and formats stay the tools' own, and so
  does every fault the definition cannot see; a handler keeps its own
  length checks behind the fifth fault.

  A call that passes runs on its arguments as normalized: digits for a
  whole number, a number or a boolean where text is wanted, and, where
  the spec's `coerce` says the tool read them so before the check, `#12`
  for a number (`:hash`), `"true"` or `"false"` for a boolean
  (`:bool_text`) and one value for a list (`:wrap`).

  Every refusal is rendered here, in one form (brain#185): the `Not done:
  ` prefix and a fixed opening no other answer uses (`opening/0`, which
  janus#11 counts as a failed call), every fault by its path in the
  definition's spelling, the type of each parameter at fault, the tool's
  parameters by name, one recovery hint, scoped wake references and an
  example when it passes the same definition.
  """

  require Logger

  alias Oneiroi.Brain.Toolkit.Action
  alias Oneiroi.Brain.Toolkit.Args
  alias Oneiroi.Brain.Toolkit.Spec

  @opening "the tool was not run, because the call does not fit its definition."

  @doc "The fixed opening of every structural refusal, prefix included: what janus#11 counts it by."
  @spec opening() :: String.t()
  def opening, do: Args.not_done() <> @opening

  @typedoc "One fault the check found."
  @type fault ::
          {:unknown, String.t(), term(), String.t() | nil, map()}
          | {:missing, String.t(), map()}
          | {:shape, String.t(), term(), map()}
          | {:constraint, Spec.constraint(), [String.t()]}
          | {:long, String.t(), non_neg_integer(), pos_integer(), term(), map()}

  @doc """
  Checks `args` (a decoded object) against the definition `spec` offers
  and its constraints: `{:ok, normalized}` for a call that fits, else
  `{:refused, words}`.
  """
  @spec check(Spec.t(), map()) :: {:ok, map()} | {:refused, String.t()}
  def check(spec, args), do: check(spec, args, %{})

  def check(spec, args, context) do
    case validate(spec, args, context) do
      {:refused, words, _} -> {:refused, words}
      ok -> ok
    end
  end

  @doc false
  def validate(spec, args, context) do
    {params, normalized, faults} = inspect_call(spec, args)
    faults = faults ++ bound_faults(Map.get(context, :bounds, []), normalized, properties(params))

    case faults do
      [] ->
        {:ok, normalized}

      faults ->
        words = render(spec, params, {normalized, faults, context})
        {:refused, words, normalized}
    end
  end

  defp inspect_call(%Spec{} = spec, args) when is_map(args) do
    params = Spec.definition(spec).function.parameters

    {normalized, faults} =
      object(params, args, %{at: "", schema: "", coerce: spec.coerce, top: bound_from(spec)})

    {params, normalized, faults ++ constraint_faults(spec.constraints, normalized)}
  end

  @doc "Argument and constraint text shared by help and a structural refusal."
  def details(%Spec{} = spec) do
    params = Spec.definition(spec).function.parameters
    required = MapSet.new(params.required)

    arguments =
      for {name, schema} <- Enum.sort(params.properties) do
        need = if MapSet.member?(required, name), do: "required", else: "optional"
        "#{name} (#{type_words(schema)}, #{need})"
      end

    fields = if arguments == [], do: "no additional arguments", else: Enum.join(arguments, ", ")
    constraints = Enum.map(spec.constraints, &rule/1)
    Enum.join(["#{spec.name} accepts #{fields}." | constraints], "\n")
  end

  # The `from` a read paged by the bound is offered (brain#139): checked
  # only as a known key, its value the offset reader's (brain#183).
  defp bound_from(%Spec{kind: :read, params: params}) when not is_map_key(params, :from),
    do: :bound

  defp bound_from(_spec), do: :own

  # ---- the four faults ----

  defp object(schema, args, ctx) do
    props = properties(schema)
    required = Enum.map(schema[:required] || [], &to_string/1)

    {normalized, faults} =
      args
      |> Enum.sort()
      |> Enum.reduce({%{}, []}, fn {key, value}, {acc, faults} ->
        {v, found} = key_value(key, value, props, required, ctx)
        {Map.put(acc, key, v), faults ++ found}
      end)

    missing =
      for name <- required,
          missing?(Map.get(args, name), ctx),
          do: {:missing, join(ctx.at, name), props[name] || %{}}

    {normalized, faults ++ missing}
  end

  # One key of an object: its value as normalized, and the faults in it.
  defp key_value(key, value, props, required, ctx) do
    cond do
      # `turn` is reserved for the runtime except when the action declares
      # it as an argument (brain#183); the bound's `from` is the
      # offset reader's.
      reserved?(key, ctx, props) ->
        {value, []}

      # Reported once, with the required names absent.
      Map.has_key?(props, key) and key in required and missing?(value, ctx) ->
        {value, []}

      Map.has_key?(props, key) ->
        value(props[key], value, join(ctx.at, key), child(ctx, key))

      true ->
        meant = near(key, Map.keys(props))
        {value, [{:unknown, join(ctx.at, key), value, meant, props[meant] || %{}}]}
    end
  end

  defp reserved?("turn", %{top: top}, props) when top != nil, do: not is_map_key(props, "turn")
  defp reserved?("from", %{top: :bound}, _props), do: true
  defp reserved?(_key, _ctx, _props), do: false

  defp child(ctx, key), do: %{ctx | schema: join(ctx.schema, key), top: nil}

  defp join("", key), do: key
  defp join(at, key), do: at <> "." <> key

  # Absent, null, or (for a parameter of the call itself) blank text. Inside
  # a declared object blank text is a value: `document_edit`'s `new: ""`
  # deletes, and refusing it would refuse a call the coercion table does
  # not list (brain#186).
  defp missing?(nil, _ctx), do: true
  defp missing?(v, %{top: top}) when is_binary(v) and top != nil, do: String.trim(v) == ""
  defp missing?(_v, _ctx), do: false

  defp value(_schema, nil, _at, _ctx), do: {nil, []}

  defp value(%{type: "string"} = schema, v, at, _ctx) when is_binary(v), do: enum(schema, v, at)

  defp value(%{type: "string"} = schema, v, at, _ctx) when is_number(v) or is_boolean(v),
    do: enum(schema, to_string(v), at)

  defp value(%{type: "integer"}, v, _at, _ctx) when is_integer(v), do: {v, []}

  defp value(%{type: "integer"} = schema, v, at, ctx) when is_binary(v) do
    cond do
      v =~ ~r/\A-?\d+\z/ -> {String.to_integer(v), []}
      coerces?(ctx, :hash) and v =~ ~r/\A#+\d+\z/ -> {Args.numbered(v), []}
      true -> {v, [{:shape, at, v, schema}]}
    end
  end

  defp value(%{type: "boolean"}, v, _at, _ctx) when is_boolean(v), do: {v, []}

  defp value(%{type: "boolean"} = schema, v, at, ctx) when v in ["true", "false"] do
    if coerces?(ctx, :bool_text), do: {v == "true", []}, else: {v, [{:shape, at, v, schema}]}
  end

  defp value(%{type: "array"} = schema, v, at, ctx) when is_list(v), do: items(schema, v, at, ctx)

  defp value(%{type: "array"} = schema, v, at, ctx) do
    if coerces?(ctx, :wrap),
      do: items(schema, [v], at, ctx),
      else: {v, [{:shape, at, v, schema}]}
  end

  defp value(%{type: "object", properties: _} = schema, v, at, ctx) when is_map(v),
    do: object(schema, v, %{ctx | at: at})

  defp value(%{type: "object"}, v, _at, _ctx) when is_map(v), do: {v, []}

  defp value(%{type: type} = schema, v, at, _ctx) when is_binary(type),
    do: {v, [{:shape, at, v, schema}]}

  # A schema with no type says nothing to check.
  defp value(_schema, v, _at, _ctx), do: {v, []}

  defp items(%{items: item} = _schema, list, at, ctx) do
    ctx = %{ctx | schema: ctx.schema <> "[]"}

    {values, faults} =
      list
      |> Enum.with_index(1)
      |> Enum.map(fn {v, i} -> value(item, v, "#{at}[#{i}]", ctx) end)
      |> Enum.unzip()

    {values, List.flatten(faults)}
  end

  defp items(_schema, list, _at, _ctx), do: {list, []}

  defp enum(%{enum: values} = schema, v, at) do
    if v in values, do: {v, []}, else: {v, [{:shape, at, v, schema}]}
  end

  defp enum(_schema, v, _at), do: {v, []}

  defp coerces?(%{coerce: coerce, schema: path}, how),
    do: how in List.wrap(Map.get(coerce || %{}, path))

  # The known name a key was probably meant to be: one or two edits away
  # (one, for a name of three letters or fewer), or the same but for case.
  defp near(key, known) do
    known
    |> Enum.map(&{&1, distance(String.downcase(key), String.downcase(&1))})
    |> Enum.filter(fn {name, d} -> d <= if(String.length(name) <= 3, do: 1, else: 2) end)
    |> Enum.min_by(fn {name, d} -> {d, name} end, fn -> nil end)
    |> case do
      nil -> nil
      {name, _d} -> name
    end
  end

  @doc false
  @spec distance(String.t(), String.t()) :: non_neg_integer()
  def distance(a, b) do
    b = String.graphemes(b)

    a
    |> String.graphemes()
    |> Enum.with_index(1)
    |> Enum.reduce(Enum.to_list(0..length(b)), fn {ca, i}, prev -> row(ca, i, b, prev) end)
    |> List.last()
  end

  # One row of the edit-distance table, from the row before it.
  defp row(ca, i, b, prev) do
    {row, _rest} = Enum.reduce(b, {[i], prev}, &cell(ca, &1, &2))
    Enum.reverse(row)
  end

  defp cell(ca, cb, {[left | _] = acc, [diag, up | rest]}) do
    cost = if ca == cb, do: 0, else: 1
    {[Enum.min([left + 1, up + 1, diag + cost]) | acc], [up | rest]}
  end

  # ---- the bounds (brain/tools#19) ----

  # A value past a bound its hand-kept rule states: text counted in
  # characters or bytes, trimmed, as the most a handler reads it; a list
  # counted in items. The caller passes the bounds (`:bounds` in the
  # context), read off the rules the definition shows; a value of the
  # wrong shape is the shape fault's, never a bound's.
  defp bound_faults(bounds, args, props) do
    for b <- bounds || [], applies?(b, args), fault <- bound_fault(b, args, props), do: fault
  end

  defp bound_fault(%{field: f, sub: nil} = b, args, props),
    do: over(b, f, Map.get(args, f), props[f] || %{})

  defp bound_fault(%{field: f, sub: sub} = b, args, props) do
    case Map.get(args, f) do
      list when is_list(list) ->
        item = get_in(props, [f, :items]) || %{}
        sub_schema = properties(item)[sub] || %{}

        for {v, i} <- Enum.with_index(list, 1),
            is_map(v),
            fault <- over(b, "#{f}[#{i}].#{sub}", Map.get(v, sub), sub_schema),
            do: fault

      _other ->
        []
    end
  end

  defp over(%{max: max, unit: unit}, at, v, schema) do
    case measure(unit, v) do
      n when is_integer(n) and n > max -> [{:long, at, n, max, unit, schema}]
      _within -> []
    end
  end

  defp measure(:characters, v) when is_binary(v), do: v |> String.trim() |> String.length()
  defp measure(:bytes, v) when is_binary(v), do: v |> String.trim() |> byte_size()
  defp measure({:items, _noun}, v) when is_list(v), do: length(v)
  defp measure(_unit, _v), do: nil

  # ---- the constraints (brain#184) ----

  @doc "Whether a value counts as given: `false`, null and blank text do not."
  @spec given?(term()) :: boolean()
  def given?(nil), do: false
  def given?(false), do: false
  def given?(v) when is_binary(v), do: String.trim(v) != ""
  def given?(_v), do: true

  defp constraint_faults(constraints, args) do
    for c <- constraints || [], applies?(c, args), names = broken(c, args), names != nil do
      {:constraint, c, names}
    end
  end

  defp applies?(%{when: {param, :any}}, args), do: given?(args[param])

  # A value of the wrong shape is a fault of its own, never a trigger.
  defp applies?(%{when: {param, values}}, args) do
    value = args[param]
    given?(value) and scalar?(value) and to_string(value) in values
  end

  defp applies?(_c, _args), do: true

  defp scalar?(v), do: is_binary(v) or is_number(v) or is_boolean(v)

  # The names at fault when the constraint is broken, else nil.
  defp broken(%{all: names}, args) do
    case Enum.reject(names, &given?(args[&1])) do
      [] -> nil
      absent -> absent
    end
  end

  defp broken(%{at_least_one: names}, args),
    do: if(Enum.any?(names, &given?(args[&1])), do: nil, else: names)

  defp broken(%{exactly_one: names}, args),
    do: if(Enum.count(names, &given?(args[&1])) == 1, do: nil, else: names)

  # Never both (brain#215): neither keeps the action's own behaviour.
  defp broken(%{at_most_one: names}, args) do
    case Enum.filter(names, &given?(args[&1])) do
      [_, _ | _] = given -> given
      _one_or_none -> nil
    end
  end

  defp broken(%{together: names}, args) do
    case Enum.count(names, &given?(args[&1])) do
      n when n in [0, length(names)] -> nil
      _some -> Enum.reject(names, &given?(args[&1]))
    end
  end

  @doc "A constraint in the words the spec declares it in."
  @spec rule(Spec.constraint()) :: String.t()
  def rule(%{when: {param, how}} = c), do: "#{trigger(param, how)} needs #{needs(c)}"
  def rule(%{together: names}), do: "#{both(names)} go together"
  def rule(c), do: needs(c)

  defp trigger(param, :any), do: param
  defp trigger(param, values), do: "#{param} #{either(values)}"

  defp needs(%{all: names}), do: both(names)
  defp needs(%{at_least_one: names}), do: "at least one of #{both(names)}"
  defp needs(%{exactly_one: names}), do: "exactly one of #{both(names)}"
  defp needs(%{at_most_one: names}), do: "at most one of #{both(names)}, never both"
  defp needs(%{together: names}), do: both(names)

  defp both([one]), do: one
  defp both(names), do: Enum.join(Enum.drop(names, -1), ", ") <> " and " <> List.last(names)

  defp either([one]), do: one
  defp either(values), do: Enum.join(Enum.drop(values, -1), ", ") <> " or " <> List.last(values)

  # ---- the one renderer (brain#185) ----

  # The example is built from the same faults and constraints as the
  # refusal. Keep declaration order for the call, including nested choices.
  @doc false
  @spec example(Spec.t(), map(), map()) :: {:ok, map()} | {:unsatisfiable, String.t()}
  def example(spec, args, context) do
    {params, normalized, faults} = inspect_call(spec, args)
    action = context[:action] || Action.handler(spec.name)
    offers = offers(action, normalized, faults, params, context)
    illustration(spec, properties(params), params.required, offers, &Map.new/1)
  end

  defp illustration(spec, fields, required, offers, format) do
    values = Map.new(offers, fn {name, value, _} -> {name, value} end)

    with {:ok, pairs} <-
           complete(fields, spec.constraints, [], Enum.map(required, &to_string/1), values) do
      case inspect_call(spec, Map.new(pairs)) do
        {_, _, []} -> {:ok, format.(pairs)}
        {_, _, [fault | _]} -> {:unsatisfiable, sample_field(fault)}
      end
    end
  end

  defp sample_field({:constraint, _, [field | _]}), do: field
  defp sample_field(fault), do: elem(fault, 1)

  defp warn_once(name, field) do
    key = {__MODULE__, :unsatisfiable, name, field}

    :global.trans(
      {key, self()},
      fn ->
        unless :persistent_term.get(key, false) do
          :persistent_term.put(key, true)
          Logger.warning("Unsatisfiable tool example for #{name} at #{field}")
        end
      end,
      [node()]
    )
  end

  defp listing(%{family: "household", action: "read"}, faults) do
    if Enum.any?(faults, &match?({:constraint, %{at_least_one: _}, _}, &1)),
      do: [~s|household (action: "list") lists the shelf.|],
      else: []
  end

  defp listing(%{family: "book", action: "read"}, faults) do
    if Enum.any?(faults, &match?({:missing, "slug", _}, &1)),
      do: [~s|book (action: "list") lists your books.|],
      else: []
  end

  defp listing(_, _), do: []

  defp complete(fields, constraints, pairs, names, offers) do
    more =
      for name <- names,
          do: {name, Map.get_lazy(offers, name, fn -> sample(Map.fetch!(fields, name)) end)}

    filled = pairs ++ more

    case constraint_faults(constraints, Map.new(filled)) do
      [] ->
        {:ok, filled}

      [{:constraint, c, missing} | _] ->
        next = if c[:all] || c[:together], do: missing, else: Enum.take(missing, 1)

        case Enum.find(next, &List.keymember?(filled, &1, 0)) do
          nil -> complete(fields, constraints, filled, next, offers)
          field -> {:unsatisfiable, field}
        end
    end
  end

  defp properties(schema),
    do: Map.new(schema[:properties] || %{}, fn {k, v} -> {to_string(k), v} end)

  defp sample(%{anyOf: branches}), do: branch(branches)
  defp sample(%{oneOf: branches}), do: branch(branches)
  defp sample(%{enum: [first | _]}), do: first
  defp sample(%{type: "integer"} = schema), do: Map.get(schema, :minimum, 1)
  defp sample(%{type: "boolean"}), do: true

  defp sample(%{type: "object"} = schema) do
    fields = properties(schema)

    Map.new(schema[:required] || [], fn key ->
      name = to_string(key)
      {name, sample(Map.fetch!(fields, name))}
    end)
  end

  defp sample(%{type: "array", items: %{type: "object", required: [_ | _]} = item}),
    do: [sample(item)]

  defp sample(%{type: "array"}), do: []
  defp sample(_), do: "…"

  defp branch([schema | rest]) do
    v = sample(schema)

    case value(schema, v, "", %{at: "", schema: "", coerce: %{}, top: nil}) do
      {_, []} -> v
      _ -> branch(rest)
    end
  end

  @slots [
    {"household", ~w(read), "path", "string", :thread, "this wake's thread"},
    {"household", ~w(reply watch), "thread", "string", :thread, "this wake's thread"},
    {"household", ~w(reply), "in_reply_to", "integer", :reply, "this wake's reply"},
    {"letter", ~w(send), "in_reply_to", "integer", :letter, "the letter this wake answers"},
    {"queue", ~w(move decide question task fill_slot task_document), "task", "integer", :task,
     "this run's task"},
    {"queue", ~w(move decide), "act", "string", :act, "this run's activity"},
    {"queue", ~w(question), "asks", "string", :act, "this run's activity"}
  ]

  defp offers(nil, _, _, _, _), do: []

  defp offers(action, args, faults, params, context) do
    fields = properties(params)
    refs = Map.get(context, :wake_refs, %{})

    for {family, operations, key, type, ref, label} <- @slots,
        family == action.family and action.action in operations,
        Map.get(args, "space", "house") == "house",
        Map.get(refs, :space, "house") == "house",
        match?(%{type: ^type}, fields[key]),
        Enum.any?(faults, &faulty?(&1, key, args)),
        fits?(ref, refs, args),
        do: {key, refs[ref], label}
  end

  defp faulty?({:missing, key, _}, key, _), do: true
  defp faulty?({:constraint, _, names}, key, _), do: key in names
  defp faulty?({:shape, key, _, _}, key, args), do: missing?(args[key], %{top: :call})
  defp faulty?(_, _, _), do: false

  defp fits?(:thread, refs, _),
    do: match?(%{thread: "threads/" <> <<_, _::binary>>}, refs)

  defp fits?(:reply, refs, args),
    do:
      fits?(:thread, refs, args) and is_integer(refs[:reply]) and refs.reply > 0 and
        args["thread"] in [nil, "", refs.thread]

  defp fits?(:act, refs, args),
    do: is_binary(refs[:act]) and given?(refs.act) and args["task"] in [nil, refs[:task]]

  defp fits?(ref, refs, _), do: is_integer(refs[ref]) and refs[ref] > 0

  defp example_line(name, pairs) do
    start = String.trim_trailing(name, ")")
    args = Enum.map_join(pairs, ", ", fn {k, v} -> "#{k}: #{Jason.encode!(v)}" end)

    call =
      cond do
        start == name -> "#{name} (#{args})"
        pairs == [] -> name
        true -> start <> ", " <> args <> ")"
      end

    "A call that fits: " <> call
  end

  defp render(spec, params, {args, faults, context}) do
    name = spec.name
    props = properties(params)
    action = context[:action] || Action.handler(name)
    offers = offers(action, args, faults, params, context)
    references = Enum.map(offers, fn {key, value, source} -> "#{key}: #{source} is #{value}." end)

    example =
      try do
        illustration(spec, props, params.required, offers, &example_line(name, &1))
      rescue
        # oneiroi:allow error_site: optional illustration, no exception data leaves it (brain#185)
        _ -> {:unsatisfiable, "$"}
      end

    example_lines =
      case example do
        {:ok, line} ->
          [line]

        {:unsatisfiable, field} ->
          warn_once(name, field)
          []
      end

    lines = Enum.map(faults, &("- " <> fault_words(&1)))

    at_fault =
      faults
      |> Enum.flat_map(&fault_params(&1, props))
      |> Enum.uniq_by(&elem(&1, 0))
      |> Enum.map_join("; ", fn {path, schema} -> "#{path}: #{type_words(schema)}" end)

    named = props |> Map.keys() |> Enum.sort()

    Enum.join(
      [opening()] ++
        lines ++
        if(at_fault == "", do: [], else: ["At fault: #{at_fault}."]) ++
        [
          "#{name}'s parameters: #{if named == [], do: "none", else: Enum.join(named, ", ")}.",
          hint(name, params, faults)
        ] ++ references ++ listing(action, faults) ++ example_lines,
      "\n"
    )
  end

  defp fault_words({:unknown, at, value, nil, _schema}),
    do: "#{at} (sent as #{encode(value)}) is not one of this tool's parameters."

  defp fault_words({:unknown, at, value, meant, _schema}),
    do:
      "#{at} (sent as #{encode(value)}) is not one of this tool's parameters; probably #{sibling(at, meant)} was meant."

  defp fault_words({:missing, at, _schema}), do: "#{at} is required and was not given."

  defp fault_words({:shape, at, value, schema}),
    do: "#{at} was sent as #{encode(value)}, which is not #{shape_words(schema)}."

  defp fault_words({:constraint, c, names}),
    do: "the rule \"#{rule(c)}\" is broken: #{broken_words(c, names)}."

  defp fault_words({:long, at, n, max, {:items, noun}, _schema}),
    do: "#{at} holds #{thousands(n)} #{noun}; at most #{thousands(max)}: send fewer."

  defp fault_words({:long, at, n, max, unit, _schema}),
    do: "#{at} is #{thousands(n)} #{unit}; at most #{thousands(max)}: #{shorten(unit, max)}."

  # Free text long enough to hold an account can send its detail as a
  # document instead; a name, a path or a citation can only be shorter.
  defp shorten(:characters, max) when max >= 1_000,
    do: "shorten it, or put the detail in a document and cite it"

  defp shorten(_unit, _max), do: "shorten it"

  defp thousands(n) do
    n
    |> Integer.to_string()
    |> String.reverse()
    |> String.graphemes()
    |> Enum.chunk_every(3)
    |> Enum.map_join(",", &Enum.join/1)
    |> String.reverse()
  end

  defp broken_words(%{exactly_one: _}, names), do: "#{given_words(names)}"
  defp broken_words(%{at_most_one: _}, names), do: "#{both(names)} were both given"
  defp broken_words(%{at_least_one: _}, names), do: "none of #{both(names)} was given"
  defp broken_words(_c, [one]), do: "#{one} was not given"
  defp broken_words(_c, names), do: "#{both(names)} were not given"

  defp given_words(names), do: "of #{both(names)}, " <> "not exactly one was given"

  # The known name beside an unknown one, in the same object.
  defp sibling(at, meant) do
    case String.split(at, ".") |> Enum.drop(-1) do
      [] -> meant
      parents -> Enum.join(parents, ".") <> "." <> meant
    end
  end

  # A near miss names the parameter it was meant for, at its own path
  # and with its own schema, nested or not.
  defp fault_params({:unknown, _at, _v, nil, _schema}, _props), do: []
  defp fault_params({:unknown, at, _v, meant, schema}, _props), do: [{sibling(at, meant), schema}]
  defp fault_params({:missing, at, schema}, _props), do: [{at, schema}]
  defp fault_params({:shape, at, _v, schema}, _props), do: [{at, schema}]

  defp fault_params({:constraint, _c, names}, props),
    do: for(n <- names, do: {n, props[n] || %{}})

  defp fault_params({:long, at, _n, _max, _unit, schema}, _props), do: [{at, schema}]

  defp shape_words(%{enum: values}), do: "one of " <> Enum.join(values, ", ")
  defp shape_words(%{type: "integer"}), do: "a whole number"
  defp shape_words(%{type: "string"}), do: "text"
  defp shape_words(%{type: "boolean"}), do: "true or false"
  defp shape_words(%{type: "array"}), do: "a list"
  defp shape_words(%{type: "object"}), do: "an object"
  defp shape_words(_schema), do: "of the type declared"

  defp type_words(%{type: "array", items: item}), do: "array of #{type_words(item)}"
  defp type_words(%{type: type, enum: values}), do: "#{type}, one of #{Enum.join(values, ", ")}"
  defp type_words(%{type: type}), do: type
  defp type_words(_schema), do: "any"

  defp hint(_name, _params, [{:unknown, at, _v, meant, _schema}]) when meant != nil,
    do: "Send the call again with #{sibling(at, meant)} in place of #{at}."

  defp hint(_name, _params, [{:unknown, at, _v, nil, _schema}]),
    do: "Send the call again without #{at}."

  defp hint(_name, _params, [{:missing, at, schema}]),
    do: "Send the call again with #{at} (#{type_words(schema)})."

  defp hint(_name, _params, [{:shape, at, _v, schema}]),
    do: "Send the call again with #{at} as #{shape_words(schema)}."

  defp hint(_name, _params, [{:constraint, c, _names}]),
    do: "Send the call again keeping \"#{rule(c)}\"."

  defp hint(_name, _params, [{:long, at, _n, max, {:items, noun}, _schema}]),
    do: "Send the call again with at most #{thousands(max)} #{noun} in #{at}."

  defp hint(_name, _params, [{:long, at, _n, max, unit, _schema}]),
    do: "Send the call again with #{at} at most #{thousands(max)} #{unit}."

  defp hint(name, params, _faults) do
    case Enum.map(params.required || [], &to_string/1) do
      [] ->
        "The shortest call #{name} takes carries none of its parameters; fix each fault above."

      required ->
        "The shortest call #{name} takes carries #{both(required)}; fix each fault above."
    end
  end

  defp encode(value) do
    case Jason.encode(value) do
      {:ok, json} -> json
      _error -> inspect(value)
    end
  end
end

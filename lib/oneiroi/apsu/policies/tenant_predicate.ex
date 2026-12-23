defmodule Oneiroi.Apsu.Policies.TenantPredicate do
  @moduledoc """
  A query on a tenant's table names its tenant (conventions §12,
  apsu#80). Every resident or account table's row policy is
  `platform OR resident_id = current_setting(...)` (`Oneiroi.Migration`),
  and a disjunction is never an index condition: a query that leaves the
  tenant to the policy cannot use the table's `(resident_id, ...)`
  indexes, so it reads every tenant's rows and filters each one. Its cost
  grows with the whole platform's history rather than the resident's
  (the query-growth audit of 2026-12-22 found it behind most of the slow
  reads: usage at 11.6 s, context injections at the 15 s timeout).

  Read at AST grade off `lib/`, the projectors aside (their own check,
  `projector_scope`, holds them to the same rule). The tables and their
  tenant columns come from the migrations' `projection/3` calls (`scope:`
  `:resident`, `:account` or `:both`), the schemas from each module's
  `schema "table"`. A finding is:

  - an Ecto query (`from/2`, with the `where/3` and `join/5` calls
    piped after it) whose binding on such a table is named in no
    `where:` or `on:` by its tenant column or the row's own `id`;
  - a `Repo` read of the bare schema (`Repo.all(Schema)`), or a `get_by`
    whose clauses name neither;
  - a raw SQL string reading, updating or deleting from such a table
    that never names the tenant column at all.

  The escape is `# oneiroi:allow tenant_predicate` with its reason beside it:
  a read that is cross-tenant on purpose (a platform job walking every
  resident), or one keyed by a value unique across the store (a token's
  hash). A query built from a `dynamic/2` elsewhere is read as written
  here: name the tenant beside the dynamic.
  """

  @behaviour Oneiroi.Audit.Check

  alias Oneiroi.Audit.Source

  @tag "tenant_predicate"
  @columns %{resident: [:resident_id], account: [:account_id], both: [:resident_id, :account_id]}
  @joins [
    :join,
    :inner_join,
    :left_join,
    :right_join,
    :full_join,
    :cross_join,
    :inner_lateral_join,
    :left_lateral_join
  ]
  @conditions [:where, :or_where, :on]
  @reads [:all, :one, :one!, :delete_all, :update_all, :exists?, :aggregate, :stream]
  @query_calls [:where, :or_where, :join, :select, :order_by, :limit, :group_by, :distinct]
  @sql ~r/\b(?:from|join|update)\s+"?([a-z_][a-z0-9_]*)"?/i
  @statement ~r/\b(select|delete|update)\b/i

  @impl Oneiroi.Audit.Check
  def run(scope) do
    tables = scope |> root() |> Path.join("priv/repo/migrations/*.exs") |> tables()
    schemas = schemas(scope, tables)

    Source.scan(scope, @tag, fn source ->
      if String.contains?(source.path, "/projectors/"),
        do: [],
        else: findings(source, schemas, tables)
    end)
  end

  # The checkout the scope's glob is rooted at: everything before its
  # first `lib/` segment (the migrations sit beside it).
  defp root(scope) do
    case String.split(scope, ~r{(^|/)lib/}, parts: 2) do
      [""] -> "."
      ["", _rest] -> "."
      [before, _rest] -> before
      [_whole] -> "."
    end
  end

  ## The tables and the schemas over them

  # %{"table" => [tenant column]} for every projection with a tenant.
  defp tables(glob) do
    glob
    |> Path.wildcard()
    |> Enum.sort()
    |> Enum.reduce(%{}, fn path, acc ->
      case Source.read(path) do
        {:ok, source} -> Enum.reduce(Source.collect(source.ast, &table/1), acc, &apply_table/2)
        {:error, _problem} -> acc
      end
    end)
  end

  defp table({:projection, _meta, [name, opts | _rest]}) when is_atom(name) and is_list(opts) do
    case Keyword.get(opts, :scope) do
      scope when is_map_key(@columns, scope) -> [{:put, Atom.to_string(name), @columns[scope]}]
      _other -> [{:drop, Atom.to_string(name)}]
    end
  end

  defp table({:rename, _meta, [{:table, _t, [from | _]}, [to: {:table, _u, [to | _]}]]})
       when is_atom(from) and is_atom(to),
       do: [{:rename, Atom.to_string(from), Atom.to_string(to)}]

  defp table(_node), do: []

  defp apply_table({:put, name, columns}, acc), do: Map.put(acc, name, columns)
  defp apply_table({:drop, name}, acc), do: Map.delete(acc, name)

  defp apply_table({:rename, from, to}, acc) do
    case Map.pop(acc, from) do
      {nil, acc} -> acc
      {columns, acc} -> Map.put(acc, to, columns)
    end
  end

  # %{Module => [tenant column]} for every schema over a tenant table.
  defp schemas(scope, tables) do
    scope
    |> Path.wildcard()
    |> Enum.flat_map(fn path ->
      case Source.read(path) do
        {:ok, source} -> defined(source.ast, nil)
        {:error, _problem} -> []
      end
    end)
    |> Enum.flat_map(fn {module, table} ->
      case Map.fetch(tables, table) do
        {:ok, columns} -> [{module, columns}]
        :error -> []
      end
    end)
    |> Map.new()
  end

  # Every module the AST defines with its schema's table, nested ones
  # named under their parent.
  defp defined(ast, parent) do
    {_ast, found} =
      Macro.prewalk(ast, [], fn
        {:defmodule, _meta, [name, [do: body]]}, acc ->
          module = module_name(name, parent)
          own = for table <- schema_tables(body), do: {module, table}
          {:ok, acc ++ own ++ defined(body, module)}

        node, acc ->
          {node, acc}
      end)

    found
  end

  defp schema_tables(body) do
    {_ast, found} =
      Macro.prewalk(body, [], fn
        {:defmodule, _meta, _args}, acc ->
          {:ok, acc}

        {:schema, _meta, [table | _rest]} = node, acc when is_binary(table) ->
          {node, [table | acc]}

        node, acc ->
          {node, acc}
      end)

    found
  end

  defp module_name({:__aliases__, _meta, parts}, nil), do: Module.concat(parts)
  defp module_name({:__aliases__, _meta, parts}, parent), do: Module.concat([parent | parts])
  defp module_name(atom, _parent) when is_atom(atom), do: atom

  ## One file

  defp findings(source, schemas, tables) do
    aliases = aliases(source.ast)
    env = %{schemas: schemas, tables: tables, aliases: aliases, by_last: by_last(schemas)}

    queries =
      source.ast
      |> skip_docs()
      |> Source.collect(&query(&1, env))
      |> Enum.uniq_by(fn {key, _finding} -> key end)
      |> Enum.flat_map(fn {_key, finding} -> finding end)

    queries ++ sql(source, tables)
  end

  # The aliases a file declares, short name to module, plus the modules
  # it defines (an inner module is reachable by its last name).
  defp aliases(ast) do
    # Each name's atom exists already: the parse that found it made it.
    defined =
      for {module, _table} <- all_modules(ast),
          do: {module |> last() |> String.to_existing_atom(), module}

    declared =
      Source.collect(ast, fn
        {:alias, _meta, [{:__aliases__, _a, parts}]} ->
          [{List.last(parts), Module.concat(parts)}]

        {:alias, _meta, [{:__aliases__, _a, parts}, [as: {:__aliases__, _b, [as]}]]} ->
          [{as, Module.concat(parts)}]

        {:alias, _meta, [{{:., _d, [{:__aliases__, _a, base}, :{}]}, _c, children}]} ->
          for {:__aliases__, _e, parts} <- children,
              do: {List.last(parts), Module.concat(base ++ parts)}

        _node ->
          []
      end)

    Map.new(defined ++ declared)
  end

  defp all_modules(ast) do
    {_ast, found} =
      Macro.prewalk(ast, [], fn
        {:defmodule, _meta, [name, [do: body]]}, acc when is_list(acc) ->
          {:ok, acc ++ [{module_name(name, nil), nil} | nested(body, module_name(name, nil))]}

        node, acc ->
          {node, acc}
      end)

    found
  end

  defp nested(body, parent) do
    for {module, _} <- defined(body, parent), do: {module, nil}
  end

  defp last(module), do: module |> Module.split() |> List.last()

  defp by_last(schemas) do
    schemas
    |> Map.keys()
    |> Enum.group_by(&last/1)
    |> Enum.flat_map(fn
      {name, [module]} -> [{name, module}]
      _ambiguous -> []
    end)
    |> Map.new()
  end

  # The tenant columns of the schema an alias names, or nil.
  defp tenant({:__aliases__, _meta, [head | rest] = parts}, env) when is_atom(head) do
    {aliased, module} =
      case Map.fetch(env.aliases, head) do
        {:ok, base} -> {true, Module.concat([base | rest])}
        :error -> {false, Module.concat(parts)}
      end

    case Map.fetch(env.schemas, module) do
      {:ok, columns} ->
        {module, columns}

      # A bare name no alias resolves: the one schema of that name, if
      # there is exactly one.
      :error when rest == [] and not aliased ->
        case Map.fetch(env.by_last, Atom.to_string(head)) do
          {:ok, found} -> {found, env.schemas[found]}
          :error -> nil
        end

      :error ->
        nil
    end
  end

  # `{table, Schema}`: a generation's table read through its schema.
  defp tenant({_table, {:__aliases__, _meta, _parts} = schema}, env), do: tenant(schema, env)

  # `"table"`: a schemaless read names the table itself.
  defp tenant(table, env) when is_binary(table) do
    case Map.fetch(env.tables, table) do
      {:ok, columns} -> {table, columns}
      :error -> nil
    end
  end

  defp tenant(_node, _env), do: nil

  defp skip_docs(ast) do
    Macro.prewalk(ast, fn
      {:@, _meta, [{doc, _m, _args}]} when doc in [:moduledoc, :doc, :typedoc] -> :ok
      node -> node
    end)
  end

  ## Ecto queries

  defp query({:|>, _meta, _args} = pipe, env) do
    [head | calls] = unpipe(pipe)

    case head do
      {:from, _m, _a} -> from_query(head, calls, env)
      {:__aliases__, _m, _a} -> schema_pipe(head, calls, env)
      _other -> []
    end
  end

  defp query({:from, _meta, _args} = node, env), do: from_query(node, [], env)

  defp query({{:., _d, [repo, fun]}, meta, [first | rest]} = node, env)
       when fun in [:get_by, :get_by!] do
    if repo?(repo), do: get_by(node, meta, first, rest, env), else: []
  end

  defp query({{:., _d, [repo, fun]}, meta, [first | _rest]} = node, env) when fun in @reads do
    with true <- repo?(repo), {module, _columns} <- tenant(first, env) do
      [{node, [{Keyword.get(meta, :line, 0), bare(module)}]}]
    else
      _ -> []
    end
  end

  defp query(_node, _env), do: []

  defp repo?({:__aliases__, _meta, parts}), do: List.last(parts) == :Repo
  defp repo?(_node), do: false

  defp unpipe({:|>, _meta, [lhs, rhs]}), do: unpipe(lhs) ++ [rhs]
  defp unpipe(other), do: [other]

  defp get_by(node, meta, first, rest, env) do
    with {module, columns} <- tenant(first, env),
         [clauses | _] when is_list(clauses) <- rest,
         false <- Enum.any?(Keyword.keys(clauses), &(&1 in [:id | columns])) do
      [{node, [{Keyword.get(meta, :line, 0), keyless(module, columns)}]}]
    else
      _ -> []
    end
  end

  # `Schema |> where(...) |> Repo.all()`: a query when anything after the
  # schema is a query call or a Repo read.
  defp schema_pipe(head, calls, env) do
    with {module, columns} <- tenant(head, env), true <- Enum.any?(calls, &query_call?/1) do
      if piped_held?(calls, module, columns),
        do: [],
        else: [{head, [{Source.line(head), keyless(module, columns)}]}]
    else
      _ -> []
    end
  end

  defp piped_held?(calls, module, columns) do
    case Enum.find(calls, &get_by_call?/1) do
      {_call, _meta, [clauses | _]} when is_list(clauses) ->
        Enum.any?(Keyword.keys(clauses), &(&1 in [:id | columns]))

      _none ->
        comparisons = Enum.flat_map(calls, &piped_conditions(&1, [:root]))
        :root in held(comparisons, %{root: {module, columns}}, [:root])
    end
  end

  defp query_call?({name, _meta, _args}) when name in @query_calls, do: true

  defp query_call?({{:., _d, [repo, fun]}, _meta, _args}),
    do: repo?(repo) and fun in [:get_by, :get_by! | @reads]

  defp query_call?(_node), do: false

  defp get_by_call?({{:., _d, [repo, fun]}, _meta, _args}),
    do: repo?(repo) and fun in [:get_by, :get_by!]

  defp get_by_call?(_node), do: false

  defp from_query({:from, meta, [source | rest]} = node, calls, env) do
    opts = List.first(rest) || []
    opts = if Keyword.keyword?(opts), do: opts, else: []
    bindings = bindings(source, opts) ++ Enum.flat_map(calls, &piped_join/1)
    vars = Enum.map(bindings, fn {var, _src} -> var end)
    comparisons = conditions(opts) ++ Enum.flat_map(calls, &piped_conditions(&1, vars))

    tenants =
      for {var, src} <- bindings,
          found = tenant(src, env),
          found != nil,
          into: %{},
          do: {var, found}

    held = held(comparisons, tenants, vars)

    problems =
      for {var, {module, columns}} <- tenants, var not in held, uniq: true do
        {Keyword.get(meta, :line, 0), keyless(module, columns)}
      end

    [{node, problems}]
  end

  defp from_query(_node, _calls, _env), do: []

  # The bindings held to one tenant: a tenant column (or the row's id)
  # compared with a value, or with a held binding's column; a binding
  # on no tenant table is held already.
  defp held(comparisons, tenants, vars) do
    keyed = fn var, field ->
      case Map.fetch(tenants, var) do
        {:ok, {_module, columns}} -> field in [:id | columns]
        :error -> false
      end
    end

    {constant, edges} =
      Enum.reduce(comparisons, {MapSet.new(), []}, fn
        {:tenant, var}, {constant, edges} ->
          {MapSet.put(constant, if(var == :root, do: List.first(vars), else: var)), edges}

        {:keys, keys}, {constant, edges} ->
          if Enum.any?(keys, &keyed.(:root, &1)) or Enum.any?(keys, &keyed.(List.first(vars), &1)),
            do: {MapSet.put(constant, List.first(vars)), edges},
            else: {constant, edges}

        {:compare, left, right}, acc ->
          acc
          |> side(left, right, keyed)
          |> side(right, left, keyed)
      end)

    start = MapSet.union(constant, MapSet.new(Enum.reject(vars, &Map.has_key?(tenants, &1))))
    spread(start, edges)
  end

  defp side({constant, edges}, {{:., _d, [{var, _m, ctx}, field]}, _c, []}, other, keyed)
       when is_atom(var) and is_atom(ctx) do
    if keyed.(var, field),
      do: compared(constant, edges, var, other),
      else: {constant, edges}
  end

  defp side(acc, _side, _other, _keyed), do: acc

  # A tenant column against a value: held when the value names no binding,
  # an edge from each binding it names otherwise.
  defp compared(constant, edges, var, other) do
    case Enum.uniq(for {v, _f} <- fields(unpinned(other)), do: v) do
      [] -> {MapSet.put(constant, var), edges}
      froms -> {constant, edges ++ for(from <- froms, do: {from, var})}
    end
  end

  # A pinned value is the caller's, never a binding: `^e.resident_id`.
  defp unpinned(ast) do
    Macro.prewalk(ast, fn
      {:^, _meta, _args} -> :pinned
      node -> node
    end)
  end

  defp spread(held, edges) do
    more = for {from, to} <- edges, from in held, to not in held, into: MapSet.new(), do: to
    if Enum.empty?(more), do: held, else: spread(MapSet.union(held, more), edges)
  end

  # `[p, m] in query`: the bindings of a query built elsewhere, whose
  # tables that query's own check answers for.
  defp bindings({:in, _meta, [vars, _query]}, opts) when is_list(vars) do
    for(var <- vars, do: {var_name(var), nil}) ++ joined(opts)
  end

  defp bindings({:in, _meta, [var, src]}, opts) do
    [{var_name(var), src} | joined(opts)]
  end

  defp bindings(src, opts), do: [{:root, src} | joined(opts)]

  defp joined(opts) do
    for {key, {:in, _meta, [var, src]}} <- opts, key in @joins, do: {var_name(var), src}
  end

  defp var_name({name, _meta, ctx}) when is_atom(name) and is_atom(ctx), do: name
  defp var_name(_other), do: :root

  # The comparisons a where:, or_where: or on: makes, plus a tenant
  # dynamic (`^tenant()`) on the first binding.
  defp conditions(opts) do
    opts
    |> Enum.filter(fn {key, _value} -> key in @conditions end)
    |> Enum.flat_map(fn
      {_key, clauses} when is_list(clauses) ->
        if Keyword.keyword?(clauses), do: [{:keys, Keyword.keys(clauses)}], else: []

      {_key, condition} ->
        comparisons(condition)
    end)
  end

  defp comparisons(ast) do
    Source.collect(ast, fn
      {op, _m, [left, right]} when op in [:==, :in] -> [{:compare, left, right}]
      {:^, _m, [call]} -> if tenant_call?(call), do: [{:tenant, :root}], else: []
      _node -> []
    end)
  end

  defp tenant_call?({:tenant, _m, args}) when is_list(args), do: true
  defp tenant_call?({{:., _d, [_module, :tenant]}, _m, args}) when is_list(args), do: true
  defp tenant_call?(_node), do: false

  defp fields(ast) do
    Source.collect(ast, fn
      {{:., _d, [{var, _m, ctx}, field]}, _c, []}
      when is_atom(var) and is_atom(ctx) and is_atom(field) ->
        [{var, field}]

      {:field, _m, [{var, _n, ctx}, field]}
      when is_atom(var) and is_atom(ctx) and is_atom(field) ->
        [{var, field}]

      _node ->
        []
    end)
  end

  # A piped where([x, y], cond) names its bindings by position.
  defp piped_conditions({name, _meta, [binds, condition | _]}, vars)
       when name in [:where, :or_where] and is_list(binds) do
    condition |> comparisons() |> rename(renames(binds, vars), vars)
  end

  defp piped_conditions({:join, _meta, [_kind, binds, {:in, _i, [_var, _src]}, opts]}, vars)
       when is_list(binds) and is_list(opts) do
    opts |> Keyword.get(:on) |> comparisons() |> rename(renames(binds, vars), vars)
  end

  defp piped_conditions(_call, _vars), do: []

  defp renames(binds, vars), do: binds |> Enum.map(&var_name/1) |> Enum.zip(vars) |> Map.new()

  defp rename(comparisons, renames, vars) do
    Enum.map(comparisons, fn
      {:tenant, :root} -> {:tenant, List.first(vars)}
      {:compare, l, r} -> {:compare, rename_ast(l, renames), rename_ast(r, renames)}
      other -> other
    end)
  end

  defp rename_ast(ast, renames) do
    Macro.prewalk(ast, fn
      {var, meta, ctx} = node when is_atom(var) and is_atom(ctx) ->
        case Map.fetch(renames, var) do
          {:ok, to} -> {to, meta, ctx}
          :error -> node
        end

      node ->
        node
    end)
  end

  defp piped_join({:join, _meta, [_kind, _binds, {:in, _i, [var, src]} | _]}),
    do: [{var_name(var), src}]

  defp piped_join(_call), do: []

  defp keyless(module, columns) do
    "tenant_predicate: a query on #{if is_binary(module), do: module, else: inspect(module)} names no #{Enum.join(columns, " or ")} " <>
      "(the row policy is a disjunction, never an index condition, so the query reads every tenant's rows)"
  end

  defp bare(module) do
    "tenant_predicate: a read of the whole #{inspect(module)} names no tenant " <>
      "(the row policy is a disjunction, never an index condition, so the query reads every tenant's rows)"
  end

  ## Raw SQL

  # String literals carry no line in the shared parse, so the file is read
  # again with its literals wrapped. The path is the scan's own, under lib/.
  # sobelow_skip ["Traversal.FileModule"]
  defp sql(source, tables) do
    with {:ok, text} <- File.read(source.path),
         {:ok, ast} <-
           Code.string_to_quoted(text,
             file: source.path,
             literal_encoder: &{:ok, {:__block__, &2, [&1]}}
           ) do
      ast
      |> skip_wrapped_docs()
      |> literals()
      |> Enum.uniq_by(fn {line, _text} -> line end)
      |> Enum.flat_map(fn {line, text} -> statement(line, text, tables) end)
    else
      _ -> []
    end
  end

  defp skip_wrapped_docs(ast) do
    Macro.prewalk(ast, fn
      {:@, _meta, [{doc, _m, _args}]} when doc in [:moduledoc, :doc, :typedoc] -> :ok
      node -> node
    end)
  end

  # Every string, a `<>` chain read as one statement.
  defp literals(ast) do
    {_ast, found} =
      Macro.prewalk(ast, [], fn
        {:<>, meta, _args} = node, acc ->
          {:ok, acc ++ [{Keyword.get(meta, :line, 0), chained(node)}]}

        node, acc ->
          {node, acc ++ literal(node)}
      end)

    found
  end

  defp chained({:<>, _meta, [left, right]}), do: chained(left) <> chained(right)

  defp chained(node) do
    case literal(node) do
      [{_line, text}] -> text
      _other -> " ? "
    end
  end

  defp literal({sigil, _meta, [{:<<>>, _m, _parts} = string, _mods]})
       when sigil in [:sigil_s, :sigil_S],
       do: literal(string)

  defp literal({:__block__, meta, [text]}) when is_binary(text),
    do: [{Keyword.get(meta, :line, 0), text}]

  defp literal({:<<>>, meta, parts}) do
    text =
      Enum.map_join(parts, fn
        {:__block__, _m, [part]} when is_binary(part) -> part
        part when is_binary(part) -> part
        _interpolation -> " ? "
      end)

    [{Keyword.get(meta, :line, 0), text}]
  end

  defp literal(_node), do: []

  defp statement(line, text, tables) do
    if Regex.match?(@statement, text) do
      for [_all, table] <- Regex.scan(@sql, text),
          columns = Map.get(tables, String.downcase(table)),
          columns != nil,
          not Enum.any?(columns, &String.contains?(text, Atom.to_string(&1))),
          uniq: true do
        {line,
         "tenant_predicate: raw SQL on #{table} never names #{Enum.join(columns, " or ")} " <>
           "(the row policy is a disjunction, never an index condition, so the statement reads every tenant's rows)"}
      end
    else
      []
    end
  end
end

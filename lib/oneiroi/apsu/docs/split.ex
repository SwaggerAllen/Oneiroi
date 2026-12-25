defmodule Oneiroi.Apsu.Docs.Split do
  @moduledoc """
  Splitting a system doc into its top file and subsystem files (apsu#91),
  for `mix oneiroi.docs.split <system> <plan.yaml>`.

  The plan names each subsystem with its one-line scope, its file map and
  the legacy decision ids it takes; every other decision stays in the top
  file. `split/4` then, mechanically:

    * moves each decision and its reasons entry, byte for byte, into its
      subsystem file and that file's `.reasons.md` sibling, in the top
      file's order, every bare `#n` in moved text qualified to
      `<system>#n` (`Oneiroi.Apsu.Docs.Graph.qualify/3`), since bare in a
      subsystem file means its own namespace; the opening's own id
      becomes the qualified heading (`- **sunna#80 ...**`);
    * splits the front matter: each subsystem file gets its `paths:` and
      `scope:`; the top file keeps `top_paths:` when the plan gives them,
      else its globs no subsystem took, and gains `legacy: <n>`, its
      highest decision number, the ceiling the `docs` check holds legacy
      ids in subsystem files to;
    * writes each subsystem file's head as a stub (`<!-- oneiroi:stub
      -->`) the `docs` check reports until it is written by hand, with
      its `#1 Owns` and Depends on;
    * renders the top file's subsystem list (`Oneiroi.Apsu.Docs.Subsystems`).

  `verify/4` is the check the split is held to, and its review: every
  decision of the old file resolves in the new files by its id, its text
  and its reason byte-identical, apart from the ids qualified in moved
  text.

  The plan is the YAML subset `parse_plan/1` reads, and nothing wider:

      top_paths:
        - lib/oneiroi/sunna.ex
      subsystems:
        queue:
          scope: The house queue and its steps.
          paths:
            - lib/oneiroi/sunna/queue/**
          decisions: [80, 81]

  Pure: text in, text out; the task reads and writes the files.
  """

  alias Oneiroi.Apsu.Docs.Graph
  alias Oneiroi.Apsu.Docs.Subsystems
  alias Oneiroi.Apsu.Docs.Tree

  @name ~r/\A[a-z](?:[a-z0-9_-]*[a-z0-9])?\z/
  @stub "<!-- oneiroi:stub: written by mix oneiroi.docs.split; replace it with what this subsystem covers and where its code lives, then its #1 Owns and its Depends on (apsu#91) -->"

  @typedoc "A subsystem of the plan."
  @type sub :: %{
          name: String.t(),
          scope: String.t(),
          paths: [String.t()],
          decisions: [pos_integer()]
        }

  @typedoc "A split's plan: the top file's paths when given, and its subsystems in the plan's order."
  @type plan :: %{top_paths: [String.t()] | nil, subsystems: [sub()]}

  @typedoc "A system's doc and its reasons, as text (`reasons` nil when it has none)."
  @type source :: %{top: String.t(), reasons: String.t() | nil}

  ## The plan

  @doc "A plan file read: `{:ok, plan}`, or `{:error, line, why}` at the first line outside the subset."
  @spec parse_plan(String.t()) :: {:ok, plan()} | {:error, pos_integer(), String.t()}
  def parse_plan(text) do
    lines =
      for {line, n} <- Tree.lines(text),
          String.trim(line) != "",
          not String.starts_with?(String.trim_leading(line), "#"),
          do: {indent(line), String.trim(line), n}

    with {:ok, plan} <- read_top(lines, %{top_paths: nil, subsystems: []}) do
      check_plan(plan)
    end
  end

  defp indent(line), do: byte_size(line) - byte_size(String.trim_leading(line, " "))

  defp read_top([], plan), do: {:ok, plan}

  defp read_top([{0, "top_paths:", _n} | rest], plan) do
    {items, rest} = items(rest, 2)
    with {:ok, paths} <- items, do: read_top(rest, %{plan | top_paths: paths})
  end

  defp read_top([{0, "subsystems:", _n} | rest], plan) do
    {block, rest} = Enum.split_while(rest, fn {i, _l, _n} -> i >= 2 end)
    with {:ok, subs} <- read_subs(block, []), do: read_top(rest, %{plan | subsystems: subs})
  end

  defp read_top([{_i, _line, n} | _rest], _plan),
    do: {:error, n, "a plan has top_paths: and subsystems: at its top level, nothing else"}

  defp items(lines, at) do
    {mine, rest} = Enum.split_while(lines, fn {i, _l, _n} -> i >= at end)

    read =
      Enum.reduce_while(mine, {:ok, []}, fn
        {^at, "- " <> item, _n}, {:ok, acc} -> {:cont, {:ok, acc ++ [String.trim(item)]}}
        {_i, _line, n}, _acc -> {:halt, {:error, n, "a list item is `- <value>`, indented #{at}"}}
      end)

    {read, rest}
  end

  defp read_subs([], acc), do: {:ok, acc}

  defp read_subs([{2, line, n} | rest], acc) do
    with [_all, name] <-
           Regex.run(~r/\A([^:\s]+):\z/, line) || {:error, n, "a subsystem opens as `<name>:`"},
         true <-
           Regex.match?(@name, name) ||
             {:error, n, "#{name} is no subsystem name (lower case, digits, - and _)"} do
      {body, rest} = Enum.split_while(rest, fn {i, _l, _n} -> i >= 4 end)

      with {:ok, sub} <-
             read_sub(body, %{name: name, scope: nil, paths: [], decisions: [], line: n}) do
        read_subs(rest, acc ++ [sub])
      end
    end
  end

  defp read_subs([{_i, _line, n} | _rest], _acc),
    do: {:error, n, "a subsystem opens as `<name>:`, indented 2"}

  defp read_sub([], sub), do: {:ok, sub}

  defp read_sub([{4, "scope:" <> scope, n} | rest], sub) do
    case String.trim(scope) do
      "" -> {:error, n, "scope: is one line"}
      scope -> read_sub(rest, %{sub | scope: scope})
    end
  end

  defp read_sub([{4, "paths:", _n} | rest], sub) do
    {items, rest} = items(rest, 6)
    with {:ok, paths} <- items, do: read_sub(rest, %{sub | paths: paths})
  end

  defp read_sub([{4, "decisions:" <> inline, n} | rest], sub) do
    {listed, rest} =
      case String.trim(inline) do
        "" -> items(rest, 6)
        "[" <> _ = flow -> {flow_list(flow, n), rest}
        _other -> {{:error, n, "decisions: is [<n>, ...] or a list"}, rest}
      end

    with {:ok, ids} <- listed,
         {:ok, ids} <- numbers(ids, n) do
      read_sub(rest, %{sub | decisions: ids})
    end
  end

  defp read_sub([{_i, _line, n} | _rest], _sub),
    do: {:error, n, "a subsystem holds scope:, paths: and decisions:, indented 4"}

  defp flow_list(flow, n) do
    case Regex.run(~r/\A\[(.*)\]\z/, flow) do
      [_all, inner] -> {:ok, inner |> String.split(",", trim: true) |> Enum.map(&String.trim/1)}
      nil -> {:error, n, "decisions: [<n>, ...] closes its bracket"}
    end
  end

  defp numbers(items, n) do
    Enum.reduce_while(items, {:ok, []}, fn item, {:ok, acc} ->
      case Integer.parse(String.trim_leading(item, "#")) do
        {id, ""} when id > 0 -> {:cont, {:ok, acc ++ [id]}}
        _other -> {:halt, {:error, n, "#{item} is no decision number"}}
      end
    end)
  end

  defp check_plan(%{subsystems: subs} = plan) do
    taken = Enum.flat_map(subs, fn s -> Enum.map(s.decisions, &{&1, s}) end)
    twice = Enum.find(taken, fn {id, _s} -> Enum.count(taken, &(elem(&1, 0) == id)) > 1 end)

    cond do
      subs == [] ->
        {:error, 1, "a plan names at least one subsystem"}

      sub = Enum.find(subs, &is_nil(&1.scope)) ->
        {:error, sub.line, "#{sub.name} has no scope:"}

      sub = Enum.find(subs, &(&1.paths == [])) ->
        {:error, sub.line, "#{sub.name} has no paths:"}

      twice != nil ->
        {id, sub} = twice
        {:error, sub.line, "##{id} is in two subsystems"}

      true ->
        {:ok, %{plan | subsystems: Enum.map(subs, &Map.delete(&1, :line))}}
    end
  end

  ## The split

  @doc """
  The split's files, each by its path under the root: the system's top
  file and reasons rewritten, and each subsystem file with its reasons.
  `names` are the namespaces a citation may name (the graph's), so a
  bare id continuing another system's list is left to it. `{:refused,
  why}` for a plan id the top file does not define, or a subsystem file
  the system already has (`existing`, its paths).
  """
  @spec split(String.t(), source(), plan(), keyword()) ::
          {:ok, %{String.t() => String.t()}} | {:refused, String.t()}
  def split(system, %{top: top} = source, plan, opts \\ []) do
    names = MapSet.new([system | Keyword.get(opts, :names, [])])
    decisions = Graph.decisions(system, top)
    defined = MapSet.new(decisions, fn d -> elem(d.ref, 1) end)

    with :ok <- all_defined(plan, defined, system),
         :ok <- none_exist(plan, system, Keyword.get(opts, :existing, [])) do
      {:ok, files(system, source, plan, {decisions, names})}
    end
  end

  defp all_defined(plan, defined, system) do
    case for(s <- plan.subsystems, id <- s.decisions, not MapSet.member?(defined, id), do: id) do
      [] ->
        :ok

      missing ->
        {:refused,
         "#{Enum.map_join(missing, ", ", &"#{system}##{&1}")}: no such decision in #{Tree.doc_file(system)}"}
    end
  end

  defp none_exist(plan, system, existing) do
    case for(
           s <- plan.subsystems,
           path = Tree.doc_file("#{system}/#{s.name}"),
           path in existing,
           do: path
         ) do
      [] ->
        :ok

      paths ->
        {:refused,
         "#{Enum.join(paths, ", ")} already exists; a split writes new subsystem files only"}
    end
  end

  defp files(system, %{top: top, reasons: reasons}, plan, {decisions, names}) do
    moved = for s <- plan.subsystems, id <- s.decisions, into: %{}, do: {id, s.name}
    by_id = Map.new(decisions, &{elem(&1.ref, 1), &1})
    reason_spans = reason_spans(reasons || "", system)
    top_lines = Tree.lines(top)

    gone =
      for {id, _sub} <- moved,
          {from, to} = by_id[id].lines,
          n <- from..to,
          into: MapSet.new(),
          do: n

    subs =
      sub_files(
        system,
        plan,
        {decisions, moved, by_id},
        {top_lines, reasons, reason_spans},
        names
      )

    kept = for {line, n} <- top_lines, not MapSet.member?(gone, n), do: line
    legacy = decisions |> Enum.map(&elem(&1.ref, 1)) |> Enum.max(fn -> 0 end)

    entries =
      for s <- plan.subsystems, do: %{ns: "#{system}/#{s.name}", scope: s.scope}

    new_top =
      kept
      |> Enum.join("\n")
      |> front_matter(top_paths(top, plan), legacy)
      |> Subsystems.ensure(entries)

    top_files = %{Tree.doc_file(system) => new_top}

    top_files =
      if reasons do
        gone_reasons =
          for {id, _sub} <- moved,
              {from, to} <- [reason_spans[id]],
              n <- from..to,
              into: MapSet.new(),
              do: n

        kept_reasons =
          for {line, n} <- Tree.lines(reasons), not MapSet.member?(gone_reasons, n), do: line

        Map.put(top_files, Tree.reasons_file(system), Enum.join(kept_reasons, "\n"))
      else
        top_files
      end

    Map.merge(top_files, subs)
  end

  defp span(lines, {from, to}),
    do:
      lines
      |> Enum.filter(fn {_l, n} -> n >= from and n <= to end)
      |> Enum.map_join("\n", &elem(&1, 0))

  # Each reasons entry's lines, by its id: its heading to the line before
  # the next heading, as `Graph.reason/2` reads it.
  defp reason_spans(text, system) do
    lines = Tree.lines(text)
    last = length(lines)
    heads = for {line, n} <- lines, Regex.match?(~r/^\s*#+\s/, line), do: n

    for {ref, [line | _]} <- Tree.decision_refs(text, system), into: %{} do
      next = Enum.find(heads, last + 1, &(&1 > line))
      {elem(ref, 1), {line, next - 1}}
    end
  end

  defp sub_file(ns, s, text) do
    paths = Enum.map_join(s.paths, "", &"  - #{&1}\n")

    "---\npaths:\n#{paths}scope: #{s.scope}\n---\n\n# #{ns}\n\n#{@stub}\n\n" <>
      String.trim_trailing(text) <> "\n"
  end

  defp reasons_head(ns), do: "# #{ns}: reasons\n\n"

  # The top file's paths: the plan's `top_paths:`, or its own globs no
  # subsystem took.
  defp top_paths(_top, %{top_paths: paths}) when is_list(paths), do: paths

  defp top_paths(top, plan) do
    taken = MapSet.new(for s <- plan.subsystems, p <- s.paths, do: p)

    case Tree.paths(top) do
      {:ok, globs} -> for {glob, _n} <- globs, not MapSet.member?(taken, glob), do: glob
      _none -> []
    end
  end

  # The front matter with its `paths:` replaced and `legacy:` set; any
  # other key kept as written.
  defp front_matter(text, paths, legacy) do
    case String.split(text, "\n") do
      ["---" | rest] ->
        {front, ["---" | body]} = Enum.split_while(rest, &(&1 != "---"))
        others = other_keys(front)

        listed =
          if paths == [], do: ["paths: []"], else: ["paths:" | Enum.map(paths, &"  - #{&1}")]

        Enum.join(["---" | listed ++ others ++ ["legacy: #{legacy}", "---" | body]], "\n")

      _no_front_matter ->
        text
    end
  end

  defp other_keys(front) do
    {_in_paths, kept} =
      Enum.reduce(front, {false, []}, fn line, {in_paths, kept} ->
        cond do
          String.starts_with?(line, "paths:") -> {true, kept}
          in_paths and String.starts_with?(line, " ") -> {true, kept}
          String.starts_with?(line, "legacy:") -> {false, kept}
          true -> {false, kept ++ [line]}
        end
      end)

    kept
  end

  ## The check

  @doc """
  Every way the new files fail the split's rule, one line each, `[]`
  when none: each decision of the old top file is found in the new files
  by its id, its text and its reasons entry byte-identical, apart from
  the ids qualified in moved text (`Graph.qualify/3`). `new` holds the
  system's files by path, as `split/4` answers them or the tree holds
  them.
  """
  @spec verify(String.t(), source(), %{String.t() => String.t()}, keyword()) :: [String.t()]
  def verify(system, %{top: top, reasons: reasons}, new, opts \\ []) do
    names = MapSet.new([system | Keyword.get(opts, :names, [])])
    old = Graph.build(%{system => top}, if(reasons, do: %{system => reasons}, else: %{}))

    {docs, why} =
      Enum.reduce(new, {%{}, %{}}, fn {path, text}, {docs, why} ->
        case {Tree.doc_path(path), String.replace_suffix(path, ".reasons.md", ".md")} do
          {{kind, ns}, _doc} when kind in [:top, :sub] -> {Map.put(docs, ns, text), why}
          {:reasons, doc} -> reasons_of(doc, text, docs, why)
          _other -> {docs, why}
        end
      end)

    now = Graph.build(docs, why)

    for {ref, d} <- Enum.sort_by(old.decisions, fn {_ref, d} -> d.line end),
        problem <- compare(ref, d, old, now, names) do
      problem
    end
  end

  defp reasons_of(doc, text, docs, why) do
    case Tree.doc_path(doc) do
      {_kind, ns} -> {docs, Map.put(why, ns, text)}
      nil -> {docs, why}
    end
  end

  defp sub_files(
         system,
         plan,
         {decisions, moved, by_id},
         {top_lines, reasons, reason_spans},
         names
       ) do
    for s <- plan.subsystems, reduce: %{} do
      acc ->
        ns = "#{system}/#{s.name}"

        ids =
          Enum.filter(Enum.map(decisions, &elem(&1.ref, 1)), &(Map.get(moved, &1) == s.name))

        text =
          Enum.map_join(
            ids,
            "\n",
            &Graph.qualify(span(top_lines, by_id[&1].lines), system, names)
          )

        why =
          for id <- ids,
              span = reason_spans[id],
              do: Graph.qualify(span(Tree.lines(reasons), span), system, names)

        why = Enum.map_join(why, "\n\n", &String.trim_trailing/1)

        acc
        |> Map.put(Tree.doc_file(ns), sub_file(ns, s, text))
        |> Map.put(Tree.reasons_file(ns), reasons_head(ns) <> why <> "\n")
    end
  end

  defp compare({system, n} = ref, d, old, now, names) do
    id = "#{system}##{n}"

    case now.decisions[ref] do
      nil ->
        ["#{id}: in no file of the split"]

      moved ->
        expect = &expected(&1, moved, system, names)

        text_drift(id, moved, d, expect, system) ++
          reason_drift(
            id,
            moved,
            {Graph.reason(old, ref), Graph.reason(now, ref)},
            expect,
            system
          )
    end
  end

  defp expected(text, %{doc: doc}, system, _names) when doc == system, do: text
  defp expected(text, _moved, system, names), do: Graph.qualify(text, system, names)

  defp text_drift(id, moved, d, expect, system) do
    if moved.text == expect.(d.text),
      do: [],
      else: ["#{id}: its text in #{moved.path} is not the old text#{qualified(moved, system)}"]
  end

  defp reason_drift(_id, _moved, {nil, nil}, _expect, _system), do: []

  defp reason_drift(id, _moved, {{_l, _body}, nil}, _expect, _system),
    do: ["#{id}: its reason is in no reasons file of the split"]

  defp reason_drift(id, _moved, {nil, _new}, _expect, _system),
    do: ["#{id}: a reason the old file had none for"]

  defp reason_drift(id, moved, {{_l, body}, {_m, new_body}}, expect, system) do
    if new_body == expect.(body),
      do: [],
      else: [
        "#{id}: its reason in #{Tree.reasons_file(moved.doc)} is not the old reason#{qualified(moved, system)}"
      ]
  end

  defp qualified(%{doc: doc}, system) when doc == system, do: ""
  defp qualified(_moved, system), do: " with its bare ids qualified to #{system}#n"
end

defmodule Oneiroi.Apsu.Policies.Exports do
  @moduledoc """
  The `exports` check (apsu#94): a system's or subsystem's boundary
  exports its facade and nothing else.

  The facade is the boundary's own module, a system's `use
  Oneiroi.System` file or a subsystem's `use Oneiroi.Subsystem` one, and
  Boundary exports it without a word; every call in through it is a
  `defexport`, timed and attributed (apsu#25). A module named in
  `exports:` is a way in that skips the span, so each entry is reported
  unless one of two things says why it stays:

    * `# oneiroi:allow unwrapped_export <reason>` on its line or the
      line above, the reason written out: what no function can stand in
      for (a struct another system builds or matches, an event module it
      subscribes to, a worker its config names). A tag with no reason is
      reported, and so is one that excuses nothing.
    * `priv/unwrapped_exports.lock`, the entries that predate the rule,
      one `<boundary> <entry>` a line: a debt that only shrinks. An
      entry the tree no longer exports is reported, so the lock goes as
      the debt does.

  The root boundaries (`Oneiroi`, `OneiroiWeb`, the application) are
  not systems and are not read.
  """

  @behaviour Oneiroi.Audit.Check

  alias Oneiroi.Audit.Source

  @tag "unwrapped_export"
  @lock "priv/unwrapped_exports.lock"
  @roots ["Oneiroi", "OneiroiWeb", "Oneiroi.Application"]

  @doc "The bare name a `oneiroi:allow` comment gives this check."
  @spec tag() :: String.t()
  def tag, do: @tag

  @impl Oneiroi.Audit.Check
  def run(scope) do
    lock_path = lock_path(scope)
    {locked, lock_problems} = lock(lock_path)

    files =
      scope
      |> Path.wildcard()
      |> Enum.sort()

    {problems, seen} = Enum.reduce(files, {[], MapSet.new()}, &read(&1, &2, locked))

    stale =
      for {key, line} <- Enum.sort_by(locked, &elem(&1, 1)),
          not MapSet.member?(seen, key) do
        "#{lock_path}:#{line}: exports: #{key} is locked but no boundary exports it (remove the line)"
      end

    problems ++ lock_problems ++ stale
  end

  defp read(path, {problems, seen}, locked) do
    case Source.read(path) do
      {:ok, source} ->
        entries = entries(source)
        keys = MapSet.new(entries, fn {_line, key} -> key end)

        unlocked =
          for {line, key} = entry <- entries, not Map.has_key?(locked, key), do: {line, entry}

        {problems ++ report(source, unlocked) ++ unreasoned(source), MapSet.union(seen, keys)}

      {:error, problem} ->
        {problems ++ [problem], seen}
    end
  end

  @doc false
  # Every `exports:` entry of the file's boundary, as `{line, "<boundary> <entry>"}`.
  @spec entries(Source.t()) :: [{non_neg_integer(), String.t()}]
  def entries(source) do
    Source.collect(source.ast, fn
      {:defmodule, _meta, [{:__aliases__, _a, parts}, [do: body]]} -> boundary(parts, body)
      _node -> []
    end)
  end

  defp boundary(parts, body) do
    boundary = Enum.map_join(parts, ".", &Atom.to_string/1)

    if boundary in @roots,
      do: [],
      else: for({line, entry} <- exports(body), do: {line, "#{boundary} #{entry}"})
  end

  defp exports(body) do
    body
    |> List.wrap()
    |> block()
    |> Enum.flat_map(fn
      {:use, meta, [{:__aliases__, _a, [:Boundary]}, opts]} when is_list(opts) ->
        case Keyword.get(opts, :exports) do
          list when is_list(list) -> Enum.map(list, &{entry_line(&1), entry(&1)})
          # A mass export (`:all`, `{:all, except: [...]}`) is one entry,
          # held at the `use` line: its literal carries no line of its own.
          nil -> []
          all -> [{meta[:line], Macro.to_string(all)}]
        end

      _other ->
        []
    end)
  end

  # A mass export, `{Events, []}`, is a bare two-tuple with no line of its
  # own: its line is its alias's, so a reason above it can excuse it.
  defp entry_line({{:__aliases__, _meta, _parts} = name, _opts}), do: Source.line(name)
  defp entry_line(node), do: Source.line(node)

  defp block([{:__block__, _meta, nodes}]), do: nodes
  defp block(nodes), do: nodes

  defp entry({:__aliases__, _meta, parts}), do: Enum.map_join(parts, ".", &Atom.to_string/1)
  defp entry({{:__aliases__, _meta, _parts} = name, _opts}), do: entry(name)
  defp entry(other), do: Macro.to_string(other)

  defp report(source, unlocked) do
    findings =
      for {line, {_line, key}} <- unlocked do
        [_boundary, name] = String.split(key, " ", parts: 2)

        {line,
         "exports: #{name} is exported unwrapped; call it through a defexport on the facade, " <>
           "or say why with # oneiroi:allow #{@tag} <reason> (apsu#94)"}
      end

    tagged = tagged(source)
    violated = MapSet.new(findings, &elem(&1, 0))

    unallowed =
      for {line, message} <- findings,
          not MapSet.member?(tagged, line),
          not MapSet.member?(tagged, line - 1),
          do: "#{source.path}:#{line}: #{message}"

    # An escape on an entry the lock already covers is not idle: it is the
    # reason the entry will keep once the lock line goes.
    covered = MapSet.new(entries(source), &elem(&1, 0))

    idle =
      for line <- Enum.sort(tagged),
          not MapSet.member?(violated, line),
          not MapSet.member?(violated, line + 1),
          not MapSet.member?(covered, line),
          not MapSet.member?(covered, line + 1),
          do:
            "#{source.path}:#{line}: oneiroi:allow #{@tag} excuses nothing on this line or the next (remove it)"

    unallowed ++ idle
  end

  defp tagged(source) do
    for %{line: line, text: text} <- source.comments,
        String.contains?(text, "oneiroi:allow #{@tag}"),
        into: MapSet.new(),
        do: line
  end

  defp unreasoned(source) do
    for %{line: line, text: text} <- source.comments,
        [_all, reason] <- [Regex.run(~r/oneiroi:allow #{@tag}(.*)$/, text) || [nil, nil]],
        is_binary(reason),
        String.trim(reason, " —-:") == "" do
      "#{source.path}:#{line}: exports: oneiroi:allow #{@tag} gives no reason; say what no function can stand in for"
    end
  end

  ## The lock

  defp lock_line({l, n}, {locked, problems}, path) do
    key = String.trim(l)

    cond do
      not Regex.match?(~r/^[A-Z][\w.]* [A-Z][\w.]*$/, key) ->
        {locked, problems ++ ["#{path}:#{n}: exports: expected \"<boundary> <entry>\""]}

      Map.has_key?(locked, key) ->
        {locked, problems ++ ["#{path}:#{n}: exports: #{key} is locked twice"]}

      true ->
        {Map.put(locked, key, n), problems}
    end
  end

  defp lock_path(scope) do
    case String.split(scope, "lib/", parts: 2) do
      [root, _glob] -> Path.join(root, @lock)
      [_no_lib] -> @lock
    end
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp lock(path) do
    case File.read(path) do
      {:ok, text} ->
        text
        |> String.split("\n")
        |> Enum.with_index(1)
        |> Enum.reject(fn {l, _n} ->
          String.trim(l) == "" or String.starts_with?(String.trim(l), "#")
        end)
        |> Enum.reduce({%{}, []}, &lock_line(&1, &2, path))

      {:error, :enoent} ->
        {%{}, []}

      {:error, reason} ->
        {%{}, ["#{path}: cannot be read (#{:file.format_error(reason)})"]}
    end
  end
end

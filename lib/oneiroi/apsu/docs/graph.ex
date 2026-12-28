defmodule Oneiroi.Apsu.Docs.Graph do
  @moduledoc """
  The system docs' decisions as a graph (apsu#56), read for
  `mix oneiroi.decision`: one decision with its reason, what it changes,
  what changes it, what cites it and the code that cites it, so a
  session reads a decision's neighbourhood instead of a whole doc.

  Read in the literal forms the docs are written in:

    * **A decision** opens where the `docs` check's reader finds its id
      (`Oneiroi.Apsu.Docs.Tree.decision_ids/1`: a `## #n` heading or a
      `- **#n` bold item) and runs to the next decision; a bold item
      also stops at any heading, a heading at one of its level or above.
      Its title is the rest of its heading, or its bold run.
    * **A citation** is `name#n` (`system:` in front allowed, `screen:`
      not a system) for a system with a doc, or a bare `#n`, which is
      its own doc's. A bare `#n` that continues a list (`sunna#54, #56`,
      `#10 to #13`) belongs to the list's system, a range taking every
      number in it; one after `PR` or `issue` is no decision.
    * **A change** is a clause: `Supersedes`, `Amends`, `Retires`,
      `Replaces`, `Narrows` or `Extends` (lower case only directly
      before a citation) names what the decision changes, to the
      clause's end (`.`, `;`, `:` or the parenthesis it sits in);
      `Superseded in part:` the same. `Retired by`, `Superseded by`,
      `Amended by`, `Replaced by`, `Narrowed by` and `Extended by`
      (`in part` or `for ...` between allowed), directly before a
      citation, name what changes it. A marker is read as the
      decision's own; a change worded otherwise is not seen.
    * **Retired or superseded**, for the index: its own `Retired by` or
      `Superseded by` with a capital, or another decision's `Retires`,
      `Supersedes` or `Replaces` naming it whole (directly after the
      verb, not `#n's`).
    * **A pointer** (apsu#77): a decision whose body opens with
      `Superseded by <refs>` naming them whole, or with `Retired` (not
      `in part`). Its pointer line is `Superseded by <refs>.`, or a
      retirement's first line (a parenthesis ending at its close); what
      the body says beyond it is its `extra`, empty for a pure pointer.
      A pointer's status is its own, and its mark names what it points
      to. `old_text/3` reads a pointer's old text from git, at the
      commit before the PR its reason's `Text until PR #N.` names.
    * **Proposed** (apsu#90): a decision whose body opens with
      `(Proposed by ..., not built`, as a decision transfer marks a new
      or changed rule until its build removes the mark. What it changes
      has not taken effect: its whole changes leave their targets live,
      marked as pending (`to be superseded by <ref> (proposed)`), and
      the decision itself is marked `proposed`.

    * **A subsystem file** (apsu#91), `systems/<system>/<name>.md`, is a
      doc of its own namespace, `<system>/<name>`: a bare `#n` in it is
      `<system>/<name>#n`, cited so anywhere else (`sunna/queue#<n>`). A
      legacy decision moved into it keeps its id, headed qualified
      (`- **sunna#80 ...**`), and `sunna#80` reads it wherever it now
      lives. A system's index is its top file's, with its subsystems
      listed from their `scope:`.

  Pure over doc text, but for `load/1` and `code_citations/3`, which
  read the files under a root they are given.
  """

  alias Oneiroi.Apsu.Docs.Tree

  @code_dirs ~w(lib test client/src sdk config)
  @skip_dirs ~w(node_modules _build _build.nosync deps .git dist .elixir_ls cover)

  @ref ~r/(?<![\w\/.:#&-])(?:(system|screen):)?(?:([a-z][a-z0-9-]*[a-z0-9])(?:\/([a-z](?:[a-z0-9_-]*[a-z0-9])?))?)?#(\d+)\b/
  # A decision's opening id, bare or qualified (apsu#91).
  @opening_id "(?:[a-z][a-z0-9-]*[a-z0-9](?:\\/[a-z](?:[a-z0-9_-]*[a-z0-9])?)?)?#\\d+"
  @item_title Regex.compile!("\\*\\*#{@opening_id}\\s*(.*?)\\*\\*")
  @item_open Regex.compile!("^\\s*(?:[-*]\\s+)?\\*\\*#{@opening_id}\\s*")
  @heading_open Regex.compile!("^\\s*#+\\s+#{@opening_id}\\s*")
  @item_head Regex.compile!("\\A\\s*(?:[-*]\\s+)?\\*\\*#{@opening_id}.*?\\*\\*")
  @list_gap ~r/^(?:\s*,\s*(?:and\s+|or\s+)?|\s+(?:and|or)\s+)$/
  @range_gap ~r/^(?:\s+to\s+|\s*[–-]\s*)$/u
  @list_end ~r/^\s*(?:[.;:)*]|$)/
  @not_decision ~r/(?:\b(?:PRs?|pull requests?|issues?|tickets?|tasks?|UTS)|Work ·)\s*$/iu
  @active ~r/\b(Supersedes|Amends|Retires|Replaces|Narrows|Extends|supersedes|amends|retires|replaces)\b\s*/
  @passive_part ~r/\b(Retired|Superseded|Amended|Replaced) in part:\s*/
  @passive_by ~r/\b(Retired|Superseded|Amended|Replaced|Narrowed|Extended|retired|superseded|amended|replaced|narrowed|extended)(\s+(?:in part|in place|for [^,.;:()]{1,40}?))?\s+by\s+/
  @kinds Map.new(
           [
             {"supersedes", ~w(supersedes superseded)},
             {"amends", ~w(amends amended)},
             {"retires", ~w(retires retired)},
             {"replaces", ~w(replaces replaced)},
             {"narrows", ~w(narrows narrowed)},
             {"extends", ~w(extends extended)}
           ]
           |> Enum.flat_map(fn {kind, verbs} -> Enum.map(verbs, &{&1, kind}) end)
         )

  @typedoc "A decision's id: its namespace (a system's doc name, or a system's and a subsystem's, `sunna/queue`) and its number."
  @type ref :: {String.t(), pos_integer()}

  @typedoc "One decision as its doc writes it: `doc` the namespace of the file it is in, `lines` its first and last line there (trailing blank lines in)."
  @type decision :: %{
          ref: ref(),
          doc: String.t(),
          lines: {pos_integer(), pos_integer()},
          path: String.t(),
          line: pos_integer(),
          title: String.t(),
          text: String.t(),
          pointer: pointer() | nil,
          proposed: boolean()
        }

  @typedoc """
  A pointer-shaped decision's reading (apsu#77): `status` and the
  decisions its pointer line names, `line` that line as written, and
  `extra` whatever its body says beyond it (`""` for a pure pointer).
  """
  @type pointer :: %{
          status: :superseded | :retired,
          to: [ref()],
          line: String.t(),
          extra: String.t()
        }

  @typedoc "A change: `from` changes `to`, by its kind (`supersedes`, `amends`, ...)."
  @type edge :: %{from: ref(), to: ref(), kind: String.t(), whole: boolean()}

  @typedoc """
  Every system doc's decisions, their reasons, changes and citations.
  `systems` is each doc's decisions in its order, by the doc's namespace;
  `subsystems` each system's subsystem files, with their scopes.
  """
  @type t :: %{
          systems: %{String.t() => [ref()]},
          subsystems: %{String.t() => [%{ns: String.t(), scope: String.t() | nil}]},
          decisions: %{ref() => decision()},
          reasons: %{String.t() => String.t()},
          edges: [edge()],
          cites: %{ref() => [ref()]}
        }

  ## Reading

  @doc """
  The graph of the docs under `root`: every `systems/*.md` but the
  README, and every subsystem file `systems/<system>/<name>.md`
  (apsu#91), each with its `.reasons.md` sibling; an appendix
  (`.families.md`) is no doc.
  """
  # Sobelow reads `File.read!(path)` as a traversal; `path` is a doc
  # under the root the caller names.
  # sobelow_skip ["Traversal.FileModule"]
  @spec load(String.t()) :: t()
  def load(root) do
    found =
      for path <-
            Path.wildcard(Path.join(root, "systems/*.md")) ++
              Path.wildcard(Path.join(root, "systems/*/*.md")),
          relative = Path.relative_to(path, root),
          {kind, ns} <- [Tree.doc_path(relative)],
          kind in [:top, :sub],
          do: ns

    build(
      Map.new(found, &{&1, File.read!(Path.join(root, Tree.doc_file(&1)))}),
      for(
        ns <- found,
        File.regular?(Path.join(root, Tree.reasons_file(ns))),
        into: %{},
        do: {ns, File.read!(Path.join(root, Tree.reasons_file(ns)))}
      )
    )
  end

  @doc """
  The graph of the given docs and reasons, each by its namespace: a
  system's doc name (`sunna`), or a subsystem file's `<system>/<name>`.
  """
  @spec build(%{String.t() => String.t()}, %{String.t() => String.t()}) :: t()
  def build(docs, reasons) do
    names = names(docs)

    decisions =
      docs
      |> Enum.sort()
      |> Enum.flat_map(fn {name, text} -> decisions(name, text) end)
      |> Enum.map(&Map.put(&1, :pointer, read_pointer(&1, names)))
      |> Enum.map(&Map.put(&1, :proposed, read_proposed(&1)))

    read =
      Enum.map(decisions, fn d ->
        {d, refs_in(d.text, d.doc, names)}
      end)

    %{
      systems:
        Map.new(docs, fn {name, text} ->
          {name, text |> Tree.decision_refs(name) |> ids()}
        end),
      subsystems:
        docs
        |> Enum.filter(fn {name, _text} -> String.contains?(name, "/") end)
        |> Enum.sort()
        |> Enum.group_by(
          fn {name, _text} -> Tree.system_of(name) end,
          fn {name, text} -> %{ns: name, scope: scope(text)} end
        ),
      decisions: Map.new(decisions, &{&1.ref, &1}),
      reasons: reasons,
      edges: read |> Enum.flat_map(fn {d, tokens} -> edges(d, tokens) end) |> uniq_edges(),
      cites:
        Map.new(read, fn {d, tokens} ->
          {d.ref, tokens |> Enum.flat_map(& &1.refs) |> Enum.uniq() |> List.delete(d.ref)}
        end)
    }
  end

  # Every namespace a citation may name: each doc's, and each system a
  # subsystem file belongs to, so a legacy `sunna#80` reads with only
  # `sunna/queue` given.
  defp names(docs) do
    docs
    |> Map.keys()
    |> Enum.flat_map(&[&1, Tree.system_of(&1)])
    |> MapSet.new()
  end

  defp scope(text) do
    case Tree.front(text, "scope") do
      {:ok, scope, _line} -> scope
      :none -> nil
    end
  end

  defp ids(ids),
    do: ids |> Enum.sort_by(fn {_id, [line | _]} -> line end) |> Enum.map(&elem(&1, 0))

  @doc """
  The decisions of one doc, `ns` its namespace, in its order: each with
  its ref, the doc's path, its first and last line and its text. The
  split reads a top file's decisions through it (apsu#91).
  """
  @spec decisions(String.t(), String.t()) :: [map()]
  def decisions(name, text) do
    lines = Tree.lines(text)
    refs = Tree.decision_refs(text, name)

    by_line = Enum.flat_map(refs, fn {ref, ls} -> for l <- ls, do: {l, ref} end)

    opens = Map.new(by_line)
    first = Map.new(refs, fn {ref, [line | _]} -> {ref, line} end)

    for {line, ref} <- Enum.sort(by_line), first[ref] == line do
      [{opening, _n} | rest] = Enum.drop(lines, line - 1)
      level = heading_level(opening)

      body =
        Enum.take_while(rest, fn {l, n} ->
          not Map.has_key?(opens, n) and not ends(level, heading_level(l))
        end)

      %{
        ref: ref,
        doc: name,
        lines: {line, line + length(body)},
        path: Tree.doc_file(name),
        line: line,
        title: title(opening, level),
        text:
          [opening | Enum.map(body, &elem(&1, 0))] |> Enum.join("\n") |> String.trim_trailing()
      }
    end
  end

  defp heading_level(line) do
    case Regex.run(~r/^\s*(#+)\s/, line) do
      [_all, hashes] -> byte_size(hashes)
      nil -> nil
    end
  end

  # A bold item ends at any heading; a heading at one of its level or above.
  defp ends(_own, nil), do: false
  defp ends(nil, _next), do: true
  defp ends(own, next), do: next <= own

  defp title(line, nil) do
    case Regex.run(@item_title, line) do
      [_all, title] ->
        String.trim(title)

      nil ->
        line
        |> String.replace(@item_open, "")
        |> String.trim()
    end
  end

  defp title(line, _level),
    do:
      line
      |> String.replace(@heading_open, "")
      |> String.trim()

  ## Pointers

  # A subsystem's decision is cited `<system>/<subsystem>#<n>` (apsu#91),
  # so a legacy id living in a subsystem file can point to its successor.
  @pointer_ref "(?:system:)?(?:[a-z][a-z0-9-]*[a-z0-9](?:/[a-z][a-z0-9_-]*[a-z0-9])?)?#\\d+"
  @superseded Regex.compile!(
                "\\A[(*]*Superseded by #{@pointer_ref}(?:(?:\\s*,\\s*(?:and\\s+)?|\\s+and\\s+)#{@pointer_ref})*(?=[.:)*]|\\s*\\z)"
              )
  @superseded_line Regex.compile!(
                     "\\A[(*]*Superseded by #{@pointer_ref}(?:(?:\\s*,\\s*(?:and\\s+)?|\\s+and\\s+)#{@pointer_ref})*\\.[)*]*"
                   )
  @retired ~r/\A[(*]*Retired\b(?! in part)/

  # A proposed decision (apsu#90): its body opens with `(Proposed by
  # ..., not built`, the mark a decision transfer writes and the build
  # removes. `(Proposed amendment by ...`, a note on a built rule, is
  # not it.
  @proposed ~r/\A[(*]*Proposed by\b[^()\n]*?\bnot built\b/

  defp read_proposed(decision), do: Regex.match?(@proposed, body(decision.text))

  # A pointer-shaped decision (apsu#77): its body opens with
  # `Superseded by <refs>` naming them whole, or with `Retired` (not
  # `in part`). Its pointer line is `Superseded by <refs>.`, or for a
  # retirement the rest of that line (its cause), a parenthesis ending
  # at its close; `extra` is what the body says beyond it.
  defp read_pointer(decision, names) do
    body = body(decision.text)
    home = decision.doc

    cond do
      Regex.match?(@superseded, body) -> superseded(body, home, names)
      Regex.match?(@retired, body) -> retired(body, home, names)
      true -> nil
    end
  end

  defp superseded(body, home, names) do
    [{0, length} | _rest] =
      Regex.run(@superseded_line, body, return: :index) ||
        Regex.run(@superseded, body, return: :index)

    point(:superseded, binary_part(body, 0, length), rest(body, length), home, names)
  end

  defp retired(body, home, names) do
    [first | _rest] = String.split(body, "\n", parts: 2)

    line =
      case Regex.run(~r/\A\*?\([^)]*\)\*?/, first) do
        [wrapped] -> wrapped
        nil -> first
      end

    point(:retired, line, rest(body, byte_size(line)), home, names)
  end

  defp rest(body, from), do: binary_part(body, from, byte_size(body) - from)

  defp point(status, line, rest, home, names) do
    to =
      line
      |> refs_in(home, names)
      |> Enum.flat_map(& &1.refs)
      |> Enum.uniq()

    %{status: status, to: to, line: String.trim(line), extra: String.trim(rest)}
  end

  # The decision's text after its id and title: the rest of a bold
  # item's opening line and what follows, or what follows a heading.
  defp body(text) do
    [opening | rest] = String.split(text, "\n")

    head =
      if heading_level(opening),
        do: "",
        else: String.replace(opening, @item_head, "")

    [head | rest] |> Enum.join("\n") |> String.trim()
  end

  ## Citations

  # Every citation in `text`, in order: `%{refs, start, stop, ctx}`,
  # where `ctx` is a system's doc name, or `:other` for a name with no
  # system doc and `:not_decision` for a PR's or an issue's number.
  defp refs_in(text, home, names) do
    @ref
    |> Regex.scan(text, return: :index)
    |> Enum.reduce([], fn [{start, length}, kind, name, sub, number], acc ->
      n = text |> part(number) |> String.to_integer()
      prev = List.first(acc)
      name = namespace(part(text, name), part(text, sub))
      {ctx, from} = context(text, start, part(text, kind), name, prev, home, names)
      refs = if is_binary(ctx), do: Enum.map((from || n)..n//1, &{ctx, &1}), else: []
      refs = if refs == [] and is_binary(ctx), do: [{ctx, n}], else: refs
      [%{refs: refs, n: n, start: start, stop: start + length, ctx: ctx} | acc]
    end)
    |> Enum.reverse()
  end

  @doc """
  `text` with every bare `#n` that reads as `home`'s qualified to
  `home#n` (apsu#91), every other byte as it was: what moving a decision
  out of its system's top file into a subsystem file does to its text and
  its reasons entry, since bare there means the subsystem's namespace. A
  bare id the reader gives another system (one continuing `kumbukumbu#3,
  #4`) or none (`PR #5`) is left alone. `names` are the namespaces a
  citation may name, as `build/2` reads them.
  """
  @spec qualify(String.t(), String.t(), MapSet.t(String.t()) | [String.t()]) :: String.t()
  def qualify(text, home, names) do
    names = MapSet.new(names) |> MapSet.put(home)

    text
    |> refs_in(home, names)
    |> Enum.filter(&(&1.ctx == home and binary_part(text, &1.start, 1) == "#"))
    |> Enum.sort_by(& &1.start, :desc)
    |> Enum.reduce(text, fn token, acc ->
      binary_part(acc, 0, token.start) <>
        home <> binary_part(acc, token.start, byte_size(acc) - token.start)
    end)
  end

  defp namespace(name, ""), do: name
  defp namespace(name, sub), do: name <> "/" <> sub

  defp part(_text, {-1, _length}), do: ""
  defp part(text, {start, length}), do: binary_part(text, start, length)

  defp context(_text, _start, "screen", _name, _prev, _home, _names), do: {:other, nil}

  defp context(text, start, _kind, name, prev, _home, names) when name != "" do
    cond do
      not MapSet.member?(names, name) -> {:other, nil}
      range?(text, prev, start, name) -> {name, prev.n + 1}
      true -> {name, nil}
    end
  end

  defp context(text, start, _kind, "", prev, home, _names) do
    gap = if prev, do: binary_part(text, prev.stop, start - prev.stop), else: nil

    cond do
      gap && Regex.match?(@list_gap, gap) -> {prev.ctx, nil}
      prev && range?(text, prev, start, prev.ctx) -> {prev.ctx, prev.n + 1}
      Regex.match?(@not_decision, binary_part(text, 0, start)) -> {:not_decision, nil}
      true -> {home, nil}
    end
  end

  # `#10 to #13`, `proteus#1 to proteus#19`: a range in one system.
  defp range?(_text, nil, _start, _ctx), do: false

  defp range?(text, prev, start, ctx),
    do:
      prev.ctx == ctx and
        Regex.match?(@range_gap, binary_part(text, prev.stop, start - prev.stop))

  ## Changes

  defp edges(decision, tokens) do
    text = decision.text

    active =
      for [{at, length}, {vs, vl}] <- Regex.scan(@active, text, return: :index),
          verb = binary_part(text, vs, vl),
          from = at + length,
          upper?(verb) or starts_ref?(tokens, from),
          {ref, whole} <- clause(text, tokens, from) do
        %{from: decision.ref, to: ref, kind: kind(verb), whole: whole and whole_kind?(verb)}
      end

    part =
      for [{at, length}, {vs, vl}] <- Regex.scan(@passive_part, text, return: :index),
          {ref, _whole} <- clause(text, tokens, at + length) do
        %{from: decision.ref, to: ref, kind: kind(binary_part(text, vs, vl)), whole: false}
      end

    by =
      for [{at, length}, {vs, vl} | qualifier] <- Regex.scan(@passive_by, text, return: :index),
          from = at + length,
          starts_ref?(tokens, from),
          verb = binary_part(text, vs, vl),
          {ref, whole} <- clause(text, tokens, from) do
        whole = whole and verb in ["Retired", "Superseded"] and qualified?(qualifier)
        %{from: ref, to: decision.ref, kind: kind(verb), whole: whole}
      end

    Enum.reject(active ++ part ++ by, &(&1.from == &1.to))
  end

  defp qualified?([]), do: true
  defp qualified?([{-1, _length}]), do: true
  defp qualified?(_qualifier), do: false

  defp upper?(verb), do: String.upcase(String.first(verb)) == String.first(verb)

  defp whole_kind?(verb), do: kind(verb) in ["supersedes", "retires", "replaces"]

  defp kind(verb), do: Map.fetch!(@kinds, String.downcase(verb))

  defp starts_ref?(tokens, at), do: Enum.any?(tokens, &(&1.start == at and &1.refs != []))

  # The refs from `at` to the clause's end, each with whether it names
  # its decision whole: in the leading list right after the verb, and
  # that list all the clause says.
  defp clause(text, tokens, at) do
    stop = at + clause_length(binary_part(text, at, byte_size(text) - at), 0, 0)
    inside = Enum.filter(tokens, &(&1.start >= at and &1.start < stop))

    {pairs, lead} =
      Enum.reduce(inside, {[], at}, fn token, {acc, lead} ->
        leading = leading?(text, lead, token)
        {acc ++ Enum.map(token.refs, &{&1, leading}), if(leading, do: token.stop, else: nil)}
      end)

    # Whole only when the leading list is all the clause says: `Supersedes
    # sunna#4.`, not `sunna#4's ...` or `sunna#4 as to form`.
    whole =
      lead != nil and lead > at and
        Regex.match?(@list_end, binary_part(text, lead, byte_size(text) - lead))

    pairs
    |> Enum.map(fn {ref, leading} -> {ref, leading and whole} end)
    |> Enum.uniq_by(&elem(&1, 0))
  end

  defp leading?(_text, nil, _token), do: false

  defp leading?(text, lead, token) do
    gap = binary_part(text, lead, token.start - lead)
    gap == "" or Regex.match?(@list_gap, gap) or Regex.match?(@range_gap, gap)
  end

  defp clause_length(<<>>, _depth, n), do: n
  defp clause_length(<<c, _rest::binary>>, 0, n) when c in [?;, ?:, ?)], do: n
  defp clause_length(<<?., next, _rest::binary>>, 0, n) when next in [?\s, ?\n, ?*], do: n
  defp clause_length(<<?.>>, 0, n), do: n
  defp clause_length(<<?\n, ?\n, _rest::binary>>, _depth, n), do: n
  defp clause_length(<<?(, rest::binary>>, depth, n), do: clause_length(rest, depth + 1, n + 1)
  defp clause_length(<<?), rest::binary>>, depth, n), do: clause_length(rest, depth - 1, n + 1)
  defp clause_length(<<_c, rest::binary>>, depth, n), do: clause_length(rest, depth, n + 1)

  defp uniq_edges(edges) do
    edges
    |> Enum.group_by(&{&1.from, &1.to})
    |> Enum.map(fn {_pair, [first | _] = all} -> %{first | whole: Enum.any?(all, & &1.whole)} end)
    |> Enum.sort_by(&{&1.to, &1.from})
  end

  ## Queries

  @doc """
  An argument read: `{:system, name}` for `sunna`, `{:ref, {"sunna", 117}}`
  for `sunna#117` (`system:` in front allowed), `:error` for anything else.
  """
  @spec parse(String.t()) :: {:system, String.t()} | {:ref, ref()} | :error
  def parse(arg) do
    case Regex.run(
           ~r/^(?:system:)?([a-z][a-z0-9-]*[a-z0-9](?:\/[a-z](?:[a-z0-9_-]*[a-z0-9])?)?)(?:#(\d+))?$/,
           arg
         ) do
      [_all, name] -> {:system, name}
      [_all, name, n] -> {:ref, {name, String.to_integer(n)}}
      nil -> :error
    end
  end

  @doc """
  A decision by its ref, or a one-line error naming what is missing. A
  legacy ref (`sunna#80`) is found in whichever of its system's files
  holds it (apsu#91).
  """
  @spec fetch(t(), ref()) :: {:ok, decision()} | {:unknown, String.t()}
  def fetch(graph, {name, n} = ref) do
    cond do
      Map.has_key?(graph.decisions, ref) -> {:ok, graph.decisions[ref]}
      not known?(graph, name) -> {:unknown, unknown_system(name)}
      true -> {:unknown, "#{name}##{n}: no such decision in #{where(graph, name)}"}
    end
  end

  defp known?(graph, name),
    do: Map.has_key?(graph.systems, name) or Map.has_key?(graph.subsystems, name)

  # A legacy namespace is its system's top file and every subsystem file.
  defp where(graph, name) do
    case Map.get(graph.subsystems, name, []) do
      [] -> Tree.doc_file(name)
      _subs -> "#{Tree.doc_file(name)} or its subsystem files"
    end
  end

  @doc """
  A doc's decisions in its order, or a one-line error: a system's top
  file's (`sunna`), or one subsystem file's (`sunna/queue`).
  """
  @spec index(t(), String.t()) :: {:ok, [decision()]} | {:unknown, String.t()}
  def index(graph, name) do
    case Map.fetch(graph.systems, name) do
      {:ok, refs} -> {:ok, Enum.map(refs, &graph.decisions[&1])}
      :error -> {:unknown, unknown_system(name)}
    end
  end

  @doc "A system's subsystem files with their scopes, in name order (apsu#91); `[]` for a single-file system."
  @spec subsystems(t(), String.t()) :: [%{ns: String.t(), scope: String.t() | nil}]
  def subsystems(graph, name), do: Map.get(graph.subsystems, name, [])

  defp unknown_system(name), do: "#{name}: no such system (no #{Tree.doc_file(name)})"

  @doc """
  `:retired`, `:superseded` or `nil`: what the decision's markers, or a
  whole change of it, say. A change a proposed decision states has not
  taken effect (apsu#90): it is `pending/2`'s, never the status.
  """
  @spec status(t(), ref()) :: :retired | :superseded | nil
  def status(graph, ref) do
    kinds = for e <- graph.edges, e.to == ref, e.whole, not proposed?(graph, e.from), do: e.kind

    cond do
      pointer = pointer(graph, ref) -> pointer.status
      "retires" in kinds -> :retired
      kinds != [] -> :superseded
      true -> nil
    end
  end

  @doc "Whether the decision is marked proposed and not built (apsu#90)."
  @spec proposed?(t(), ref()) :: boolean()
  def proposed?(graph, ref), do: match?(%{proposed: true}, graph.decisions[ref])

  @doc """
  The whole changes of the decision that proposed decisions state, each
  `{from, kind}` by `from`: they take effect once `from` is built, and
  until then the decision stays live (apsu#90).
  """
  @spec pending(t(), ref()) :: [{ref(), String.t()}]
  def pending(graph, ref) do
    for(e <- graph.edges, e.to == ref, e.whole, proposed?(graph, e.from), do: {e.from, e.kind})
    |> Enum.uniq()
    |> Enum.sort()
  end

  @doc """
  The decision's pointer reading when its body opens with a pointer
  (`Superseded by <refs>.`, or `Retired.` with its cause; apsu#77),
  else `nil`. A pure pointer's `extra` is `""`.
  """
  @spec pointer(t(), ref()) :: pointer() | nil
  def pointer(graph, ref) do
    case graph.decisions[ref] do
      %{pointer: pointer} -> pointer
      _none -> nil
    end
  end

  @doc """
  The PR its reasons entry says the text stood until (`Text until PR
  #N.`, apsu#77), or `nil`.
  """
  @spec text_until(t(), ref()) :: pos_integer() | nil
  def text_until(graph, ref) do
    with {_line, body} <- reason(graph, ref),
         [_all, n] <- Regex.run(~r/\bText until PR #(\d+)\./, body) do
      String.to_integer(n)
    else
      _none -> nil
    end
  end

  @doc """
  The decisions this one's own text supersedes whole (its `Supersedes
  <refs>.` clauses), never a passive marker elsewhere.
  """
  @spec supersedes(t(), ref()) :: [ref()]
  def supersedes(graph, ref) do
    case graph.decisions[ref] do
      nil ->
        []

      d ->
        names =
          graph.systems |> Map.keys() |> Enum.flat_map(&[&1, Tree.system_of(&1)]) |> MapSet.new()

        tokens = refs_in(d.text, d.doc, names)

        for [{at, length}, {vs, vl}] <- Regex.scan(@active, d.text, return: :index),
            binary_part(d.text, vs, vl) == "Supersedes",
            {to, true} <- clause(d.text, tokens, at + length),
            to != ref,
            uniq: true,
            do: to
    end
  end

  @doc """
  The decision's entry in the `.reasons.md` sibling of the file it is
  in: `{line, text}`, or `nil`. A legacy decision moved into a
  subsystem file has its entry there, headed with its qualified id.
  """
  @spec reason(t(), ref()) :: {pos_integer(), String.t()} | nil
  def reason(graph, {name, _n} = ref) do
    doc = reason_doc(graph, ref, name)

    with text when is_binary(text) <- graph.reasons[doc],
         [line | _] <- Map.get(Tree.decision_refs(text, doc), ref) do
      body =
        text
        |> Tree.lines()
        |> Enum.drop(line)
        |> Enum.take_while(fn {l, _n} -> heading_level(l) == nil end)
        |> Enum.map_join("\n", &elem(&1, 0))
        |> String.trim()

      {line, body}
    else
      _none -> nil
    end
  end

  defp reason_doc(graph, ref, name) do
    case graph.decisions[ref] do
      %{doc: doc} -> doc
      nil -> name
    end
  end

  @doc "What the decision changes, each with its kind."
  @spec changes(t(), ref()) :: [{ref(), String.t()}]
  def changes(graph, ref), do: for(e <- graph.edges, e.from == ref, do: {e.to, e.kind})

  @doc "What changes the decision, each with its kind."
  @spec changed_by(t(), ref()) :: [{ref(), String.t()}]
  def changed_by(graph, ref),
    do: for(e <- graph.edges, e.to == ref, do: {e.from, e.kind}) |> Enum.sort()

  @doc "The other decisions that cite it."
  @spec cited_by(t(), ref()) :: [ref()]
  def cited_by(graph, ref) do
    graph.cites
    |> Enum.filter(fn {_from, refs} -> ref in refs end)
    |> Enum.map(&elem(&1, 0))
    |> Enum.sort()
  end

  @doc """
  The decision and everything that changes it, followed forward to the
  tips: each before what changes it, and otherwise the lower id first,
  so the oldest come first.
  """
  @spec chain(t(), ref()) :: [ref()]
  def chain(graph, ref) do
    reached = reach(graph, [ref], MapSet.new())

    edges =
      for e <- graph.edges, e.from in reached, e.to in reached, e.from != e.to, do: {e.to, e.from}

    order(Enum.sort(reached), Enum.uniq(edges), [])
  end

  defp reach(_graph, [], seen), do: seen

  defp reach(graph, [ref | rest], seen) do
    if MapSet.member?(seen, ref) do
      reach(graph, rest, seen)
    else
      changers = graph |> changed_by(ref) |> Enum.map(&elem(&1, 0))
      reach(graph, changers ++ rest, MapSet.put(seen, ref))
    end
  end

  # Kahn's order, the lowest ready id first; a cycle, which the docs
  # should never write, is laid out by id.
  defp order([], _edges, acc), do: Enum.reverse(acc)

  defp order(left, edges, acc) do
    next = Enum.find(left, fn ref -> not Enum.any?(edges, &(elem(&1, 1) == ref)) end) || hd(left)
    order(List.delete(left, next), Enum.reject(edges, &(elem(&1, 0) == next)), [next | acc])
  end

  ## Code

  @doc """
  Where each ref is cited qualified under `root`'s code directories
  (`lib`, `test`, `client/src`, `sdk`, `config` unless others are
  given), one `file:line,line` per file in path order, with the `docs`
  check's boundary, so `sunna#11` is not `sunna#117`.
  """
  # sobelow_skip ["Traversal.FileModule"]
  @spec code_citations(String.t(), [ref()], [String.t()]) :: %{ref() => [String.t()]}
  def code_citations(root, refs, dirs \\ @code_dirs) do
    wanted = MapSet.new(refs)
    names = refs |> Enum.map(&elem(&1, 0)) |> Enum.uniq() |> Enum.map_join("|", &Regex.escape/1)
    pattern = Regex.compile!("(?<![\\w\\/.:#&-])(?:system:)?(#{names})#(\\d+)\\b")

    found =
      for dir <- dirs,
          path <- walk(Path.join(root, dir)),
          text = File.read!(path),
          String.valid?(text),
          {line, n} <- Tree.lines(text),
          [_all, name, number] <- Regex.scan(pattern, line),
          ref = {name, String.to_integer(number)},
          MapSet.member?(wanted, ref),
          uniq: true do
        {ref, Path.relative_to(path, root), n}
      end

    Map.new(refs, fn ref ->
      {ref,
       for({^ref, path, n} <- found, do: {path, n})
       |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
       |> Enum.sort()
       |> Enum.map(fn {path, lines} -> "#{path}:#{lines |> Enum.sort() |> Enum.join(",")}" end)}
    end)
  end

  defp walk(path) do
    cond do
      Path.basename(path) in @skip_dirs ->
        []

      File.dir?(path) ->
        path |> File.ls!() |> Enum.sort() |> Enum.flat_map(&walk(Path.join(path, &1)))

      File.regular?(path) ->
        [path]

      true ->
        []
    end
  end

  ## Report

  @doc """
  What `mix oneiroi.decision` prints for its arguments: an index for a
  system, a decision with its neighbours for each ref, or with `chain:
  true` each ref's chain. `{:unknown, line}` on an unknown system, id or
  argument.
  """
  @spec report(t(), [String.t()], keyword()) :: {:ok, String.t()} | {:unknown, String.t()}
  def report(graph, args, opts) do
    with {:ok, wanted} <- parse_all(args),
         {:ok, blocks} <- blocks(graph, wanted, opts) do
      {:ok, Enum.join(blocks, "\n\n")}
    end
  end

  defp parse_all(args) do
    Enum.reduce_while(args, {:ok, []}, fn arg, {:ok, acc} ->
      case parse(arg) do
        :error -> {:halt, {:unknown, "#{arg}: not a system (sunna) or a decision (sunna#117)"}}
        parsed -> {:cont, {:ok, acc ++ [parsed]}}
      end
    end)
  end

  defp blocks(graph, wanted, opts) do
    with {:ok, found} <- found(graph, wanted) do
      refs = for {:ref, d} <- found, do: d.ref
      code = if (refs == [] or opts[:chain]) || opts[:text], do: %{}, else: code(opts, refs)
      {:ok, Enum.map(found, &block(graph, &1, code, opts))}
    end
  end

  defp code(opts, refs),
    do:
      code_citations(Keyword.fetch!(opts, :root), refs, Keyword.get(opts, :code_dirs, @code_dirs))

  defp found(graph, wanted) do
    Enum.reduce_while(wanted, {:ok, []}, fn
      {:system, name}, {:ok, acc} ->
        case index(graph, name) do
          {:ok, decisions} -> {:cont, {:ok, acc ++ [{:index, name, decisions}]}}
          {:unknown, why} -> {:halt, {:unknown, why}}
        end

      {:ref, ref}, {:ok, acc} ->
        case fetch(graph, ref) do
          {:ok, decision} -> {:cont, {:ok, acc ++ [{:ref, decision}]}}
          {:unknown, why} -> {:halt, {:unknown, why}}
        end
    end)
  end

  # A split system's index lists its subsystems after its own decisions
  # (apsu#91), each with its scope and its file.
  defp block(graph, {:index, name, decisions}, _code, _opts) do
    own =
      Enum.map(decisions, fn d ->
        mark = mark(graph, d.ref)
        "#{id(d.ref)}#{mark} #{d.title}"
      end)

    subs =
      case subsystems(graph, name) do
        [] ->
          []

        subs ->
          [
            "subsystems:"
            | Enum.map(subs, fn s ->
                "  #{s.ns}: #{s.scope || "(no scope)"} (#{Tree.doc_file(s.ns)}, #{length(Map.get(graph.systems, s.ns, []))} decisions)"
              end)
          ]
      end

    Enum.join(own ++ subs, "\n")
  end

  defp block(graph, {:ref, decision}, code, opts) do
    if opts[:chain] || opts[:text],
      do: chain_block(graph, decision, opts),
      else: ref_block(graph, decision, code)
  end

  defp ref_block(graph, d, code) do
    reason =
      case reason(graph, d.ref) do
        {line, body} -> "reason (#{Tree.reasons_file(d.doc)}:#{line}):\n#{body}"
        nil -> "reason: none"
      end

    Enum.join(
      [
        "== #{id(d.ref)}#{mark(graph, d.ref)} (#{d.path}:#{d.line})",
        d.text,
        "",
        reason,
        "",
        list("changes", for({ref, kind} <- changes(graph, d.ref), do: line(graph, ref, kind))),
        list(
          "changed by",
          for({ref, kind} <- changed_by(graph, d.ref), do: line(graph, ref, kind))
        ),
        list("cited by", for(ref <- cited_by(graph, d.ref), do: line(graph, ref, nil))),
        list("code", Map.get(code, d.ref, []))
      ],
      "\n"
    )
  end

  defp chain_block(graph, d, opts) do
    refs = chain(graph, d.ref)

    links =
      Enum.map(refs, fn ref ->
        case graph.decisions[ref] do
          nil ->
            "== #{id(ref)}: no such decision"

          link ->
            "== #{id(ref)}#{mark(graph, ref)} (#{link.path}:#{link.line})\n#{link.text}" <>
              old_block(graph, link, opts)
        end
      end)

    Enum.join(["chain: " <> Enum.map_join(refs, " -> ", &id/1) | links], "\n\n")
  end

  defp old_block(graph, link, opts) do
    if opts[:text] && link.pointer do
      case old_text(graph, link.ref, git_reader(opts)) do
        {:ok, pr, text} -> "\n-- its text until PR ##{pr}:\n#{text}"
        {:none, why} -> "\n-- its text: #{why}"
      end
    else
      ""
    end
  end

  defp git_reader(opts),
    do: Keyword.get_lazy(opts, :git, fn -> git(Keyword.fetch!(opts, :root)) end)

  @doc """
  A pointer's old text (apsu#77): the decision as its doc read at the
  commit before the PR its reasons entry names (`Text until PR #N.`),
  that PR found by its merge commit (`Merge pull request #N `) or else
  a first-parent commit naming `(#N)`. `git` runs a git command's
  arguments and answers `{:ok, output}` or `:error`; `{:none, line}`
  says in one line why there is no text.
  """
  @spec old_text(t(), ref(), ([String.t()] -> {:ok, String.t()} | :error)) ::
          {:ok, pos_integer(), String.t()} | {:none, String.t()}
  def old_text(graph, {name, _n} = ref, git) do
    with {:pr, pr} when is_integer(pr) <- {:pr, text_until(graph, ref)},
         {:commit, pr, sha} when is_binary(sha) <- {:commit, pr, pr_commit(git, pr)},
         {:doc, pr, [_ | _] = docs} <- {:doc, pr, old_docs(graph, ref, sha, git)},
         %{text: text} <- old_decision(docs, ref) do
      {:ok, pr, text}
    else
      {:pr, nil} ->
        {:none, "its reason names no `Text until PR #N.`"}

      {:commit, pr, nil} ->
        {:none, "PR ##{pr}'s commit is not in this checkout's history"}

      {:doc, pr, []} ->
        {:none, "#{Tree.doc_file(name)} cannot be read before PR ##{pr}"}

      nil ->
        {:none,
         "#{id(ref)} is not in #{Tree.doc_file(name)} before PR ##{text_until(graph, ref)}"}
    end
  end

  # The files a decision may have stood in before a PR (apsu#91): the one
  # it is in now, and for a legacy id moved into a subsystem file its
  # system's top file, where it stood before the split; each read with
  # its own namespace.
  defp old_docs(graph, {name, _n} = ref, sha, git) do
    now = reason_doc(graph, ref, name)

    for ns <- Enum.uniq([now, name]),
        {:ok, text} <- [git.(["show", "#{sha}^:#{Tree.doc_file(ns)}"])],
        do: {ns, text}
  end

  defp old_decision(docs, ref),
    do:
      Enum.find_value(docs, fn {ns, text} -> Enum.find(decisions(ns, text), &(&1.ref == ref)) end)

  defp pr_commit(git, pr) do
    Enum.find_value(
      [
        ["log", "--merges", "--format=%H", "-F", "--grep", "Merge pull request ##{pr} ", "HEAD"],
        ["log", "--first-parent", "--format=%H", "-F", "--grep", "(##{pr})", "HEAD"]
      ],
      fn args ->
        case git.(args) do
          {:ok, out} -> out |> String.split() |> List.first()
          :error -> nil
        end
      end
    )
  end

  # sobelow_skip ["CI.System"]
  defp git(root) do
    git = System.find_executable("git")

    fn args ->
      case git && System.cmd(git, ["-C", root | args], stderr_to_stdout: true) do
        {out, 0} -> {:ok, out}
        _no_git_or_failed -> :error
      end
    end
  end

  ## Search

  @search_cap 30

  @doc """
  What `mix oneiroi.decision search` prints for its words: the decisions
  whose title or text holds a word that starts with one of them, case
  apart, as `<system>#<n> <title>` lines (a retired or superseded one
  marked as in the index). Ranked by how many distinct words match, then
  by how many match in the title, then by system and number; at most
  #{@search_cap} lines, the last saying how many more there are when it
  cuts. `system:` narrows it to one doc, `{:unknown, line}` when there is
  no such doc.
  """
  @spec search(t(), [String.t()], keyword()) :: {:ok, String.t()} | {:unknown, String.t()}
  def search(graph, words, opts \\ []) do
    words = words |> Enum.flat_map(&String.split/1) |> Enum.map(&String.downcase/1) |> Enum.uniq()
    system = opts[:system]

    if system && not Map.has_key?(graph.systems, system) do
      {:unknown, unknown_system(system)}
    else
      patterns = Enum.map(words, &word_pattern/1)

      hits =
        for {ref, d} <- graph.decisions,
            system == nil or d.doc == system or Tree.system_of(d.doc) == system,
            {matched, in_title} = score(d, patterns),
            matched > 0 do
          {{-matched, -in_title, ref}, d}
        end
        |> Enum.sort_by(&elem(&1, 0))
        |> Enum.map(fn {_key, d} -> "#{id(d.ref)}#{mark(graph, d.ref)} #{d.title}" end)

      {:ok, search_text(hits, words, system)}
    end
  end

  # A word matches where a word of the text starts with it: `chain` finds
  # `chains`, never `unchained`.
  defp word_pattern(word),
    do: Regex.compile!("(?<![\\p{L}\\p{N}_])" <> Regex.escape(word), "iu")

  defp score(d, patterns) do
    Enum.reduce(patterns, {0, 0}, fn p, {matched, in_title} ->
      cond do
        Regex.match?(p, d.title) -> {matched + 1, in_title + 1}
        Regex.match?(p, d.text) -> {matched + 1, in_title}
        true -> {matched, in_title}
      end
    end)
  end

  defp search_text([], words, system),
    do: "no decision#{in_system(system)} matches: #{Enum.join(words, " ")}"

  defp search_text(hits, _words, system) when length(hits) > @search_cap do
    shown = Enum.take(hits, @search_cap - 1)
    more = length(hits) - length(shown)
    narrow = if system, do: "add words", else: "add words or --system <name>"
    Enum.join(shown ++ ["... #{more} more: #{narrow}"], "\n")
  end

  defp search_text(hits, _words, _system), do: Enum.join(hits, "\n")

  defp in_system(nil), do: ""
  defp in_system(system), do: " in #{Tree.doc_file(system)}"

  defp list(label, []), do: "#{label}: none"
  defp list(label, lines), do: Enum.join(["#{label}:" | Enum.map(lines, &("  " <> &1))], "\n")

  defp line(graph, ref, kind) do
    title =
      case graph.decisions[ref] do
        nil -> "(no such decision)"
        d -> d.title
      end

    kind = if kind, do: " [#{kind}]", else: ""
    "#{id(ref)}#{kind}#{mark(graph, ref)} #{title}"
  end

  defp mark(graph, ref) do
    proposed = if proposed?(graph, ref), do: " (proposed)", else: ""
    proposed <> status_mark(graph, ref) <> pending_mark(graph, ref)
  end

  defp status_mark(graph, ref) do
    case {pointer(graph, ref), status(graph, ref)} do
      {%{status: status, to: [_ | _] = to}, _status} ->
        " (#{status} by #{Enum.map_join(to, ", ", &id/1)})"

      {_pointer, nil} ->
        ""

      {_pointer, status} ->
        " (#{status})"
    end
  end

  # A live decision a proposed one will change whole (apsu#90): `(to be
  # superseded by sunna#264 (proposed))`, a retirement's `to be retired`.
  defp pending_mark(graph, ref) do
    graph
    |> pending(ref)
    |> Enum.group_by(fn {_from, kind} ->
      if kind == "retires", do: "retired", else: "superseded"
    end)
    |> Enum.sort()
    |> Enum.map_join(fn {verb, changes} ->
      " (to be #{verb} by #{Enum.map_join(changes, ", ", &id(elem(&1, 0)))} (proposed))"
    end)
  end

  defp id({name, n}), do: "#{name}##{n}"
end

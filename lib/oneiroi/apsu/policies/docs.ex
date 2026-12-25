defmodule Oneiroi.Apsu.Policies.Docs do
  @moduledoc """
  The `docs` check (apsu#37; CLAUDE.md's "Docs move with the code";
  conventions §13): the documents say what the tree has, where that can
  be read off the tree with certainty. The pipeline's doc lint runs only
  on ticket branches, so this one runs in every `mix oneiroi.audit`.

  What it holds, each against the code rather than the reverse:

    * **File maps.** Every `paths:` glob of `systems/*.md` and
      `screens/*.md` matches a file git tracks; every tracked file is
      claimed by exactly one system's map or listed unowned in
      `systems/README.md`'s `oneiroi:unowned` block, an exact path being
      a narrower claim than a glob; and every unowned entry matches a
      file.
    * **Decision ids.** No doc numbers two rules alike.
    * **Citations.** Every `name#17` (`system:` or `screen:` in front
      when a name is both) names a decision its doc defines, in every
      tracked text file; every `spec §6.3` names a section of the spec.
    * **Settings.** A spine-prefixed setting named in the system or
      screen docs, the spec, `CLAUDE.md` or `SETUP.md` is declared by
      some `config/0`, or listed retired in `systems/README.md`'s
      `oneiroi:retired-settings` block (and a retired one is not
      declared again), or listed proposed in its
      `oneiroi:proposed-settings` block (apsu#62); every declared
      setting is named in its own system's doc. A proposed entry is
      exactly one setting name and one decision citation; one that is
      not is reported at its line and exempts nothing. A well-formed
      entry is reported at its line when some `config/0` declares its
      name (the build takes it off), when the name is listed retired
      too, when no setting doc names it outside the two blocks, or when
      it begins with no system's spine. A name two or more well-formed
      entries list is reported at each repeat's line, naming the first
      entry's line; the first stays the entry, and those reports read it
      alone (apsu#66). Its citation is the Citations rule's, as a
      retired entry's is, a repeat's included. A missing block is an
      empty list.
    * **Tables.** Every projection a migration makes and none drops is
      named in its system's doc.
    * **Dependencies.** A system doc's "Depends on" carries the line
      `Boundary deps, as ... declares them: a, b.`, and it lists exactly
      the systems its export module's `use Boundary, deps:` names.
    * **Internal citations** (`internal_citations`, apsu#55). A standing
      system doc (`systems/*.md` but the `.reasons.md` siblings), head,
      epigraph and heading prose included, cites only what resolves
      inside the repository: no house letter or reply by number, no
      household, succession-workspace or dated thread path, no resident
      library citation, no oracle or research note by number, no
      numbered decision or test id of a house document, no `§` pointer
      into a document that is not the spec, the conventions or a file
      git tracks, and no `design/` path git does not track. The patterns
      are literal; a form that is not a citation is reworded, never
      excepted. The siblings are not scanned.

    * **Pointers** (apsu#77), read by `Oneiroi.Apsu.Docs.Graph`: a
      pointer says nothing beyond its pointer line; a decision whose
      `Supersedes` names another whole is answered by a pointer back
      (`Superseded by` it, and nothing more) once that decision is
      built, a proposed one's waiting for its build (apsu#90); no
      decision carries a
      parenthesized `Amended by` note; and a pointer's reasons entry
      says `Text until PR #N.`. Only decisions numbered above their
      system's floor (`floors/0`) are read, until the sweep PR removes
      it.

  What it leaves alone, because no rule reads it with certainty: prose
  claims, Owns lists beyond their tables, screens' words against the
  client, a feature row's status (`spec_features` holds the rows'
  form), and a quotation of something said inside the house, which has
  no token form and is caught by review.

  No `oneiroi:allow` escape: a doc is fixed by editing the doc, a
  retired setting has its own list with the decision that retired it,
  and a setting named before it is built has its own list with the
  decision that proposes it. No prose mark exempts anything.
  """

  @behaviour Oneiroi.Audit.Check

  alias Oneiroi.Apsu.Docs.Glob
  alias Oneiroi.Apsu.Docs.Graph
  alias Oneiroi.Apsu.Docs.Tree
  alias Oneiroi.Ref.Grammar

  @readme "systems/README.md"
  @spec_path "design/oneiroi-spec.md"
  @text ~w(.md .ex .exs .ts .tsx .js .cjs .sh .py .yml .yaml .heex .eex)
  @setting_docs ["CLAUDE.md", "SETUP.md", @spec_path]
  @citation ~r/(?<![\w\/.:-])(?:(system|screen):)?([a-z][a-z0-9-]*[a-z0-9])#(\d+)\b/
  @setting ~r/(?<![A-Za-z0-9_])[A-Z][A-Z0-9]*(?:_[A-Z0-9]+)+(?![A-Za-z0-9_])/
  @deps_line ~r/^Boundary deps, as `[^`]+` declares them: (.*)\.$/m

  # The internal families (apsu#55), each literal. A form that is not a
  # citation and matches is reworded in the doc, never excepted here.
  @internal [
    {"a house letter", ~r/\bletters? #\d+/i},
    {"a thread reply", ~r/\brepl(?:y|ies) #\d+/i},
    {"a household path", ~r/\bhouse\/[a-z0-9][a-z0-9-]*:[a-z]+\/[^\s`)"\]>,;]*/},
    {"a succession workspace path", ~r/\bsuccession\/[a-z0-9][a-z0-9-]*:[a-z]+\/[^\s`)"\]>,;]*/},
    {"a thread path", ~r/\bthreads?\/\d{4}-\d{2}-\d{2}-[^\s`)"\]>,;]*/},
    {"a resident library citation",
     ~r/(?<![\w\/.<>-])(?!(?:system|screen):)[a-z][a-z0-9-]*:[a-z]+\/[A-Za-z0-9][^\s`)"\]>,;]*/},
    {"an oracle or research note", ~r/\b(?:oracle|research)s? #\d+/i},
    {"a numbered decision of a house document", ~r/\bdecisions? \d{1,3}\b(?![-\d])/i},
    {"a test id of a house document", ~r/\bT-[A-Z]{1,3}\d+\b/}
  ]
  @section_pointer ~r/§\s?\d+(?:\.\d+)*/u
  @section_qualifier ~r/(?:\b(?:spec|conventions)|([A-Za-z0-9_.\/-]+\.md))`?\s*$/iu
  @section_connector ~r/^\s*(?:,|and|or|–|-|to)\s*$/u
  @design_path ~r/(?<![\w:\/.-])design\/[A-Za-z0-9._-]+(?:\/[A-Za-z0-9._-]+)*/

  @typedoc "A system as the check knows it: its doc's name, its slug, its export module and its settings."
  @type system :: %{doc: String.t(), slug: String.t(), module: module(), settings: [String.t()]}

  @impl Oneiroi.Audit.Check
  def run(scope) do
    # The scope is `systems/*.md`; the tree's root is two levels up, so a
    # test runs the check on a tree of its own without changing the cwd.
    root = scope |> Path.dirname() |> Path.dirname()

    case tracked(root) do
      {:ok, files} -> check(root, %{tracked: files, systems: systems()})
      {:problem, problem} -> [problem]
    end
  end

  @doc "The roster's systems, with the settings each `config/0` declares."
  @spec systems() :: [system()]
  def systems do
    for component <- Oneiroi.Boot.components() do
      slug = Atom.to_string(component.slug())

      %{
        doc: String.replace(slug, "_", "-"),
        slug: slug,
        module: component,
        settings: Enum.map(component.config(), &elem(&1, 1))
      }
    end
  end

  @doc """
  The regular files git tracks under `root`, relative to it.

  Tracked rather than present: an ignored build output, a dependency or
  an editor's copy is no file map's business, and a file not yet added
  is checked once it is.
  """
  # sobelow_skip ["CI.System"]
  @spec tracked(String.t()) :: {:ok, [String.t()]} | {:problem, String.t()}
  def tracked(root) do
    case System.cmd("git", ["-C", root, "ls-files", "-z"], stderr_to_stdout: true) do
      {out, 0} ->
        {:ok,
         out
         |> String.split(<<0>>, trim: true)
         |> Enum.filter(&File.regular?(Path.join(root, &1)))}

      {out, status} ->
        {:problem, "docs: git ls-files failed under #{root} (#{status}): #{String.trim(out)}"}
    end
  end

  @doc "Every problem in the tree at `root`, given the files git tracks and the roster."
  @spec check(String.t(), %{
          required(:tracked) => [String.t()],
          required(:systems) => [system()],
          optional(:floors) => %{String.t() => non_neg_integer()}
        }) :: [String.t()]
  def check(root, %{tracked: tracked, systems: systems} = given) do
    docs = %{
      systems: docs_in(root, tracked, "systems"),
      screens: docs_in(root, tracked, "screens"),
      readme: read(root, @readme),
      spec: read(root, @spec_path)
    }

    file_maps(docs, tracked) ++
      duplicate_ids(docs) ++
      citations(root, docs, tracked) ++
      settings(root, docs, tracked, systems) ++
      tables(root, docs, systems) ++
      dependencies(root, docs, systems) ++
      internal_citations(docs, tracked) ++
      pointers(root, docs, Map.get(given, :floors, floors()))
  end

  ## Reading

  defp docs_in(root, tracked, dir) do
    for path <- tracked,
        Path.dirname(path) == dir,
        Path.extname(path) == ".md",
        not String.ends_with?(path, ".reasons.md"),
        path != @readme,
        into: %{} do
      {Path.basename(path, ".md"), %{path: path, text: read(root, path) || ""}}
    end
  end

  # Sobelow reads `File.read(path)` as a traversal; `path` is a file git
  # tracks under the audited tree, or one of this module's attributes.
  # sobelow_skip ["Traversal.FileModule"]
  defp read(root, path) do
    case File.read(Path.join(root, path)) do
      {:ok, text} -> text
      {:error, _reason} -> nil
    end
  end

  defp problem(path, line, message), do: "#{path}:#{line}: docs: #{message}"
  defp problem(path, message), do: "#{path}: docs: #{message}"

  ## File maps

  defp file_maps(docs, tracked) do
    {system_claims, system_problems} = claims(docs.systems, :required)
    {screen_claims, screen_problems} = claims(docs.screens, :optional)
    {unowned, unowned_problems} = unowned(docs.readme)

    system_problems ++
      screen_problems ++
      unowned_problems ++
      unmatched(system_claims ++ screen_claims ++ unowned, tracked) ++
      ownership(system_claims, unowned, tracked)
  end

  defp claims(docs, required) do
    docs
    |> Enum.sort()
    |> Enum.reduce({[], []}, fn {name, %{path: path, text: text}}, {claims, problems} ->
      case {Tree.paths(text), required} do
        {{:ok, globs}, _required} ->
          {claims ++ Enum.map(globs, fn {glob, line} -> claim(name, path, glob, line) end),
           problems}

        {:none, :optional} ->
          {claims, problems}

        {:none, :required} ->
          {claims,
           problems ++
             [problem(path, 1, "a system doc carries its file map as paths: front matter")]}

        {{:error, line, why}, _required} ->
          {claims, problems ++ [problem(path, line, why)]}
      end
    end)
  end

  defp claim(owner, path, glob, line) do
    %{
      owner: owner,
      path: path,
      line: line,
      glob: glob,
      literal: Glob.literal?(glob),
      regex: Glob.compile(glob)
    }
  end

  defp unowned(nil),
    do: {[], [problem(@readme, "cannot be read, and it lists the unowned paths")]}

  defp unowned(text) do
    case Tree.fenced(text, "oneiroi:unowned") do
      nil ->
        {[], [problem(@readme, "has no ```oneiroi:unowned block")]}

      entries ->
        {Enum.map(entries, fn {glob, line} -> claim(:unowned, @readme, glob, line) end), []}
    end
  end

  defp unmatched(claims, tracked) do
    for claim <- claims, not Enum.any?(tracked, &Regex.match?(claim.regex, &1)) do
      problem(claim.path, claim.line, "#{claim.glob} matches no file git tracks")
    end
  end

  defp ownership(system_claims, unowned, tracked) do
    Enum.flat_map(tracked, fn file ->
      matching = Enum.filter(system_claims, &Regex.match?(&1.regex, file))
      exact = Enum.filter(matching, & &1.literal)
      owners = if(exact == [], do: matching, else: exact) |> Enum.map(& &1.owner) |> Enum.uniq()

      cond do
        length(owners) == 1 -> []
        owners != [] -> [problem(file, "claimed by #{Enum.join(owners, " and ")} alike")]
        Enum.any?(unowned, &Regex.match?(&1.regex, file)) -> []
        true -> [problem(file, "in no system's file map and not listed unowned in #{@readme}")]
      end
    end)
  end

  ## Decision ids

  defp duplicate_ids(docs) do
    for {_name, %{path: path, text: text}} <-
          Enum.sort(Map.merge(docs.systems, prefixed(docs.screens))),
        {id, [first, second | _rest]} <- Enum.sort(Tree.decision_ids(text)) do
      problem(
        path,
        second,
        "##{id} is numbered twice (lines #{first} and #{second}); numbers are never reused"
      )
    end
  end

  defp prefixed(screens), do: Map.new(screens, fn {name, doc} -> {"screen:" <> name, doc} end)

  ## Citations

  defp citations(root, docs, tracked) do
    ids = %{
      "system" =>
        Map.new(docs.systems, fn {name, doc} -> {name, Tree.decision_ids(doc.text)} end),
      "screen" => Map.new(docs.screens, fn {name, doc} -> {name, Tree.decision_ids(doc.text)} end)
    }

    sections = Tree.sections(docs.spec || "")

    for path <- tracked,
        Path.extname(path) in @text,
        text = read(root, path),
        is_binary(text),
        {line, n} <- Tree.lines(text),
        message <- line_citations(line, ids) ++ spec_citations(line, sections) do
      problem(path, n, message)
    end
  end

  defp line_citations(line, ids) do
    for [cited, kind, name, number] <- Regex.scan(@citation, line),
        kinds = cited_kinds(kind, name, ids),
        kinds != [],
        not Enum.any?(kinds, &Map.has_key?(ids[&1][name], String.to_integer(number))) do
      "#{cited} names no decision of #{Enum.map_join(kinds, " or ", &"#{&1}s/#{name}.md")}"
    end
  end

  defp cited_kinds("", name, ids),
    do: Enum.filter(["system", "screen"], &Map.has_key?(ids[&1], name))

  defp cited_kinds(kind, name, ids), do: if(Map.has_key?(ids[kind], name), do: [kind], else: [])

  defp spec_citations(line, sections) do
    # The extractor's own pattern (apsu#71): one pattern, held by the grammar.
    for [cited, number] <- Regex.scan(Grammar.spec_section_pattern(), line),
        not MapSet.member?(sections, number) do
      "#{cited} names no section of #{@spec_path}"
    end
  end

  ## Settings

  defp settings(root, docs, tracked, systems) do
    declared = Map.new(for s <- systems, name <- s.settings, do: {name, s.doc})
    spines = Enum.map(systems, &(String.upcase(&1.slug) <> "_"))
    {retired, retired_problems} = retired(docs.readme, declared)
    {proposed, malformed} = proposed(docs.readme)

    named =
      for path <- setting_docs(tracked),
          text = read(root, path),
          is_binary(text),
          {line, n} <- Tree.lines(text),
          [token] <- Regex.scan(@setting, line),
          String.starts_with?(token, spines),
          do: {token, path, n}

    undeclared =
      for {token, path, n} <- named,
          not Map.has_key?(declared, token),
          not Map.has_key?(retired, token),
          not Map.has_key?(proposed, token) do
        problem(
          path,
          n,
          "#{token} is declared by no config/0 (listed proposed in #{@readme} if a decision transfer proposes it, or retired if a decision retired it)"
        )
      end

    unnamed =
      for {name, doc} <- Enum.sort(declared),
          own = docs.systems[doc],
          own != nil,
          not Regex.match?(~r/(?<![A-Za-z0-9_])#{name}(?![A-Za-z0-9_])/, own.text) do
        problem(own.path, "names no #{name}, which #{doc}'s config/0 declares")
      end

    listed = %{declared: declared, retired: retired, spines: spines, named: named}

    retired_problems ++
      malformed ++ proposed_problems(proposed, docs.readme, listed) ++ undeclared ++ unnamed
  end

  defp setting_docs(tracked) do
    Enum.filter(tracked, fn path ->
      path in @setting_docs or
        (Path.dirname(path) in ["systems", "screens"] and Path.extname(path) == ".md")
    end)
  end

  defp retired(nil, _declared), do: {%{}, []}

  defp retired(text, declared) do
    entries = Tree.fenced(text, "oneiroi:retired-settings") || []

    {Map.new(entries, fn {entry, _n} -> {entry |> String.split() |> List.first(), entry} end),
     for {entry, n} <- entries,
         name = entry |> String.split() |> List.first(),
         Map.has_key?(declared, name) do
       problem(@readme, n, "#{name} is listed retired and declared again")
     end}
  end

  # The proposed list (apsu#62): each name's first well-formed entry as
  # `name => line`, and a problem for every entry that is not one setting
  # name and one decision citation. A malformed entry exempts nothing and
  # is never an entry. A later well-formed entry for a name already listed
  # is a repeat, reported at its own line naming the first's (apsu#66);
  # the first stays the entry, so the per-entry reports read it alone.
  defp proposed(nil), do: {%{}, []}

  defp proposed(text) do
    entries = Tree.fenced(text, "oneiroi:proposed-settings") || []

    Enum.reduce(entries, {%{}, []}, fn {entry, n}, {names, problems} ->
      case proposed_name(entry) do
        {:ok, name} -> listed_proposed(names, problems, name, n)
        :malformed -> {names, problems ++ [malformed(entry, n)]}
      end
    end)
  end

  defp listed_proposed(names, problems, name, n) do
    case Map.fetch(names, name) do
      {:ok, first} -> {names, problems ++ [repeated(name, first, n)]}
      :error -> {Map.put(names, name, n), problems}
    end
  end

  defp repeated(name, first, n) do
    problem(
      @readme,
      n,
      "#{name} is listed proposed again (lines #{first} and #{n}); keep one entry"
    )
  end

  # Exactly two tokens: one whole setting name, one whole decision citation.
  defp proposed_name(entry) do
    with [name, cited] <- String.split(entry),
         true <- whole?(@setting, name) and whole?(@citation, cited) do
      {:ok, name}
    else
      _malformed -> :malformed
    end
  end

  defp whole?(regex, token), do: Regex.run(regex, token, capture: :first) == [token]

  defp malformed(entry, n) do
    problem(
      @readme,
      n,
      "`#{entry}` is listed proposed but is not one setting name and one decision citation, so it exempts nothing"
    )
  end

  defp proposed_problems(proposed, readme, listed) do
    # The lines of both blocks: an entry never counts as naming its own
    # name, and README prose outside the blocks counts as any doc's does.
    blocks =
      for info <- ["oneiroi:proposed-settings", "oneiroi:retired-settings"],
          {_entry, n} <- Tree.fenced(readme || "", info) || [],
          into: MapSet.new(),
          do: n

    for {name, n} <- Enum.sort_by(proposed, &elem(&1, 1)),
        message <- proposed_entry(name, blocks, listed) do
      problem(@readme, n, message)
    end
  end

  defp proposed_entry(name, blocks, listed) do
    if String.starts_with?(name, listed.spines) do
      proposed_declared(name, listed) ++
        proposed_retired(name, listed) ++ proposed_orphan(name, blocks, listed)
    else
      [
        "#{name} is listed proposed and begins with no system's spine, so no doc's naming of it is read"
      ]
    end
  end

  defp proposed_declared(name, listed) do
    case Map.fetch(listed.declared, name) do
      {:ok, doc} ->
        ["#{name} is listed proposed and #{doc}'s config/0 declares it; take the entry off"]

      :error ->
        []
    end
  end

  defp proposed_retired(name, listed) do
    if Map.has_key?(listed.retired, name),
      do: ["#{name} is listed both proposed and retired"],
      else: []
  end

  defp proposed_orphan(name, blocks, listed) do
    named? =
      Enum.any?(listed.named, fn {token, path, n} ->
        token == name and not (path == @readme and MapSet.member?(blocks, n))
      end)

    if named?,
      do: [],
      else: [
        "#{name} is listed proposed and no setting doc names it outside the proposed and retired lists"
      ]
  end

  ## Tables

  defp tables(root, docs, systems) do
    slugs = systems |> Enum.map(& &1.slug) |> Enum.sort_by(&String.length/1, :desc)
    {made, dropped} = migrations(root)

    for table <- made |> MapSet.difference(dropped) |> Enum.sort(),
        slug = Enum.find(slugs, &String.starts_with?(table, &1 <> "_")),
        slug != nil,
        doc = docs.systems[String.replace(slug, "_", "-")],
        doc != nil,
        not Regex.match?(~r/(?<![a-z0-9_])#{table}(?![a-z0-9_])/, doc.text) do
      problem(doc.path, "names no #{table}, a table its migrations make")
    end
  end

  # Sobelow reads `File.read!(path)` as a traversal; `path` is a
  # migration under the audited tree.
  # sobelow_skip ["Traversal.FileModule"]
  defp migrations(root) do
    root
    |> Path.join("priv/repo/migrations/*.exs")
    |> Path.wildcard()
    |> Enum.reduce({MapSet.new(), MapSet.new()}, fn path, acc ->
      case Code.string_to_quoted(File.read!(path)) do
        {:ok, ast} -> migration(ast, acc)
        {:error, _reason} -> acc
      end
    end)
  end

  defp migration(ast, acc) do
    {_ast, acc} =
      Macro.prewalk(ast, acc, fn
        {:projection, _meta, [name | _rest]} = node, {made, dropped} when is_atom(name) ->
          {node, {MapSet.put(made, Atom.to_string(name)), dropped}}

        {drop, _meta, [{:table, _tmeta, [name | _rest]} | _more]} = node, {made, dropped}
        when drop in [:drop, :drop_if_exists] and is_atom(name) ->
          {node, {made, MapSet.put(dropped, Atom.to_string(name))}}

        node, acc ->
          {node, acc}
      end)

    acc
  end

  ## Internal citations

  defp internal_citations(docs, tracked) do
    files = MapSet.new(tracked)
    readme = if docs.readme, do: [%{path: @readme, text: docs.readme}], else: []

    for %{path: path, text: text} <- Enum.sort_by(Map.values(docs.systems) ++ readme, & &1.path),
        {n, cited, family} <- internal_citations_in(text, files) do
      problem(
        path,
        n,
        "#{cited} is #{family}; a standing doc cites only decision ids, repository files and pull requests (apsu#55)"
      )
    end
  end

  @doc """
  The internal citations in a doc's text (apsu#55), each as `{line, the
  cited text, its family}`, given the files git tracks. The `docs` check
  runs it on the standing system docs; it is public so the `.reasons.md`
  siblings, which the check does not scan, can be counted.
  """
  @spec internal_citations_in(String.t(), MapSet.t(String.t())) ::
          [{pos_integer(), String.t(), String.t()}]
  def internal_citations_in(text, tracked) do
    for {line, n} <- Tree.lines(text),
        {cited, family} <- line_internal(line, tracked) do
      {n, cited, family}
    end
  end

  defp line_internal(line, tracked) do
    literal =
      for {family, regex} <- @internal,
          [cited] <- Regex.scan(regex, line),
          do: {String.replace(cited, ~r/[.:]+$/, ""), family}

    literal ++ section_pointers(line, tracked) ++ design_paths(line, tracked)
  end

  # A `§` pointer stands only on the spec, the conventions or a file git
  # tracks, or continues a list that one of those opened (`spec §6.3 and
  # §6.4`).
  defp section_pointers(line, tracked) do
    {found, _allowed_end} =
      @section_pointer
      |> Regex.scan(line, return: :index)
      |> Enum.reduce({[], nil}, fn [{start, length}], {found, allowed_end} ->
        if section_allowed?(line, start, allowed_end, tracked) do
          {found, start + length}
        else
          {[
             {binary_part(line, start, length),
              "a section pointer into a document outside the repository"}
             | found
           ], nil}
        end
      end)

    Enum.reverse(found)
  end

  defp section_allowed?(line, start, allowed_end, tracked) do
    case Regex.run(@section_qualifier, binary_part(line, 0, start)) do
      [_qualifier] ->
        true

      [_qualifier, path] ->
        MapSet.member?(tracked, path)

      nil ->
        allowed_end != nil and
          Regex.match?(@section_connector, binary_part(line, allowed_end, start - allowed_end))
    end
  end

  defp design_paths(line, tracked) do
    for [path] <- Regex.scan(@design_path, line),
        path = String.trim_trailing(path, "."),
        not design_tracked?(path, tracked),
        do: {path, "a design path git does not track"}
  end

  defp design_tracked?(path, tracked) do
    MapSet.member?(tracked, path) or MapSet.member?(tracked, path <> ".md") or
      Enum.any?(tracked, &String.starts_with?(&1, path <> "/"))
  end

  ## Pointers

  # The pointer rule's floors (apsu#77): each system's highest decision
  # number when the rule landed. The pointer findings read only decisions
  # numbered above their system's floor, since the docs written before
  # it still carry "(Amended by" notes and pointers that say more than
  # their line; a system not listed has no floor. The sweep PR rewrites
  # those decisions and removes this floor.
  # Raised past the numbers the open transfers #379 and #380 take, so they
  # land under the rule they were written to.
  @floors %{
    "agathos-daimon" => 75,
    "apsu" => 76,
    "brain" => 225,
    "client" => 39,
    "daedalus" => 13,
    "dioscuri" => 22,
    "enki" => 7,
    "ethos" => 30,
    "eunomia" => 36,
    "gaia" => 84,
    "glitnir" => 12,
    "huginn-muninn" => 21,
    "janus" => 154,
    "kumbukumbu" => 235,
    "kvasir" => 37,
    "nisaba" => 32,
    "proteus" => 21,
    "seshat" => 194,
    "sima-qian" => 97,
    "sunna" => 268,
    "truss" => 13,
    "xenia" => 25
  }

  @doc "The pointer rule's per-system floors (apsu#77)."
  @spec floors() :: %{String.t() => non_neg_integer()}
  def floors, do: @floors

  # A decision is live or a pointer, never both; a whole supersession is
  # answered by a pointer back; no "(Amended by" note is written; a
  # pointer's reason says the PR its text stood until (apsu#77).
  defp pointers(root, docs, floors) do
    graph =
      Graph.build(
        Map.new(docs.systems, fn {name, doc} -> {name, doc.text} end),
        Map.new(docs.systems, fn {name, _doc} ->
          {name, read(root, "systems/#{name}.reasons.md") || ""}
        end)
      )

    for {{name, n} = ref, d} <-
          Enum.sort_by(graph.decisions, &{elem(&1, 1).path, elem(&1, 1).line}),
        n > Map.get(floors, name, 0),
        {line, message} <- pointer_findings(graph, ref, d) do
      problem(d.path, line, message <> " (apsu#77)")
    end
  end

  defp pointer_findings(graph, ref, d) do
    pointer_extra(ref, d) ++
      supersedes_back(graph, ref, d) ++ amended_notes(ref, d) ++ text_until(graph, ref, d)
  end

  defp pointer_extra(ref, %{pointer: %{extra: extra}} = d) when extra != "",
    do: [
      {d.line,
       "#{id(ref)} is a pointer and says more than its pointer line; a decision is live or a pointer, never both"}
    ]

  defp pointer_extra(_ref, _d), do: []

  # A proposed successor's supersession waits for its build (apsu#90):
  # until then the old decision is still what is built, and stays live.
  defp supersedes_back(graph, ref, d) do
    for to <- Graph.supersedes(graph, ref),
        not Graph.proposed?(graph, ref),
        Map.has_key?(graph.decisions, to),
        not points_back?(Graph.pointer(graph, to), ref) do
      {d.line,
       "#{id(ref)} supersedes #{id(to)}, which is not a pointer back to it (`Superseded by #{id(ref)}.`)"}
    end
  end

  defp points_back?(%{status: :superseded, to: to, extra: ""}, ref), do: ref in to
  defp points_back?(_pointer, _ref), do: false

  defp amended_notes(ref, d) do
    for {text, i} <- d.text |> String.split("\n") |> Enum.with_index(),
        String.contains?(text, "(Amended by") do
      {d.line + i,
       "#{id(ref)} carries an (Amended by ...) note; what changes a decision is computed by mix oneiroi.decision, and a change is a new decision citing it"}
    end
  end

  defp text_until(graph, ref, %{pointer: %{}} = d) do
    if Graph.text_until(graph, ref),
      do: [],
      else: [
        {d.line, "#{id(ref)} is a pointer and its reasons entry has no `Text until PR #N.` line"}
      ]
  end

  defp text_until(_graph, _ref, _d), do: []

  defp id({name, n}), do: "#{name}##{n}"

  ## Dependencies

  defp dependencies(root, docs, systems) do
    by_module = Map.new(systems, &{&1.module, &1.doc})

    for system <- Enum.sort_by(systems, & &1.doc),
        doc = docs.systems[system.doc],
        doc != nil,
        message <- deps_line(doc, boundary_deps(root, system, by_module)) do
      problem(doc.path, message)
    end
  end

  defp deps_line(doc, {:problem, why}), do: [why <> " (#{doc.path})"]

  defp deps_line(doc, {:ok, deps}) do
    case Regex.run(@deps_line, doc.text) do
      nil ->
        ["its Depends on carries no `Boundary deps, as ... declares them: ...` line"]

      [_all, "none"] ->
        differ([], deps)

      [_all, listed] ->
        listed |> String.split(",", trim: true) |> Enum.map(&String.trim/1) |> differ(deps)
    end
  end

  defp differ(listed, deps) do
    case {Enum.sort(listed), Enum.sort(deps)} do
      {same, same} ->
        []

      {listed, deps} ->
        [
          "its Boundary deps line lists #{inspect(listed)}; the export module's deps are #{inspect(deps)}"
        ]
    end
  end

  # The same: `path` is a system's export module under the audited tree.
  # sobelow_skip ["Traversal.FileModule"]
  defp boundary_deps(root, system, by_module) do
    path = Path.join(root, "lib/oneiroi/#{system.slug}.ex")

    with {:ok, text} <- File.read(path),
         {:ok, ast} <- Code.string_to_quoted(text) do
      {:ok,
       ast
       |> boundary_opts()
       |> Keyword.get(:deps, [])
       |> Enum.flat_map(&dep_doc(&1, by_module))
       |> Enum.uniq()}
    else
      _unreadable ->
        {:problem, "lib/oneiroi/#{system.slug}.ex cannot be read for its Boundary deps"}
    end
  end

  defp boundary_opts(ast) do
    {_ast, opts} =
      Macro.prewalk(ast, [], fn
        {:use, _meta, [{:__aliases__, _amenta, [:Boundary]}, opts]} = node, _acc
        when is_list(opts) ->
          {node, opts}

        node, acc ->
          {node, acc}
      end)

    opts
  end

  defp dep_doc({:__aliases__, _meta, parts}, by_module) do
    case Map.fetch(by_module, Module.concat(parts)) do
      {:ok, doc} -> [doc]
      :error -> []
    end
  end

  defp dep_doc(_other, _by_module), do: []
end

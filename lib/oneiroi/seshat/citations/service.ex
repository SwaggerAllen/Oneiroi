defmodule Oneiroi.Seshat.Citations.Service do
  @moduledoc """
  Citations (spec §3.3, §6.5, F26): `<resident-slug>:<kind>/<id-or-path>`
  in a document's text, minted as edges by the index from the kinds the
  registry says cite, and resolved when read, never when indexed. A
  reference that does not resolve is kept and says why; a reference to
  another resident's slug is kept unresolved, since sharing between
  residents is what the slug prefix is for and is not built.

  The parsing and the frontmatter are pure here; the resolving reads
  the other systems' exports under the resident, and `figure/` goes
  through the figures port (`Oneiroi.Seshat.Citations.Figures`).
  """

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Gaia
  alias Oneiroi.Ref
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Citations.Canonical
  alias Oneiroi.Seshat.Citations.CitationTable
  alias Oneiroi.Seshat.Citations.HouseholdPort
  alias Oneiroi.Seshat.Citations.Occurrences
  alias Oneiroi.Seshat.Citations.PathHistory
  alias Oneiroi.Seshat.Citations.Reasons
  alias Oneiroi.Seshat.Citations.RecordCiters
  alias Oneiroi.Seshat.Citations.Resolution
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Kinds
  alias Oneiroi.Seshat.Tables
  alias Oneiroi.SimaQian

  defp household, do: HouseholdPort.impl()

  # The kinds table is `CitationTable`'s, a leaf the house's commit reads
  # too (seshat#143), so that read names nothing that names the house.
  @doc "Forgets the built pattern, so the next extract learns a kind just defined (seshat#51)."
  defdelegate relearn, to: CitationTable

  defp citation, do: CitationTable.table()

  # ---- parsing, pure ----

  @doc """
  Every citation in a text, in order of first appearance, each distinct
  string once with its count (apsu#63): slug, kind, ref, pin, anchor and
  the target as written.
  """
  @spec extract(String.t()) :: [map()]
  def extract(text) when is_binary(text),
    do: Ref.extract(text, citation(), pulls_repo: Canonical.pulls_repo())

  @doc """
  Every citation in a resident's own file (seshat/citations#3): as `extract/1`,
  a house task's short form under her house's name, and with no scope
  while she has no named house.
  """
  @spec extract_hers(String.t(), String.t()) :: [map()]
  def extract_hers(text, resident_id) when is_binary(text),
    do: CitationTable.extract(text, fn -> house_name(resident_id) end)

  defp house_name(resident_id) do
    case Gaia.resident_household(resident_id) do
      %{id: id} -> Gaia.household_slug(id)
      _none -> nil
    end
  end

  @doc """
  A house citation's parts (gaia#44, sima-qian#61):
  `house/<slug>:thread/<id>` or `house/<slug>:doc/<path>`, either with
  `@<commit>`, as `{:ok, %{house, kind, ref, path, at}}`; `:error` for
  anything else. `path` is what `household_read` takes.
  """
  @spec house(String.t()) :: {:ok, map()} | :error
  def house(text), do: Ref.parse_house(text)

  @doc """
  A succession workspace's citation (seshat#116):
  `succession/<her slug>-<episode>:thread/<id>` or `:doc/<path>`, either
  with `@<commit>`, as `{:ok, %{succession, kind, ref, path, at}}`
  (`succession` the `<her slug>-<episode>` name); `:error` for anything
  else. `path` is what a read of the workspace takes.
  """
  @spec succession(String.t()) :: {:ok, map()} | :error
  def succession(text), do: Ref.parse_succession(text)

  @doc "The text with every citation removed: the copy for publishing (F25)."
  @spec strip(String.t()) :: String.t()
  def strip(text) when is_binary(text) do
    text
    |> then(
      &Regex.replace(~r/\s*\(([^()]*)\)/, &1, fn whole, inner ->
        strip_parenthetical(whole, inner)
      end)
    )
    |> without_citations()
    |> String.replace(~r/[ \t]+([,.;:!?])/, "\\1")
    |> String.replace(~r/[ \t]{2,}/, " ")
  end

  # A parenthetical that is citations and the words around them ("see",
  # "and", commas) goes whole; one with words of its own keeps them.
  defp strip_parenthetical(whole, inner) do
    cond do
      extract(inner) == [] ->
        whole

      Regex.match?(
        ~r/\A[\s,;]*(?:(?:see|cf\.?|and|also|the)\s*[,;]?\s*)*\z/i,
        without_citations(inner)
      ) ->
        ""

      true ->
        whole
    end
  end

  # Every occurrence's string taken out, longest first, so a string is
  # never cut inside a longer one that holds it.
  defp without_citations(text) do
    text
    |> extract()
    |> Enum.map(& &1.target)
    |> Enum.sort_by(&(-String.length(&1)))
    |> Enum.reduce(text, &String.replace(&2, &1, ""))
  end

  @doc "The frontmatter (`key: value` lines between `---` fences) and the body."
  @spec frontmatter(String.t()) :: {map(), String.t()}
  def frontmatter(text) when is_binary(text) do
    case Regex.run(~r/\A---\r?\n(.*?)\r?\n---\r?\n?(.*)\z/s, text) do
      [_whole, block, body] -> {parse_block(block), body}
      nil -> {%{}, text}
    end
  end

  @doc "The text with the given frontmatter keys set, the fences added when there were none."
  @spec with_frontmatter(String.t(), map()) :: String.t()
  def with_frontmatter(text, fields) when is_map(fields) do
    {front, body} = frontmatter(text)
    merged = Map.merge(front, fields)

    lines =
      merged
      |> Enum.sort_by(fn {k, _} -> k end)
      |> Enum.map_join("\n", fn {k, v} -> "#{k}: #{v}" end)

    "---\n" <> lines <> "\n---\n" <> body
  end

  @doc "The title: the frontmatter's, else the first heading, else the file's name."
  @spec title(String.t(), String.t()) :: String.t()
  def title(path, text) do
    {front, body} = frontmatter(text)

    cond do
      is_binary(front["title"]) and front["title"] != "" ->
        front["title"]

      heading = Regex.run(~r/^#\s+(.+)$/m, body) ->
        heading |> List.last() |> String.trim()

      true ->
        path |> Path.basename() |> Path.rootname()
    end
  end

  @doc "A writing piece's status from its frontmatter, `draft` when none; nil for a kind without one."
  @spec status(map(), String.t()) :: String.t() | nil
  def status(%{has_status: true}, text) do
    {front, _body} = frontmatter(text)
    front["status"] || "draft"
  end

  # A kind without a status of its own whose approval flow is marked by
  # one (seshat#49): the mark alone, nil when there is none, so it never
  # reads "draft".
  def status(%{approval: %{"marked_by" => "status"}, approvable: true}, text) do
    {front, _body} = frontmatter(text)
    front["status"]
  end

  def status(_kind, _text), do: nil

  defp parse_block(block) do
    block
    |> String.split(~r/\r?\n/)
    |> Enum.reduce(%{}, fn line, acc ->
      case Regex.run(~r/\A([A-Za-z_][A-Za-z0-9_-]*):\s*(.*)\z/, line) do
        [_whole, key, value] -> Map.put(acc, key, String.trim(value))
        nil -> acc
      end
    end)
  end

  # ---- reading ----

  @doc """
  A document's references, each resolved now and the row marked;
  `mark: false` resolves the same and marks nothing, for a read that must
  write nothing (a regression trial's, eunomia#10). `reader:` (an actor)
  resolves them for another reader, her witness, under seshat#147's
  rules, and marks nothing: the mark is her own resolution's.
  """
  def references(resident_id, path, opts \\ []) do
    rows = Scope.resident(resident_id, fn -> Tables.references(path) end)
    resolve_rows(resident_id, rows, mark?(opts), opts[:reader])
  end

  defp mark?(opts), do: Keyword.get(opts, :mark, true) and is_nil(opts[:reader])

  @doc """
  Every occurrence of a target, resolved the same way, `mark:` as for
  `references/3` (seshat#143): matched by the target's identity, so every
  spelling, pin and anchor of it is found, and listed per citing scope,
  hers first (`scope` nil), then each house's and succession's she may
  read (`scope` `house/<slug>` or `succession/<name>`), whose rows are
  resolved for her and marked nowhere. A document's occurrences are
  matched by the lineage holding its path, or, not bound to a lineage
  (not yet bound, unbound or ambiguous, seshat#145), by the path. Cited
  by of a session lists its own citers first and then each cited turn
  apart (`turn` on each row). A string with no identity (not a citation,
  or a legacy pull request with no repository named) is matched as
  written. `reader:` (an actor, her witness) lists and resolves them for
  that reader: each house's and succession's occurrences only in a file
  the reader may read (seshat#147, `readable_citers/3`), marked nowhere.
  """
  def cited_by(resident_id, target, opts \\ []) when is_binary(target) do
    mark? = mark?(opts)
    reader = opts[:reader]

    case identity_of(resident_id, target) do
      nil ->
        rows = Scope.resident(resident_id, fn -> Tables.cited_by(target) end)
        resolve_rows(resident_id, rows, mark?, reader)

      match ->
        own =
          resident_id
          |> resolve_rows(
            Scope.resident(resident_id, fn -> Tables.cited_by_identity(match) end),
            mark?,
            reader
          )
          |> Enum.map(&Map.put(&1, :scope, nil))

        # Her records nobody edits that cite it, their words' and each
        # attached (seshat#145, #148), `record` on each row.
        records =
          resident_id
          |> resolve_rows(RecordCiters.citers(resident_id, match), false, reader)
          |> Enum.map(&Map.put(&1, :scope, nil))

        houses =
          (reader || Actor.new(:resident, resident_id))
          |> house_citers(match)
          |> Enum.flat_map(fn {name, rows} ->
            resident_id
            |> resolve_rows(rows, false, reader)
            |> Enum.map(&Map.put(&1, :scope, name))
          end)

        Enum.sort_by(own, &session_order/1) ++
          records ++ Enum.sort_by(houses, &session_order/1)
    end
  end

  # Each house's and succession's occurrences the reader may read, by
  # its name.
  defp house_citers(%Actor{} = reader, match) do
    for {name, repo} <- household().citing_scopes(reader),
        rows = Scope.platform(fn -> Tables.house_cited_by([PathHistory.key(repo)], match) end),
        rows = readable_citers(reader, repo, rows),
        rows != [],
        do: {name, rows}
  end

  # A session's own citers first, then each turn's.
  defp session_order(%{turn: nil, from_path: path, ordinal: n}), do: {0, nil, path, n}
  defp session_order(%{turn: turn, from_path: path, ordinal: n}), do: {1, turn, path, n}

  # What a target string is matched by: its identity under the grammar,
  # a document's with the lineage holding its path in her scope now.
  defp identity_of(resident_id, target) do
    trimmed = String.trim(target)

    case extract(trimmed) do
      [%{target: ^trimmed} = occ] ->
        Occurrences.cited_by_match(occ, current_lineage(resident_id, occ))

      _not_one ->
        nil
    end
  end

  defp current_lineage(resident_id, %{form: :resident} = occ) do
    with true <- Occurrences.document?(occ),
         {:ok, %{slug: own}} <- AgathosDaimon.fetch(resident_id),
         true <- occ.slug == own,
         %{lineage: lineage} <-
           Scope.resident(resident_id, fn -> Tables.document(occ.identity) end) do
      lineage
    else
      _none -> nil
    end
  end

  defp current_lineage(_resident_id, _occ), do: nil

  @doc """
  The hook a reader's cited-by passes another scope's occurrences
  through (seshat#143's "a reader's cited-by lists only occurrences in
  documents that reader may read", seshat#147): a member reads a house's
  or a workspace's files under its read and visibility rules
  (`Household.readable?/3`), so a thread or document hidden from the
  reader (a witness reading `own`) lists none of its occurrences, and a
  repository the reader is no member of lists none.
  """
  @spec readable_citers(Actor.t(), tuple(), [map()]) :: [map()]
  def readable_citers(%Actor{} = reader, repo, rows) do
    readable =
      rows
      |> Enum.map(& &1.from_path)
      |> Enum.uniq()
      |> Enum.filter(&household().readable?(reader, repo, &1))
      |> MapSet.new()

    Enum.filter(rows, &MapSet.member?(readable, &1.from_path))
  end

  @doc """
  References that resolved once and do not now: every reference with a
  `resolved_at` is resolved again on this read, since resolution is the
  read's and nobody reads a piece whose target quietly went. One resolve
  per such reference, nightly from the audit (huginn-muninn#15).
  """
  def drift(resident_id) do
    rows = Scope.resident(resident_id, fn -> Tables.once_resolved() end)
    resident_id |> resolve_rows(rows, true, nil) |> Enum.reject(& &1.resolved)
  end

  @doc "The review copy: content, status, and the references resolved (F25), `mark:` as for `references/3`."
  def review(resident_id, path, opts \\ []) do
    with {:ok, path} <- Kinds.normalize(resident_id, path),
         {:ok, row} <- registered(resident_id, path),
         {:ok, content} <- read(resident_id, path) do
      references = references(resident_id, path, opts)
      footnotes = Enum.map_join(references, "\n", &footnote/1)
      rendered = if footnotes == "", do: content, else: content <> "\n\n---\n" <> footnotes

      {:ok,
       %{
         path: path,
         kind: row.kind,
         status: row.status,
         title: row.title,
         published_url: row.published_url,
         content: content,
         rendered: rendered,
         references: references
       }}
    end
  end

  defp footnote(%{resolved: true} = r), do: "[#{r.ordinal}] #{r.target}: #{r.label}"
  defp footnote(r), do: "[#{r.ordinal}] #{r.target}: unresolved, #{r.reason}"

  @doc "The copy for publishing: frontmatter and citations stripped."
  def publish_copy(resident_id, path) do
    with {:ok, path} <- Kinds.normalize(resident_id, path),
         {:ok, _row} <- registered(resident_id, path),
         {:ok, content} <- read(resident_id, path) do
      {_front, body} = frontmatter(content)
      {:ok, strip(body)}
    end
  end

  # ---- resolving ----

  @doc """
  Resolves one citation for a reader now (seshat#145, #146, #147, #152):
  `{:ok, label}`, the label with its notices after it, or
  `{:unresolved, words}`, every reason in `Oneiroi.Seshat.Citations.Reasons`' words.
  The reader is a resident (`%{id, slug}`, her actor) or a witness's
  actor; `Oneiroi.Seshat.Citations.Resolution` holds the rules.
  """
  @spec resolve(map() | Actor.t(), map()) :: {:ok, String.t()} | {:unresolved, String.t()}
  def resolve(reader, citation) do
    case Resolution.follow(reader, citation) do
      {:ok, followed} -> {:ok, Resolution.line(followed)}
      {:unresolved, %{words: words}} -> {:unresolved, words}
    end
  end

  @doc """
  Follows one citation string for a reader (seshat#146, #147): the
  string read through the grammar, with the stored occurrence's binding
  and moment when `from: {resident_id, path}` names the citing document
  that holds it.
  `pinned: true` is the explicit read at the pin, the only read that
  gives old bytes (`content`). `Resolution.follow/3`'s answer, or
  `{:unresolved, %{reason: nil, words}}` for a string that is not one
  citation.
  """
  @spec follow(map() | Actor.t(), String.t(), keyword()) :: Resolution.result()
  def follow(reader, text, opts \\ []) when is_binary(text) do
    trimmed = String.trim(text)
    reader = Resolution.reader(reader)

    case {Ref.ambiguous_number(trimmed), extract(trimmed)} do
      # A bare `#<n>` is refused as ambiguous, never guessed (apsu#92).
      {{:ambiguous, words}, _occurrences} ->
        {:unresolved, %{reason: nil, words: words}}

      {:ok, [%{target: ^trimmed} = occ]} ->
        Resolution.follow(reader, with_occurrence(occ, opts[:from], reader.actor), opts)

      _not_one ->
        {:unresolved, %{reason: nil, words: Reasons.unnamed_words(:malformed, text: trimmed)}}
    end
  end

  # The citing document's stored occurrence of the string, when she
  # names one: its binding and moment are what the follow reads by.
  defp with_occurrence(occ, {{:household, _} = repo, file}, actor) when is_binary(file) do
    with true <- household().readable?(actor, repo, file),
         rows <- Scope.platform(fn -> Tables.house_references(PathHistory.key(repo), file) end),
         row when not is_nil(row) <- Enum.find(rows, &(&1.target == occ.target)) do
      Map.merge(occ, %{binding: row.binding, moment: row.moment})
    else
      _ -> occ
    end
  end

  defp with_occurrence(occ, {id, from}, _actor) when is_binary(id) and is_binary(from) do
    case Scope.resident(id, fn -> Tables.references(from) end)
         |> Enum.find(&(&1.target == occ.target)) do
      nil -> occ
      row -> Map.merge(occ, %{binding: row.binding, moment: row.moment})
    end
  end

  defp with_occurrence(occ, _from, _actor), do: occ

  @doc """
  Each of `citations` in one identifying line as she can open it now
  (memory's records port, kumbukumbu/edges#2's projection): her follow's
  label, or where the label is only the record's name, the first line of
  its words; whitespace folded, at most 160 characters. One she cannot
  open now is left out.
  """
  @spec record_lines(String.t(), [String.t()]) :: %{String.t() => String.t()}
  def record_lines(_resident_id, []), do: %{}

  def record_lines(resident_id, citations) do
    case AgathosDaimon.fetch(resident_id) do
      {:ok, r} ->
        reader = %{id: resident_id, slug: r.slug}

        for c <- Enum.uniq(citations),
            {:ok, followed} <- [follow(reader, c)],
            line = identifying(c, followed),
            line != nil,
            into: %{},
            do: {c, line}

      _gone ->
        %{}
    end
  end

  defp identifying(citation, %{label: label} = followed) do
    local = citation |> String.split(":", parts: 2) |> List.last()
    names = [citation, local, local <> ".md"]

    words =
      if label in names or not is_binary(label),
        do: first_line(Map.get(followed, :content)),
        else: label

    case words && words |> String.replace(~r/\s+/u, " ") |> String.trim() do
      nil -> nil
      "" -> nil
      line -> String.slice(line, 0, 160)
    end
  end

  defp first_line(text) when is_binary(text) do
    text
    |> String.split("\n")
    |> Enum.map(&(&1 |> String.trim() |> String.trim_leading("#") |> String.trim()))
    |> Enum.find(&(&1 != ""))
  end

  defp first_line(_none), do: nil

  @doc "Whether `<her slug>:<kind>/<ref>` resolves for her now: the records port's answer (kumbukumbu#127)."
  @spec resolves?(String.t(), String.t(), String.t()) :: boolean()
  defdelegate resolves?(resident_id, kind, ref), to: Resolution

  @doc """
  The file a document citation names: `writing/the-bake-off` is
  `writing/the-bake-off.md`, a ref with an extension is the path itself,
  a keepsake's is its name at the root (`keepsake/pocket-andrew` is
  `pocket-andrew.md`), and an anchor after `#` is not part of it.
  """
  @spec document_path(String.t(), String.t()) :: String.t()
  defdelegate document_path(kind, ref), to: Ref

  defp resolve_rows(_resident_id, [], _mark?, _reader), do: []

  defp resolve_rows(resident_id, rows, mark?, reader) do
    reader =
      case reader do
        nil ->
          {:ok, resident} = AgathosDaimon.fetch(resident_id)
          Resolution.reader(%{id: resident.id, slug: resident.slug})

        actor ->
          Resolution.reader(actor)
      end

    now = Clock.now()

    marked =
      Enum.map(rows, fn r ->
        {resolved?, label, reason} =
          case resolve(reader, stored(r)) do
            {:ok, label} -> {true, label, nil}
            {:unresolved, reason} -> {false, nil, reason}
          end

        Map.merge(r, %{resolved: resolved?, label: label, reason: reason, checked_at: now})
      end)

    if mark?, do: mark(resident_id, marked, now)
    Enum.map(marked, &shape/1)
  end

  # A reference as the index kept it, read again through the grammar from
  # its string as written, so its pin, anchor and server count (apsu#63);
  # a row the grammar no longer reads keeps its own parts.
  defp stored(r) do
    occ =
      case extract(r.target) do
        [%{target: target} = occ] when target == r.target -> occ
        _other -> %{slug: r.slug, kind: r.kind, ref: r.ref}
      end

    # Its binding (seshat#145): a document's resolution follows it; its
    # moment, which copy of an outside source stood then (seshat#151).
    Map.merge(occ, %{binding: Map.get(r, :binding), moment: Map.get(r, :moment)})
  end

  defp mark(resident_id, marked, now) do
    Scope.resident(resident_id, fn ->
      Enum.each(marked, fn r ->
        Tables.mark_reference(r.from_path, r.ordinal, r.resolved, r.label, r.reason, now)
      end)
    end)
  end

  defp shape(r) do
    %{
      from_path: r.from_path,
      ordinal: r.ordinal,
      target: r.target,
      kind: r.kind,
      ref: r.ref,
      resolved: r.resolved,
      label: r.label,
      reason: r.reason,
      resolved_at: Map.get(r, :resolved_at),
      checked_at: r.checked_at,
      # The occurrence (seshat#143): its pin, anchor and count, the
      # identity beside the string, and the turn a session's citer names.
      pin: Map.get(r, :pin),
      anchor: Map.get(r, :anchor),
      count: Map.get(r, :count) || 1,
      identity: Map.get(r, :identity),
      binding: Map.get(r, :binding),
      turn: Occurrences.turn(r),
      # The step or question a task's citer names (seshat#168).
      part: Occurrences.part(r),
      # A record nobody edits citing it (seshat#145, #148): its kind and
      # id, and for one attached, who attached it, when and why.
      record: Map.get(r, :record)
    }
  end

  defp registered(resident_id, path) do
    case Scope.resident(resident_id, fn -> Tables.document(path) end) do
      nil ->
        {:error,
         Error.new(:seshat_no_such_document, :seshat_citations_not_registered, path: path)}

      row ->
        {:ok, row}
    end
  end

  defp read(resident_id, path) do
    case SimaQian.repo_text({:resident, resident_id}, path) do
      nil -> {:error, Error.new(:seshat_no_such_file, :seshat_citations_read_file, path: path)}
      content -> {:ok, content}
    end
  end
end

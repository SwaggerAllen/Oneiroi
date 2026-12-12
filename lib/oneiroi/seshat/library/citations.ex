defmodule Oneiroi.Seshat.Citations do
  @moduledoc """
  Citations (spec §3.3, §6.5, F26): `<resident-slug>:<kind>/<id-or-path>`
  in a document's text, minted as edges by the index from the kinds the
  registry says cite, and resolved when read, never when indexed. A
  reference that does not resolve is kept and says why; a reference to
  another resident's slug is kept unresolved, since sharing between
  residents is what the slug prefix is for and is not built.

  The parsing and the frontmatter are pure here; the resolving reads
  the other systems' exports under the resident, and `figure/` goes
  through the figures port (`Oneiroi.Seshat.Figures`).
  """

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Config
  alias Oneiroi.Ethos
  alias Oneiroi.Eunomia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Ref
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Binding
  alias Oneiroi.Seshat.CitationTable
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.ExternalCopy
  alias Oneiroi.Seshat.Household
  alias Oneiroi.Seshat.Kinds
  alias Oneiroi.Seshat.Occurrences
  alias Oneiroi.Seshat.PathHistory
  alias Oneiroi.Seshat.Reasons
  alias Oneiroi.Seshat.Store
  alias Oneiroi.SimaQian
  alias Oneiroi.Sunna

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
  def extract(text) when is_binary(text), do: Ref.extract(text, citation())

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
  write nothing (a regression trial's, eunomia#10).
  """
  def references(resident_id, path, opts \\ []) do
    rows = Scope.resident(resident_id, fn -> Store.references(path) end)
    resolve_rows(resident_id, rows, Keyword.get(opts, :mark, true))
  end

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
  written.
  """
  def cited_by(resident_id, target, opts \\ []) when is_binary(target) do
    mark? = Keyword.get(opts, :mark, true)

    case identity_of(resident_id, target) do
      nil ->
        rows = Scope.resident(resident_id, fn -> Store.cited_by(target) end)
        resolve_rows(resident_id, rows, mark?)

      match ->
        own =
          resident_id
          |> resolve_rows(
            Scope.resident(resident_id, fn -> Store.cited_by_identity(match) end),
            mark?
          )
          |> Enum.map(&Map.put(&1, :scope, nil))

        houses =
          resident_id
          |> house_citers(match)
          |> Enum.flat_map(fn {name, rows} ->
            resident_id |> resolve_rows(rows, false) |> Enum.map(&Map.put(&1, :scope, name))
          end)

        Enum.sort_by(own, &session_order/1) ++ Enum.sort_by(houses, &session_order/1)
    end
  end

  # Each house's and succession's occurrences she may read, by its name.
  defp house_citers(resident_id, match) do
    for {name, repo} <- Household.citing_scopes(Actor.new(:resident, resident_id)),
        rows = Scope.platform(fn -> Store.house_cited_by([PathHistory.key(repo)], match) end),
        rows = readable_citers(resident_id, repo, rows),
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
           Scope.resident(resident_id, fn -> Store.document(occ.identity) end) do
      lineage
    else
      _none -> nil
    end
  end

  defp current_lineage(_resident_id, _occ), do: nil

  @doc """
  The hook a reader's cited-by passes another scope's occurrences
  through (seshat#143's "a reader's cited-by lists only occurrences in
  documents that reader may read"): today the house's read rule, a member
  reads every file of a house or a workspace whose roster she is on, and
  `Household.citing_scopes/1` names only those. seshat#147's visibility
  rules (a thread or document hidden from her) narrow it here.
  """
  @spec readable_citers(String.t(), tuple(), [map()]) :: [map()]
  def readable_citers(_resident_id, _repo, rows), do: rows

  @doc """
  References that resolved once and do not now: every reference with a
  `resolved_at` is resolved again on this read, since resolution is the
  read's and nobody reads a piece whose target quietly went. One resolve
  per such reference, nightly from the audit (huginn-muninn#15).
  """
  def drift(resident_id) do
    rows = Scope.resident(resident_id, fn -> Store.once_resolved() end)
    resident_id |> resolve_rows(rows, true) |> Enum.reject(& &1.resolved)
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

  @doc "Resolves one citation for the resident now: `{:ok, label}` or `{:unresolved, reason}`."
  def resolve(resident, citation) do
    case citation do
      %{server: server} when is_binary(server) ->
        if server == server_name(),
          do: resolve_here(resident, citation),
          else: reason(:unreachable_server)

      _short ->
        resolve_here(resident, citation)
    end
  end

  # This server's name (apsu#64): a citation naming any other server, or
  # any server at all while this one has no name, is never followed.
  defp server_name, do: Config.fetch!(:apsu, :server_name)

  # Code (apsu#63) is read from no repository yet: the house's access to
  # one (seshat#147) is not built, so every code citation is unreachable.
  defp resolve_here(_resident, %{form: :code}), do: reason(:unreachable_repository)

  defp resolve_here(%{id: resident_id}, %{slug: "house/" <> house, kind: kind, ref: ref} = c) do
    with {:ok, cite} <- house(Ref.house(house, kind, Ref.pinned(ref, c[:pin]))),
         {:ok, doc} <- Household.read_cited(Actor.new(:resident, resident_id), cite) do
      pin = if doc.commit, do: ", at #{String.slice(doc.commit, 0, 12)}", else: ""
      since = if doc.since, do: "; #{doc.since}", else: ""
      {:ok, "#{doc.title || doc.path} (house #{house}, #{doc.kind}#{pin}#{since})"}
    else
      :error ->
        {:unresolved, "not a house citation: house/<name>:thread/<id> or :doc/<path>"}

      {:error, %{site: :seshat_household_cited_house_not_mine}} ->
        {:unresolved,
         "house #{house} is not yours; a house you have left opens from your clone of it, which is not built yet"}

      {:error, %{site: :seshat_household_cited_house_unknown}} ->
        {:unresolved, "no house is named #{house}"}

      {:error, %{kind: :sima_qian_repos_absent}} ->
        {:unresolved, "house #{house} never had that commit"}

      {:error, %{meaning: why}} ->
        {:unresolved, why}
    end
  end

  # A succession's workspace (seshat#116): resolved for a reader on its
  # roster alone.
  defp resolve_here(%{id: resident_id}, %{slug: "succession/" <> name, kind: kind, ref: ref} = c) do
    with {:ok, cite} <- succession(Ref.succession(name, kind, Ref.pinned(ref, c[:pin]))),
         {:ok, doc} <- Household.read_cited(Actor.new(:resident, resident_id), cite) do
      pin = if doc.commit, do: ", at #{String.slice(doc.commit, 0, 12)}", else: ""
      {:ok, "#{doc.title || doc.path} (succession #{name}, #{doc.kind}#{pin})"}
    else
      :error -> {:unresolved, "not a succession citation"}
      {:error, %{meaning: why}} -> {:unresolved, why}
    end
  end

  defp resolve_here(%{id: resident_id, slug: slug}, %{slug: cited, kind: kind} = c) do
    cond do
      c[:malformed] ->
        {:unresolved, c.malformed}

      cited == slug and kind == "transcript" ->
        resolve_transcript(resident_id, c)

      cited == slug ->
        resolve_own(resident_id, c)

      true ->
        {:unresolved,
         "cites #{cited}, another resident; sharing between residents is not resolvable yet"}
    end
  end

  # Her own: a document by its binding (seshat#145), a record by its kind.
  defp resolve_own(resident_id, %{form: :resident} = c) do
    if Occurrences.document?(c),
      do: resolve_document(resident_id, c),
      else: resolve_kind(resident_id, c.kind, anchored(c))
  end

  defp resolve_own(resident_id, c), do: resolve_kind(resident_id, c.kind, anchored(c))

  defp anchored(%{anchor: anchor} = c) when is_binary(anchor), do: Ref.anchored(c)
  defp anchored(c), do: c.ref

  @doc "Whether `<her slug>:<kind>/<ref>` resolves for her now: the records port's answer (kumbukumbu#127)."
  @spec resolves?(String.t(), String.t(), String.t()) :: boolean()
  def resolves?(resident_id, kind, ref),
    do: match?({:ok, _}, resolve_kind(resident_id, kind, ref))

  defp resolve_kind(resident_id, "bookmark", ref) do
    with {:ok, number} <- integer(ref),
         {:ok, b, _span} <- Kumbukumbu.bookmark(resident_id, number) do
      {:ok, b.line}
    else
      _other -> {:unresolved, "no bookmark #{ref}"}
    end
  end

  defp resolve_kind(resident_id, "habit", ref) do
    with {:ok, number} <- integer(ref),
         %{} = h <- Enum.find(Ethos.habits(resident_id), &(&1.number == number)) do
      {:ok, "#{h.name} (#{h.stance})"}
    else
      _other -> {:unresolved, "no habit #{ref}"}
    end
  end

  defp resolve_kind(resident_id, "seed", ref) do
    with {:ok, number} <- integer(ref),
         %{} = s <- Enum.find(Ethos.seeds(resident_id), &(&1.number == number)) do
      {:ok, "#{s.text} (#{s.state})"}
    else
      _other -> {:unresolved, "no seed #{ref}"}
    end
  end

  defp resolve_kind(resident_id, "soul", ref) do
    with {:ok, number} <- integer(ref),
         %{} = l <- Enum.find(AgathosDaimon.soul_lines(resident_id), &(&1.number == number)) do
      {:ok, l.text}
    else
      _other -> {:unresolved, "no soul line #{ref}"}
    end
  end

  defp resolve_kind(resident_id, "commitment", ref) do
    with {:ok, number} <- integer(ref),
         %{} = c <- Enum.find(Ethos.commitments(resident_id), &(&1.number == number)) do
      {:ok, "#{c.text} (to #{c.to}, #{c.state})"}
    else
      _other -> {:unresolved, "no commitment #{ref}"}
    end
  end

  defp resolve_kind(resident_id, "position", ref) do
    with {:ok, number} <- integer(ref),
         %{} = p <- Enum.find(Eunomia.positions(resident_id), &(&1.number == number)) do
      if p.replaced_by,
        do: {:ok, "#{p.statement} (replaced by position #{p.replaced_by})"},
        else: {:ok, p.statement}
    else
      _other -> {:unresolved, "no position #{ref}"}
    end
  end

  defp resolve_kind(resident_id, "prediction", ref) do
    %{open: open, resolved: resolved} = Eunomia.predictions(resident_id)

    with {:ok, number} <- integer(ref),
         %{} = p <- Enum.find(open ++ resolved, &(&1.number == number)) do
      {:ok, p.statement}
    else
      _other -> {:unresolved, "no prediction #{ref}"}
    end
  end

  defp resolve_kind(resident_id, "date", ref) do
    with {:ok, number} <- integer(ref),
         %{} = d <- Enum.find(Sunna.today(resident_id).dates, &(&1.number == number)) do
      {:ok, d.title}
    else
      _other -> {:unresolved, "no date #{ref}"}
    end
  end

  defp resolve_kind(resident_id, "figure", ref) do
    case Config.fetch!(:seshat, :figures).figure(resident_id, ref) do
      nil -> {:unresolved, "no figure #{ref}"}
      f -> {:ok, "#{f.label}: #{f.value}"}
    end
  end

  defp resolve_kind(resident_id, "transcript", ref) do
    case Ref.extract("x:transcript/" <> ref, Ref.pattern([])) do
      [occ] -> resolve_transcript(resident_id, occ)
      _other -> {:unresolved, "no session #{ref}"}
    end
  end

  # External sources (seshat#46): the commissioned source, its latest
  # copy and the section an anchor names, said with when the copy was
  # fetched and its digest, so a citation says what it resolved to.
  defp resolve_kind(resident_id, kind, ref) when kind in ["web", "doc"] do
    case ExternalCopy.read(resident_id, kind, ref) do
      {:ok, %{external: x, found: found, text: text}} ->
        {:ok,
         "#{x.title || x.url}#{section_label(found, text)} (copy of #{Date.to_iso8601(DateTime.to_date(x.fetched_at))}, #{short(x.content_hash)}#{commit_label(x.commit)})"}

      {:error, %{kind: :seshat_external_not_fetched}} ->
        {:unresolved, "#{kind}/#{ref} is commissioned and has no copy yet"}

      _other ->
        {:unresolved, "no external source #{kind}/#{ref}; external_add commissions it by its URL"}
    end
  end

  defp resolve_kind(resident_id, kind, ref),
    do: resolve_document(resident_id, %{kind: kind, ref: ref})

  # A transcript (kumbukumbu#163): the session is the segment before the
  # turn, never the whole `<session>/<turn>`; a turn opens the session at
  # it, a ledger's sequence at the turn that holds it. A record from
  # before a citation had to resolve when written (seshat#148, not built)
  # whose turn is gone resolves to the session, saying so.
  defp resolve_transcript(resident_id, %{identity: identity} = occ) do
    scope = {:resident, resident_id}

    {key, segment} =
      case String.split(identity || occ.ref, "/", parts: 2) do
        [key] -> {key, nil}
        [key, segment] -> {key, segment}
      end

    case Kumbukumbu.visible_session(scope, key) do
      {:ok, session} -> {:ok, transcript_label(session, key, turn(scope, key, segment))}
      _other -> {:unresolved, "no session #{key}"}
    end
  end

  defp turn(_scope, _key, nil), do: :whole

  defp turn(scope, key, segment) do
    turn_ref =
      if Regex.match?(~r/\A\d+\z/, segment),
        do: Kumbukumbu.turn_of_sequence(scope, key, String.to_integer(segment)),
        else: segment

    case turn_ref && Kumbukumbu.turn_place(scope, key, turn_ref) do
      {_offset, _count} -> {:turn, turn_ref}
      _absent -> :not_found
    end
  end

  defp transcript_label(session, key, :whole), do: "session #{session.kind} #{key}"

  defp transcript_label(session, key, {:turn, ref}),
    do: "session #{session.kind} #{key}, turn #{ref}"

  defp transcript_label(session, key, :not_found),
    do: "session #{session.kind} #{key} (turn not found)"

  defp section_label(:heading, text), do: " § " <> heading_of(text)
  defp section_label(:near, text), do: " § " <> heading_of(text) <> " (the nearest heading)"
  defp section_label(:passage, _text), do: " (a passage holding the anchor's words)"
  defp section_label(:missing, _text), do: " (the anchor is not in this copy)"
  defp section_label(_whole, _text), do: ""

  defp heading_of(text),
    do:
      text
      |> String.split("\n")
      |> hd()
      |> String.replace(~r/\A#+\s*/, "")
      |> String.slice(0, 120)

  defp short("sha256:" <> hex), do: "sha256:" <> String.slice(hex, 0, 12)
  defp short(other), do: to_string(other)

  defp commit_label(nil), do: ""
  defp commit_label(c), do: ", commit " <> String.slice(c, 0, 12)

  # A document (seshat#145): its occurrence's binding followed, never its
  # path. Bound, the lineage is followed wherever it went: moved, it
  # resolves at its current path saying so and from where; removed or
  # archived, it says so, when and by whom (and for an archive why and
  # where), never missing. Unbound, ambiguous or a pin that binds
  # nothing, it says which. Not bound yet (an occurrence from before the
  # identity rebuild, seshat#149, or a citation read with no occurrence),
  # it follows the lineage that holds the path now, else the last one
  # that held it; a path that never held anything is "no such document".
  defp resolve_document(resident_id, c) do
    path = document_path(c.kind, c.ref)

    case Binding.decode(c[:binding]) do
      {:bound, lineage} -> follow(resident_id, lineage, path)
      nil -> unbound_yet(resident_id, path)
      :unbound -> unbound(resident_id, path)
      :ambiguous -> ambiguous(resident_id, path)
      {:pin, :no_such_revision} -> reason(:no_such_revision, path: path, pin: c[:pin])
      {:pin, failure} -> reason(failure)
    end
  end

  defp reason(name, facts \\ []), do: {:unresolved, Reasons.words(name, facts)}

  defp unbound_yet(resident_id, path) do
    case Scope.resident(resident_id, fn -> Store.document(path) end) do
      %{lineage: lineage} when is_binary(lineage) -> follow(resident_id, lineage, path)
      %{} = row -> held(row, path, path)
      nil -> last_held(resident_id, path)
    end
  end

  defp last_held(resident_id, path) do
    case resident_id |> PathHistory.intervals(path) |> List.last() do
      %{lineage: lineage} -> follow(resident_id, lineage, path)
      nil -> reason(:no_such_document)
    end
  end

  defp unbound(resident_id, path) do
    if PathHistory.rows(resident_id, path) == [],
      do: reason(:no_such_document),
      else: reason(:unbound)
  end

  # "N documents have held this path", and each she may read: every one
  # in her own scope, by where it is now.
  defp ambiguous(resident_id, path) do
    lineages =
      resident_id |> PathHistory.intervals(path) |> Enum.map(& &1.lineage) |> Enum.uniq()

    {:unresolved, reason} = reason(:ambiguous, count: length(lineages))
    where = Enum.map_join(lineages, ", ", &where_now(resident_id, &1))
    {:unresolved, if(where == "", do: reason, else: reason <> ": " <> where)}
  end

  defp where_now(resident_id, lineage) do
    case PathHistory.now(resident_id, lineage) do
      {:held, at} -> at
      {:archived, r} -> r.other_path <> " (archived)"
      {:removed, r} -> r.path <> " (removed)"
      _other -> lineage
    end
  end

  defp follow(resident_id, lineage, path) do
    case PathHistory.now(resident_id, lineage) do
      {:held, at} ->
        held_at(resident_id, at, path, nil)

      {:archived, r} ->
        archived(resident_id, r)

      {:removed, r} ->
        reason(:removed, at: r.at, by: r.actor_kind)

      _never ->
        held_at(resident_id, path, path, lineage)
    end
  end

  # The row at the path a lineage holds, or, for a lineage with no
  # history (a document from before this build), the cited path's row
  # when it is that lineage's.
  defp held_at(resident_id, at, cited, lineage) do
    case Scope.resident(resident_id, fn -> Store.document(at) end) do
      nil -> reason(:no_such_document)
      %{lineage: other} when not is_nil(lineage) and other != lineage -> reason(:no_such_document)
      row -> held(row, at, cited)
    end
  end

  defp held(%{missing_at: at}, path, _cited) when not is_nil(at),
    do: {:unresolved, "#{path} is missing from the repository"}

  defp held(row, path, path), do: {:ok, row.title || path}

  defp held(row, at, cited),
    do:
      {:ok, "#{row.title || at} (#{Reasons.words(:followed_from, path: cited)}, moved to #{at})"}

  # The archived lineage, followed to the archive (seshat#45 as amended
  # by #144: the tombstone file at the old path is no document).
  defp archived(resident_id, r) do
    case Scope.resident(resident_id, fn -> Store.document(r.other_path) end) do
      %{} = row ->
        {:ok,
         "#{row.title || r.other_path} (#{Reasons.words(:archived, to: r.other_path, at: r.at, by: r.actor_kind, why: r.why)})"}

      nil ->
        reason(:archived, to: r.other_path, at: r.at, by: r.actor_kind, why: r.why)
    end
  end

  @doc """
  The file a document citation names: `writing/the-bake-off` is
  `writing/the-bake-off.md`, a ref with an extension is the path itself,
  a keepsake's is its name at the root (`keepsake/pocket-andrew` is
  `pocket-andrew.md`), and an anchor after `#` is not part of it.
  """
  @spec document_path(String.t(), String.t()) :: String.t()
  defdelegate document_path(kind, ref), to: Ref

  defp resolve_rows(_resident_id, [], _mark?), do: []

  defp resolve_rows(resident_id, rows, mark?) do
    {:ok, resident} = AgathosDaimon.fetch(resident_id)
    now = Clock.now()

    marked =
      Enum.map(rows, fn r ->
        {resolved?, label, reason} =
          case resolve(resident, stored(r)) do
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
      case Ref.extract(r.target, citation()) do
        [%{target: target} = occ] when target == r.target -> occ
        _other -> %{slug: r.slug, kind: r.kind, ref: r.ref}
      end

    # Its binding (seshat#145): a document's resolution follows it.
    Map.put(occ, :binding, Map.get(r, :binding))
  end

  defp mark(resident_id, marked, now) do
    Scope.resident(resident_id, fn ->
      Enum.each(marked, fn r ->
        Store.mark_reference(r.from_path, r.ordinal, r.resolved, r.label, r.reason, now)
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
      turn: Occurrences.turn(r)
    }
  end

  defp integer(ref) do
    case Integer.parse(ref) do
      {n, ""} -> {:ok, n}
      _other -> :error
    end
  end

  defp registered(resident_id, path) do
    case Scope.resident(resident_id, fn -> Store.document(path) end) do
      nil ->
        {:error,
         Error.new(:seshat_no_such_document, :seshat_citations_not_registered, path: path)}

      row ->
        {:ok, row}
    end
  end

  defp read(resident_id, path) do
    case SimaQian.repository_text(resident_id, path) do
      nil -> {:error, Error.new(:seshat_no_such_file, :seshat_citations_read_file, path: path)}
      content -> {:ok, content}
    end
  end
end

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
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.ExternalCopy
  alias Oneiroi.Seshat.Household
  alias Oneiroi.Seshat.Kinds
  alias Oneiroi.Seshat.Store
  alias Oneiroi.SimaQian
  alias Oneiroi.Sunna

  # The character kinds (habit, seed, soul) were resolvable before they
  # were in this list, so `<slug>:habit/<n>` never parsed as a citation
  # and their resolver clauses were unreachable; found when the soul
  # lines landed, by the test that cites all three.
  # `memory` is a target and never a source (seshat#28): the resident
  # may cite a day of the memory originals, and the originals mint no
  # edge of their own.
  # The record kinds, which are rows and not documents; every document
  # kind comes from the registry (`Kinds.all/0`) at the call, so a kind
  # added there is citable the day it lands. `human`, `oracle` and
  # `scratch` were not, because this list was written out by hand: found
  # when the resident cited the witness's posts by sentence (letter #26).
  # A house citation (gaia#44): `house/<slug>:thread|doc/<ref>`, with
  # `@<commit>` when pinned (sima-qian#61). Its ref stops before `@` and
  # never takes a `:`, so the commit is its own group.
  @house_ref "([A-Za-z0-9_-](?:[A-Za-z0-9_.\\/#-]*[A-Za-z0-9_-])?)(?:@([0-9a-f]{7,40}))?"
  @house_citation Regex.compile!(
                    "(?<![\\w\\/:])house\\/([a-z][a-z0-9-]{1,39}):(thread|doc)\\/" <> @house_ref
                  )
  @house_whole Regex.compile!(
                 "\\Ahouse\\/([a-z][a-z0-9-]{1,39}):(thread|doc)\\/" <> @house_ref <> "\\z"
               )
  # A succession's workspace (seshat#116): `succession/<her slug>-<episode>:`
  # with the house's refs and pin, so a citation of it never reads as a
  # house's or a resident's.
  @succession_name "([a-z][a-z0-9-]*-[0-9]+)"
  @succession_citation Regex.compile!(
                         "(?<![\\w\\/:])succession\\/" <>
                           @succession_name <> ":(thread|doc)\\/" <> @house_ref
                       )
  @succession_whole Regex.compile!(
                      "\\Asuccession\\/" <>
                        @succession_name <> ":(thread|doc)\\/" <> @house_ref <> "\\z"
                    )

  @record_kinds ~w(bookmark position prediction date figure transcript habit seed soul commitment web doc)
  # A ref opens and closes on a letter, a digit, `-` or `_`, so the full
  # stop closing a sentence stays with the sentence; `-` and `_` because a
  # session key is base64url and opens or closes on them about one time
  # in sixteen, which cut a transcript citation short.
  # Built once a node, from the kinds the registry names at the time.
  # Her own kinds are citable as soon as they exist (seshat#51): every
  # resident's, since a citation names its slug and is read across them.
  defp user_kinds do
    Scope.platform(fn -> Store.user_kinds() end) |> Enum.map(& &1.kind)
  end

  @doc "Forgets the built pattern, so the next extract learns a kind just defined (seshat#51)."
  def relearn, do: :persistent_term.erase({__MODULE__, :citation})

  defp citation do
    case :persistent_term.get({__MODULE__, :citation}, nil) do
      nil ->
        kinds = Enum.uniq(@record_kinds ++ Enum.map(Kinds.all(), & &1.kind) ++ user_kinds())

        regex =
          Regex.compile!(
            "(?<![\\w\\/:])([a-z][a-z0-9-]*):(#{Enum.join(kinds, "|")})\\/([A-Za-z0-9_-](?:[A-Za-z0-9_.\\/#:-]*[A-Za-z0-9_-])?)"
          )

        :persistent_term.put({__MODULE__, :citation}, regex)
        regex

      regex ->
        regex
    end
  end

  # ---- parsing, pure ----

  @doc "Every citation in a text, in order of first appearance, each once: slug, kind, ref and the target as written."
  @spec extract(String.t()) :: [map()]
  def extract(text) when is_binary(text) do
    own =
      for [{at, _}, slug, kind, ref] <- scan(citation(), text),
          do: {at, %{slug: slug, kind: kind, ref: ref, target: "#{slug}:#{kind}/#{ref}"}}

    # A house's threads and documents (gaia#44, sima-qian#61), marked
    # `house/` so a house never shares a name with a resident: the slug
    # is `house/<name>`, the ref carries its pinned commit.
    # An unpinned one has no commit group at all: a trailing group that
    # took no part is left out of the match, not given as "".
    houses =
      for [{at, _}, house, kind, ref | pin] <- scan(@house_citation, text) do
        ref = if pin in [[], [""]], do: ref, else: ref <> "@" <> hd(pin)

        {at,
         %{slug: "house/" <> house, kind: kind, ref: ref, target: "house/#{house}:#{kind}/#{ref}"}}
      end

    successions =
      for [{at, _}, name, kind, ref | pin] <- scan(@succession_citation, text) do
        ref = if pin in [[], [""]], do: ref, else: ref <> "@" <> hd(pin)

        {at,
         %{
           slug: "succession/" <> name,
           kind: kind,
           ref: ref,
           target: "succession/#{name}:#{kind}/#{ref}"
         }}
      end

    (own ++ houses ++ successions)
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(&elem(&1, 1))
    |> Enum.uniq_by(& &1.target)
    |> Enum.with_index(1)
    |> Enum.map(fn {c, i} -> Map.put(c, :ordinal, i) end)
  end

  # The match's offset, then its groups as text, an unmatched one "".
  defp scan(regex, text) do
    for [whole | parts] <- Regex.scan(regex, text, return: :index),
        do: [whole | Enum.map(parts, &group(text, &1))]
  end

  defp group(_text, {s, _l}) when s < 0, do: ""
  defp group(text, {s, l}), do: binary_part(text, s, l)

  @doc """
  A house citation's parts (gaia#44, sima-qian#61):
  `house/<slug>:thread/<id>` or `house/<slug>:doc/<path>`, either with
  `@<commit>`, as `{:ok, %{house, kind, ref, path, at}}`; `:error` for
  anything else. `path` is what `household_read` takes.
  """
  @spec house(String.t()) :: {:ok, map()} | :error
  def house(text) when is_binary(text) do
    case Regex.run(@house_whole, String.trim(text)) do
      [_, house, kind, ref | pin] ->
        at = Enum.at(pin, 0, "")
        path = if kind == "thread", do: "threads/" <> ref, else: ref

        {:ok,
         %{house: house, kind: kind, ref: ref, path: path, at: if(at == "", do: nil, else: at)}}

      nil ->
        :error
    end
  end

  def house(_other), do: :error

  @doc """
  A succession workspace's citation (seshat#116):
  `succession/<her slug>-<episode>:thread/<id>` or `:doc/<path>`, either
  with `@<commit>`, as `{:ok, %{succession, kind, ref, path, at}}`
  (`succession` the `<her slug>-<episode>` name); `:error` for anything
  else. `path` is what a read of the workspace takes.
  """
  @spec succession(String.t()) :: {:ok, map()} | :error
  def succession(text) when is_binary(text) do
    case Regex.run(@succession_whole, String.trim(text)) do
      [_, name, kind, ref | pin] ->
        at = Enum.at(pin, 0, "")
        path = if kind == "thread", do: "threads/" <> ref, else: ref

        {:ok,
         %{
           succession: name,
           kind: kind,
           ref: ref,
           path: path,
           at: if(at == "", do: nil, else: at)
         }}

      nil ->
        :error
    end
  end

  def succession(_other), do: :error

  @doc "The text with every citation removed: the copy for publishing (F25)."
  @spec strip(String.t()) :: String.t()
  def strip(text) when is_binary(text) do
    text
    |> then(
      &Regex.replace(~r/\s*\(([^()]*)\)/, &1, fn whole, inner ->
        strip_parenthetical(whole, inner)
      end)
    )
    |> String.replace(citation(), "")
    |> String.replace(~r/[ \t]+([,.;:!?])/, "\\1")
    |> String.replace(~r/[ \t]{2,}/, " ")
  end

  # A parenthetical that is citations and the words around them ("see",
  # "and", commas) goes whole; one with words of its own keeps them.
  defp strip_parenthetical(whole, inner) do
    cond do
      not Regex.match?(citation(), inner) ->
        whole

      Regex.match?(
        ~r/\A[\s,;]*(?:(?:see|cf\.?|and|also|the)\s*[,;]?\s*)*\z/i,
        String.replace(inner, citation(), "")
      ) ->
        ""

      true ->
        whole
    end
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

  @doc "The documents citing a target, resolved the same way, `mark:` as for `references/3`."
  def cited_by(resident_id, target, opts \\ []) when is_binary(target) do
    rows = Scope.resident(resident_id, fn -> Store.cited_by(target) end)
    resolve_rows(resident_id, rows, Keyword.get(opts, :mark, true))
  end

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
  def resolve(%{id: resident_id}, %{slug: "house/" <> house, kind: kind, ref: ref}) do
    with {:ok, cite} <- house("house/#{house}:#{kind}/#{ref}"),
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
  def resolve(%{id: resident_id}, %{slug: "succession/" <> name, kind: kind, ref: ref}) do
    with {:ok, cite} <- succession("succession/#{name}:#{kind}/#{ref}"),
         {:ok, doc} <- Household.read_cited(Actor.new(:resident, resident_id), cite) do
      pin = if doc.commit, do: ", at #{String.slice(doc.commit, 0, 12)}", else: ""
      {:ok, "#{doc.title || doc.path} (succession #{name}, #{doc.kind}#{pin})"}
    else
      :error -> {:unresolved, "not a succession citation"}
      {:error, %{meaning: why}} -> {:unresolved, why}
    end
  end

  def resolve(%{id: resident_id, slug: slug}, %{slug: cited, kind: kind, ref: ref}) do
    if cited == slug,
      do: resolve_kind(resident_id, kind, ref),
      else:
        {:unresolved,
         "cites #{cited}, another resident; sharing between residents is not resolvable yet"}
  end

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
    key = ref |> String.split("#") |> hd()

    case Kumbukumbu.transcript({:resident, resident_id}, key) do
      {:ok, session, _messages} -> {:ok, "session #{session.kind} #{key}"}
      _other -> {:unresolved, "no session #{key}"}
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

  defp resolve_kind(resident_id, kind, ref) do
    path = document_path(kind, ref)

    case Scope.resident(resident_id, fn -> Store.document(path) end) do
      nil ->
        moved(resident_id, path)

      %{missing_at: at} when not is_nil(at) ->
        {:unresolved, "#{path} is missing from the repository"}

      row ->
        {:ok, row.title || path}
    end
  end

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

  # A citation of a path a document moved from follows it (seshat#39).
  defp moved(resident_id, path) do
    with to when is_binary(to) <- Scope.resident(resident_id, fn -> Store.moved_to(path) end),
         %{missing_at: nil} = row <- Scope.resident(resident_id, fn -> Store.document(to) end) do
      {:ok, "#{row.title || to} (moved to #{to})"}
    else
      _none -> {:unresolved, "no document #{path}"}
    end
  end

  @doc """
  The file a document citation names: `writing/the-bake-off` is
  `writing/the-bake-off.md`, a ref with an extension is the path itself,
  a keepsake's is its name at the root (`keepsake/pocket-andrew` is
  `pocket-andrew.md`), and an anchor after `#` is not part of it.
  """
  @spec document_path(String.t(), String.t()) :: String.t()
  def document_path(kind, ref) do
    ref = ref |> String.split("#") |> hd()
    name = if Path.extname(ref) == "", do: "#{ref}.md", else: ref
    # A keepsake has no folder: `<slug>:keepsake/pocket-andrew` is the
    # root's `pocket-andrew.md` (seshat#29).
    # A root file and a goals ledger are their names at the root too (#43, #44).
    if kind in ["keepsake", "root", "goals"], do: name, else: "#{kind}/#{name}"
  end

  defp resolve_rows(_resident_id, [], _mark?), do: []

  defp resolve_rows(resident_id, rows, mark?) do
    {:ok, resident} = AgathosDaimon.fetch(resident_id)
    now = Clock.now()

    marked =
      Enum.map(rows, fn r ->
        {resolved?, label, reason} =
          case resolve(resident, %{slug: r.slug, kind: r.kind, ref: r.ref}) do
            {:ok, label} -> {true, label, nil}
            {:unresolved, reason} -> {false, nil, reason}
          end

        %{r | resolved: resolved?, label: label, reason: reason, checked_at: now}
      end)

    if mark?, do: mark(resident_id, marked, now)
    Enum.map(marked, &shape/1)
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
      resolved_at: r.resolved_at,
      checked_at: r.checked_at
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

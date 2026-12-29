defmodule Oneiroi.Seshat.Citations.Links do
  @moduledoc """
  The authored citations a traversal follows (kumbukumbu/traversal#5),
  answered for memory's records port: each occurrence in a source's own
  words that names one of her records, as a link from the citing record
  to the cited, both named as a target (`<kind>/<id>`, no slug), with its
  ordinal in the source's words and the string as written.

  Three sources: the records nobody edits (seshat#145), each occurrence
  of its words, none attached afterwards (seshat#148) and, but for a
  bookmark's, only those bound for following (seshat#173; a bookmark's
  eligibility and revocation are kept on the bookmark, seshat#174, and
  memory reads them there); her documents' references, bound; her
  noun documents, a citation one of its observations or of his current
  statement parts makes being the noun's, that part named beside it
  (`via`), its ordinal running over the observations, then the
  statement, in their order; a line offered to him makes none. A match or an alias makes none
  (seshat#176), and a part a report holds is not read (the noun book's
  own read applies the holds). And the units of the house she reads, a
  unit citing another of it in its words, named by house citation.
  """

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Ref
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Citations.Canonical
  alias Oneiroi.Seshat.Citations.HouseholdPort
  alias Oneiroi.Seshat.Citations.LibraryPort
  alias Oneiroi.Seshat.Tables

  @type link :: %{
          from: String.t(),
          to: String.t(),
          ordinal: integer(),
          string: String.t() | nil,
          via: String.t() | nil,
          record: {String.t(), String.t()} | nil
        }

  # A record's kind as the record-reference rows name it, by the kind
  # its citation names.
  @record_kinds %{"scenes" => "scene"}
  @citation_kinds %{"scene" => "scenes"}

  @doc """
  Her links out of `targets` (`:from`, they cite) or into them (`:to`,
  they are cited), each `t:link/0`.
  """
  @spec links(String.t(), [String.t()], :from | :to) :: [link()]
  def links(_resident_id, [], _side), do: []

  def links(resident_id, targets, side) do
    {:ok, %{slug: slug}} = AgathosDaimon.fetch(resident_id)
    targets = Enum.uniq(targets)
    {houses, targets} = Enum.split_with(targets, &String.starts_with?(&1, "house/"))
    {nouns, rest} = Enum.split_with(targets, &noun?/1)

    # A noun cites through its observations alone; any record may be cited.
    rest = if side == :from, do: rest, else: targets

    rows =
      Scope.resident(resident_id, fn ->
        records(slug, rest, side) ++ documents(slug, rest, side)
      end)

    rows ++
      nouns(resident_id, slug, if(side == :from, do: nouns, else: targets), side) ++
      houses(resident_id, houses, side)
  end

  # ---- her house's units ----

  # A unit of the house she reads citing another unit of it in its own
  # words (kumbukumbu/traversal#5, kumbukumbu/retrieval#14): both named
  # by their current house citations, a name without its revision
  # reaching the unit as it now stands; the units are read by name,
  # never the house whole (kumbukumbu/retrieval#7). Out of a unit only:
  # what cites a unit would be the house read whole. Nothing once she
  # cannot read the house: a hold or a departure closes it
  # (kumbukumbu/retrieval#2).
  defp houses(_resident_id, [], _side), do: []
  defp houses(_resident_id, _targets, :to), do: []

  defp houses(resident_id, targets, :from) do
    house = HouseholdPort.impl()
    %{texts: texts} = house.unit_texts(resident_id, targets)

    said =
      for {from, text} <- texts,
          {occ, ordinal} <- text |> Canonical.spans() |> Enum.with_index(1),
          String.starts_with?(occ.scope || "", "house/"),
          is_nil(occ[:malformed]) and local?(occ[:server]),
          do: {from, occ.string, ordinal}

    %{names: names} = house.unit_texts(resident_id, said |> Enum.map(&elem(&1, 1)) |> Enum.uniq())

    for {from, string, ordinal} <- said,
        to = names[string],
        to != nil and to != from,
        do: %{from: from, to: to, ordinal: ordinal, string: string, via: nil, record: nil}
  end

  # ---- the records nobody edits ----

  defp records(_slug, targets, :from) do
    pairs = for t <- targets, p = record_pair(t), into: MapSet.new(), do: p
    {kinds, ids} = unzip(pairs)

    for r <- Tables.record_references_in(kinds, ids),
        MapSet.member?(pairs, {r.record_kind, r.record_id}),
        eligible?(r),
        to = cited(r),
        do: link(source(r), to, r)
  end

  defp records(slug, targets, :to) do
    {kinds, identities} = targets |> Enum.map(&split/1) |> Enum.reject(&is_nil/1) |> unzip()
    wanted = MapSet.new(targets)

    for r <- Tables.record_references_naming(slug, kinds, identities),
        eligible?(r),
        to = cited(r),
        MapSet.member?(wanted, to),
        do: link(source(r), to, r)
  end

  defp eligible?(%{record_kind: "bookmark"}), do: true
  defp eligible?(r), do: not is_nil(r.binding)

  defp link(from, to, r),
    do: %{
      from: from,
      to: to,
      ordinal: r.ordinal,
      string: r.target,
      via: nil,
      record: {r.record_kind, r.record_id}
    }

  defp doc_link(from, to, r),
    do: %{from: from, to: to, ordinal: r.ordinal, string: r.target, via: nil, record: nil}

  defp source(r), do: "#{Map.get(@citation_kinds, r.record_kind, r.record_kind)}/#{r.record_id}"

  defp record_pair(target) do
    case split(target) do
      {kind, id} -> {Map.get(@record_kinds, kind, kind), id}
      nil -> nil
    end
  end

  # ---- her documents ----

  defp documents(_slug, targets, :from) do
    paths = for t <- targets, p = document_path(t), into: %{}, do: {p, t}

    for r <- Tables.references_in(Map.keys(paths)),
        not is_nil(r.binding),
        to = cited(r),
        do: doc_link(paths[r.from_path], to, r)
  end

  defp documents(slug, targets, :to) do
    {kinds, identities} = targets |> Enum.map(&split/1) |> Enum.reject(&is_nil/1) |> unzip()
    paths = targets |> Enum.map(&document_path/1) |> Enum.reject(&is_nil/1)
    wanted = MapSet.new(targets)

    for r <- Tables.references_naming(slug, kinds, identities, paths),
        not is_nil(r.binding),
        to = cited(r),
        MapSet.member?(wanted, to),
        from = document_target(r.from_kind, r.from_path),
        do: doc_link(from, to, r)
  end

  defp document_path(target) do
    case String.split(target, "/", parts: 2) do
      [kind, name] when kind not in ["bookmark", "transcript", "house"] ->
        if kind in nouns() or kind in Ref.record_kinds() or kind in ~w(journal scenes),
          do: nil,
          else: Ref.document_path(kind, name)

      _other ->
        nil
    end
  end

  defp document_target(kind, path) when is_binary(kind) and is_binary(path),
    do:
      kind <>
        "/" <>
        (path |> String.replace_prefix(kind <> "/", "") |> String.replace_suffix(".md", ""))

  defp document_target(_kind, _path), do: nil

  # What an occurrence row names, as a target: a document by its path,
  # any other record by its identity.
  defp cited(%{identity: identity, kind: kind}) when is_binary(identity) and is_binary(kind),
    do: kind <> "/" <> identity

  # A day's row has no identity of its own: its day and number name it.
  defp cited(%{kind: kind, ref: ref}) when kind in ~w(journal scenes) and is_binary(ref),
    do: kind <> "/" <> (ref |> String.split("#") |> hd())

  defp cited(%{path: path, kind: kind}) when is_binary(path) and is_binary(kind),
    do: document_target(kind, path)

  defp cited(_row), do: nil

  # ---- her noun documents ----

  defp nouns(_resident_id, _slug, [], _side), do: []

  defp nouns(resident_id, slug, targets, side) do
    docs = noun_docs(resident_id, slug, targets, side)
    wanted = MapSet.new(targets)

    for doc <- docs,
        side == :to or MapSet.member?(wanted, doc.noun),
        {occ, ordinal} <- doc |> said(slug) |> Enum.with_index(1),
        side == :from or MapSet.member?(wanted, occ.to),
        do: %{
          from: doc.noun,
          to: occ.to,
          ordinal: ordinal,
          string: occ.string,
          via: occ.via,
          record: nil
        }
  end

  # The noun documents a side reads, never the book whole
  # (kumbukumbu/retrieval#7): out of nouns, those nouns with what they
  # depend on; into records, the nouns whose entries cite one of them,
  # found by what the entries cite, then read the same way and their
  # citations checked whole. Before her rows keep what they cite, the
  # book as before.
  defp noun_docs(resident_id, _slug, nouns, :from), do: named(resident_id, nouns)

  defp noun_docs(resident_id, slug, targets, :to) do
    case LibraryPort.impl().noun_book_citing(resident_id, Enum.map(targets, &"#{slug}:#{&1}")) do
      {:ok, []} ->
        []

      {:ok, nouns} ->
        named(resident_id, nouns)

      :unfolded ->
        resident_id |> LibraryPort.impl().noun_book(:resident, []) |> elem(0)
    end
  end

  defp named(resident_id, names),
    do: resident_id |> LibraryPort.impl().noun_book_named(:resident, [], names, false) |> elem(0)

  # Every citation of hers a noun's observations make, in their order,
  # then those his current statement parts make (kumbukumbu/memory#5,
  # kumbukumbu/traversal#5), each `via` the part that makes it. A line
  # offered to him makes none until he adopts it; a past version, a
  # withdrawn part, a quoted candidate and framing are not read here.
  defp said(doc, slug) do
    for obs <- doc.observations ++ Map.get(doc, :statement, []),
        obs["offer"] != true,
        is_binary(obs["text"]),
        occ <- Canonical.spans(obs["text"]),
        occ.scope == slug and is_nil(occ[:malformed]) and local?(occ[:server]),
        do: %{to: "#{occ.kind}/#{occ.ref}", string: occ.string, via: obs["id"]}
  end

  defp local?(nil), do: true
  defp local?(server), do: server == Config.fetch!(:apsu, :server_name)

  defp noun?(target),
    do: match?([_, _], String.split(target, "/", parts: 2)) and kind_of(target) in nouns()

  # A noun document's kinds, by memory's one rule (kumbukumbu#217): his
  # statement parts and quoted candidates are its parts as observations are.
  defp nouns, do: Kumbukumbu.common_recall_noun_part_kinds()

  defp kind_of(target), do: target |> String.split("/", parts: 2) |> hd()

  defp split(target) do
    case String.split(target, "/", parts: 2) do
      [kind, id] when id != "" -> {kind, id}
      _other -> nil
    end
  end

  defp unzip(pairs), do: pairs |> Enum.to_list() |> Enum.unzip()
end

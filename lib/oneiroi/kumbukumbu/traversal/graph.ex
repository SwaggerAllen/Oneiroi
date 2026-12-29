defmodule Oneiroi.Kumbukumbu.Traversal.Graph do
  @moduledoc """
  The connections a traversal follows, read off the resident's tables as
  they stand at run time (kumbukumbu/traversal#5): the engine's graph
  (`Oneiroi.Kumbukumbu.Traversal.Engine`) over every kind common recall
  admits (kumbukumbu/traversal#4, read from common recall's own rule):
  her bookmarks, the turns of her transcripts, and her other records,
  each there when its owner answers for it through memory's records port
  (`Oneiroi.Kumbukumbu.Memory.Records`), read with her own rights and,
  where the caller gives one, only what its `admit` function admits.

  The table, and nothing else:

  - a bookmark citing a bookmark: `citation`, stored both ways (the
    edges' fold writes both rows), scored by its contribution, never
    decayed; *cites* from the citing one, *cited by* toward it;
  - a document citing both of two bookmarks: `citation`, stored both
    ways, its share per citing document, *co-cited by* that document;
  - a bookmark spanning a turn: `citation`, from the bookmark to the
    turn only, scored 0, *spans*;
  - a turn that used a record (kumbukumbu#157, #158): `citation`, from
    the turn to the record only, scored 0, *used* out and *used in*
    followed backwards;
  - a used bookmark and its turn (kumbukumbu#158): `memory`, two learned
    connections, one each way, read once the refold is swapped in;
  - a learned edge: `memory`, from its from-end to its to-end, its
    weight as stored (kumbukumbu#160: no decay on read), *learned* out and
    *learned (in)* followed backwards;
  - any other admitted record citing an admitted record by an authored
    citation in its own words: `citation`, from the citing to the cited
    only, the citation contribution a bookmark's own citation gives,
    never decayed, *cites* out and *cited by* in; a bookmark's only while
    bound and not revoked, a noun's through its observations, each only
    where the observation is admitted;
  - a learned connection between records of different kinds
    (kumbukumbu#220): `memory`, as a learned edge.

  Every connection carries `ordinal` and `occurrence`: for an authored
  citation (a bookmark's of a bookmark included), its place in the
  citing record's words and the cited record's citation, so a caller
  visits a source's citations in word order; nil on every other.

  Under `both`, a citation stored both ways is followed once, through
  its out entry; a span either way it points; a learned edge each way
  as its own connection.

  Her direct read opens every bookmark and every turn of hers (opening a
  bookmark and a transcript read are never scoped, kumbukumbu#72), so a
  record she cannot open is one that is not hers or does not exist.
  """

  import Ecto.Query, only: [from: 2]
  import Oneiroi.Scope, only: [tenant: 0, tenant: 1]
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu.ConversationStore.Message
  alias Oneiroi.Kumbukumbu.MemoryStore.Bookmark
  alias Oneiroi.Kumbukumbu.Retrieval
  alias Oneiroi.Kumbukumbu.RetrievalStore
  alias Oneiroi.Kumbukumbu.RetrievalStore.{CitationEdge, Edge, TurnEdge, UseCitation}
  alias Oneiroi.Kumbukumbu.Traversal.Expression
  alias Oneiroi.Ref
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @doc """
  The resident's graph, under her slug. `opts` may hold `admit`, a
  function given citations that answers the set of them the caller
  admits: a record outside it is absent from `nodes` (never reached,
  followed or counted), and a noun's observation is followed only where
  the observation's own citation is in it. `scored_zero: false` leaves
  out the connections scored 0 (a bookmark's span, a turn's use), unread,
  for a caller whose expression never follows them (the splat's default,
  kumbukumbu/retrieval#11), so what a hop reads does not grow with the
  records spanning a turn (kumbukumbu/retrieval#7).
  """
  @spec for_resident(String.t(), String.t(), keyword()) ::
          Oneiroi.Kumbukumbu.Traversal.Engine.graph()
  def for_resident(resident_id, slug, opts \\ []) do
    admit = Keyword.get(opts, :admit)
    zero = Keyword.get(opts, :scored_zero, true)

    %{
      nodes: &nodes(resident_id, slug, &1, admit),
      conns: &conns(resident_id, slug, &1, &2, admit, zero),
      resolve: &resolve(resident_id, slug, &1, &2, admit)
    }
  end

  @doc "The build-time one-hop evidence around the records the index used or returned."
  def reach_snapshot(resident_id, slug, anchors) do
    prefix = slug <> ":"
    sources = anchors |> Enum.uniq() |> Enum.map(&(prefix <> &1))

    resident_id
    |> conns(slug, sources, :both, nil)
    |> Enum.map(fn conn ->
      %{
        from: String.replace_prefix(conn.from, prefix, ""),
        to: String.replace_prefix(conn.to, prefix, ""),
        type: conn.type,
        label: conn.label
      }
    end)
    |> Enum.uniq()
    |> Enum.sort_by(&{&1.from, &1.to, &1.type, &1.label})
  end

  @doc "A bookmark's citation."
  @spec bookmark(String.t(), pos_integer()) :: String.t()
  def bookmark(nil, n), do: Ref.target("bookmark", n)
  def bookmark(slug, n), do: "#{slug}:bookmark/#{n}"

  @doc "The outbound traversal connection for a bookmark's authored citation."
  def authored_citation(slug, source, target, score) do
    {label, via} = citation_label("bookmark/#{source}", source, target)
    conn(slug, source, target, "citation", label, via, score, "out")
  end

  @doc "A turn's citation."
  @spec turn(String.t(), String.t(), String.t()) :: String.t()
  def turn(slug, key, ref), do: "#{slug}:transcript/#{key}/#{ref}"

  @doc """
  What a citation names under `slug`: `{:bookmark, n}`, `{:turn, key,
  ref}`, `{:record, kind, target}` for a record of any other kind common
  recall admits (`target` its `<kind>/<id>`, no slug), or `:none`.
  """
  @spec parse(String.t(), String.t()) ::
          {:bookmark, pos_integer()}
          | {:turn, String.t(), String.t()}
          | {:record, String.t(), String.t()}
          | :none
  def parse(slug, citation) do
    case Expression.elements(citation) do
      [^slug, "bookmark", n] ->
        bookmark_number(n)

      [^slug, "transcript", key, ref] ->
        {:turn, key, ref}

      # A unit of a house she reads, by its house citation whole
      # (kumbukumbu/retrieval#14): her access is decided where it is read.
      ["house/" <> house, kind | [_ | _] = segs] when house != "" ->
        house_unit(citation, [kind | segs])

      [^slug, kind | [_ | _] = segs] when kind not in ["bookmark", "transcript"] ->
        if Retrieval.common_recall_admits_kind?(kind) and "" not in segs,
          do: {:record, kind, Enum.join([kind | segs], "/")},
          else: :none

      _other ->
        :none
    end
  end

  defp bookmark_number(n) do
    case Integer.parse(n) do
      {number, ""} when number > 0 -> {:bookmark, number}
      _other -> :none
    end
  end

  defp house_unit(citation, segs),
    do: if("" in segs, do: :none, else: {:record, "house", citation})

  # ---- nodes ----

  defp nodes(resident_id, slug, citations, admit) do
    parsed = Enum.map(citations, &{&1, parse(slug, &1)})
    records = for {c, {:record, kind, t}} <- parsed, do: {c, kind, t}

    resident_id
    |> own_nodes(parsed)
    |> Map.merge(record_nodes(resident_id, records))
    |> admitted(admit)
  end

  # Only what the caller admits is there at all.
  defp admitted(nodes, nil), do: nodes
  defp admitted(nodes, _admit) when map_size(nodes) == 0, do: nodes

  defp admitted(nodes, admit),
    do: Map.take(nodes, nodes |> Map.keys() |> admit.() |> Enum.to_list())

  # Her records of the other admitted kinds, each there when its owner
  # answers for it as recall reads it, at the time its revision names
  # (a document's revision is its words' hash, and sorts first).
  defp record_nodes(_resident_id, []), do: %{}

  defp record_nodes(resident_id, records) do
    {houses, own} =
      records |> Enum.map(&elem(&1, 2)) |> Enum.uniq() |> Enum.split_with(&house?/1)

    # A house unit is read by name, never the house whole
    # (kumbukumbu/retrieval#7, #14).
    meta =
      Map.merge(
        if(own == [], do: %{}, else: records_port().recall_metadata_many(resident_id, own)),
        if(houses == [], do: %{}, else: records_port().house_metadata_named(resident_id, houses))
      )

    for {c, kind, t} <- records,
        is_map(meta[t]),
        kind != "house" or is_binary(meta[t][:target]),
        into: %{} do
      {c, %{kind: node_kind(kind), time: [revision_micros(meta[t][:revision]), 0]}}
    end
  end

  defp house?(target), do: String.starts_with?(target, "house/")

  # A record is named by its kind where common recall's one rule names it
  # (kumbukumbu/traversal#4): the records with chunks of their own, a noun
  # document's kinds and a house's; anything else it admits is a document.
  defp node_kind("house"), do: "house"

  defp node_kind(kind) do
    if kind in Retrieval.common_recall_chunked_kinds() or
         kind in Retrieval.common_recall_noun_part_kinds(),
       do: kind,
       else: "document"
  end

  defp revision_micros(revision) when is_binary(revision) do
    case DateTime.from_iso8601(revision) do
      {:ok, at, _offset} -> micros(at)
      _hash -> 0
    end
  end

  defp revision_micros(_revision), do: 0

  defp records_port, do: Config.fetch!(:kumbukumbu, :records)

  defp own_nodes(resident_id, parsed) do
    numbers = for {_c, {:bookmark, n}} <- parsed, do: n
    turns = for {_c, {:turn, k, r}} <- parsed, do: {k, r}

    Scope.resident(resident_id, fn ->
      bookmarks =
        if numbers == [],
          do: %{},
          else:
            from(b in Bookmark,
              where: ^tenant(),
              where: b.number in ^numbers,
              select: {b.number, b.created_at}
            )
            |> Repo.all()
            |> Map.new()

      turn_times = turn_times(turns)

      for {c, p} <- parsed, node = node(p, bookmarks, turn_times), node != nil, into: %{} do
        {c, node}
      end
    end)
  end

  defp node({:bookmark, n}, bookmarks, _turns) do
    case Map.fetch(bookmarks, n) do
      {:ok, at} -> %{kind: "bookmark", time: [micros(at), n]}
      :error -> nil
    end
  end

  defp node({:turn, k, r}, _bookmarks, turns) do
    case Map.fetch(turns, {k, r}) do
      {:ok, {at, seq}} -> %{kind: "turn", time: [micros(at), seq || 0]}
      :error -> nil
    end
  end

  defp node(_other, _bookmarks, _turns), do: nil

  defp turn_times([]), do: %{}

  defp turn_times(turns) do
    keys = turns |> Enum.map(&elem(&1, 0)) |> Enum.uniq()
    refs = turns |> Enum.map(&elem(&1, 1)) |> Enum.uniq()

    from(m in Message,
      where: ^tenant(:both),
      where: m.session_key in ^keys and m.turn_ref in ^refs,
      group_by: [m.session_key, m.turn_ref],
      select: {{m.session_key, m.turn_ref}, {min(m.sent_at), min(m.sequence)}}
    )
    |> Repo.all()
    |> Map.new()
  end

  defp micros(nil), do: 0
  defp micros(%DateTime{} = at), do: DateTime.to_unix(at, :microsecond)

  # ---- connections ----

  defp conns(resident_id, slug, sources, dir, admit, zero \\ true) do
    parsed = Enum.map(sources, &parse(slug, &1))
    numbers = for {:bookmark, n} <- parsed, do: n
    turns = for {:turn, k, r} <- parsed, do: {k, r}
    records = for {:record, _kind, t} <- parsed, do: t

    own =
      Scope.resident(resident_id, fn ->
        learned(numbers, dir, slug) ++
          turn_learned(numbers, turns, dir, slug) ++
          (numbers |> citations(dir, slug) |> in_word_order(slug)) ++
          if(zero,
            do: spans(numbers, turns, dir, slug) ++ used(numbers, turns, records, dir, slug),
            else: []
          )
      end)

    targets = parsed |> Enum.map(&target_of/1) |> Enum.reject(&is_nil/1)

    (own ++
       authored(resident_id, slug, targets, dir, admit) ++
       record_learned(resident_id, slug, targets, dir))
    |> Enum.map(&Map.merge(%{ordinal: nil, occurrence: nil}, &1))
  end

  defp target_of({:bookmark, n}), do: Ref.target("bookmark", n)
  defp target_of({:turn, k, r}), do: "transcript/#{k}/#{r}"
  defp target_of({:record, _kind, t}), do: t
  defp target_of(:none), do: nil

  defp cited(_slug, "house/" <> _ = target), do: target
  defp cited(slug, target), do: slug <> ":" <> target

  # A bookmark's own citation of a bookmark carries its place in the
  # citing bookmark's words (its line, then its summary) and the record
  # it names, as every authored citation does: `ordinal` and
  # `occurrence`. A co-citation is no one record's words.
  defp in_word_order([], _slug), do: []

  defp in_word_order(conns, slug) do
    citing =
      for c <- conns, c.label in ["cites", "cited by"], uniq: true do
        {:bookmark, n} = parse(slug, if(c.label == "cites", do: c.from, else: c.to))
        n
      end

    ordinals = authored_of(citing)

    Enum.map(conns, fn
      %{label: label} = c when label in ["cites", "cited by"] ->
        {source, target} = if label == "cites", do: {c.from, c.to}, else: {c.to, c.from}
        {:bookmark, s} = parse(slug, source)
        {:bookmark, t} = parse(slug, target)
        ordinal = ordinals |> Map.get(s, []) |> first_ordinal(&(&1["target"] == t))
        Map.merge(c, %{ordinal: ordinal, occurrence: target})

      c ->
        c
    end)
  end

  # Each bookmark's authored occurrences (seshat#173, seshat#174), as kept on it.
  defp authored_of([]), do: %{}

  defp authored_of(numbers) do
    from(b in Bookmark,
      where: ^tenant(),
      where: b.number in ^numbers,
      select: {b.number, b.authored_citations}
    )
    |> Repo.all()
    |> Map.new(fn {n, occs} -> {n, occs |> List.wrap() |> Enum.map(&stringed/1)} end)
  end

  defp stringed(occ), do: Map.new(occ, fn {k, v} -> {to_string(k), v} end)

  # The first active occurrence's place, among those `wanted` picks.
  defp first_ordinal(occs, wanted) do
    occs
    |> Enum.filter(&(wanted.(&1) and &1["revoked"] != true))
    |> Enum.map(& &1["ordinal"])
    |> Enum.filter(&is_integer/1)
    |> Enum.min(fn -> nil end)
  end

  # ---- authored citations between the other admitted kinds ----

  # Any admitted record citing an admitted record by an authored
  # citation (kumbukumbu/traversal#5): stored from the citing to the
  # cited, *cites* out and *cited by* in, scored as a bookmark's own
  # citation is (kumbukumbu#53), never decayed. A bookmark citing a
  # bookmark is the edges' fold's, above. A bookmark's occurrence counts
  # only while bound for following and not revoked (seshat#173,
  # seshat#174); a noun's, only where the observation that makes it is
  # admitted. A source citing one record twice is one connection, at its
  # first place.
  defp authored(_resident_id, _slug, [], _dir, _admit), do: []

  defp authored(resident_id, slug, targets, dir, admit) do
    out =
      if dir in [:out, :both],
        do: records_port().citation_links(resident_id, targets, :from),
        else: []

    back =
      if dir in [:in, :both],
        do: records_port().citation_links(resident_id, targets, :to),
        else: []

    {keep, place} = followable(resident_id, slug, out ++ back, admit)
    b = Config.fetch!(:kumbukumbu, :edge_citation_permille) / 1000

    (for(l <- out, keep.(l), do: authored_conn(slug, place.(l), "cites", "out", b)) ++
       for(l <- back, keep.(l), do: authored_conn(slug, place.(l), "cited by", "in", b)))
    |> Enum.group_by(&{&1.from, &1.to, &1.dir})
    |> Enum.sort()
    |> Enum.map(fn {_pair, cs} -> Enum.min_by(cs, & &1.ordinal) end)
  end

  defp authored_conn(slug, l, label, dir, b) do
    {from, to} = if dir == "out", do: {l.from, l.to}, else: {l.to, l.from}

    %{
      from: cited(slug, from),
      to: cited(slug, to),
      type: "citation",
      label: label,
      via: nil,
      score: b,
      dir: dir,
      ordinal: l.ordinal,
      occurrence: cited(slug, l.to)
    }
  end

  defp followable(resident_id, slug, links, admit) do
    links = Enum.filter(links, &between_admitted?(slug, &1.from, &1.to))
    occs = Scope.resident(resident_id, fn -> authored_of(citing_bookmarks(links)) end)
    open = open_observations(slug, links, admit)

    keep = fn l ->
      between_admitted?(slug, l.from, l.to) and bookmark_active?(l, occs) and
        (is_nil(l.via) or MapSet.member?(open, cited(slug, l.via)))
    end

    place = fn
      %{record: {"bookmark", _n}} = l -> %{l | ordinal: bookmark_ordinal(l, occs)}
      l -> l
    end

    {keep, place}
  end

  # Both ends of an admitted kind, and not a bookmark's citation of a
  # bookmark, which the edges' fold keeps.
  defp between_admitted?(slug, from, to) do
    parse(slug, cited(slug, from)) != :none and parse(slug, cited(slug, to)) != :none and
      not (String.starts_with?(from, "bookmark/") and String.starts_with?(to, "bookmark/"))
  end

  defp citing_bookmarks(links) do
    for %{record: {"bookmark", n}} <- links,
        {number, ""} <- [Integer.parse(n)],
        uniq: true,
        do: number
  end

  # The observations behind a noun's links that the caller admits.
  defp open_observations(slug, links, admit) do
    vias = for %{via: v} when is_binary(v) <- links, uniq: true, do: cited(slug, v)
    if admit && vias != [], do: MapSet.new(admit.(vias)), else: MapSet.new(vias)
  end

  # A bookmark's occurrence follows only while bound and not revoked, as
  # kept on the bookmark; its place is the one kept there.
  defp bookmark_active?(%{record: {"bookmark", _n}} = l, occs),
    do: bookmark_ordinal(l, occs) != nil

  defp bookmark_active?(_link, _occs), do: true

  defp bookmark_ordinal(%{record: {"bookmark", n}, string: string}, occs) do
    case Integer.parse(n) do
      {number, ""} ->
        occs
        |> Map.get(number, [])
        |> first_ordinal(&(&1["citation"] == string and &1["bound"] == true))

      _other ->
        nil
    end
  end

  # ---- learned connections between records of different kinds ----

  # A learned connection between records of different kinds
  # (kumbukumbu#220): `memory`, as a learned edge, read once the refold
  # is swapped in. One whose end names a document by its lineage alone
  # is not read here.
  defp record_learned(_resident_id, _slug, [], _dir), do: []

  defp record_learned(resident_id, slug, targets, dir) do
    if RetrievalStore.edge_tables_refold_swapped?() do
      for {from, to, w, label, d} <- record_edges(resident_id, targets, dir),
          between_admitted?(slug, from, to),
          do: link(cited(slug, from), cited(slug, to), label, w, d)
    else
      []
    end
  end

  defp record_edges(resident_id, targets, dir) do
    out =
      if dir in [:out, :both],
        do: Scope.resident(resident_id, fn -> RetrievalStore.record_edges(targets) end),
        else: []

    back =
      if dir in [:in, :both],
        do: Scope.resident(resident_id, fn -> RetrievalStore.record_edges_into(targets) end),
        else: []

    Enum.map(out, &{&1.source, &1.destination, &1.w, "learned", "out"}) ++
      Enum.map(back, &{&1.destination, &1.source, &1.w, "learned (in)", "in"})
  end

  # A used bookmark's two turn connections (kumbukumbu#158), learned, read
  # with the refold's learned weights once it is swapped in: `toward`
  # `turn` is stored from the bookmark to the turn, `record` from the
  # turn to the bookmark.
  defp turn_learned(numbers, turns, dir, slug) do
    if RetrievalStore.edge_tables_refold_swapped?() and (numbers != [] or turns != []) do
      table = RetrievalStore.edge_tables_of(4).turn_edge
      rows = turn_edge_rows(table, numbers, turns)
      wanted = MapSet.new(turns)
      from_b = &(&1.number in numbers)
      from_t = &MapSet.member?(wanted, {&1.session_key, &1.turn_ref})

      for r <- rows, conn <- turn_conns(r, dir, from_b, from_t, slug), do: conn
    else
      []
    end
  end

  defp turn_conns(r, dir, from_b, from_t, slug) do
    b = bookmark(slug, r.number)
    t = turn(slug, r.session_key, r.turn_ref)

    case r.toward do
      "turn" -> stored(b, t, r.w, dir, from_b.(r), from_t.(r))
      "record" -> stored(t, b, r.w, dir, from_t.(r), from_b.(r))
    end
  end

  # A learned connection stored from `from` to `to`: out when its from-end
  # is a source, in when its to-end is.
  defp stored(from, to, w, dir, from_source?, to_source?) do
    out =
      if dir in [:out, :both] and from_source?,
        do: [link(from, to, "learned", w, "out")],
        else: []

    back =
      if dir in [:in, :both] and to_source?,
        do: [link(to, from, "learned (in)", w, "in")],
        else: []

    out ++ back
  end

  defp link(from, to, label, w, dir),
    do: %{from: from, to: to, type: "memory", label: label, via: nil, score: w * 1.0, dir: dir}

  defp turn_edge_rows(table, numbers, turns) do
    keys = turns |> Enum.map(&elem(&1, 0)) |> Enum.uniq()
    refs = turns |> Enum.map(&elem(&1, 1)) |> Enum.uniq()

    from(e in {table, TurnEdge},
      where: ^tenant(),
      where: e.number in ^numbers or (e.session_key in ^keys and e.turn_ref in ^refs),
      order_by: [e.number, e.session_key, e.turn_ref, e.toward],
      select: %{
        number: e.number,
        session_key: e.session_key,
        turn_ref: e.turn_ref,
        toward: e.toward,
        w: e.w
      }
    )
    |> Repo.all()
  end

  # What a turn used (kumbukumbu#157, #158): `citation`, stored from the
  # turn to the record, scored 0, *used* out of the turn and *used in*
  # back from the record; a bookmark or a turn alone, the kinds a
  # traversal reaches.
  defp used([], [], [], _dir, _slug), do: []

  defp used(numbers, turns, records, dir, slug) do
    targets = Enum.map(numbers, &Ref.target("bookmark", &1)) ++ records
    wanted = MapSet.new(turns)
    keys = turns |> Enum.map(&elem(&1, 0)) |> Enum.uniq()
    refs = turns |> Enum.map(&elem(&1, 1)) |> Enum.uniq()

    rows =
      from(c in {RetrievalStore.edge_tables_of(4).use_citation, UseCitation},
        where: ^tenant(),
        where: c.target in ^targets or (c.session_key in ^keys and c.turn_ref in ^refs),
        order_by: [c.session_key, c.turn_ref, c.target],
        select: %{session_key: c.session_key, turn_ref: c.turn_ref, target: c.target}
      )
      |> Repo.all()

    for r <- rows,
        to = used_target(slug, r.target),
        to != nil,
        t = turn(slug, r.session_key, r.turn_ref),
        conn <-
          if(dir in [:out, :both] and MapSet.member?(wanted, {r.session_key, r.turn_ref}),
            do: [cite(t, to, "used", "out")],
            else: []
          ) ++
            if(dir in [:in, :both] and r.target in targets,
              do: [cite(to, t, "used in", "in")],
              else: []
            ),
        do: conn
  end

  defp used_target(slug, "bookmark/" <> n), do: "#{slug}:bookmark/#{n}"

  defp used_target(slug, "transcript/" <> _ = t),
    do: if(parse(slug, "#{slug}:#{t}") == :none, do: nil, else: "#{slug}:#{t}")

  defp used_target(slug, other),
    do: if(parse(slug, "#{slug}:#{other}") == :none, do: nil, else: "#{slug}:#{other}")

  defp cite(from, to, label, dir),
    do: %{from: from, to: to, type: "citation", label: label, via: nil, score: 0.0, dir: dir}

  defp learned([], _dir, _slug), do: []

  defp learned(numbers, dir, slug) do
    tables = RetrievalStore.edge_tables_read()

    out =
      if dir in [:out, :both],
        do:
          for(
            e <- learned_rows(tables, :from, numbers),
            do: conn(slug, e.from_number, e.to_number, "memory", "learned", nil, e.w, "out")
          ),
        else: []

    back =
      if dir in [:in, :both],
        do:
          for(
            e <- learned_rows(tables, :to, numbers),
            do: conn(slug, e.to_number, e.from_number, "memory", "learned (in)", nil, e.w, "in")
          ),
        else: []

    out ++ back
  end

  defp learned_rows(tables, side, numbers) do
    query =
      from(e in {tables.edge, Edge},
        where: ^tenant(),
        order_by: [e.from_number, e.to_number],
        select: %{from_number: e.from_number, to_number: e.to_number, w: e.w}
      )

    query =
      if side == :from,
        do: from(e in query, where: e.from_number in ^numbers),
        else: from(e in query, where: e.to_number in ^numbers)

    Repo.all(query)
  end

  defp citations([], _dir, _slug), do: []

  defp citations(numbers, dir, slug) do
    tables = RetrievalStore.edge_tables_read()

    # Stored both ways, so out and in reach the same records; `both`
    # follows the out entries alone, once.
    rows =
      if dir == :in,
        do: citation_rows(tables, :to, numbers),
        else: citation_rows(tables, :from, numbers)

    for r <- rows do
      {from, to} =
        if dir == :in, do: {r.to_number, r.from_number}, else: {r.from_number, r.to_number}

      {label, via} = citation_label(r.source, from, to)
      conn(slug, from, to, "citation", label, via, r.w, if(dir == :in, do: "in", else: "out"))
    end
  end

  defp citation_rows(tables, side, numbers) do
    query =
      from(c in {tables.citation, CitationEdge},
        where: ^tenant(),
        order_by: [c.from_number, c.to_number, c.source],
        select: %{from_number: c.from_number, to_number: c.to_number, w: c.w, source: c.source}
      )

    query =
      if side == :from,
        do: from(c in query, where: c.from_number in ^numbers),
        else: from(c in query, where: c.to_number in ^numbers)

    Repo.all(query)
  end

  # Seen from the record the hop leaves: it cites the other, it is cited
  # by the other, or a document cites both.
  defp citation_label(source, from, to) do
    cond do
      source == "bookmark/#{from}" -> {"cites", nil}
      source == "bookmark/#{to}" -> {"cited by", nil}
      true -> {"co-cited by", source}
    end
  end

  defp spans(numbers, turns, dir, slug) do
    out = if dir in [:out, :both], do: spans_out(numbers, slug), else: []
    back = if dir in [:in, :both], do: spans_in(turns, slug), else: []
    out ++ back
  end

  defp spans_out([], _slug), do: []

  defp spans_out(numbers, slug) do
    for b <- span_bookmarks(from(b in Bookmark, where: ^tenant(), where: b.number in ^numbers)),
        ref <- span(b) do
      %{
        from: bookmark(slug, b.number),
        to: turn(slug, b.session_key, ref),
        type: "citation",
        label: "spans",
        via: nil,
        score: 0.0,
        dir: "out"
      }
    end
  end

  defp spans_in([], _slug), do: []

  # The bookmarks of the named turns' conversations whose anchor is at
  # or after the earliest named turn there: no other can span one.
  # Each span is then read as `spans_out` reads it, its own turns only.
  defp spans_in(turns, slug) do
    wanted = MapSet.new(turns)
    firsts = turns |> turn_seqs() |> earliest()
    keys = Map.keys(firsts)

    candidates =
      if keys == [],
        do: [],
        else: span_bookmarks(from(b in Bookmark, where: ^tenant(), where: b.session_key in ^keys))

    anchors = candidates |> Enum.map(&{&1.session_key, &1.anchor_ref}) |> turn_seqs()

    candidates
    |> Enum.filter(fn b ->
      case Map.fetch(anchors, {b.session_key, b.anchor_ref}) do
        {:ok, seq} -> seq >= Map.fetch!(firsts, b.session_key)
        :error -> false
      end
    end)
    |> Enum.flat_map(fn b ->
      for ref <- span(b, Map.fetch!(anchors, {b.session_key, b.anchor_ref})),
          MapSet.member?(wanted, {b.session_key, ref}) do
        %{
          from: turn(slug, b.session_key, ref),
          to: bookmark(slug, b.number),
          type: "citation",
          label: "spans",
          via: nil,
          score: 0.0,
          dir: "in"
        }
      end
    end)
  end

  defp span_bookmarks(query) do
    from(b in query,
      order_by: b.number,
      select: %{
        number: b.number,
        session_key: b.session_key,
        anchor_ref: b.anchor_ref,
        turns_back: b.turns_back
      }
    )
    |> Repo.all()
  end

  # A bookmark's span is turns (kumbukumbu#45): its anchor and the
  # `turns_back - 1` captured before it in its conversation, in
  # transcript order (a turn's place is its first message's sequence).
  # Read off those turns alone, never the rest of the conversation: a
  # conversation can hold thousands of turns and megabytes of captured
  # output, and the span is a handful of them.
  defp span(%{session_key: nil}), do: []
  defp span(%{anchor_ref: nil}), do: []

  defp span(b) do
    case turn_seqs([{b.session_key, b.anchor_ref}]) do
      %{} = seqs when map_size(seqs) == 0 -> []
      seqs -> span(b, Map.fetch!(seqs, {b.session_key, b.anchor_ref}))
    end
  end

  defp span(b, anchor_seq) do
    back = max(b.turns_back || 1, 1) - 1
    before = turns_before(b.session_key, b.anchor_ref, anchor_seq, back)
    before ++ [b.anchor_ref]
  end

  # The `want` turns placed latest before `below`, oldest first. Walks
  # back one capture at a time in batches of `want` (a capture is one
  # turn's), then reads each turn found for its true place, its first
  # capture: once `want` turns placed at or after the lowest capture
  # walked are known, no turn not yet seen can place later than them.
  defp turns_before(_key, _anchor, _below, 0), do: []
  defp turns_before(_key, _anchor, nil, _want), do: []

  defp turns_before(key, anchor, below, want), do: walk(key, anchor, below, want, %{})

  defp walk(key, anchor, below, want, placed) do
    rows =
      from(m in Message,
        where: ^tenant(:both),
        where:
          m.session_key == ^key and m.sequence < ^below and
            not is_nil(m.turn_ref) and
            m.turn_ref != ^anchor,
        distinct: [desc: m.sequence],
        order_by: [desc: m.sequence],
        limit: ^want,
        select: {m.sequence, m.turn_ref}
      )
      |> Repo.all()

    new = rows |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> Enum.reject(&Map.has_key?(placed, &1))

    placed =
      new
      |> Enum.map(&{key, &1})
      |> turn_seqs()
      |> Enum.reduce(placed, fn {{_k, r}, seq}, acc -> Map.put(acc, r, seq) end)

    lowest = rows |> List.last() |> then(&(&1 && elem(&1, 0)))
    known = Enum.count(placed, fn {_r, seq} -> lowest == nil or seq >= lowest end)

    if length(rows) < want or known >= want do
      placed
      |> Enum.sort_by(fn {r, seq} -> {seq, r} end, :desc)
      |> Enum.take(want)
      |> Enum.reverse()
      |> Enum.map(&elem(&1, 0))
    else
      walk(key, anchor, lowest, want, placed)
    end
  end

  # Each named turn's place in its conversation, its first capture's
  # sequence, read off that turn's own messages.
  defp turn_seqs(turns) do
    turns = turns |> Enum.reject(fn {k, r} -> is_nil(k) or is_nil(r) end) |> Enum.uniq()

    if turns == [] do
      %{}
    else
      keys = turns |> Enum.map(&elem(&1, 0)) |> Enum.uniq()
      refs = turns |> Enum.map(&elem(&1, 1)) |> Enum.uniq()
      wanted = MapSet.new(turns)

      from(m in Message,
        where: ^tenant(:both),
        where: m.turn_ref in ^refs and m.session_key in ^keys,
        group_by: [m.session_key, m.turn_ref],
        select: {{m.session_key, m.turn_ref}, min(m.sequence)}
      )
      |> Repo.all()
      |> Enum.filter(fn {kr, _seq} -> MapSet.member?(wanted, kr) end)
      |> Map.new()
    end
  end

  defp earliest(seqs) do
    Enum.reduce(seqs, %{}, fn {{k, _r}, seq}, acc -> Map.update(acc, k, seq, &min(&1, seq)) end)
  end

  defp conn(slug, from, to, type, label, via, score, dir),
    do: %{
      from: bookmark(slug, from),
      to: bookmark(slug, to),
      type: type,
      label: label,
      via: via,
      score: score * 1.0,
      dir: dir
    }

  # ---- a start selector ----

  defp resolve(resident_id, slug, els, limit, admit) do
    resident_id
    |> resolve(slug, els, limit)
    |> then(fn
      [] ->
        []

      found when is_nil(admit) ->
        found

      found ->
        open = MapSet.new(admit.(found))
        Enum.filter(found, &MapSet.member?(open, &1))
    end)
  end

  defp resolve(resident_id, slug, els, limit) do
    candidates =
      Scope.resident(resident_id, fn ->
        if(kind_possible?(els, "bookmark"), do: all_bookmarks(slug), else: []) ++
          if kind_possible?(els, "transcript"), do: all_turns(slug), else: []
      end)

    candidates
    |> Enum.filter(fn {_t, c} -> Expression.spells?(els, Expression.elements(c)) end)
    |> Enum.sort()
    |> Enum.map(&elem(&1, 1))
    |> then(&if(limit, do: Enum.take(&1, limit), else: &1))
  end

  defp all_bookmarks(slug) do
    from(b in Bookmark,
      where: ^tenant(),
      order_by: [b.created_at, b.number],
      select: {b.number, b.created_at}
    )
    |> Repo.all()
    |> Enum.map(fn {n, at} -> {[micros(at), n], bookmark(slug, n)} end)
  end

  defp all_turns(slug) do
    from(m in Message,
      where: ^tenant(:both),
      where: not is_nil(m.turn_ref),
      group_by: [m.session_key, m.turn_ref],
      select: {m.session_key, m.turn_ref, min(m.sent_at), min(m.sequence)}
    )
    |> Repo.all()
    |> Enum.map(fn {k, r, at, seq} -> {[micros(at), seq || 0], turn(slug, k, r)} end)
  end

  defp kind_possible?([_owner, kind | _], wanted) when kind not in ["*", "**"], do: kind == wanted
  defp kind_possible?(_els, _wanted), do: true
end

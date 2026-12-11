defmodule Oneiroi.Kumbukumbu.Traversal.Graph do
  @moduledoc """
  The connections a traversal follows, read off the resident's tables as
  they stand at run time (kumbukumbu#149): the engine's graph
  (`Oneiroi.Kumbukumbu.Traversal.Engine`) over her bookmarks and the
  turns of her transcripts, read with her own rights.

  The table, and nothing else:

  - a bookmark citing a bookmark: `citation`, stored both ways (the
    edges' fold writes both rows), scored by its contribution, never
    decayed; *cites* from the citing one, *cited by* toward it;
  - a document citing both of two bookmarks: `citation`, stored both
    ways, its share per citing document, *co-cited by* that document;
  - a bookmark spanning a turn: `citation`, from the bookmark to the
    turn only, scored 0, *spans*;
  - a learned edge: `memory`, from its from-end to its to-end, its
    weight decayed to now by tests (kumbukumbu#53), *learned* out and
    *learned (in)* followed backwards.

  Under `both`, a citation stored both ways is followed once, through
  its out entry; a span either way it points; a learned edge each way
  as its own connection.

  Her direct read opens every bookmark and every turn of hers (opening a
  bookmark and a transcript read are never scoped, kumbukumbu#72), so a
  record she cannot open is one that is not hers or does not exist.
  """

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu.EdgeTables
  alias Oneiroi.Kumbukumbu.Edges
  alias Oneiroi.Kumbukumbu.Store.{Bookmark, CitationEdge, Edge, EdgeSource, Message}
  alias Oneiroi.Kumbukumbu.Traversal.Expression
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @doc "The resident's graph, under her slug."
  @spec for_resident(String.t(), String.t()) :: Oneiroi.Kumbukumbu.Traversal.Engine.graph()
  def for_resident(resident_id, slug) do
    %{
      nodes: &nodes(resident_id, slug, &1),
      conns: &conns(resident_id, slug, &1, &2),
      resolve: &resolve(resident_id, slug, &1, &2)
    }
  end

  @doc "A bookmark's citation."
  @spec bookmark(String.t(), pos_integer()) :: String.t()
  def bookmark(slug, n), do: "#{slug}:bookmark/#{n}"

  @doc "A turn's citation."
  @spec turn(String.t(), String.t(), String.t()) :: String.t()
  def turn(slug, key, ref), do: "#{slug}:transcript/#{key}/#{ref}"

  @doc "What a citation names: `{:bookmark, n}`, `{:turn, key, ref}` or `:none`, under `slug`."
  @spec parse(String.t(), String.t()) ::
          {:bookmark, pos_integer()} | {:turn, String.t(), String.t()} | :none
  def parse(slug, citation) do
    case Expression.elements(citation) do
      [^slug, "bookmark", n] ->
        case Integer.parse(n) do
          {number, ""} when number > 0 -> {:bookmark, number}
          _other -> :none
        end

      [^slug, "transcript", key, ref] ->
        {:turn, key, ref}

      _other ->
        :none
    end
  end

  # ---- nodes ----

  defp nodes(resident_id, slug, citations) do
    parsed = Enum.map(citations, &{&1, parse(slug, &1)})
    numbers = for {_c, {:bookmark, n}} <- parsed, do: n
    turns = for {_c, {:turn, k, r}} <- parsed, do: {k, r}

    Scope.resident(resident_id, fn ->
      bookmarks =
        if numbers == [],
          do: %{},
          else:
            from(b in Bookmark,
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

  defp node(:none, _bookmarks, _turns), do: nil

  defp turn_times([]), do: %{}

  defp turn_times(turns) do
    keys = turns |> Enum.map(&elem(&1, 0)) |> Enum.uniq()
    refs = turns |> Enum.map(&elem(&1, 1)) |> Enum.uniq()

    from(m in Message,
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

  defp conns(resident_id, slug, sources, dir) do
    parsed = Enum.map(sources, &parse(slug, &1))
    numbers = for {:bookmark, n} <- parsed, do: n
    turns = for {:turn, k, r} <- parsed, do: {k, r}

    Scope.resident(resident_id, fn ->
      learned(numbers, dir, slug) ++
        citations(numbers, dir, slug) ++ spans(numbers, turns, dir, slug)
    end)
  end

  defp learned([], _dir, _slug), do: []

  defp learned(numbers, dir, slug) do
    tables = EdgeTables.read()
    k = Config.fetch!(:kumbukumbu, :edge_half_life_opportunities)

    out =
      if dir in [:out, :both],
        do:
          for(
            e <- learned_rows(tables, :from, numbers),
            do: conn(slug, e.from_number, e.to_number, "memory", "learned", nil, w(e, k), "out")
          ),
        else: []

    back =
      if dir in [:in, :both],
        do:
          for(
            e <- learned_rows(tables, :to, numbers),
            do:
              conn(slug, e.to_number, e.from_number, "memory", "learned (in)", nil, w(e, k), "in")
          ),
        else: []

    out ++ back
  end

  defp learned_rows(tables, side, numbers) do
    query =
      from(e in {tables.edge, Edge},
        left_join: s in ^{tables.source, EdgeSource},
        on: s.resident_id == e.resident_id and s.number == e.from_number,
        order_by: [e.from_number, e.to_number],
        select: %{
          from_number: e.from_number,
          to_number: e.to_number,
          w: e.w,
          touched_count: e.touched_count,
          seeded: coalesce(s.seeded, 0)
        }
      )

    query =
      if side == :from,
        do: from([e, _s] in query, where: e.from_number in ^numbers),
        else: from([e, _s] in query, where: e.to_number in ^numbers)

    Repo.all(query)
  end

  # As the ranking has always decayed an edge (kumbukumbu#53).
  defp w(e, k), do: Edges.decayed(e.w, e.touched_count || 0, e.seeded || 0, k)

  defp citations([], _dir, _slug), do: []

  defp citations(numbers, dir, slug) do
    tables = EdgeTables.read()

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
    bookmarks = Repo.all(from(b in Bookmark, where: b.number in ^numbers, order_by: b.number))
    by_session = session_turns(Enum.map(bookmarks, & &1.session_key))

    for b <- bookmarks, ref <- span(b, by_session) do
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

  defp spans_in(turns, slug) do
    keys = turns |> Enum.map(&elem(&1, 0)) |> Enum.uniq()
    wanted = MapSet.new(turns)
    by_session = session_turns(keys)

    from(b in Bookmark, where: b.session_key in ^keys, order_by: b.number)
    |> Repo.all()
    |> Enum.flat_map(fn b ->
      for ref <- span(b, by_session), MapSet.member?(wanted, {b.session_key, ref}) do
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

  # The turn refs of each conversation, in transcript order.
  defp session_turns(keys) do
    keys = keys |> Enum.reject(&is_nil/1) |> Enum.uniq()

    from(m in Message,
      where: m.session_key in ^keys and not is_nil(m.turn_ref),
      group_by: [m.session_key, m.turn_ref],
      order_by: [m.session_key, min(m.sequence)],
      select: {m.session_key, m.turn_ref}
    )
    |> Repo.all()
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  # A bookmark's span is turns (kumbukumbu#45): its anchor and the
  # `turns_back - 1` captured before it in its conversation.
  defp span(b, by_session) do
    refs = Map.get(by_session, b.session_key, [])

    case Enum.find_index(refs, &(&1 == b.anchor_ref)) do
      nil -> []
      i -> Enum.slice(refs, max(i - max(b.turns_back || 1, 1) + 1, 0)..i)
    end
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

  defp resolve(resident_id, slug, els, limit) do
    candidates =
      Scope.resident(resident_id, fn ->
        bookmarks =
          if kind_possible?(els, "bookmark"),
            do:
              Repo.all(
                from(b in Bookmark,
                  order_by: [b.created_at, b.number],
                  select: {b.number, b.created_at}
                )
              )
              |> Enum.map(fn {n, at} -> {[micros(at), n], bookmark(slug, n)} end),
            else: []

        turns =
          if kind_possible?(els, "transcript"),
            do:
              from(m in Message,
                where: not is_nil(m.turn_ref),
                group_by: [m.session_key, m.turn_ref],
                select: {m.session_key, m.turn_ref, min(m.sent_at), min(m.sequence)}
              )
              |> Repo.all()
              |> Enum.map(fn {k, r, at, seq} -> {[micros(at), seq || 0], turn(slug, k, r)} end),
            else: []

        bookmarks ++ turns
      end)

    candidates
    |> Enum.filter(fn {_t, c} -> Expression.spells?(els, Expression.elements(c)) end)
    |> Enum.sort()
    |> Enum.map(&elem(&1, 1))
    |> then(&if(limit, do: Enum.take(&1, limit), else: &1))
  end

  defp kind_possible?([_owner, kind | _], wanted) when kind not in ["*", "**"], do: kind == wanted
  defp kind_possible?(_els, _wanted), do: true
end

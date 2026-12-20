defmodule Oneiroi.Brain.Recall do
  @moduledoc """
  Assemble the common allocation from the owners' current rows. The projection
  lasts one assembly. No second vector query and no stale copy of source words.
  """

  alias Oneiroi.AgathosDaimon.Local
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Uses
  alias Oneiroi.Config
  alias Oneiroi.Eunomia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.CommonRecall
  alias Oneiroi.Kumbukumbu.CommonRecall.Candidate
  alias Oneiroi.Kumbukumbu.Memories
  alias Oneiroi.Ref
  alias Oneiroi.Seshat

  @common [%{"kind" => "common_room"}]
  @epoch ~U[1970-01-01 00:00:00Z]

  def assemble(turn, slug, text, vector, carried) do
    id = turn.resident_id
    key = turn.session_key
    audience = Map.get(turn, :audience) || Kumbukumbu.audience("dyad", id)

    # A cold face can call the embedding provider and wait for its ledger
    # projection. Keep that call outside either read transaction.
    {marks, numbers, room} =
      Oneiroi.Scope.batch(fn ->
        marks = bookmark_rows(id, Map.get(turn, :bookmark_rows))
        room = Kumbukumbu.domain_now(id, key)
        rows = CommonRecall.admit(id, bookmarks(marks, %{paths: %{}}), room, audience)

        numbers =
          for %{citation: "bookmark/" <> n} <- rows,
              "bookmark/#{n}" not in carried,
              do: String.to_integer(n)

        {marks, numbers, room}
      end)

    faces = Memories.face_matches(id, room, vector, audience, Map.get(turn, :mode), numbers)

    Oneiroi.Scope.batch(fn ->
      base =
        Memories.common_index(
          id,
          key,
          vector,
          numbers,
          Map.get(turn, :bookmark_rows),
          {room, faces}
        )

      build(turn, slug, text, base, carried, marks)
    end)
  end

  def build(turn, slug, text, base, carried, marks \\ nil) do
    id = turn.resident_id
    room = Kumbukumbu.domain_now(id, turn.session_key)
    today = Local.day(Local.zone(id), Clock.now())
    audience = Map.get(turn, :audience) || Kumbukumbu.audience("dyad", id)
    locked = Memories.locked_sessions(id)

    origins = Map.get(turn, :recall_origins, []) ++ mirrors(id, slug, audience)

    requested =
      Enum.map(origins, & &1.target) ++ Enum.map(citations(text, slug, id), &elem(&1, 0))

    sources =
      bookmarks(marks || bookmark_rows(id, Map.get(turn, :bookmark_rows)), base) ++
        journal(id, today, locked) ++
        scenes(id, today) ++
        positions(id) ++
        letters(id, locked) ++ documents(id) ++ transcripts(turn, text, requested, locked)

    rows = CommonRecall.admit(id, sources, room, audience)

    {docs, alternatives} =
      Seshat.NounBook.ambient(id, audience, room, Seshat.annotation_room(turn))

    select = fn nouns ->
      candidates =
        (rows ++ nouns(nouns, slug)) |> authored(slug) |> CommonRecall.supplied(origins)

      rank(candidates, slug, text, base, carried, id)
    end

    index = select.(docs)

    holds =
      for {f, other} <- alternatives,
          changed?(index, select.(other), f),
          do: Uses.report(f.number, f.subject, "held")

    Map.put(index, :noun_holds, holds)
  end

  defp changed?(index, before, f) do
    Enum.any?(
      before.pieces -- index.pieces,
      &(&1.ref == f.subject or String.starts_with?(&1.ref, ~w(noun/ observation/ alias/)))
    )
  end

  defp nouns(docs, slug) do
    for doc <- docs, not doc.retired, part <- doc.names ++ doc.observations do
      [kind, ref] = String.split(part["id"], "/", parts: 2)
      row = candidate(kind, ref, part["text"], part["labels"], part["recorded"])
      evidence = [%{origin: part["op"], target: part["id"], path: []}]
      %{row | source: part["text"] <> " " <> slug <> ":" <> part["source"], evidence: evidence}
    end
  end

  defp mirrors(id, slug, %{kind: "household", id: house}) do
    actor = Oneiroi.Actor.new(:resident, id)

    for {path, source} <- Seshat.recall_mirrors(actor, house),
        [^slug, pinned] <- [String.split(source, ":", parts: 2)],
        [file, pin] <- [String.split(pinned, "@", parts: 2)],
        path == "shared/#{slug}/#{file}",
        key = String.replace_suffix(file, ".md", "") <> "@" <> pin,
        %{target: target, lineage: lineage} <- [CommonRecall.metadata(id, key)] do
      %{origin: "workspace", alias: path, pin: pin, lineage: lineage, target: target, path: []}
    end
  end

  defp mirrors(_, _, _), do: []

  # Explain existing authored links only between admitted endpoints.
  # This never follows a citation to add a candidate or increase its score.
  defp authored(rows, slug) do
    admitted = Map.new(rows, &{&1.citation, &1})

    Enum.map(rows, &authored_row(&1, admitted, slug))
  end

  defp authored_row(%{lineage: nil, kind: kind} = row, _, _)
       when kind not in ~w(noun observation alias), do: row

  defp authored_row(row, admitted, slug) do
    links =
      for c <- Seshat.Citations.extract(row.source || row.excerpt),
          c.slug == slug,
          is_nil(c[:malformed]),
          name = Uses.target(c.kind, Ref.anchored(c)),
          source = admitted[name],
          do: source

    %{row | evidence: Enum.uniq(row.evidence ++ Enum.flat_map(links, &authored_link/1))}
  end

  defp authored_link(source) do
    people =
      for %{origin: "people"} = p <- source.evidence, do: Map.put(p, :source, source.citation)

    [%{origin: "authored", target: source.citation, path: []} | people]
  end

  # The turn's one read of every bookmark (kumbukumbu#198) as the witness
  # reads it, when the turn holds it.
  defp bookmark_rows(id, held) do
    rows = if held, do: Kumbukumbu.for_witness(id, held), else: Kumbukumbu.witness_bookmarks(id)
    anchors = CommonRecall.labels(id, Enum.map(rows, & &1.anchor_ref))

    # A bookmark's own kept labels only where its anchor turn says nothing.
    labels =
      Kumbukumbu.bookmark_labels(
        id,
        for(b <- rows, is_nil(anchors[b.anchor_ref]), do: b.number)
      )

    %{rows: rows, labels: labels, anchors: anchors}
  end

  defp bookmarks(%{rows: rows, labels: labels, anchors: anchors}, base) do
    scores = Map.get(base, :rank_scores, %{})

    for b <- rows, not b.private, is_nil(b.pinned_at) do
      source = Map.get(anchors, b.anchor_ref, labels[b.number])
      c = candidate("bookmark", b.number, b.line, source, b.weighed_at || b.created_at)

      paths =
        for path <- Map.get(base.paths, c.citation, []), do: %{origin: "reached", path: path}

      %{c | semantic: scores[b.number], evidence: paths}
    end
  end

  defp journal(id, today, locked) do
    rows =
      Memories.with_derived(
        id,
        "journal",
        Seshat.journal_entries_since(id, @epoch),
        &"#{&1.day}/#{&1.number}"
      )

    origins = CommonRecall.labels(id, Enum.map(rows, & &1.turn_ref))

    for r <- rows,
        r.day < today,
        r.kind in ~w(plan note todo wrap),
        not MapSet.member?(locked, r.session_key) do
      status = if r.done_at, do: "done", else: r.kind

      candidate(
        "journal",
        "#{r.day}/#{r.number}",
        "#{status} — #{r.text}",
        inherited(r.labels, origins[r.turn_ref]),
        r.done_at || r.at
      )
    end
  end

  defp scenes(id, today) do
    scenes = Seshat.scenes(id, "1970-01-01", today) |> Enum.flat_map(& &1.scenes)
    turns = CommonRecall.scene_sources(id, scenes)

    for s <- scenes,
        %{words: words, labels: labels} <- [turns[{s.from_turn, s.to_turn}]],
        adds_information?(s, words) do
      people = Enum.join(s.people || [], ", ")
      text = "#{s.title} #{s.from_turn}–#{s.to_turn} #{people} #{s.mood} #{s.summary}"

      revision =
        Enum.max(Enum.reject([s.mood_corrected_at, s.corrected_at, s.at], &is_nil/1), DateTime)

      row = candidate("scenes", "#{s.day}/#{s.number}", text, labels, revision)
      links = for person <- s.people || [], do: %{origin: "people", person: person, path: []}
      %{row | evidence: links}
    end
  end

  # A structured annotation or a new summary adds information. Repeating a
  # passage verbatim, including with different punctuation, does not.
  defp adds_information?(s, words) do
    summary = normalize(s.summary)

    summary != "" and
      (s.people != [] or s.mood != nil or s.corrects != nil or
         new_terms?(summary, words))
  end

  # A reordered quotation or a splice across messages adds no new
  # concepts. Use only the supplied words and explicit structured facts.
  defp new_terms?(summary, words) do
    covered = words |> Enum.flat_map(&(normalize(&1) |> String.split())) |> MapSet.new()

    summary
    |> String.split()
    |> Enum.reject(&(&1 in ~w(the a an and of in to is was)))
    |> Enum.any?(&(not MapSet.member?(covered, &1)))
  end

  defp normalize(s),
    do: Regex.scan(~r/[\p{L}\p{N}]+/u, String.downcase(s || "")) |> Enum.join(" ")

  defp positions(id) do
    positions = Eunomia.held_positions(id)
    labels = CommonRecall.labels(id, Enum.map(positions, & &1.turn_ref))

    for p <- positions,
        do: candidate("position", p.number, p.statement, labels[p.turn_ref], p.taken_at)
  end

  defp letters(id, locked) do
    letters = Kumbukumbu.with_derived(id, "letter", Kumbukumbu.letters(id), & &1.number)
    origins = CommonRecall.labels(id, Enum.map(letters, & &1.turn_ref))

    for l <- letters, not l.sealed, not MapSet.member?(locked, l.from_session) do
      candidate(
        "letter",
        l.number,
        l.text,
        inherited(Kumbukumbu.letter_labels(id, l), origins[l.turn_ref]),
        l.sent_at
      )
    end
  end

  defp inherited(nil, _), do: nil
  defp inherited(labels, nil), do: labels
  defp inherited(labels, origins), do: Enum.uniq(labels ++ origins)

  # Days already have row owners. Repository internals, outside copies,
  # feeds and correspondence keep their deliberate-only surfaces. Machine
  # copies without source closure cannot be admitted on a folder label.
  @separate ~w(journal scenes archive mail feeds external correspondence portraits nouns)
  defp documents(id) do
    prefix = MapSet.new(Oneiroi.AgathosDaimon.identity_context(id), &elem(&1, 0))
    registered = MapSet.new(Seshat.kinds(id), & &1.kind)

    for d <- Seshat.documents(id),
        MapSet.member?(registered, d.kind),
        not MapSet.member?(prefix, d.path),
        d.kind not in @separate,
        is_nil(d.missing_at),
        d.status not in ~w(archive archived tombstone),
        d.written_by_kind in ["resident", "witness"],
        is_nil(d.source_repo),
        not is_nil(d.classified_at),
        {:ok, %{content: words}} <- [Seshat.document(id, d.path)],
        is_binary(words) do
      labels =
        if d.class_domain || d.class_person,
          do: [%{"person" => d.class_person, "domain" => d.class_domain}],
          else: @common

      ref = d.path |> String.replace_prefix(d.kind <> "/", "") |> String.replace_suffix(".md", "")
      row = candidate(d.kind, ref, words, labels, Seshat.Documents.hash(words))
      %{row | lineage: d.lineage}
    end
  end

  defp transcripts(turn, text, requested, locked) do
    id = turn.resident_id

    recent =
      Kumbukumbu.latest_messages(
        id,
        turn.session_key,
        Config.fetch!(:brain, :transcript_messages)
      )
      |> MapSet.new(& &1.turn_ref)

    hits = CommonRecall.transcript_hits(id, text, requested)
    labels = CommonRecall.labels(id, Enum.map(hits, & &1.turn_ref))

    for {{key, ref}, messages} <- Enum.group_by(hits, &{&1.session_key, &1.turn_ref}),
        not MapSet.member?(locked, key),
        not MapSet.member?(recent, ref) do
      words = Enum.map_join(messages, " ", & &1.content)
      candidate("transcript", "#{key}/#{ref}", words, labels[ref], Seshat.Documents.hash(words))
    end
  end

  defp citations(text, slug, id) do
    for c <- Seshat.Citations.extract(text),
        c.slug == slug,
        is_nil(c[:malformed]),
        target = resolved(id, slug, c),
        is_binary(target) do
      {target, Map.merge(%{origin: "cited", path: []}, Map.take(c, [:anchor, :pin, :target]))}
    end
  end

  defp resolved(id, slug, c) do
    cond do
      c.kind == "transcript" ->
        case Seshat.follow(%{id: id, slug: slug}, c.target, []) do
          {:ok, %{opens: %{session: session, turn: ref}}} -> "transcript/#{session}/#{ref}"
          _ -> nil
        end

      c.kind in Ref.record_kinds() or c.kind in ~w(journal scenes) ->
        Uses.target(c.kind, Ref.anchored(c))

      true ->
        case Seshat.follow(%{id: id, slug: slug}, c.target, []) do
          {:ok, %{opens: %{kind: kind, path: path}}} when is_binary(path) ->
            kind <>
              "/" <>
              (path |> String.replace_prefix(kind <> "/", "") |> String.replace_suffix(".md", ""))

          _ ->
            nil
        end
    end
  end

  defp candidate(kind, ref, text, labels, revision) do
    %Candidate{
      kind: kind,
      citation: "#{kind}/#{ref}",
      excerpt: String.slice(text, 0, 480),
      source: text,
      labels: labels,
      revision: to_string(revision)
    }
  end

  def rank(rows, slug, text, base, carried, id) do
    routes = Enum.group_by(citations(text, slug, id), &elem(&1, 0), &elem(&1, 1))
    cited = MapSet.new(Map.keys(routes))
    allowed = MapSet.new(rows, & &1.citation)
    seeds = for n <- base.seeds, MapSet.member?(allowed, "bookmark/#{n}"), do: n

    targets =
      Enum.map(seeds, &"bookmark/#{&1}") ++ MapSet.to_list(MapSet.intersection(cited, allowed))

    rows =
      Enum.map(rows, fn row ->
        evidence = Map.get(routes, row.citation, []) ++ row.evidence
        %{row | citation: slug <> ":" <> row.citation, evidence: evidence}
      end)

    rows = CommonRecall.connect(id, slug, rows, targets)
    by_target = Map.new(rows, &{&1.citation, &1})
    draw = for n <- base.explored, c = by_target["#{slug}:bookmark/#{n}"], do: c
    excluded = MapSet.new(carried, &"#{slug}:#{&1}")
    limits = CommonRecall.limits()
    result = CommonRecall.select(Seshat.Citations.strip(text), rows, draw, excluded, limits)
    assemble(base, result, slug, seeds)
  end

  defp assemble(base, result, slug, seeds) do
    pieces =
      for e <- result.ranked,
          do: %{
            ref: local(e, slug),
            lineage: e.candidate.lineage,
            labels: e.candidate.labels,
            text: CommonRecall.line(e.candidate)
          }

    ranked = for %{ref: "bookmark/" <> n} <- pieces, do: String.to_integer(n)

    explored =
      for e <- result.explored, "bookmark/" <> n = local(e, slug), do: String.to_integer(n)

    # The footer stays under the index: what was left out and the
    # feedback the turn owes.
    in_room = Map.get(base, :left_out, 0) + length(Map.get(base, :included, []))
    left = max(in_room - length(ranked ++ explored), 0)

    # The ranked index's footer asks for feedback; the recency index's
    # (no vector) is its own, as before common recall.
    footer =
      if is_nil(base[:considered]),
        do: Kumbukumbu.Index.footer(left, 0),
        else: Memories.index_footer(left)

    lines = Enum.join(Enum.map(pieces, & &1.text) ++ ["", footer], "\n")
    misses = Enum.take(result.near_misses, 40)

    limits = CommonRecall.limits()
    budget = Map.put(limits.ranked, :spent, result.ranked_tokens)
    exploration = Map.put(limits.explored, :spent, result.explore_tokens)

    # A direct citation or lexical match can win independently of the
    # face. Only credit the semantic route when it decided the score.
    semantic = for e <- result.ranked, e.semantic_won, do: local(e, slug)

    Map.merge(base, %{
      text: lines,
      tokens: Kumbukumbu.Index.tokens(lines),
      included: ranked ++ explored,
      explored: explored,
      seeds: seeds,
      exploration: Enum.map_join(result.explored, "\n", &CommonRecall.line(&1.candidate)),
      pieces: pieces,
      reports: Map.take(Map.get(base, :reports, %{}), semantic),
      common: Enum.map(result.ranked, &evidence(&1, slug, budget, :returned)),
      draws: Enum.map(result.explored, &evidence(&1, slug, exploration, :explored)),
      considered: length(result.considered),
      semantic: result.semantic?,
      near_misses:
        Enum.map(misses, &Map.put(evidence(&1, slug, budget, &1.reason), :reason, &1.reason)),
      scored: Enum.map(result.near_misses, &evidence(&1, slug, budget, &1.reason))
    })
  end

  defp local(entry, slug), do: String.replace_prefix(entry.candidate.citation, slug <> ":", "")

  defp evidence(e, slug, budget, outcome),
    do: %{
      target: local(e, slug),
      origins: e.origins,
      revision: e.candidate.revision,
      labels: e.candidate.labels,
      score: e.score,
      budget: Map.put(budget, :outcome, outcome),
      lineage: e.candidate.lineage,
      deduplicated: length(e.origins) > 1,
      projection: "common-2"
    }
end

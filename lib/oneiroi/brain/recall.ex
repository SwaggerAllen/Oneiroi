defmodule Oneiroi.Brain.Recall do
  @moduledoc """
  Assemble the common allocation from the owners' current rows. The projection
  lasts one assembly. No second vector query and no stale copy of source words.
  """

  alias Oneiroi.AgathosDaimon.Local
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Config
  alias Oneiroi.Eunomia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.CommonRecall
  alias Oneiroi.Kumbukumbu.CommonRecall.Candidate
  alias Oneiroi.Kumbukumbu.Memories
  alias Oneiroi.Seshat

  @common [%{"kind" => "common_room"}]
  @epoch ~U[1970-01-01 00:00:00Z]

  def build(turn, slug, text, base, carried) do
    id = turn.resident_id
    room = Kumbukumbu.domain_now(id, turn.session_key)
    today = Local.day(Local.zone(id), Clock.now())
    audience = Map.get(turn, :audience) || Kumbukumbu.audience("dyad", id)
    locked = Memories.locked_sessions(id)

    sources =
      bookmarks(id, base) ++
        journal(id, today, locked) ++
        scenes(id, today) ++
        positions(id) ++ letters(id, locked) ++ documents(id) ++ transcripts(turn, text, locked)

    rows = CommonRecall.admit(id, sources, room, audience)
    rows = CommonRecall.supplied(rows, Map.get(turn, :recall_origins, []))
    rank(rows, slug, text, base, carried, id)
  end

  defp bookmarks(id, base) do
    rows = Kumbukumbu.witness_bookmarks(id)
    labels = Kumbukumbu.bookmark_labels(id, Enum.map(rows, & &1.number))
    scores = Map.get(base, :rank_scores, %{})
    anchors = CommonRecall.labels(id, Enum.map(rows, & &1.anchor_ref))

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
    turns = CommonRecall.scene_labels(id, scenes)

    for s <- scenes,
        is_binary(s.summary),
        s.summary != "" do
      people = Enum.join(s.people || [], ", ")
      text = "#{s.title} #{s.from_turn}–#{s.to_turn} #{people} #{s.mood} #{s.summary}"
      labels = turns[{s.from_turn, s.to_turn}]
      row = candidate("scenes", "#{s.day}/#{s.number}", text, labels, s.corrected_at || s.at)
      links = for person <- s.people || [], do: %{origin: "people", person: person, path: []}
      %{row | evidence: links}
    end
  end

  defp positions(id) do
    positions = Eunomia.held_positions(id)
    labels = CommonRecall.labels(id, Enum.map(positions, & &1.turn_ref))

    for p <- positions,
        do: candidate("position", p.number, p.statement, labels[p.turn_ref], p.taken_at)
  end

  defp letters(id, locked) do
    letters = Kumbukumbu.letters(id)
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

  defp documents(id) do
    for d <- Seshat.documents(id),
        d.kind in ~w(writing wiki portrait portraits keepsake),
        is_nil(d.missing_at),
        d.status not in ~w(archive archived tombstone),
        d.written_by_kind == "resident",
        is_nil(d.source_repo),
        not is_nil(d.classified_at),
        {:ok, %{content: words}} <- [Seshat.document(id, d.path)],
        is_binary(words) do
      labels =
        if d.class_domain,
          do: [%{"person" => d.class_person, "domain" => d.class_domain}],
          else: @common

      ref = d.path |> String.replace_prefix(d.kind <> "/", "") |> Path.rootname()
      candidate(d.kind, ref, words, labels, d.hash)
    end
  end

  defp transcripts(turn, text, locked) do
    id = turn.resident_id
    key = turn.session_key

    recent =
      Kumbukumbu.latest_messages(id, key, Config.fetch!(:brain, :transcript_messages))
      |> MapSet.new(& &1.turn_ref)

    words =
      Regex.scan(~r/[\p{L}\p{N}]{3,}/u, text)
      |> Enum.map(&hd/1)
      |> Enum.uniq()
      |> Enum.sort_by(&String.length/1, :desc)
      |> Enum.take(4)

    hits = Enum.flat_map(words, &Kumbukumbu.search({:resident, id}, &1, 40, id, key))

    labels = CommonRecall.labels(id, Enum.map(hits, & &1.turn_ref))

    for m <- Enum.uniq_by(hits, &{&1.session_key, &1.turn_ref}),
        is_binary(m.turn_ref),
        is_binary(m.account_id),
        m.role in ~w(user assistant),
        not m.sealed,
        not MapSet.member?(locked, m.session_key),
        not MapSet.member?(recent, m.turn_ref) do
      candidate(
        "transcript",
        "#{m.session_key}/#{m.turn_ref}",
        m.content,
        labels[m.turn_ref],
        m.sequence
      )
    end
  end

  defp candidate(kind, ref, text, labels, revision) do
    %Candidate{
      kind: kind,
      citation: "#{kind}/#{ref}",
      excerpt: String.slice(text, 0, 480),
      labels: labels,
      revision: to_string(revision)
    }
  end

  def rank(rows, slug, text, base, carried, id) do
    cited =
      Seshat.Citations.extract(text)
      |> Enum.filter(&(&1.slug == slug))
      |> MapSet.new(&"#{&1.kind}/#{&1.ref}")

    allowed = MapSet.new(rows, & &1.citation)
    seeds = for n <- base.seeds, MapSet.member?(allowed, "bookmark/#{n}"), do: n

    targets =
      Enum.map(seeds, &"bookmark/#{&1}") ++ MapSet.to_list(MapSet.intersection(cited, allowed))

    rows =
      Enum.map(rows, fn row ->
        evidence =
          if MapSet.member?(cited, row.citation),
            do: [%{origin: "cited", path: []} | row.evidence],
            else: row.evidence

        %{row | citation: slug <> ":" <> row.citation, evidence: evidence}
      end)

    rows = CommonRecall.connect(id, slug, rows, targets)
    by_target = Map.new(rows, &{&1.citation, &1})
    draw = for n <- base.explored, c = by_target["#{slug}:bookmark/#{n}"], do: c
    excluded = MapSet.new(carried, &"#{slug}:#{&1}")
    limits = CommonRecall.limits()
    result = CommonRecall.select(text, rows, draw, excluded, limits)
    assemble(base, result, slug, seeds)
  end

  defp assemble(base, result, slug, seeds) do
    pieces =
      for e <- result.ranked,
          do: %{
            ref: local(e, slug),
            labels: e.candidate.labels,
            text: CommonRecall.line(e.candidate)
          }

    ranked = for %{ref: "bookmark/" <> n} <- pieces, do: String.to_integer(n)

    explored =
      for e <- result.explored, "bookmark/" <> n = local(e, slug), do: String.to_integer(n)

    lines = Enum.map_join(pieces, "\n", & &1.text)
    misses = Enum.take(result.near_misses, 40)

    Map.merge(base, %{
      text: lines,
      tokens: Kumbukumbu.Index.tokens(lines),
      included: ranked ++ explored,
      explored: explored,
      seeds: seeds,
      exploration: Enum.map_join(result.explored, "\n", &CommonRecall.line(&1.candidate)),
      pieces: pieces,
      common: Enum.map(result.ranked, &evidence(&1, slug)),
      considered: length(result.considered),
      semantic: result.semantic?,
      near_misses: Enum.map(misses, &Map.put(evidence(&1, slug), :reason, &1.reason)),
      scored: Enum.map(result.near_misses, &local(&1, slug))
    })
  end

  defp local(entry, slug), do: String.replace_prefix(entry.candidate.citation, slug <> ":", "")

  defp evidence(e, slug),
    do: %{
      target: local(e, slug),
      origins: e.origins,
      revision: e.candidate.revision,
      labels: e.candidate.labels,
      score: e.score,
      projection: "common-1"
    }
end

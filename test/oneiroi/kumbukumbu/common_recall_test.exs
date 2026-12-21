defmodule Oneiroi.Kumbukumbu.CommonRecallTest do
  use ExUnit.Case, async: true

  alias Oneiroi.Kumbukumbu.CommonRecall
  alias Oneiroi.Kumbukumbu.CommonRecall.Candidate

  @limits %{
    ranked: %{lines: 2, tokens: 120},
    explored: %{lines: 1, tokens: 30},
    min_score: 0.75,
    kind_window: 2
  }

  test "positive 17 selection fixture: the known target of each pooled kind passes the same budget" do
    known = [
      candidate("bookmark", "1"),
      candidate("journal", "2026-01-04/1"),
      candidate("scenes", "2026-01-04/1"),
      candidate("position", "1"),
      candidate("transcript", "session/answer"),
      candidate("letter", "1"),
      candidate("writing", "garden")
    ]

    noise =
      for n <- 1..20,
          do: candidate("transcript", "session/noise-#{n}", "mechanics of patio repair")

    limits = %{@limits | ranked: %{lines: 8, tokens: 1500}, kind_window: 7}
    result = CommonRecall.select("garden flowers today", noise ++ known, [], MapSet.new(), limits)
    assert MapSet.new(result.ranked, & &1.candidate.citation) == MapSet.new(known, & &1.citation)
    assert result.ranked_tokens <= limits.ranked.tokens
    assert Enum.all?(result.near_misses, &(&1.reason == :below_threshold))
  end

  test "positive 13: canonical ties and duplicate origins survive reordered inputs" do
    lexical = candidate("journal", "2026-01-04/1")
    another = candidate("journal", "2026-01-04/2")
    alias_route = %{lexical | evidence: [%{origin: "cited", path: []}]}

    result = select([another, alias_route, lexical])

    assert result == select([lexical, another, alias_route])
    assert [first, _] = result.ranked
    assert first.candidate.citation == lexical.citation
    assert first.origins == [%{origin: "similarity", path: []}, %{origin: "cited", path: []}]
  end

  test "positive 14: abundant transcript candidates leave a bounded opportunity for a journal" do
    journal = candidate("journal", "2026-01-04/1", "garden flowers")
    transcripts = for n <- 1..20, do: candidate("transcript", "session/turn-#{n}")

    rows = transcripts ++ [journal]
    limits = %{CommonRecall.limits() | ranked: %{lines: 8, tokens: 1500}}

    plain =
      CommonRecall.select("garden flowers today", rows, [], MapSet.new(), %{
        limits
        | kind_window: 0
      })

    shared = CommonRecall.select("garden flowers today", rows, [], MapSet.new(), limits)
    strong = candidate("bookmark", "1")
    weak = candidate("letter", "1", "unrelated")
    equal = candidate("journal", "2026-01-04/2")

    mixed =
      CommonRecall.select(
        "garden flowers today",
        transcripts ++ [strong, weak, equal],
        [],
        MapSet.new(),
        limits
      )

    assert length(mixed.ranked) == 8

    assert Enum.frequencies_by(mixed.ranked, & &1.candidate.kind) == %{
             "bookmark" => 1,
             "journal" => 1,
             "transcript" => 6
           }

    assert [%{candidate: ^weak, reason: :below_threshold}] =
             mixed.near_misses |> Enum.filter(&(&1.candidate == weak))

    assert length(plain.ranked) == 8
    assert length(shared.ranked) == 8
    refute Enum.any?(plain.ranked, &(&1.candidate == journal))
    assert Enum.any?(shared.ranked, &(&1.candidate == journal))

    assert [%{candidate: %{kind: "transcript"}}, %{candidate: ^journal}] =
             select(transcripts ++ [journal]).ranked

    assert [%{candidate: %{kind: "transcript"}}, %{candidate: %{kind: "transcript"}}] =
             select(transcripts).ranked
  end

  test "positive 15: honest lexical-only empty and carried deduplication" do
    carry = candidate("bookmark", "1")
    distant = candidate("journal", "2026-01-04/3", "motor repair notes")

    result =
      CommonRecall.select(
        "garden flowers today",
        [carry, distant],
        [],
        MapSet.new([carry.citation]),
        @limits
      )

    assert result.ranked == []
    assert result.considered == [distant.citation]
    refute result.semantic?
    assert [%{reason: :below_threshold}] = result.near_misses
  end

  test "positive 16: exploration retains draw order without creating considerations or paths" do
    first = candidate("bookmark", "20")
    second = candidate("bookmark", "10")

    result = CommonRecall.select("", [], [first, second], MapSet.new(), @limits)

    cited = %{second | evidence: [%{origin: "cited", path: []}]}

    mixed =
      CommonRecall.select("garden flowers today", [cited], [first, second], MapSet.new(), @limits)

    assert mixed.considered == [second.citation]

    assert [%{origins: [%{origin: "similarity", path: []}, %{origin: "cited", path: []}]}] =
             mixed.ranked

    assert mixed.explored == result.explored
    assert result.considered == []
    assert [%{candidate: ^first, origins: [%{origin: "random", path: []}]}] = result.explored
  end

  test "positive 13: an over-budget line is skipped whole" do
    big = candidate("journal", "2026-01-04/1", String.duplicate("garden flowers today ", 200))
    small = candidate("journal", "2026-01-04/2")

    result = select([big, small])
    assert [%{candidate: ^small}] = result.ranked
    assert [%{candidate: ^big, reason: :budget}] = result.near_misses
    assert result.ranked_tokens <= @limits.ranked.tokens
  end

  test "negative 18 repeated out-of-order terms do not outrank the exact journal answer" do
    noise =
      for n <- 1..30, do: candidate("transcript", "other/#{n}", "flowers today garden garden")

    answer = candidate("journal", "2020-02-01/1")
    assert [%{candidate: ^answer} | _] = select(noise ++ [answer]).ranked
  end

  test "strongest chunk wins before rounds, ties break by chunk then citation and every pair survives" do
    a = candidate("writing", "a")
    b = candidate("writing", "b")
    c = candidate("writing", "c")

    hit = fn row, i, d ->
      %{target: row.citation, chunk: i, distance: d, version: "v", text: "passage #{i}"}
    end

    hits = [hit.(a, 2, 0.1), hit.(b, 1, 0.1), hit.(c, 1, 0.1), hit.(b, 3, 0.2)]
    rows = CommonRecall.with_chunks([c, b, a], hits, 4)
    second = CommonRecall.with_chunks([a, b], [hit.(a, 1, 0.05), hit.(b, 1, 0.1)], 2)

    result =
      CommonRecall.select_many(
        [{"x", rows}, {"y", second}, {"z", rows}],
        [],
        MapSet.new(),
        @limits
      )

    assert [first, next] = result.ranked
    assert first.candidate.citation == b.citation and first.score == 0.9
    assert next.candidate.citation == a.citation and next.paragraph == 2

    assert Enum.map(first.pairs, &{&1.paragraph, &1.chunk}) == [
             {1, 1},
             {1, 3},
             {2, 1},
             {3, 1},
             {3, 3}
           ]

    assert [%{paragraph: 3, candidates: misses}] = result.run.unplaced
    assert Enum.map(misses, & &1.reason) == ["already placed", "room full", "already placed"]
    assert Enum.map(result.run.paragraphs, & &1.placed) == [1, 1, 0]
    assert [placed, _] = result.run.placed
    assert placed.pairs == first.pairs
    assert length(result.run.candidates) == 3
    assert Enum.count(CommonRecall.with_chunks([a, b, c], hits, 2), & &1.semantic) == 2
  end

  test "rounds skip duplicates within the same turn and keep going after a queue runs dry" do
    [a, b, c, d] = rows = for i <- 1..4, do: candidate("letter", i)
    limits = %{@limits | ranked: %{lines: 4, tokens: 150}}

    result =
      CommonRecall.select_many([{"garden", rows}, {"garden", [a, d]}], rows, MapSet.new(), limits)

    assert Enum.map(result.ranked, & &1.candidate) == [a, d, b, c]
    assert Enum.map(result.ranked, & &1.paragraph) == [1, 2, 1, 1]
    assert result.explored == []
    assert result.near_misses == []
  end

  defp candidate(kind, id, excerpt \\ "garden flowers today"),
    do: %Candidate{
      kind: kind,
      citation: "lily:#{kind}/#{id}",
      excerpt: excerpt,
      revision: 1,
      labels: []
    }

  defp select(rows),
    do:
      CommonRecall.select("garden flowers today", rows, [], MapSet.new(), %{
        @limits
        | min_score: 0.65
      })
end

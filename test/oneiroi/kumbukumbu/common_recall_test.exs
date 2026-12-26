defmodule Oneiroi.Kumbukumbu.CommonRecallTest do
  use ExUnit.Case, async: true

  alias Oneiroi.Kumbukumbu.Retrieval.CommonRecall
  alias Oneiroi.Kumbukumbu.Retrieval.CommonRecall.Candidate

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
          do: candidate("transcript", "session/noise-#{n}", "mechanics of patio repair", 0.5)

    limits = %{@limits | ranked: %{lines: 8, tokens: 1500}, kind_window: 7}
    result = CommonRecall.select("garden flowers today", noise ++ known, [], MapSet.new(), limits)
    assert MapSet.new(result.ranked, & &1.candidate.citation) == MapSet.new(known, & &1.citation)
    assert result.ranked_tokens <= limits.ranked.tokens
    assert Enum.all?(result.near_misses, &(&1.reason == :below_threshold))

    # The same records holding the turn's words but no semantic or cited
    # evidence place nothing: no word is matched (kumbukumbu#236).
    words = for c <- noise ++ known, do: %{c | semantic: nil, excerpt: "garden flowers today"}
    unmatched = CommonRecall.select("garden flowers today", words, [], MapSet.new(), limits)
    assert unmatched.ranked == []
    # Nothing scored them, so none is considered either (kumbukumbu#242).
    assert unmatched.near_misses == []
    assert unmatched.considered == []
  end

  test "positive 13: canonical ties and duplicate origins survive reordered inputs" do
    near = candidate("journal", "2026-01-04/1")
    another = candidate("journal", "2026-01-04/2")
    alias_route = %{near | evidence: [%{origin: "cited", path: []}]}

    result = select([another, alias_route, near])

    assert result == select([near, another, alias_route])
    assert [first, _] = result.ranked
    assert first.candidate.citation == near.citation
    assert first.origins == [%{origin: "similarity", path: []}, %{origin: "cited", path: []}]
  end

  test "positive 14: abundant transcript candidates leave a bounded opportunity for a journal" do
    journal = candidate("journal", "2026-01-04/1", "garden flowers", 0.8)
    transcripts = for n <- 1..20, do: candidate("transcript", "session/turn-#{n}")

    rows = transcripts ++ [journal]
    limits = %{CommonRecall.limits() | ranked: %{lines: 8, tokens: 1500}}

    plain =
      CommonRecall.select("garden flowers today", rows, [], MapSet.new(), %{
        limits
        | kind_window: 0
      })

    shared = CommonRecall.select("garden flowers today", rows, [], MapSet.new(), limits)
    strong = candidate("bookmark", "1", "garden flowers today", 0.95)
    weak = candidate("letter", "1", "unrelated", 0.2)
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

    # With no similarities the same rows place nothing in either window:
    # sharing the turn's words is no evidence (kumbukumbu#236).
    bare = for row <- rows, do: %{row | semantic: nil}

    for window <- [0, 7] do
      none =
        CommonRecall.select("garden flowers today", bare, [], MapSet.new(), %{
          limits
          | kind_window: window
        })

      assert none.ranked == []
    end

    assert [%{candidate: %{kind: "transcript"}}, %{candidate: ^journal}] =
             select(transcripts ++ [journal]).ranked

    assert [%{candidate: %{kind: "transcript"}}, %{candidate: %{kind: "transcript"}}] =
             select(transcripts).ranked
  end

  # A carried record never reaches the selection: the statements that
  # read the candidates leave it out (kumbukumbu/retrieval#5), so the
  # selection is given none and ranks what it is given.
  test "positive 15: honest empty without semantic evidence" do
    carry = candidate("bookmark", "1")
    distant = candidate("journal", "2026-01-04/3", "garden flowers today", nil)

    result =
      CommonRecall.select(
        "garden flowers today",
        [distant],
        [],
        MapSet.new([carry.citation]),
        @limits
      )

    assert result.ranked == []
    # A record no evidence scored is no consideration (kumbukumbu#242).
    assert result.considered == []
    refute result.semantic?
    assert result.near_misses == []
  end

  test "positive 16: exploration retains draw order without creating considerations or paths" do
    first = candidate("bookmark", "20")
    second = candidate("bookmark", "10")

    result = CommonRecall.select("", [], [first, second], MapSet.new(), @limits)

    cited = %{second | evidence: [%{origin: "cited", path: []}], semantic: nil}

    mixed =
      CommonRecall.select("garden flowers today", [cited], [first, second], MapSet.new(), @limits)

    assert mixed.considered == [second.citation]
    assert [%{origins: [%{origin: "cited", path: []}]}] = mixed.ranked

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

  test "negative 18 transcript volume holding the turn's words does not outrank the journal answer" do
    noise =
      for n <- 1..30,
          do: candidate("transcript", "other/#{n}", "flowers today garden garden", nil)

    answer = candidate("journal", "2020-02-01/1", "a note", 0.8)
    result = select(noise ++ [answer])
    assert [%{candidate: ^answer}] = result.ranked
    # The noise had no evidence, so it is no near-miss (kumbukumbu#242).
    assert result.near_misses == []
  end

  test "strongest chunk wins before rounds, ties break by chunk then citation and every pair survives" do
    a = candidate("writing", "a", "garden flowers today", nil)
    b = candidate("writing", "b", "garden flowers today", nil)
    c = candidate("writing", "c", "garden flowers today", nil)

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

  # A candidate's relevance is its semantic evidence (a chunk's or a
  # bookmark's similarity), never its words (kumbukumbu#236).
  defp candidate(kind, id, excerpt \\ "garden flowers today", semantic \\ 0.9),
    do: %Candidate{
      kind: kind,
      citation: "lily:#{kind}/#{id}",
      excerpt: excerpt,
      revision: 1,
      labels: [],
      semantic: semantic
    }

  defp select(rows),
    do:
      CommonRecall.select("garden flowers today", rows, [], MapSet.new(), %{
        @limits
        | min_score: 0.65
      })
end

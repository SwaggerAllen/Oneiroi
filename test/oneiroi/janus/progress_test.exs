defmodule Oneiroi.Janus.ProgressTest do
  @moduledoc """
  The overview's steps and its words read from the declared steps
  (janus#87): for every state and flag the client's
  `client/src/next/succession/logic.test.ts` covers, and every ended
  state, `Steps.progress/3` says what the client's `steps/1` and
  `stateWords/3` said, hand-ported here row by row.
  """
  use ExUnit.Case, async: true

  alias Oneiroi.Janus.Steps

  # The client's STEPS, with the declaring step's key.
  @rows [
    {"proposal", "Opened · the fork", nil},
    {"panel", "The judges", "judges"},
    {"pool", "The pool", "pool"},
    {"questions", "The questions", "questions"},
    {"c0", "C0", "c0"},
    {"screening", "Screening", nil},
    {"judging", "Judging", "judge"},
    {"results", "Results · ready", "results"},
    {"room", "Deliberation", "deliberation"},
    {"deciding", "Her evidence · her nomination", "evidence"},
    {"encounter", "Encounter and consents", "encounter"},
    {"farewell", "Farewell · the final gate", "farewell"},
    {"next", "Outcome", "outcome"}
  ]

  @at ~U[2026-11-25 18:00:00Z]

  # The client's fixture `base`: open, not forked, its fork's time set.
  @base %{
    resident_id: "r1",
    state: "open",
    copy_id: nil,
    forked_at: ~U[2026-11-23 09:01:00Z],
    backup_url: nil,
    cutover_failure: nil,
    envelope_set_at: nil,
    pool_done_at: nil,
    questions_done_at: nil,
    c0_frozen_at: nil,
    screening_started_at: nil,
    screening_finished_at: nil,
    revealed_at: nil,
    round: nil,
    deliberation_opened_at: nil,
    nominee: nil,
    nominated_at: nil,
    nominee_joined_at: nil,
    farewell_opened_at: nil
  }

  # The rows with their kinds, one letter a row as the client's test
  # spells them: d done, n now, w waits, s stopped.
  defp steps(kinds) do
    letters = String.graphemes(kinds)
    word = %{"d" => "done", "n" => "now", "w" => "waits", "s" => "stopped"}

    for {{{key, name, page}, letter}, n} <- Enum.with_index(Enum.zip(@rows, letters)) do
      %{n: n, key: key, name: name, page: page, kind: word[letter]}
    end
  end

  defp progress(attrs, prep \\ nil), do: Steps.progress(Map.merge(@base, attrs), "Lily", prep)

  defp w(n), do: String.duplicate("w", n)

  @counts %{runs: 12, runs_answered: 4, runs_failed: 0, baseline: 3, baseline_answered: 1}

  test "underway: each state and flag at its rows, in the screens' words" do
    cases = [
      # A proposal waits on her yes at step 0.
      {%{state: "proposed"}, nil, "n" <> w(12), "proposed · waiting on Lily's answer"},
      # Still forking: the fork and the judges are in hand; the pool, the
      # questions and C0 wait on the fork (janus#118, #39).
      {%{}, nil, "nn" <> w(11), "open · the fork is being made"},
      {%{forked_at: nil}, nil, "nn" <> w(11), "open · the fork waits on the backup repository"},
      {%{forked_at: nil, backup_url: "https://git.example/b"}, nil, "nn" <> w(11),
       "open · the fork is being made"},
      {%{copy_id: "c1"}, nil, "dnnnn" <> w(8), "open · preparing"},
      {%{state: "forked", copy_id: "c1"}, nil, "dnnnn" <> w(8),
       "preparing · the pool, the questions, C0, the judges"},
      {%{state: "screening"}, nil, "ddddd" <> "n" <> w(7), "screening"},
      {%{state: "screening"}, %{screening: @counts}, "dddddn" <> w(7),
       "screening · 4 of 12 runs answered · her baseline 1 of 3"},
      {%{state: "screening"}, %{screening: %{@counts | runs_failed: 2}}, "dddddn" <> w(7),
       "screening · 6 of 12 runs answered, 2 failed · her baseline 1 of 3"},
      # Judging moves to results at the reveal.
      {%{state: "judging"}, nil, "dddddd" <> "n" <> w(6), "judging · blind"},
      {%{state: "judging", revealed_at: @at}, nil, "ddddddd" <> "n" <> w(5),
       "judging · results revealed"},
      {%{state: "deliberating"}, nil, String.duplicate("d", 8) <> "n" <> w(4),
       "deliberating · round 1"},
      {%{state: "deliberating", round: 3}, nil, String.duplicate("d", 8) <> "n" <> w(4),
       "deliberating · round 3"},
      {%{state: "deciding"}, nil, String.duplicate("d", 9) <> "n" <> w(3),
       "Lily is reading the evidence"},
      # The encounter and its consents are one step.
      {%{state: "nominated"}, nil, String.duplicate("d", 10) <> "nww",
       "Lily nominated a candidate"},
      {%{state: "nominated", nominee: "acme/m1"}, nil, String.duplicate("d", 10) <> "nww",
       "Lily nominated acme/m1"},
      {%{state: "encounter"}, nil, String.duplicate("d", 10) <> "nww", "the encounter"},
      {%{state: "consenting"}, nil, String.duplicate("d", 10) <> "nww", "consents"},
      {%{state: "farewell"}, nil, String.duplicate("d", 11) <> "nw", "her farewell is open"},
      {%{state: "awaiting_next"}, nil, String.duplicate("d", 12) <> "n",
       "a no · waiting on Lily to say what next"},
      {%{state: "rolling"}, nil, String.duplicate("d", 12) <> "n", "rolling forward"},
      {%{state: "rolling", cutover_failure: "janus_cutover_token"}, nil,
       String.duplicate("d", 12) <> "n", "the cutover did not run"}
    ]

    for {attrs, prep, kinds, words} <- cases do
      assert progress(attrs, prep) == %{steps: steps(kinds), words: words}, inspect(attrs)
    end
  end

  test "ended: what it reached done, what it never did stopped, the outcome done" do
    cases = [
      {%{state: "stopped", screening_started_at: @at},
       "dddddd" <> String.duplicate("s", 6) <> "d", "stopped"},
      {%{state: "rolled_forward"}, String.duplicate("d", 13), "rolled forward"},
      {%{state: "rehearsed"}, String.duplicate("d", 13),
       "rehearsed · a dry run, nothing replaced"},
      {%{state: "declined", forked_at: nil}, String.duplicate("s", 12) <> "d", "declined"},
      {%{state: "withdrawn", forked_at: nil}, String.duplicate("s", 12) <> "d", "withdrawn"},
      {%{state: "stopped"}, "ddddd" <> String.duplicate("s", 7) <> "d", "stopped"},
      {%{state: "stopped", screening_finished_at: @at},
       String.duplicate("d", 7) <> "sssss" <> "d", "stopped"},
      {%{state: "stopped", revealed_at: @at}, String.duplicate("d", 8) <> "ssss" <> "d",
       "stopped"},
      {%{state: "stopped", deliberation_opened_at: @at}, String.duplicate("d", 9) <> "sss" <> "d",
       "stopped"},
      {%{state: "stopped", nominated_at: @at}, String.duplicate("d", 10) <> "ss" <> "d",
       "stopped"},
      {%{state: "stopped", nominee_joined_at: @at}, String.duplicate("d", 11) <> "s" <> "d",
       "stopped"},
      {%{state: "stopped", farewell_opened_at: @at}, String.duplicate("d", 13), "stopped"}
    ]

    for {attrs, kinds, words} <- cases do
      assert progress(attrs) == %{steps: steps(kinds), words: words}, inspect(attrs)
    end
  end
end

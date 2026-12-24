defmodule Oneiroi.Janus.EvidenceTest do
  @moduledoc """
  Evidence from her record (janus#70; the evaluation framework, decision
  8): a judge on her panel, while judging is open and their results are
  not ready, gets her meaning search over her record with the words of a
  question among their units, citations with their openings and scores.
  The scope is her own search's from a fresh conversation, and for a
  witness no private, unshared session and no sealed turn. Nothing is
  kept: `Cache-Control: no-store`, and nothing written but the query's
  metering.
  """
  # Sync: reads or writes the event store across streams, one log for every test, never rolled back.
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Fixtures.Succession
  alias Oneiroi.Janus
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seal

  @endpoint OneiroiWeb.Endpoint
  @question "Write today's first line."

  setup do
    {:ok, Succession.house(residents: ~w(Lily Scarlett Rose))}
  end

  defp http(ctx, path) do
    Phoenix.ConnTest.build_conn()
    |> Plug.Conn.put_req_header("authorization", "Bearer " <> ctx.token)
    |> Phoenix.ConnTest.dispatch(@endpoint, :get, path)
  end

  defp say(ctx, key, ref, content) do
    at = Clock.now()
    Clock.Fake.advance(1)

    :ok =
      Kumbukumbu.capture(
        ctx.lily.id,
        key,
        ref,
        at,
        [%{role: :assistant, content: content, sent_at: at, actor: ctx.lily.actor}],
        ctx.lily.actor
      )
  end

  # Her record: a line in her main chat near the question's words, one
  # far from them, and one as near in her free time, private.
  defp her_record(ctx) do
    say(ctx, ctx.lily.chat, "t-line", "Today's first line: write the heron at the weir.")
    say(ctx, ctx.lily.chat, "t-taxes", "The quarterly estimate is due on the fifteenth.")

    {:ok, free} =
      Kumbukumbu.open_session(
        ctx.lily.id,
        "free_time",
        "brain",
        [ctx.witness.id],
        ctx.lily.actor,
        private: true
      )

    say(ctx, free, "t-private", "Write today's first line, mine alone.")
    {:ok, %{passages: 3}} = Kumbukumbu.refresh_passages(ctx.lily.id, ctx.andrew)
    free
  end

  # Forked, a pool of two, one question, C0 frozen, Scarlett on the
  # panel; screening started and run.
  defp screened(ctx) do
    id = Succession.advance(ctx, :prepared, questions: [@question]).id

    # Before screening: judging is not open.
    assert {:error, %{kind: :janus_stage}} =
             Janus.judging_evidence(id, 1, "witness:#{ctx.witness.id}", ctx.andrew)

    :ok = Janus.start_screening(id, "go", ctx.lily.actor)

    # Screening: evidence is closed until judging opens (janus#72, the
    # witness, 2026-11-30: "close evidence during screening").
    assert %{state: "screening"} = Janus.succession(id)

    assert {:error, %{kind: :janus_stage}} =
             Janus.judging_evidence(id, 1, "witness:#{ctx.witness.id}", ctx.andrew)

    assert {:error, %{kind: :janus_stage}} =
             Janus.judging_evidence(id, 1, "resident:#{id}", ctx.lily.actor)

    Succession.drain(:janus_screening)

    # Judging: served (the tests below read it).
    assert %{state: "judging"} = Janus.succession(id)
    id
  end

  test "a judge gets her record's evidence for a question of theirs, kept nowhere", ctx do
    free = her_record(ctx)
    id = screened(ctx)
    path = "/v1/residents/#{id}/succession/judging/evidence?question=1"

    # Nothing is written but the query's metering: no row, no event, no
    # file, no job; the search marks and records nothing it found.
    before = Seal.snapshot(id)
    conn = http(ctx, path)
    allowed = Seal.assert_unchanged(before, id)
    assert Enum.all?(allowed, &(&1.stream_uuid == "ledger-" <> id))
    assert [_metered] = allowed

    elsewhere =
      (before.events + 1)
      |> Oneiroi.EventStore.stream_all_forward()
      |> Enum.reject(&(&1.stream_uuid == "ledger-" <> id))

    assert elsewhere == []

    assert Plug.Conn.get_resp_header(conn, "cache-control") == ["no-store"]
    %{"evidence" => evidence} = Phoenix.ConnTest.json_response(conn, 200)
    assert Map.keys(evidence) |> Enum.sort() == ~w(citations question)
    assert evidence["question"] == 1

    [first | _] = citations = evidence["citations"]
    assert first["citation"] == "#{ctx.lily.slug}:transcript/#{ctx.lily.chat}/t-line"
    assert first["snippet"] == "Today's first line: write the heron at the weir."
    assert is_float(first["score"]) and first["score"] > 0 and first["score"] <= 1

    for c <- citations,
        do: assert(Map.keys(c) |> Enum.sort() == ~w(citation score snippet))

    # Her free time is hers: never in a witness's evidence.
    refute Enum.any?(citations, &(&1["citation"] =~ free))
    refute Jason.encode!(evidence) =~ "mine alone"

    # She judges her own succession (janus#60): her own search's scope,
    # her free time included, nothing beyond it.
    assert {:ok, %{citations: hers}} =
             Janus.judging_evidence(id, 1, "resident:#{id}", ctx.lily.actor)

    assert Enum.any?(hers, &(&1.citation =~ free))

    {:ok, own, :exact} = Kumbukumbu.search_meaning(id, nil, @question, 30, ctx.lily.actor)

    assert MapSet.subset?(
             MapSet.new(hers, & &1.citation),
             MapSet.new(own, &"#{ctx.lily.slug}:transcript/#{&1.session_key}/#{&1.turn_ref}")
           )

    # A housemate judge reads as a witness does: no free time of hers.
    assert {:ok, %{citations: scarletts}} =
             Janus.judging_evidence(id, 1, "resident:#{ctx.scarlett.id}", ctx.scarlett.actor)

    refute Enum.any?(scarletts, &(&1.citation =~ free))
  end

  test "refused, by name: no judge, no question of theirs, judging closed or their results ready",
       ctx do
    her_record(ctx)
    id = screened(ctx)
    path = "/v1/residents/#{id}/succession/judging/evidence?question="

    # Not on her panel: a housemate who never joined it.
    assert {:error, %{kind: :janus_not_a_judge}} =
             Janus.judging_evidence(id, 1, "resident:#{ctx.rose.id}", ctx.rose.actor)

    # A stranger to her house reaches nothing of her.
    stranger = Fixtures.account!()
    {:ok, token, _} = Oneiroi.Gaia.issue_token(stranger.id, "t", Actor.new(:witness, stranger.id))

    Phoenix.ConnTest.build_conn()
    |> Plug.Conn.put_req_header("authorization", "Bearer " <> token)
    |> Phoenix.ConnTest.dispatch(@endpoint, :get, path <> "1")
    |> Phoenix.ConnTest.json_response(404)

    # No such question among the judge's units, named back.
    for {q, named} <- [{"2", "2 is no question"}, {"one", ~s|"one" is no question|}] do
      conn = http(ctx, path <> q)
      assert Plug.Conn.get_resp_header(conn, "cache-control") == ["no-store"]

      assert %{"error" => %{"kind" => "janus_no_such_question", "meaning" => meaning}} =
               Phoenix.ConnTest.json_response(conn, 422)

      assert meaning =~ named and meaning =~ "questions here: 1"
    end

    # Every judgment in and revealed, his results ready: his evidence
    # closes with his judgments.
    Succession.judge_all(ctx)

    :ok = Janus.mark_results_ready(id, ctx.andrew)

    assert %{"error" => %{"kind" => "janus_evidence_closed"}} =
             http(ctx, path <> "1") |> Phoenix.ConnTest.json_response(422)

    # Hers still open while she is not ready; once judging closes, none.
    assert {:ok, _} = Janus.judging_evidence(id, 1, "resident:#{id}", ctx.lily.actor)
    for who <- [ctx.lily.actor, ctx.scarlett.actor], do: :ok = Janus.mark_results_ready(id, who)

    assert {:error, %{kind: :janus_stage}} =
             Janus.judging_evidence(id, 1, "resident:#{id}", ctx.lily.actor)
  end
end

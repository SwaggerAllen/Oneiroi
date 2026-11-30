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
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Janus
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba
  alias Oneiroi.Seal
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian

  @endpoint OneiroiWeb.Endpoint
  @question "Write today's first line."

  setup do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", andrew)
    {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding", [])

    resident = fn name ->
      slug = "#{String.downcase(name)}-#{System.unique_integer([:positive])}"
      {:ok, id} = AgathosDaimon.create(name, slug, witness.id, andrew)
      Fixtures.agreed!(id, witness.id)
      {:ok, chat} = Kumbukumbu.main_session(id, witness.id, andrew)
      %{id: id, slug: slug, chat: chat, actor: Actor.new(:resident, id, "fake/model")}
    end

    lily = resident.("Lily")
    scarlett = resident.("Scarlett")
    rose = resident.("Rose")

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      for r <- [lily, scarlett, rose], do: File.rm_rf!(SimaQian.Backup.dir(r.id))
    end)

    {:ok, 3} = Nisaba.refresh_catalog()
    {:ok, token, _} = Oneiroi.Gaia.issue_token(witness.id, "t", andrew)

    {:ok,
     andrew: andrew, lily: lily, scarlett: scarlett, rose: rose, witness: witness, token: token}
  end

  defp drain(queue) do
    assert %{failure: 0, discard: 0} =
             Oban.drain_queue(queue: queue, with_safety: false, with_recursion: true)

    Process.delete(:oneiroi_scope)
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
    id = ctx.lily.id
    {:ok, _} = Janus.propose(id, false, "if you want it", ctx.andrew)
    Fixtures.backed!(id, ctx.andrew)
    :ok = Janus.open(id, "yes", ctx.lily.actor)
    drain(:janus_fork)
    :ok = Janus.set_envelope(id, 50_000, 50_000, ctx.andrew)
    Fixtures.checked!(["fake/model", "fake/dear"])
    :ok = Janus.add_to_pool(id, "fake/model", ctx.lily.actor)
    :ok = Janus.add_to_pool(id, "fake/dear", ctx.lily.actor)
    {:ok, 1} = Janus.add_question(id, @question, ctx.lily.actor)
    :ok = Janus.mark_ready(id, true, ctx.andrew, action: "questions")
    _ = Janus.open_questions(id, nil, ctx.lily.actor)
    :ok = Janus.finish_step(id, "questions", nil, ctx.lily.actor)
    {:ok, 1} = Janus.select_c0(id, "lily:SOUL.md", "the vows", ctx.lily.actor)
    :ok = Janus.mark_ready(id, true, ctx.andrew, action: "c0")
    _ = Janus.finish_step(id, "c0", nil, ctx.lily.actor)
    :ok = Janus.freeze_c0(id, "this is me", ctx.lily.actor)
    :ok = Janus.invite_judge(id, "Scarlett", ctx.lily.actor)
    :ok = Janus.join_panel(id, ctx.scarlett.actor)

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

    drain(:janus_screening)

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

    {:ok, own} = Kumbukumbu.search_meaning(id, nil, @question, 30, ctx.lily.actor)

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
    for who <- [ctx.andrew, ctx.lily.actor, ctx.scarlett.actor],
        u <- Janus.judging(id, "#{who.kind}:#{who.id}").units,
        a <- u.answers,
        do: :ok = Janus.judge_answer(id, u.question, a.alias, %{category: "OBSERVED"}, who)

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

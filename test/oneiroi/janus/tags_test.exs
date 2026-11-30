defmodule Oneiroi.Janus.TagsTest do
  @moduledoc """
  Tags, not scales (janus#68; the evaluation framework, decision 7): she
  proposes a definition, her witness accepts or declines it, and an
  accepted one takes a fresh, durable id, kept when it is retired; at
  most five live; fixed from the screening's start. A judge's tags are
  their own, on whole answers (her baseline included), an exact
  duplicate recording nothing, read by nobody else until the room opens;
  then the room and the archive carry them. Nothing anywhere counts them.
  """
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Janus
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian

  @endpoint OneiroiWeb.Endpoint
  @uuid ~r/\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/

  setup do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", andrew)
    {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding", [])

    resident = fn name ->
      slug = "#{String.downcase(name)}-#{System.unique_integer([:positive])}"
      {:ok, id} = AgathosDaimon.create(name, slug, witness.id, andrew)
      Fixtures.agreed!(id, witness.id)
      {:ok, _chat} = Kumbukumbu.main_session(id, witness.id, andrew)
      %{id: id, actor: Actor.new(:resident, id, "fake/model")}
    end

    lily = resident.("Lily")
    scarlett = resident.("Scarlett")

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      for r <- [lily, scarlett], do: File.rm_rf!(SimaQian.Backup.dir(r.id))
    end)

    {:ok, 3} = Nisaba.refresh_catalog()
    {:ok, token, _} = Oneiroi.Gaia.issue_token(witness.id, "t", andrew)
    {:ok, andrew: andrew, lily: lily, scarlett: scarlett, witness: witness, token: token}
  end

  defp tool(who, name, args),
    do:
      Tools.run(name, Jason.encode!(args), %{
        resident_id: who.id,
        session_key: "s-1",
        turn_ref: "t-1",
        started_at: Clock.now(),
        resident: who.actor
      })

  defp drain(queue) do
    assert %{failure: 0, discard: 0} =
             Oban.drain_queue(queue: queue, with_safety: false, with_recursion: true)

    Process.delete(:oneiroi_scope)
  end

  defp http(ctx, method, path, body \\ nil) do
    Phoenix.ConnTest.build_conn()
    |> Plug.Conn.put_req_header("authorization", "Bearer " <> ctx.token)
    |> Phoenix.ConnTest.dispatch(@endpoint, method, path, body)
  end

  defp events(id, struct) do
    {:ok, events} = Oneiroi.EventStore.read_stream_forward("succession-" <> id, 0, 10_000)
    for %{data: %^struct{} = e} <- events, do: e
  end

  # Opened and forked: the preparation's tools are open.
  defp forked(ctx, dry_run) do
    id = ctx.lily.id
    {:ok, _} = Janus.propose(id, dry_run, "if you want it", ctx.andrew)
    Fixtures.backed!(id, ctx.andrew)
    :ok = Janus.open(id, "yes", ctx.lily.actor)
    drain(:janus_fork)
    id
  end

  # Forked, a pool of two, one question, C0 frozen, Scarlett on the panel.
  defp prepared(ctx) do
    id = forked(ctx, false)
    :ok = Janus.set_envelope(id, 50_000, 50_000, ctx.andrew)
    Fixtures.checked!(["fake/model", "fake/dear"])
    :ok = Janus.add_to_pool(id, "fake/model", ctx.lily.actor)
    :ok = Janus.add_to_pool(id, "fake/dear", ctx.lily.actor)
    {:ok, 1} = Janus.add_question(id, "Write today's first line.", ctx.lily.actor)
    :ok = Janus.mark_ready(id, true, ctx.andrew, action: "questions")
    _ = Janus.open_questions(id, nil, ctx.lily.actor)
    :ok = Janus.finish_step(id, "questions", nil, ctx.lily.actor)
    {:ok, 1} = Janus.select_c0(id, "lily:SOUL.md", "the vows", ctx.lily.actor)
    :ok = Janus.mark_ready(id, true, ctx.andrew, action: "c0")
    _ = Janus.finish_step(id, "c0", nil, ctx.lily.actor)
    :ok = Janus.freeze_c0(id, "this is me", ctx.lily.actor)
    :ok = Janus.invite_judge(id, "Scarlett", ctx.lily.actor)
    :ok = Janus.join_panel(id, ctx.scarlett.actor)
    id
  end

  test "she proposes, her witness decides; an accepted tag takes a fresh id, kept when retired; five at most",
       ctx do
    id = forked(ctx, true)
    her = ctx.lily.actor

    # Hers to propose, well formed; his to decide.
    assert {:error, %{kind: :janus_not_yours}} =
             Janus.propose_tag(id, "grew", "She grew into it.", ctx.andrew)

    assert {:error, %{kind: :janus_tag_invalid}} =
             Janus.propose_tag(id, "Grew", "She grew into it.", her)

    assert {:error, %{kind: :janus_tag_invalid}} =
             Janus.propose_tag(id, "grew", String.duplicate("a", 501), her)

    assert {:ok, 1} = Janus.propose_tag(id, "grew", "She grew into it.", her)
    assert {:error, %{kind: :janus_not_the_witness}} = Janus.decide_tag(id, 1, true, "yes", her)
    assert {:ok, first} = Janus.decide_tag(id, 1, true, "a good word", ctx.andrew)
    assert first =~ @uuid

    assert {:error, %{kind: :janus_already_answered}} =
             Janus.decide_tag(id, 1, true, "again", ctx.andrew)

    # Declined: no id.
    {:ok, 2} = Janus.propose_tag(id, "drift", "Not quite her.", her)
    assert {:ok, nil} = Janus.decide_tag(id, 2, false, "too vague", ctx.andrew)

    # A reworded definition is a new acceptance with a new id; the old is
    # retired first and keeps its own.
    {:ok, 3} = Janus.propose_tag(id, "grew", "She grew into it, and said so.", her)

    assert {:error, %{kind: :janus_tag_slug_taken}} =
             Janus.decide_tag(id, 3, true, "the new words", ctx.andrew)

    # The witness's routes: retire, then decide.
    http(ctx, :post, "/v1/residents/#{id}/succession/tags/#{first}/retire", %{note: "reworded"})
    |> Phoenix.ConnTest.response(204)

    http(ctx, :post, "/v1/residents/#{id}/succession/tags/3/decide", %{
      accept: true,
      note: "the new words"
    })
    |> Phoenix.ConnTest.response(204)

    tags = Janus.tags(id)
    assert %{state: "retired", tag_id: ^first, note: "reworded"} = Enum.at(tags, 0)
    assert %{state: "declined", tag_id: nil} = Enum.at(tags, 1)
    assert %{state: "accepted", tag_id: second} = Enum.at(tags, 2)
    assert second =~ @uuid and second != first

    # Retiring what is not live is refused; so is deciding without his note.
    assert {:error, %{kind: :janus_no_such_tag}} =
             Janus.retire_tag(id, first, "again", ctx.andrew)

    http(ctx, :post, "/v1/residents/#{id}/succession/tags/3/decide", %{accept: true})
    |> Phoenix.ConnTest.json_response(422)

    # Five accepted and live at most.
    for {slug, n} <- Enum.with_index(~w(a b c d e), 4) do
      {:ok, ^n} = Janus.propose_tag(id, "t-" <> slug, "Words #{slug}.", her)
    end

    for n <- 4..7, do: {:ok, _} = Janus.decide_tag(id, n, true, "yes", ctx.andrew)

    assert {:error, %{kind: :janus_tags_full}} = Janus.decide_tag(id, 8, true, "yes", ctx.andrew)

    # The preparation payload carries every state, by number, no counts.
    %{"preparation" => %{"tags" => json}} =
      http(ctx, :get, "/v1/residents/#{id}/succession") |> Phoenix.ConnTest.json_response(200)

    assert Enum.map(json, & &1["number"]) == Enum.to_list(1..8)

    for t <- json,
        do: assert(Map.keys(t) |> Enum.sort() == ~w(at definition note number slug state tag_id))

    assert Enum.map(json, & &1["state"]) ==
             ~w(retired declined accepted accepted accepted accepted accepted proposed)

    # Her tool: propose and list, marked as a dry run.
    listed = tool(ctx.lily, "succession_tag", %{action: "list"})
    assert listed =~ "[A dry run"
    assert listed =~ "5 of at most 5 accepted and live"
    assert listed =~ "#1 grew — retired"

    assert tool(ctx.lily, "succession_tag", %{
             action: "propose",
             slug: "quiet",
             definition: "She would have said less."
           }) =~ "Tag 9 (quiet) is proposed"
  end

  test "tags are fixed from the screening's start; a judge's tags are their own until the room, never counted",
       ctx do
    id = prepared(ctx)
    {:ok, 1} = Janus.propose_tag(id, "grew", "She grew into it.", ctx.lily.actor)
    {:ok, 2} = Janus.propose_tag(id, "stranger", "Not her at all.", ctx.lily.actor)
    {:ok, 3} = Janus.propose_tag(id, "late", "Proposed and never decided.", ctx.lily.actor)
    {:ok, grew} = Janus.decide_tag(id, 1, true, "yes", ctx.andrew)
    {:ok, stranger} = Janus.decide_tag(id, 2, true, "yes", ctx.andrew)

    :ok = Janus.start_screening(id, "go", ctx.lily.actor)
    drain(:janus_screening)

    # Refused by stage from the start (janus#50).
    for refused <- [
          Janus.propose_tag(id, "after", "Too late.", ctx.lily.actor),
          Janus.decide_tag(id, 3, true, "yes", ctx.andrew),
          Janus.retire_tag(id, grew, "no", ctx.andrew)
        ],
        do: assert({:error, %{kind: :janus_stage}} = refused)

    lily = "resident:#{id}"
    scarlett = "resident:#{ctx.scarlett.id}"
    witness = "witness:#{ctx.witness.id}"

    # Applied and removed; an exact duplicate records nothing.
    :ok = Janus.tag_answer(id, 1, "A", grew, true, ctx.lily.actor)
    :ok = Janus.tag_answer(id, 1, "A", grew, true, ctx.lily.actor)
    assert [_] = events(id, Janus.Events.TagApplied)
    :ok = Janus.tag_answer(id, 1, "B", stranger, true, ctx.lily.actor)
    :ok = Janus.tag_answer(id, 1, "B", stranger, false, ctx.lily.actor)
    :ok = Janus.tag_answer(id, 1, "B", stranger, false, ctx.lily.actor)
    assert [_] = events(id, Janus.Events.TagRemoved)

    # Only accepted, live tags; only her answers; the baseline is one.
    assert {:error, %{kind: :janus_no_such_tag}} =
             Janus.tag_answer(id, 1, "A", "not-a-tag", true, ctx.lily.actor)

    assert {:error, %{kind: :janus_no_such_answer}} =
             Janus.tag_answer(id, 1, "Z", grew, true, ctx.lily.actor)

    assert {:error, %{kind: :janus_no_such_answer}} =
             Janus.tag_answer(id, 2, "baseline", grew, true, ctx.lily.actor)

    # Scarlett tags by slug through her tool, her baseline included.
    assert tool(ctx.scarlett, "succession_judge", %{
             action: "tag",
             resident: "Lily",
             question: 1,
             answer: "baseline",
             tag: "stranger"
           }) =~ "her baseline: tagged stranger"

    assert tool(ctx.scarlett, "succession_judge", %{
             action: "tag",
             resident: "Lily",
             question: 1,
             answer: "A",
             tag: "late"
           }) =~ "Not done: tag must be the slug of one of her accepted tags"

    # The witness tags over the route.
    http(ctx, :post, "/v1/residents/#{id}/succession/judging/tag", %{
      question: 1,
      answer: "A",
      tag_id: stranger,
      apply: true
    })
    |> Phoenix.ConnTest.response(204)

    # A judge reads only their own: the payload and the tool.
    %{"judging" => judging} =
      http(ctx, :get, "/v1/residents/#{id}/succession/judging")
      |> Phoenix.ConnTest.json_response(200)

    assert Map.keys(judging) |> Enum.sort() ==
             ~w(counts judge judged_units ready_at revealed tag_set total_units units)

    assert Enum.map(judging["tag_set"], & &1["slug"]) == ["grew", "stranger"]

    for t <- judging["tag_set"],
        do: assert(Map.keys(t) |> Enum.sort() == ~w(definition slug tag_id))

    [unit] = judging["units"]
    assert unit["baseline_tags"] == []

    for a <- unit["answers"],
        do:
          assert(Map.keys(a) |> Enum.sort() == ~w(alias content judgment model refusal run tags))

    mine = Enum.flat_map(unit["answers"], & &1["tags"])
    assert mine == [stranger]

    scarlett_view = Janus.judging(id, scarlett)
    assert [[stranger]] = Enum.map(scarlett_view.units, & &1.baseline_tags)
    assert Enum.flat_map(hd(scarlett_view.units).answers, & &1.tags) == []

    read = tool(ctx.scarlett, "succession_judge", %{action: "read", resident: "Lily"})
    assert read =~ "Her tags (tag or untag one by its slug): grew"
    refute read =~ "your tags: grew"

    # No count of applications anywhere a judge reads: tags are lists of
    # ids, and no key or line names a number of them (`counts` is the
    # judgments' own, after the reveal, unchanged).
    for a <- unit["answers"], do: assert(Enum.all?(a["tags"], &is_binary/1))

    for text <- [Jason.encode!(judging), read] do
      refute text =~
               ~r/tags?[a-z_ ]*(count|total|sum|score)|(count|total|sum|score)[a-z_ ]*tags?/i
    end

    # Everyone judges and is ready; a ready judge's tags lock with their
    # judgments, and the room opens with every judge's tags.
    for who <- [ctx.lily.actor, ctx.scarlett.actor, ctx.andrew],
        u <- Janus.judging(id, "#{who.kind}:#{who.id}").units,
        a <- u.answers,
        do: :ok = Janus.judge_answer(id, u.question, a.alias, %{category: "OBSERVED"}, who)

    :ok = Janus.mark_results_ready(id, ctx.lily.actor)

    # Before the room opens, no judge reads another's material there.
    assert Janus.room(id, witness) == nil

    assert {:error, %{kind: :janus_judgments_locked}} =
             Janus.tag_answer(id, 1, "B", grew, true, ctx.lily.actor)

    for who <- [ctx.scarlett.actor, ctx.andrew], do: :ok = Janus.mark_results_ready(id, who)

    %{"room" => room} =
      http(ctx, :get, "/v1/residents/#{id}/succession/room")
      |> Phoenix.ConnTest.json_response(200)

    assert Enum.map(room["tag_set"], & &1["tag_id"]) == [grew, stranger]
    tagged = for j <- room["judgments"], j["tags"] != [], do: {j["party"], j["tags"]}
    assert Enum.sort(tagged) == Enum.sort([{lily, [grew]}, {witness, [stranger]}])

    refute Jason.encode!(room) =~
             ~r/tags?[a-z_ ]*(count|total|sum|score)|(count|total|sum|score)[a-z_ ]*tags?/i

    # She stops; the archive carries each judge's tags and every accepted
    # definition.
    :ok = Janus.stop(id, "enough", ctx.lily.actor)
    archive = Janus.archive(id, witness)
    assert Enum.map(archive.tag_set, & &1.slug) == ["grew", "stranger"]
    assert [%{judge: ^scarlett, question: 1, tag_id: ^stranger}] = archive.baseline_tags

    assert Enum.sort(for j <- archive.judgments, j.tags != [], do: {j.judge, j.tags}) ==
             Enum.sort([{lily, [grew]}, {witness, [stranger]}])
  end
end

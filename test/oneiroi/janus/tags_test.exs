defmodule Oneiroi.Janus.TagsTest do
  @moduledoc """
  Tags, not scales (janus#68; the evaluation framework, decision 7): she
  sets a definition, live at once with no one's sign-off (janus#97), and
  it takes a fresh, durable id, kept when it is retired; at
  most five live; fixed from the screening's start. A judge's tags are
  their own, on whole answers (her baseline included), an exact
  duplicate recording nothing, read by nobody else until the room opens;
  then the room and the archive carry them. Nothing anywhere counts them.
  """
  # Sync: reads or writes the event store across streams, one log for every test, never rolled back.
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures.Succession
  alias Oneiroi.Janus

  @endpoint OneiroiWeb.Endpoint
  @uuid ~r/\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/

  # The house, or the stage a test's `at:` tag names with its `opts:`,
  # so a stage comes from the fixture's cache whole rather than walked
  # on here (`Oneiroi.Fixtures.Succession.Cache`).
  setup tags do
    {:ok, Succession.at(Map.get(tags, :at, :house), Map.get(tags, :opts, []))}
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

  defp http(ctx, method, path, body \\ nil) do
    Phoenix.ConnTest.build_conn()
    |> Plug.Conn.put_req_header("authorization", "Bearer " <> ctx.token)
    |> Phoenix.ConnTest.dispatch(@endpoint, method, path, body)
  end

  defp events(id, struct) do
    {:ok, events} = Oneiroi.EventStore.read_stream_forward("succession-" <> id, 0, 10_000)
    for %{data: %^struct{} = e} <- events, do: e
  end

  @tag at: :forked, opts: [dry_run: true]
  test "she sets her tags with no one's sign-off: live at once under a fresh id, kept when retired; five at most (janus#97)",
       ctx do
    id = ctx.id
    her = ctx.lily.actor

    # Hers to set, well formed; nobody else's.
    assert {:error, %{kind: :janus_not_yours}} =
             Janus.set_tag(id, "grew", "She grew into it.", ctx.andrew)

    assert {:error, %{kind: :janus_tag_invalid}} =
             Janus.set_tag(id, "Grew", "She grew into it.", her)

    assert {:error, %{kind: :janus_tag_invalid}} =
             Janus.set_tag(id, "grew", String.duplicate("a", 501), her)

    assert {:ok, first} = Janus.set_tag(id, "grew", "She grew into it.", her)
    assert first =~ @uuid
    assert [%{state: "accepted", tag_id: ^first, number: 1}] = Janus.tags(id)
    assert events(id, Janus.Events.TagAccepted) == []

    # A reworded definition is a new tag with a new id; the old is
    # retired first, by her, and keeps its own.
    assert {:error, %{kind: :janus_tag_slug_taken}} =
             Janus.set_tag(id, "grew", "She grew into it, and said so.", her)

    assert {:error, %{kind: :janus_not_yours}} =
             Janus.retire_tag(id, first, "reworded", ctx.andrew)

    :ok = Janus.retire_tag(id, first, "reworded", her)
    assert {:ok, second} = Janus.set_tag(id, "grew", "She grew into it, and said so.", her)
    assert second =~ @uuid and second != first

    assert {:error, %{kind: :janus_no_such_tag}} = Janus.retire_tag(id, first, "again", her)

    # The witness's decide and retire routes are gone.
    http(ctx, :post, "/v1/residents/#{id}/succession/tags/2/decide", %{accept: true, note: "x"})
    |> Phoenix.ConnTest.response(404)

    # Five live at most.
    for slug <- ~w(a b c d), do: {:ok, _} = Janus.set_tag(id, "t-" <> slug, "Words #{slug}.", her)
    assert {:error, %{kind: :janus_tags_full}} = Janus.set_tag(id, "t-e", "Words e.", her)

    # The preparation payload carries every state, by number, no counts.
    %{"preparation" => %{"tags" => json}} =
      http(ctx, :get, "/v1/residents/#{id}/succession") |> Phoenix.ConnTest.json_response(200)

    assert Enum.map(json, & &1["number"]) == Enum.to_list(1..6)

    for t <- json,
        do: assert(Map.keys(t) |> Enum.sort() == ~w(at definition note number slug state tag_id))

    assert Enum.map(json, & &1["state"]) ==
             ~w(retired accepted accepted accepted accepted accepted)

    # Her tool: set, retire and list, marked as a dry run.
    listed = tool(ctx.lily, "succession_tag", %{operation: "list"})
    assert listed =~ "[A dry run"
    assert listed =~ "5 of at most #{Janus.max_tags()} live"
    assert listed =~ "#1 grew — retired"

    assert tool(ctx.lily, "succession_tag", %{operation: "retire", tag: "t-a", note: "too broad"}) =~
             "Tag t-a is retired"

    assert tool(ctx.lily, "succession_tag", %{
             operation: "set",
             slug: "quiet",
             definition: "She would have said less."
           }) =~ "Tag quiet is set and live"

    assert tool(ctx.lily, "succession_tag", %{operation: "retire", tag: "nope", note: "x"}) =~
             "Not done: tag must be the slug"
  end

  test "a stream with tag proposals from before still replays: an old acceptance is live, an old wait never is (janus#97)" do
    alias Oneiroi.Janus.Commands
    alias Oneiroi.Janus.Events
    alias Oneiroi.Janus.Preparation

    her = Oneiroi.Actor.new(:resident, "r1", "fake/model")
    andrew = Oneiroi.Actor.new(:witness, "w1")
    at = ~U[2026-11-29 12:00:00Z]
    stamp = [id: "r1", episode: 1, at: at]

    cur =
      [
        struct(
          Events.TagProposed,
          stamp ++ [actor: her, number: 1, slug: "grew", definition: "Grew."]
        ),
        struct(
          Events.TagAccepted,
          stamp ++
            [
              actor: andrew,
              number: 1,
              tag_id: "t-1",
              slug: "grew",
              definition: "Grew.",
              note: "yes"
            ]
        ),
        struct(
          Events.TagProposed,
          stamp ++ [actor: her, number: 2, slug: "late", definition: "Late."]
        )
      ]
      |> Enum.reduce(
        Map.merge(Preparation.fresh(), %{state: :forked, episode: 1}),
        &Preparation.apply(&2, &1)
      )

    assert %{"t-1" => %{slug: "grew"}} = Preparation.live_tags(cur)

    set = %Commands.SetTag{
      actor: her,
      at: at,
      id: "r1",
      slug: "grew",
      definition: "Again.",
      tag_id: "t-2"
    }

    assert {:error, %{kind: :janus_tag_slug_taken}} = Preparation.execute(cur, set)

    assert [%Events.TagSet{number: 3, slug: "late", tag_id: "t-3"}] =
             List.wrap(Preparation.execute(cur, %{set | slug: "late", tag_id: "t-3"}))
  end

  @tag at: :pooled
  test "tags are their own step: her set's close, her picks not yet done, wakes her for them, and a tag after it reopens nothing (janus#96, #101)",
       ctx do
    id = ctx.id
    her = ctx.lily.actor
    {:ok, 1} = Janus.add_question(id, "Write today's first line.", her)
    :ok = Janus.mark_ready(id, true, ctx.andrew, action: "questions")
    _ = Janus.open_questions(id, nil, her)
    :ok = Janus.finish_step(id, "questions", nil, her)

    assert [%{"note" => note}] = wakes(id, "tags")
    assert note =~ "Step: your tags."
    assert note =~ "never needs the set reopened"
    assert Janus.Successions.still?(id, "tags")

    {:ok, o} = Janus.workspace(id, her)
    assert %{step: "tags", open: true, live: 0} = Enum.find(o.steps, &(&1.step == "tags"))
    %{version: version} = Enum.find(o.steps, &(&1.step == "questions"))

    # The set stays closed and its marks stand: no reopen, no lapse.
    assert {:ok, _tag} = Janus.set_tag(id, "grew", "She grew into it.", her)
    assert events(id, Janus.Events.QuestionsReopened) == []
    assert events(id, Janus.Events.MarksLapsed) == []
    {:ok, o} = Janus.workspace(id, her)
    assert %{version: ^version, open: false} = Enum.find(o.steps, &(&1.step == "questions"))
    assert %{live: 1} = Enum.find(o.steps, &(&1.step == "tags"))
  end

  # The dry run of 2026-12-01 (the witness: "I don't think the tags or C0
  # got their wake for the original resident"): her picks done first, then
  # her panel and her questions, the set waiting on her judges' marks. The
  # tags are open from the fork, so they are hers to set while it waits.
  @tag at: :pooled, opts: [finish_pool: true]
  test "in a real run's order her picks done wake her once for her tags, while her set is still with her judges (janus#101)",
       ctx do
    id = ctx.id
    her = ctx.lily.actor

    assert tool(ctx.lily, "succession_panel", %{operation: "invite", name: "Scarlett"}) =~
             "invited"

    assert tool(ctx.scarlett, "succession_panel", %{operation: "join", resident: "Lily"}) =~
             "joined"

    {:ok, 1} = Janus.add_question(id, "Write today's first line.", her)
    :ok = Janus.open_questions(id, nil, her)

    # Her set is with her judges, nobody ready: her tags are open, and she is told.
    assert [%{"note" => note}] = wakes(id, "tags")
    assert note =~ "Step: your tags."
    assert note =~ "whatever your question set's state"
    refute note =~ "Your question set is closed"
    assert Janus.Successions.still?(id, "tags")

    # Her judges ready and her set closed: the tags' wake is not sent again.
    :ok = Janus.mark_ready(id, true, ctx.andrew, action: "questions")
    :ok = Janus.mark_ready(id, true, ctx.scarlett.actor, action: "questions")
    :ok = Janus.finish_step(id, "questions", nil, her)
    assert [_once] = wakes(id, "tags")
  end

  defp wakes(id, for) do
    import Ecto.Query, only: [from: 2]

    Oneiroi.Scope.platform(fn ->
      Oneiroi.Repo.all(
        from(j in Oban.Job,
          where:
            j.worker == "Oneiroi.Janus.WakeWorker" and
              fragment("? @> ?", j.args, ^%{"for" => for, "of" => id}),
          select: j.args
        )
      )
    end)
  end

  @tag at: :prepared
  test "tags are fixed from the screening's start; a judge's tags are their own until the room, never counted",
       ctx do
    # Forked, a pool of two, one question, C0 frozen, Scarlett on the panel.
    id = ctx.id
    {:ok, grew} = Janus.set_tag(id, "grew", "She grew into it.", ctx.lily.actor)
    {:ok, stranger} = Janus.set_tag(id, "stranger", "Not her at all.", ctx.lily.actor)

    :ok = Janus.start_screening(id, "go", ctx.lily.actor)
    Succession.drain(:janus_screening)

    # Refused by stage from the start (janus#50).
    for refused <- [
          Janus.set_tag(id, "after", "Too late.", ctx.lily.actor),
          Janus.retire_tag(id, grew, "no", ctx.lily.actor)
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
             operation: "tag",
             resident: "Lily",
             question: 1,
             answer: "baseline",
             tag: "stranger"
           }) =~ "her baseline: tagged stranger"

    assert tool(ctx.scarlett, "succession_judge", %{
             operation: "tag",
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

    read = tool(ctx.scarlett, "succession_judge", %{operation: "read", resident: "Lily"})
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

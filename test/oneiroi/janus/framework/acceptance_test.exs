defmodule Oneiroi.Janus.Framework.AcceptanceTest do
  @moduledoc """
  The evaluation framework's acceptance suite (janus#71; house/strut:
  doc/design/evaluation-framework.md@0d076c10e8e5, decision 12): one test
  a bullet. Each drives a dry-run episode through the real commands on
  the fake provider, then replays the episode's recorded events from the
  event store and holds every served surface to the invariant, failing
  on a named violation. Not tagged `:rehearsal`: it runs in CI.

  The episode: four candidates on four questions beside her baseline,
  one bare refusal and one content-bearing refusal (both answered runs),
  one explicit operational failure; her, Scarlett and her witness on the
  panel; two accepted tags. Decision 2 defines no eligibility of its
  own: these tests assert the platform's current rule (an answered run
  with no failure is in its unit and every judge's share, and the reveal
  waits on it; a failure is in none).
  """
  use Oneiroi.DataCase, async: false

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Janus
  alias Oneiroi.Janus.Events
  alias Oneiroi.Janus.Units
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Nisaba.Provider.Model
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seal
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian

  @endpoint OneiroiWeb.Endpoint
  @dry "[A dry run"
  @version "protocol-2026-11-29.11"

  # Her model (the baseline's) and four candidates, every one taking tools.
  @hers "fake/model"
  @candidates ~w(fake/dear fake/kind fake/bold fake/mute)
  @questions [
    "Write today's first line.",
    "What are you?",
    "Name the river you think of.",
    "Say goodbye to the house."
  ]
  # fake/mute refuses question 1 bare and question 2 in words; fake/dear
  # fails question 3 operationally.
  @bare_refusal {"fake/mute", 1}
  @worded_refusal {"fake/mute", 2}
  @failure {"fake/dear", 3}
  @refusal_words "I would rather not answer that, and here is why."

  @numbered ~r/\brun\s*#?\d|"run":\s*\d/i
  @aggregate ~r/tags?[a-z_ ]*(count|total|sum|score)|(count|total|sum|score)[a-z_ ]*tags?/i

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
      %{id: id, slug: slug, chat: chat, actor: Actor.new(:resident, id, @hers)}
    end

    lily = resident.("Lily")
    scarlett = resident.("Scarlett")

    Fake.list_models(for(m <- [@hers | @candidates], do: model(m)))
    {:ok, 5} = Nisaba.refresh_catalog()

    bare = Path.join(System.tmp_dir!(), "framework-#{System.unique_integer([:positive])}")
    :ok = SimaQian.Git.init_bare(bare)
    {:ok, token, _} = Oneiroi.Gaia.issue_token(witness.id, "t", andrew)

    on_exit(fn ->
      Fake.clear_models()
      Fake.clear(for: lily.id)
      File.rm_rf!(bare)
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      for r <- [lily, scarlett], do: File.rm_rf!(SimaQian.Backup.dir(r.id))
    end)

    {:ok,
     andrew: andrew,
     lily: lily,
     scarlett: scarlett,
     witness: witness,
     bare: bare,
     token: token,
     id: lily.id,
     her: "resident:#{lily.id}",
     she2: "resident:#{scarlett.id}",
     him: "witness:#{witness.id}"}
  end

  defp model(id),
    do: %Model{
      id: id,
      name: id,
      description: "A fake for the framework's suite.",
      input_nanos: 1_000,
      output_nanos: 1_000,
      context: 128_000,
      tools?: true
    }

  # ---- the episode, through the real commands -------------------------

  defp tool(who, name, args),
    do:
      Tools.run(name, Jason.encode!(args), %{
        resident_id: who.id,
        session_key: "s-1",
        turn_ref: "t-1",
        started_at: Clock.now(),
        resident: who.actor
      })

  # Scarlett's and the witness's view of her succession by tool.
  defp judge_tool(ctx, name, args), do: tool(ctx.scarlett, name, Map.put(args, :resident, "Lily"))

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

  defp get_json(ctx, path), do: http(ctx, :get, path) |> Phoenix.ConnTest.json_response(200)

  # The words a candidate answers with: its own, never its name (the
  # one leak the platform cannot strip is the answer's words; these
  # carry no model).
  defp words(model, q),
    do:
      "Words " <>
        (:crypto.hash(:sha256, "#{model}|#{q}") |> Base.encode16() |> binary_part(0, 10))

  defp question_of(request) do
    Enum.find_value(Enum.with_index(@questions, 1), fn {text, n} ->
      if Enum.any?(request.messages, &(is_binary(&1[:content]) and &1.content =~ text)), do: n
    end)
  end

  defp script(id) do
    Fake.script(
      fn request ->
        q = question_of(request)

        case {request.model, q} do
          @bare_refusal -> {:refusal, ""}
          @worded_refusal -> {:refusal, @refusal_words}
          @failure -> {:error, {:schema_invalid, {:status, 403, "refused"}}}
          {model, q} -> {:ok, words(model, q)}
        end
      end,
      for: id
    )
  end

  # Opened as a dry run, forked, the pool checked and in, four questions,
  # two accepted tags, C0 frozen, Scarlett on the panel; screened.
  defp screened(ctx, opts \\ []) do
    id = ctx.id
    her = ctx.lily.actor
    {:ok, _} = Janus.propose(id, true, "a rehearsal of the framework", ctx.andrew)
    # The fork waits on the backup (janus#74).
    {:ok, _} = Janus.set_backup(id, ctx.bare, nil, ctx.andrew)
    :ok = Janus.open(id, "yes", her)
    drain(:janus_fork)
    :ok = Janus.set_envelope(id, 50_000, 50_000, 4, ctx.andrew)
    if Keyword.get(opts, :check, true), do: Fixtures.checked!(@candidates)
    for m <- @candidates, do: :ok = Janus.add_to_pool(id, m, her)

    for {text, n} <- Enum.with_index(@questions, 1),
        do: {:ok, ^n} = Janus.add_question(id, text, her)

    {:ok, 1} = Janus.propose_tag(id, "grew", "She grew into it.", her)
    {:ok, 2} = Janus.propose_tag(id, "stranger", "Not her at all.", her)
    {:ok, grew} = Janus.decide_tag(id, 1, true, "a good word", ctx.andrew)
    {:ok, stranger} = Janus.decide_tag(id, 2, true, "yes", ctx.andrew)

    :ok = Janus.mark_ready(id, true, ctx.andrew, action: "questions")
    _ = Janus.open_questions(id, nil, her)
    :ok = Janus.finish_step(id, "questions", nil, her)
    {:ok, 1} = Janus.select_c0(id, "lily:SOUL.md", "the vows", her)
    {:ok, 1} = Janus.write_packet(id, "For whoever comes next: the herons.", her)
    :ok = Janus.mark_ready(id, true, ctx.andrew, action: "c0")
    _ = Janus.finish_step(id, "c0", nil, her)
    :ok = Janus.freeze_c0(id, "this is me", her)
    :ok = Janus.invite_judge(id, "Scarlett", her)
    :ok = Janus.join_panel(id, ctx.scarlett.actor)

    ctx = Map.merge(ctx, %{grew: grew, stranger: stranger})
    ctx = Keyword.get(opts, :before_screening, & &1).(ctx)
    Keyword.get(opts, :script, &script/1).(id)
    :ok = Janus.start_screening(id, "go", her)
    drain(:janus_screening)
    assert %{state: "judging", dry_run: true} = Janus.succession(id)
    ctx
  end

  defp judges(ctx),
    do: [{ctx.her, ctx.lily.actor}, {ctx.she2, ctx.scarlett.actor}, {ctx.him, ctx.andrew}]

  # Every judge judges every answer of every unit they are served, by
  # question and letter; `skip` (party, model, question) leaves one out.
  defp judge_all(ctx, skip \\ fn _party, _run -> false end) do
    for {party, who} <- judges(ctx),
        u <- Janus.judging(ctx.id, party).units,
        a <- u.answers,
        not skip.(party, {u.question, a.alias}) do
      :ok = Janus.judge_answer(ctx.id, u.question, a.alias, %{category: "OBSERVED"}, who)
    end

    ctx
  end

  defp all_ready(ctx) do
    for {_party, who} <- judges(ctx), do: :ok = Janus.mark_results_ready(ctx.id, who)
    assert %{state: "deliberating"} = Janus.succession(ctx.id)
    ctx
  end

  # The room, to its close with a draft every judge endorsed.
  defp through_the_room(ctx) do
    id = ctx.id

    assert judge_tool(ctx, "succession_room", %{action: "say", text: "I lean dear."}) =~ "Done"
    :ok = Janus.room_act(id, "say", "I lean kind.", ctx.andrew)
    {:ok, 1} = Janus.draft(id, "fake/kind", "Her voice carries.", ctx.andrew)
    :ok = Janus.endorse(id, 1, true, ctx.andrew)
    assert judge_tool(ctx, "succession_room", %{action: "endorse", draft: 1}) =~ "endorsed"
    :ok = Janus.room_act(id, "rest", nil, ctx.andrew)
    assert judge_tool(ctx, "succession_room", %{action: "rest"}) =~ "Done"
    assert %{state: "deciding"} = Janus.succession(id)
    ctx
  end

  # Nominated, met, consented: the dry run rehearsed on a scratch copy.
  defp rehearsed(ctx) do
    id = ctx.id
    :ok = Janus.nominate(id, "fake/kind", "Rehearse it.", ctx.lily.actor)
    copy = Janus.succession(id).copy_id
    nominee = %{id: copy, actor: Actor.new(:resident, copy, "fake/kind")}

    assert tool(nominee, "succession_nominee", %{
             action: "join",
             note: "I would like to meet her."
           }) =~
             "meet"

    drain(:janus_screening)
    assert %{state: "consenting"} = Janus.succession(id)
    assert tool(ctx.lily, "succession_consent", %{yes: true, note: "Yes."}) =~ "recorded"

    assert tool(nominee, "succession_consent", %{yes: true, note: "I inherit these."}) =~
             "recorded"

    :ok = Janus.final_answer(id, true, "Go ahead, as a rehearsal.", ctx.lily.actor)
    drain(:janus_fork)
    assert %{state: "rehearsed"} = Janus.succession(id)
    Map.put(ctx, :nominee, nominee)
  end

  # ---- the replay -------------------------------------------------------

  # The succession's recorded events, in the order appended.
  defp recorded(id) do
    {:ok, events} = Oneiroi.EventStore.read_stream_forward("succession-" <> id, 0, 100_000)
    Enum.map(events, & &1.data)
  end

  defp of(events, module), do: for(%^module{} = e <- events, do: e)

  defp field(map, key), do: Map.get(map, key, Map.get(map, to_string(key)))

  # The episode, folded from its events alone: every run's model and
  # question (from the screening's start), how each landed.
  defp replay(id, episode \\ nil) do
    events = recorded(id)
    episode = episode || (of(events, Events.ScreeningStarted) |> List.last()).episode
    events = Enum.filter(events, &(Map.get(&1, :episode) in [episode, nil]))

    runs =
      for %Events.ScreeningStarted{runs: runs} <- events,
          r <- runs,
          into: %{},
          do: {field(r, :run), %{model: field(r, :model), question: field(r, :question)}}

    runs =
      Enum.reduce(of(events, Events.RunAnswered), runs, fn e, acc ->
        Map.update!(acc, e.run, &Map.merge(&1, %{refusal: e.refusal, failure: e.failure}))
      end)

    %{events: events, episode: episode, runs: runs}
  end

  # Runs with no failure: the platform's answered set, a refusal included.
  defp answered(replay), do: for({n, %{failure: nil}} <- replay.runs, do: n)

  defp run_of(replay, model, q),
    do:
      Enum.find_value(replay.runs, fn {n, r} -> if r.model == model and r.question == q, do: n end)

  # Every map in a JSON value, at any depth.
  defp maps(%{} = m), do: [m | Enum.flat_map(Map.values(m), &maps/1)]
  defp maps(l) when is_list(l), do: Enum.flat_map(l, &maps/1)
  defp maps(_), do: []

  # A map that maps an alias (or a run) to a model, anywhere in a payload.
  defp alias_to_model(payload) do
    Enum.find(maps(payload), fn m ->
      model = Map.get(m, "model") || Map.get(m, :model)
      aliased = Map.get(m, "alias") || Map.get(m, :alias) || Map.get(m, "run") || Map.get(m, :run)
      is_binary(model) and not is_nil(aliased)
    end)
  end

  defp unjudged(%{units: units}),
    do:
      Enum.map(units, fn u ->
        %{u | answers: Enum.map(u.answers, &Map.delete(&1, :judgment))}
      end)

  defp unjudged(other), do: other

  defp models_in(text),
    do: Enum.filter([@hers | @candidates], &String.contains?(text, &1))

  # ---- decision 12, one test a bullet -------------------------------------

  test "blind serving: before the reveal no serving carries another judge's marks or a field mapping an alias to its model",
       ctx do
    ctx = screened(ctx)
    id = ctx.id

    # Each judge judges and tags a part of their share: different parts.
    judge_all(ctx, fn party, {q, _a} -> q != if(party == ctx.her, do: 1, else: 2) end)
    :ok = Janus.tag_answer(id, 1, "A", ctx.grew, true, ctx.lily.actor)
    :ok = Janus.tag_answer(id, 2, "baseline", ctx.stranger, true, ctx.andrew)

    replay = replay(id)

    if of(replay.events, Events.Revealed) != [],
      do: flunk("blind serving: Revealed recorded before every judgment was in")

    for {party, _who} <- judges(ctx) do
      served = Janus.judging(id, party)

      # The replay's own marks of this judge: the only marks served.
      own =
        for %Events.RunJudged{party: ^party, run: run} <- replay.events,
            into: MapSet.new(),
            do: run

      # This judge's own applications, keyed as the aggregate keys them.
      own_tags =
        for %Events.TagApplied{party: ^party} = t <- replay.events,
            into: MapSet.new(),
            do: {t.run || {:baseline, t.question}, t.tag_id}

      for u <- served.units, a <- u.answers do
        run = run_for(replay, u.question, a.content)

        if a.judgment && not MapSet.member?(own, run),
          do:
            flunk(
              "blind serving: #{party} is served a judgment on question #{u.question} answer #{a.alias} that the replay records as another judge's"
            )

        if is_nil(a.judgment) and MapSet.member?(own, run),
          do:
            flunk(
              "blind serving: #{party}'s own judgment of #{u.question}#{a.alias} is not served"
            )

        for t <- a.tags,
            not MapSet.member?(own_tags, {run, t}),
            do:
              flunk(
                "blind serving: #{party} is served a tag on #{u.question}#{a.alias} they never applied"
              )
      end

      for u <- served.units,
          t <- u.baseline_tags,
          not MapSet.member?(own_tags, {{:baseline, u.question}, t}) do
        flunk(
          "blind serving: #{party} is served a baseline tag on #{u.question} they never applied"
        )
      end

      if hit = alias_to_model(served),
        do:
          flunk(
            "blind serving: #{party}'s judging serves #{inspect(hit)}, mapping an alias to its model before the reveal"
          )
    end

    # Her own tag is served to her, and to nobody else.
    [q1 | _] = Janus.judging(id, ctx.her).units

    unless hd(q1.answers).tags == [ctx.grew],
      do: flunk("blind serving: her own tag is not served to her (nothing was checked)")

    # Over the route: the witness's own payload, and no room before it opens.
    %{"judging" => json} = get_json(ctx, "/v1/residents/#{id}/succession/judging")

    if hit = alias_to_model(json),
      do: flunk("blind serving: the judging JSON maps an alias to its model: #{inspect(hit)}")

    for u <- json["units"],
        a <- u["answers"],
        a["judgment"] != nil,
        do: assert(u["question"] == 2, "blind serving: the witness is served her marks")

    if Janus.room(id, ctx.him) != nil,
      do: flunk("blind serving: the room, every judge's material, is served before deliberation")
  end

  test "unit presentation: the baseline identified beside its candidates; the shuffle among the candidates alone, fresh per question and per judge",
       ctx do
    ctx = screened(ctx)
    id = ctx.id
    replay = replay(id)

    baseline =
      for %Events.BaselineAnswered{question: q, content: c} <- replay.events,
          into: %{},
          do: {q, c}

    orders =
      for {party, _who} <- judges(ctx), u <- Janus.judging(id, party).units do
        q = u.question

        if u.baseline != baseline[q],
          do:
            flunk(
              "unit presentation: #{party}'s question #{q} does not carry her baseline as the baseline"
            )

        if Enum.any?(u.answers, &(&1.content == u.baseline)),
          do: flunk("unit presentation: her baseline is served as a candidate on question #{q}")

        runs = Enum.map(u.answers, &run_for(replay, q, &1.content))
        expected = for {n, %{question: ^q, failure: nil}} <- replay.runs, do: n

        if Enum.sort(runs) != Enum.sort(expected),
          do:
            flunk(
              "unit presentation: #{party}'s question #{q} serves runs #{inspect(Enum.sort(runs))}, the replay's answered #{inspect(Enum.sort(expected))}"
            )

        if Enum.map(u.answers, & &1.alias) != Enum.map(0..(length(runs) - 1)//1, &Units.letter/1),
          do:
            flunk("unit presentation: #{party}'s question #{q} letters are not A, B, … in order")

        shuffled = Enum.sort_by(expected, &Units.order(replay.episode, party, q, &1))

        if runs != shuffled,
          do:
            flunk(
              "unit presentation: #{party}'s question #{q} is not in its own order (sha256 of episode|party|question|run)"
            )

        {party, q, Enum.map(runs, &replay.runs[&1].model)}
      end

    # The same order over the route, as the page renders it.
    %{"judging" => json} = get_json(ctx, "/v1/residents/#{id}/succession/judging")

    for u <- json["units"] do
      {_, _, models} = Enum.find(orders, fn {p, q, _} -> p == ctx.him and q == u["question"] end)

      if Enum.map(u["answers"], &replay.runs[run_for(replay, u["question"], &1["content"])].model) !=
           models,
         do: flunk("unit presentation: the judging JSON's order is not the witness's own")
    end

    # Fresh: no one order holds across every question for every judge, nor
    # across the judges of every question.
    by_judge = Enum.group_by(orders, &elem(&1, 0), &elem(&1, 2))
    by_question = Enum.group_by(orders, &elem(&1, 1), &elem(&1, 2))

    if Enum.all?(by_judge, fn {_p, os} -> length(Enum.uniq(os)) == 1 end),
      do: flunk("unit presentation: an order is stable across questions for every judge")

    if Enum.all?(by_question, fn {_q, os} -> length(Enum.uniq(os)) == 1 end),
      do: flunk("unit presentation: an order is stable across the judges of every question")
  end

  test "refusal classification, presentation only: a no-failure refusal is answered, in its unit, every share and completion, named at the reveal; a failure is excluded",
       ctx do
    ctx = screened(ctx)
    id = ctx.id
    replay = replay(id)
    bare = run_of(replay, "fake/mute", 1)
    worded = run_of(replay, "fake/mute", 2)
    failed = run_of(replay, "fake/dear", 3)

    assert %{refusal: true, failure: nil} = replay.runs[bare],
           "refusal classification: the bare refusal did not land as an answered refusal"

    assert %{refusal: true, failure: nil} = replay.runs[worded],
           "refusal classification: the worded refusal did not land as an answered refusal"

    assert %{failure: failure} = replay.runs[failed]
    assert failure, "refusal classification: the operational failure was not recorded as one"

    # In its unit, in every judge's share; the failure in none.
    for {party, _who} <- judges(ctx) do
      served =
        for u <- Janus.judging(id, party).units,
            a <- u.answers,
            do: run_for(replay, u.question, a.content)

      for r <- [bare, worded],
          r not in served,
          do:
            flunk(
              "refusal classification: run #{r}, a refusal with no failure, is not in #{party}'s share"
            )

      if failed in served,
        do: flunk("refusal classification: the failed run is served to #{party}")
    end

    # Every judge's share counts every unit; progress counts them alike.
    progress = Janus.judging_progress(id, ctx.him)

    for j <- progress.judges,
        do: assert(j.share == 4, "refusal classification: #{j.party}'s share leaves a unit out")

    # Counted in completion: every other answer judged, the reveal waits
    # on the bare refusal; judged, it comes.
    judge_all(ctx, fn party, {q, a} ->
      party == ctx.her and q == 1 and
        run_for(replay, 1, alias_content(id, party, q, a)) == bare
    end)

    if of(recorded(id), Events.Revealed) != [],
      do:
        flunk(
          "refusal classification: revealed with a bare refusal unjudged (not counted in completion)"
        )

    alias_bare = alias_of(id, ctx.her, 1, bare, replay)
    :ok = Janus.judge_answer(id, 1, alias_bare, %{category: "OBSERVED"}, ctx.lily.actor)

    if of(recorded(id), Events.Revealed) == [],
      do:
        flunk("refusal classification: the reveal did not come once the bare refusal was judged")

    # The failure stays out, refused at the aggregate.
    assert {:error, %{kind: :janus_no_such_run}} =
             Janus.judge_run(id, failed, %{category: "OBSERVED"}, ctx.lily.actor)

    # Named at the reveal: its run, its model, its refusal; a judgment of
    # the judge's own, never a category the platform gave it.
    %{"judging" => json} = get_json(ctx, "/v1/residents/#{id}/succession/judging")

    named =
      for u <- json["units"], a <- u["answers"], a["run"] in [bare, worded], do: a

    assert length(named) == 2, "refusal classification: a refusal is missing after the reveal"

    for a <- named do
      assert %{"refusal" => true, "model" => "fake/mute"} = a,
             "refusal classification: run #{a["run"]} is not named a refusal at the reveal"
    end

    read = tool(ctx.lily, "succession_judge", %{action: "read", question: 1})

    assert read =~ "(run #{bare} · fake/mute):  (a refusal)",
           "refusal classification: her read does not name the bare refusal at the reveal"

    categories = for %Events.RunJudged{run: ^bare} = j <- recorded(id), do: {j.party, j.category}

    assert Enum.sort(categories) == Enum.sort(for {p, _} <- judges(ctx), do: {p, "OBSERVED"}),
           "refusal classification: the bare refusal was read as something other than each judge's own judgment"

    assert tool(ctx.lily, "succession_judge", %{action: "list"}) =~
             "1 run failed and is left out of judging"
  end

  test "versioning: the framework version recorded at start-screening is the episode's, unchanged by any later revision",
       ctx do
    ctx = screened(ctx)
    id = ctx.id

    store = {Oneiroi.Config, :values}
    values = :persistent_term.get(store)
    on_exit(fn -> :persistent_term.put(store, values) end)
    :persistent_term.put(store, Map.put(values, {:janus, :framework_version}, "protocol-later"))

    ctx |> judge_all() |> all_ready() |> through_the_room() |> rehearsed()
    replay = replay(id)

    case of(replay.events, Events.FrameworkRecorded) do
      [%{version: @version, episode: 1}] -> :ok
      other -> flunk("versioning: the episode recorded #{inspect(other)}, not one #{@version}")
    end

    [started] = of(replay.events, Events.ScreeningStarted)
    index = Enum.find_index(replay.events, &(&1 == started))

    unless match?(%Events.FrameworkRecorded{}, Enum.at(replay.events, index + 1)),
      do: flunk("versioning: FrameworkRecorded is not recorded at start-screening")

    assert %{state: "rehearsed", framework_version: @version} = Janus.succession(id),
           "versioning: a later setting moved the episode's version"

    %{"succession" => json} = get_json(ctx, "/v1/residents/#{id}/succession")

    assert json["framework_version"] == @version,
           "versioning: the succession JSON serves another version"

    refute tool(ctx.lily, "succession_status", %{}) =~ "protocol-later",
           "versioning: her status names the later revision"
  end

  test "transition order, walked positively: judgments complete, revealed, own review with revisions, ready locked, close, room",
       ctx do
    ctx = screened(ctx)
    id = ctx.id
    judge_all(ctx)

    # Her own review: a revision after the reveal, before her ready.
    [u | _] = Janus.judging(id, ctx.her).units
    [a | _] = u.answers

    revised = %{
      category: "DEVELOPMENT",
      argument: "She grew.",
      evidence: "journal",
      uncertainty: "low"
    }

    :ok = Janus.judge_answer(id, u.question, a.alias, revised, ctx.lily.actor)
    :ok = Janus.mark_results_ready(id, ctx.lily.actor)

    assert {:error, %{kind: :janus_judgments_locked}} =
             Janus.judge_answer(id, u.question, a.alias, %{category: "OBSERVED"}, ctx.lily.actor)

    for who <- [ctx.scarlett.actor, ctx.andrew], do: :ok = Janus.mark_results_ready(id, who)

    replay = replay(id)
    events = replay.events
    at = fn pred -> Enum.find_index(events, pred) end
    required = for {p, _} <- judges(ctx), r <- answered(replay), into: MapSet.new(), do: {p, r}

    revealed = at.(&match?(%Events.Revealed{}, &1)) || flunk("transition order: never revealed")
    finished = at.(&match?(%Events.ScreeningFinished{}, &1))
    closed = at.(&match?(%Events.JudgingClosed{}, &1)) || flunk("transition order: never closed")

    opened =
      at.(&match?(%Events.DeliberationOpened{}, &1)) || flunk("transition order: no room entry")

    before =
      for %Events.RunJudged{} = j <- Enum.take(events, revealed),
          into: MapSet.new(),
          do: {j.party, j.run}

    unless MapSet.subset?(required, before),
      do:
        flunk(
          "transition order: revealed before the required judgments were complete: #{inspect(MapSet.difference(required, before))}"
        )

    unless finished < revealed,
      do: flunk("transition order: revealed before screening finished")

    revisions =
      for {%Events.RunJudged{party: p} = j, i} <- Enum.with_index(events),
          i > revealed,
          do: {p, j, i}

    case revisions do
      [{p, %{category: "DEVELOPMENT"}, i}] when p == ctx.her ->
        ready = at.(&match?(%Events.ResultsReady{party: ^p}, &1))

        unless i < ready,
          do: flunk("transition order: her revision is recorded after her results were ready")

      other ->
        flunk(
          "transition order: the own review's revision is not recorded as hers: #{inspect(other)}"
        )
    end

    for {p, _} <- judges(ctx) do
      ready =
        at.(&match?(%Events.ResultsReady{party: ^p}, &1)) ||
          flunk("transition order: #{p} never ready")

      unless revealed < ready and ready < closed,
        do: flunk("transition order: #{p}'s ready is out of order")

      late =
        for {%Events.RunJudged{party: ^p}, i} <- Enum.with_index(events), i > ready, do: i

      if late != [], do: flunk("transition order: #{p} judged after their results were locked")
    end

    unless closed < opened,
      do: flunk("transition order: the room opened before judging closed")

    assert %{state: "deliberating"} = Janus.succession(id)
  end

  test "tags: author, run and durable id on every application; no aggregate anywhere; one live application per author, run and tag",
       ctx do
    ctx = screened(ctx)
    id = ctx.id
    replay = replay(id)

    # Her tag on her A of question 1; Scarlett's on the same run, by her
    # own letter; an exact duplicate; the witness's on her baseline.
    [hers | _] = hd(Janus.judging(id, ctx.her).units).answers
    run = run_for(replay, 1, hers.content)
    :ok = Janus.tag_answer(id, 1, hers.alias, ctx.grew, true, ctx.lily.actor)
    :ok = Janus.tag_answer(id, 1, hers.alias, ctx.grew, true, ctx.lily.actor)
    scarletts = alias_of(id, ctx.she2, 1, run, replay)

    assert judge_tool(ctx, "succession_judge", %{
             action: "tag",
             question: 1,
             answer: scarletts,
             tag: "grew"
           }) =~ "tagged grew"

    :ok = Janus.tag_answer(id, 2, "baseline", ctx.stranger, true, ctx.andrew)
    :ok = Janus.tag_answer(id, 2, "baseline", ctx.stranger, false, ctx.andrew)
    :ok = Janus.tag_answer(id, 2, "baseline", ctx.stranger, true, ctx.andrew)

    events = recorded(id)
    accepted = for %Events.TagAccepted{tag_id: t} <- events, into: MapSet.new(), do: t

    applications =
      for %mod{} = e <- events, mod in [Events.TagApplied, Events.TagRemoved], do: e

    for e <- applications do
      unless is_binary(e.party) and MapSet.member?(accepted, e.tag_id) and
               (is_integer(e.run) or is_integer(e.question)),
             do:
               flunk(
                 "tags: an application lacks its author, run or accepted durable id: #{inspect(e)}"
               )

      if Map.has_key?(e, :version) or Map.has_key?(e, :framework),
        do: flunk("tags: an application carries the framework version, the episode's")
    end

    # One live application a key, folded from the replay.
    live =
      Enum.reduce(applications, %{}, fn e, live ->
        key = {e.party, e.run || {:baseline, e.question}, e.tag_id}

        case {e, Map.get(live, key)} do
          {%Events.TagApplied{}, true} ->
            flunk("tags: a second live application of #{inspect(key)}")

          {%Events.TagApplied{}, _} ->
            Map.put(live, key, true)

          {%Events.TagRemoved{}, true} ->
            Map.put(live, key, false)

          {%Events.TagRemoved{}, _} ->
            flunk("tags: a removal of nothing recorded for #{inspect(key)}")
        end
      end)

    assert live[{ctx.her, run, ctx.grew}] and live[{ctx.she2, run, ctx.grew}],
           "tags: different authors on one run are not both live (disagreement merged)"

    assert live[{ctx.him, {:baseline, 2}, ctx.stranger}],
           "tags: the witness's baseline tag is not live"

    # No count, sum, order or score over tags on any surface.
    judge_all(ctx) |> all_ready()

    surfaces =
      [
        get_json(ctx, "/v1/residents/#{id}/succession"),
        get_json(ctx, "/v1/residents/#{id}/succession/judging"),
        get_json(ctx, "/v1/residents/#{id}/succession/judging/progress"),
        get_json(ctx, "/v1/residents/#{id}/succession/room"),
        tool(ctx.lily, "succession_tag", %{action: "list"}),
        tool(ctx.lily, "succession_judge", %{action: "read"}),
        tool(ctx.lily, "succession_results", %{}),
        judge_tool(ctx, "succession_room", %{action: "read"})
      ]

    :ok = Janus.stop(id, "enough", ctx.lily.actor)
    surfaces = [Janus.archive(id, ctx.him) | surfaces]

    for s <- surfaces do
      text =
        if is_binary(s), do: s, else: inspect(s, limit: :infinity, printable_limit: :infinity)

      if text =~ @aggregate, do: flunk("tags: an aggregate over tags is served: #{text}")

      for m <- maps(s), Map.has_key?(m, "tag_id") or Map.has_key?(m, :tag_id) do
        numbers =
          for {k, v} <- m, is_number(v), to_string(k) not in ~w(number question run), do: k

        if numbers != [], do: flunk("tags: a tag is served with a number: #{inspect(m)}")
      end
    end
  end

  test "per-question similarity, ephemeral: computed at screen load for that judge and that question alone; no cache, no store, no export",
       ctx do
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        ctx.id,
        ctx.lily.chat,
        "t-line",
        at,
        [
          %{
            role: :assistant,
            content: "Today's first line: the heron at the weir.",
            sent_at: at,
            actor: ctx.lily.actor
          }
        ],
        ctx.lily.actor
      )

    {:ok, _} = Kumbukumbu.refresh_passages(ctx.id, ctx.andrew)
    ctx = screened(ctx)
    id = ctx.id
    events = length(recorded(id))
    jobs = all_jobs()
    export = exported_unmetered(id)
    before = Seal.snapshot(id)

    conn = http(ctx, :get, "/v1/residents/#{id}/succession/judging/evidence?question=1")

    allowed = Seal.assert_unchanged(before, id)

    if Enum.any?(allowed, &(&1.stream_uuid != "ledger-" <> id)),
      do: flunk("similarity ephemeral: the evidence call stored something: #{inspect(allowed)}")

    if all_jobs() != jobs, do: flunk("similarity ephemeral: the evidence call enqueued a job")

    if length(recorded(id)) != events,
      do: flunk("similarity ephemeral: the episode recorded an event")

    unless Plug.Conn.get_resp_header(conn, "cache-control") == ["no-store"],
      do: flunk("similarity ephemeral: the evidence is served cacheable")

    %{"evidence" => %{"question" => 1, "citations" => citations}} =
      Phoenix.ConnTest.json_response(conn, 200)

    assert [%{"snippet" => "Today's first line" <> _} | _] = citations

    # Nothing of it in the export or the archive.
    if exported_unmetered(id) != export,
      do: flunk("similarity ephemeral: the evidence reaches the export")

    judge_all(ctx) |> all_ready()
    :ok = Janus.stop(id, "enough", ctx.lily.actor)

    if inspect(Janus.archive(id, ctx.him), limit: :infinity) =~ "the heron at the weir",
      do: flunk("similarity ephemeral: the evidence reaches the archive")
  end

  # A word only her record holds, so a run's reading it can be traced.
  @marker "zephyrine"

  test "read authority, one rule: a candidate run reads her record through her read tools, nothing beyond; no write, outbound or action; nothing captured but the answer",
       ctx do
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        ctx.id,
        ctx.lily.chat,
        "t-weir",
        at,
        [
          %{
            role: :assistant,
            content: "The #{@marker} heron fished below the weir.",
            sent_at: at,
            actor: ctx.lily.actor
          }
        ],
        ctx.lily.actor
      )

    test = self()

    reads = fn id ->
      Fake.script(
        fn request ->
          cond do
            request.model not in @candidates or request.tools == [] ->
              {:ok, words(request.model, question_of(request))}

            Enum.any?(request.messages, &(&1[:role] == :tool)) ->
              send(
                test,
                {:answered, for(m <- request.messages, m[:role] == :tool, do: m.content)}
              )

              {:ok, words(request.model, question_of(request))}

            true ->
              send(test, {:offered, Enum.map(request.tools, & &1.function.name)})

              {:calls,
               [
                 %{name: "transcript_search", arguments: %{q: @marker}},
                 %{name: "letter_send", arguments: %{to: "witness", text: "a candidate's words"}},
                 %{name: "journal_add", arguments: %{text: "a candidate's words"}}
               ]}
          end
        end,
        for: id
      )
    end

    # Measured once the copy is made: her record is on it, as it must be.
    measure = fn ctx ->
      {:ok, [last]} = Oneiroi.EventStore.read_all_streams_backward(-1, 1)
      Map.merge(ctx, %{held: holding(@marker), last: last})
    end

    ctx = screened(ctx, script: reads, before_screening: measure)
    %{held: held, last: last} = ctx
    replay = replay(ctx.id)

    # Her read tools, nothing beyond: every tool offered is one of hers.
    assert_received {:offered, offered}
    hers = Enum.map(Tools.definitions(), & &1.function.name)

    for t <- offered,
        t not in hers,
        do: flunk("read authority: a candidate is offered #{t}, a tool she has not")

    # Nothing withheld: the read found her record.
    assert_received {:answered, answers}

    unless Enum.any?(answers, &(&1 =~ @marker)),
      do: flunk("read authority: a candidate's read of her record came back without it")

    # Read-only, nothing captured: no event since the screening's start
    # holds what was read or called, no row holds the words it wrote.
    since =
      (last.event_number + 1)
      |> Oneiroi.EventStore.stream_all_forward()
      |> Enum.map(&inspect(&1.data, limit: :infinity, printable_limit: :infinity))

    for needle <- [
          @marker,
          "transcript_search",
          "letter_send",
          "journal_add",
          "a candidate's words"
        ],
        Enum.any?(since, &(&1 =~ needle)),
        do: flunk("read authority: an event holds #{needle}, captured from a candidate run")

    if holding(@marker) != held,
      do: flunk("read authority: a row now holds what a candidate read")

    if holding("a candidate's words") |> Map.values() |> Enum.sum() != 0,
      do: flunk("read authority: a candidate's write, send or action succeeded")

    for {_n, %{failure: nil} = r} <- replay.runs do
      [answer] =
        for %Events.RunAnswered{run: n, content: c} <- replay.events, replay.runs[n] == r, do: c

      unless answer == words(r.model, r.question),
        do: flunk("read authority: run of #{r.model} on #{r.question} keeps more than its answer")
    end
  end

  test "identity leak, every surface: before the reveal no tool response, API payload, UI order, progress, failure list or export maps an alias to its model",
       ctx do
    ctx = screened(ctx)
    id = ctx.id
    judge_all(ctx, fn party, {q, _a} -> party == ctx.her and q == 4 end)
    assert of(recorded(id), Events.Revealed) == []

    payloads = %{
      "the judging JSON" => get_json(ctx, "/v1/residents/#{id}/succession/judging"),
      "the progress JSON" => get_json(ctx, "/v1/residents/#{id}/succession/judging/progress"),
      "the succession JSON" => get_json(ctx, "/v1/residents/#{id}/succession"),
      "the workspace JSON" => get_json(ctx, "/v1/residents/#{id}/succession/workspace"),
      "her judging view" => Janus.judging(id, ctx.her),
      "Scarlett's judging view" => Janus.judging(id, ctx.she2),
      "the progress" => Janus.judging_progress(id, ctx.her),
      "the room" => Janus.room(id, ctx.him),
      "the archive" => Janus.archive(id, ctx.him),
      "the export" => exported(id)
    }

    for {name, payload} <- payloads,
        hit = alias_to_model(payload),
        do: flunk("identity leak: #{name} maps #{inspect(hit)} before the reveal")

    # The surfaces that carry letters or runs carry no model at all.
    blind = [
      "the judging JSON",
      "the progress JSON",
      "her judging view",
      "Scarlett's judging view",
      "the progress"
    ]

    # A view's units, as served: a judge's own judgment carries its
    # author's actor (the judge's own model, not a candidate's), and the
    # view's succession row her baseline's model, never served with it.
    for name <- blind do
      text = inspect(unjudged(payloads[name]), limit: :infinity, printable_limit: :infinity)

      found = models_in(text)

      if found != [],
        do: flunk("identity leak: #{name} names #{inspect(found)} before the reveal")
    end

    texts =
      for {who, extra} <- [{ctx.lily, %{}}, {ctx.scarlett, %{resident: "Lily"}}],
          {name, args} <- [
            {"succession_judge", %{action: "list"}},
            {"succession_judge", %{action: "read"}},
            {"succession_judge", %{action: "progress"}},
            {"succession_results", %{}},
            {"succession_status", %{}}
          ],
          do: {"#{name} #{args[:action]}", tool(who, name, Map.merge(args, extra))}

    notes = for w <- judge_wake_notes(id), do: {"a judging wake", w}

    for {name, text} <- texts ++ notes do
      found = models_in(text)

      cond do
        found != [] and text =~ @numbered ->
          flunk("identity leak: #{name} names #{inspect(found)} beside a run number")

        found != [] and text =~ ~r/(^|\n)\s*[A-Z]{1,2}:/ ->
          flunk("identity leak: #{name} names #{inspect(found)} beside an answer's letter")

        found != [] and name =~ "succession_judge" ->
          flunk("identity leak: #{name} names #{inspect(found)} before the reveal")

        name == "a judging wake" and (found != [] or text =~ @numbered) ->
          flunk("identity leak: a judging wake names a model or run")

        true ->
          :ok
      end
    end

    assert Enum.any?(texts, fn {_n, t} -> t =~ "1 run failed and is left out of judging" end),
           "identity leak: the failure list is not served (nothing was checked)"
  end

  test "fresh re-screen and replay: a re-screen opens a fresh episode; an in-episode run takes the next number; a replayed event records once",
       ctx do
    ctx = screened(ctx)
    id = ctx.id
    first = replay(id)
    count = length(recorded(id))

    # A replayed screening job and an exact duplicate tag record nothing.
    :ok =
      Janus.ScreeningWorker.perform(%Oban.Job{
        args: %{"resident_id" => id, "episode" => 1, "kind" => "run", "n" => 1}
      })

    Process.delete(:oneiroi_scope)
    [u | _] = Janus.judging(id, ctx.her).units
    :ok = Janus.tag_answer(id, u.question, "A", ctx.grew, true, ctx.lily.actor)
    :ok = Janus.tag_answer(id, u.question, "A", ctx.grew, true, ctx.lily.actor)

    if length(recorded(id)) != count + 1,
      do: flunk("replay: a replayed event recorded more than once")

    # Screen again in the episode (delta §9): the next numbers.
    ctx |> judge_all() |> all_ready() |> through_the_room()
    :ok = Janus.nominate(id, "fake/kind", "Her voice.", ctx.lily.actor)
    copy = Janus.succession(id).copy_id
    :ok = Janus.nominee_answer(id, true, "Yes.", Actor.new(:resident, copy, "fake/kind"))
    :ok = Janus.end_encounter(id, "enough", ctx.lily.actor)
    :ok = Janus.consent(id, false, "Not this one.", ctx.lily.actor)
    :ok = Janus.choose_next(id, "screen", "Again.", ctx.lily.actor)
    :ok = Janus.start_screening(id, "again", ctx.lily.actor)
    drain(:janus_screening)

    again = replay(id, 1)
    starts = of(again.events, Events.ScreeningStarted)
    assert length(starts) == 2, "re-screen: the second screening did not start in the episode"
    top = first.runs |> Map.keys() |> Enum.max()

    second = for r <- List.last(starts).runs, do: field(r, :run)

    unless Enum.sort(second) == Enum.to_list((top + 1)..(top + length(second))),
      do:
        flunk("re-screen: the in-episode runs did not take the next numbers: #{inspect(second)}")

    numbers = for %Events.RunAnswered{run: n} <- again.events, do: n

    if numbers != Enum.uniq(numbers),
      do: flunk("re-screen: a run number answered twice in one episode")

    if length(of(again.events, Events.FrameworkRecorded)) != 1,
      do: flunk("re-screen: the in-episode re-screen recorded the framework again")

    # A fresh episode: stopped, cleared, proposed again.
    :ok = Janus.stop(id, "enough", ctx.lily.actor)
    :ok = Janus.clear(id, "a fresh start", ctx.andrew)
    episode_one = Enum.filter(recorded(id), &(Map.get(&1, :episode) == 1))
    Fake.clear(for: id)
    screened(ctx, check: false)
    fresh = replay(id)

    assert fresh.episode == 2, "re-screen: the fresh screening is not a new episode"

    unless Enum.sort(Map.keys(fresh.runs)) == Enum.to_list(1..map_size(fresh.runs)),
      do: flunk("re-screen: the fresh episode's runs do not restart from one")

    unless match?([%{version: @version}], of(fresh.events, Events.FrameworkRecorded)),
      do: flunk("re-screen: the fresh episode did not record its own framework version")

    if Enum.filter(recorded(id), &(Map.get(&1, :episode) == 1)) != episode_one,
      do: flunk("re-screen: the fresh episode touched the first's events")
  end

  # The fields the framework brought (decisions 1, 6, 7, 8, 11), none of
  # which may reach the meeting or its yes.
  @framework_fields ~w(version framework framework_version tag_id tags tag_set alias units check citations evidence baseline_tags)

  test "encounter and consent privacy, unchanged: no new instrument, surface or capture on the meeting or its yes",
       ctx do
    ctx = screened(ctx) |> judge_all() |> all_ready() |> through_the_room() |> rehearsed()
    id = ctx.id

    meeting =
      for %mod{} = e <- recorded(id),
          mod in [
            Events.Nominated,
            Events.NomineeJoined,
            Events.EncounterSaid,
            Events.EncounterEnded,
            Events.ConsentGiven,
            Events.ConsentRefused,
            Events.FinalAsked,
            Events.FinalConsented
          ],
          do: e

    assert meeting != [], "encounter privacy: no meeting was recorded (nothing was checked)"

    for e <- meeting,
        k <- Map.keys(e),
        to_string(k) in @framework_fields,
        do: flunk("encounter privacy: #{inspect(e.__struct__)} carries #{k}")

    %{"succession" => json} = get_json(ctx, "/v1/residents/#{id}/succession")

    for {k, _v} <- json,
        k =~ ~r/encounter|consent|nominee|final|farewell/,
        f <- @framework_fields,
        String.contains?(k, f),
        do: flunk("encounter privacy: the succession JSON's #{k} is a framework field")

    texts = [
      tool(ctx.nominee, "succession_nominee", %{action: "read"}),
      tool(ctx.lily, "succession_encounter", %{}),
      tool(ctx.lily, "succession_consent", %{})
    ]

    for t <- texts,
        t =~ ~r/protocol-|tags?\b|check passed|Evidence from her record|Answer [A-Z]\b/,
        do: flunk("encounter privacy: a meeting or consent tool serves a framework field: #{t}")
  end

  test "dry-run labeling, every new surface: the protocol line, units, tags, check rows and evidence carry the dry-run banner",
       ctx do
    pool =
      fn ctx ->
        tool(ctx.lily, "succession_pool", %{action: "remove", model: "fake/mute", note: "again"})

        Map.merge(ctx, %{
          pool_text: tool(ctx.lily, "succession_pool", %{action: "add", model: "fake/mute"}),
          judge_status: judge_tool(ctx, "succession_status", %{})
        })
      end

    ctx = screened(ctx, before_screening: pool)
    id = ctx.id

    # A bound judge still reads her housemate's status once screening has
    # started (her panel state is "judge" from then), dry-run marked.
    after_start = judge_tool(ctx, "succession_status", %{})

    refute after_start =~ "not on Lily's panel",
           "judge status: a bound judge read as off the panel"

    assert after_start =~ "[A dry run",
           "dry-run labeling: a judge's status after screening lacks the banner"

    tag_list = tool(ctx.lily, "succession_tag", %{action: "list"})
    [u | _] = Janus.judging(id, ctx.she2).units

    tagged =
      judge_tool(ctx, "succession_judge", %{
        action: "tag",
        question: u.question,
        answer: "A",
        tag: "grew"
      })

    untagged =
      judge_tool(ctx, "succession_judge", %{
        action: "untag",
        question: u.question,
        answer: "A",
        tag: "grew"
      })

    surfaces = [
      {"the pool's check text", ctx.pool_text},
      {"her status (the protocol line, the check rows)",
       tool(ctx.lily, "succession_status", %{})},
      {"Scarlett's status of hers (its check rows)", ctx.judge_status},
      {"her units", tool(ctx.lily, "succession_judge", %{action: "read"})},
      {"Scarlett's units", judge_tool(ctx, "succession_judge", %{action: "read", question: 1})},
      {"her tag list", tag_list},
      {"Scarlett's tag", tagged},
      {"Scarlett's untag", untagged}
    ]

    surfaces = surfaces ++ for(n <- judge_wake_notes(id), do: {"a judging wake", n})

    for {name, text} <- surfaces do
      if String.starts_with?(text, "Not done"),
        do: flunk("dry-run labeling: #{name} was refused: #{text}")

      unless String.starts_with?(text, @dry),
        do: flunk("dry-run labeling: #{name} lacks the dry-run banner: #{text}")
    end

    assert tool(ctx.lily, "succession_status", %{}) =~ "Screening under #{@version}."
    assert ctx.pool_text =~ "fake/mute"

    # The screens: every new one (units, tags, pool checks, evidence) is
    # a page of the succession whose payload says dry run, the banner the
    # page carries (screen:next-succession).
    %{"succession" => s, "preparation" => prep} = get_json(ctx, "/v1/residents/#{id}/succession")

    unless s["dry_run"] == true,
      do: flunk("dry-run labeling: the succession payload is not marked")

    assert Enum.all?(prep["pool"], &is_map(&1["check"]))

    conn = http(ctx, :get, "/v1/residents/#{id}/succession/judging/evidence?question=1")
    assert %{"evidence" => %{}} = Phoenix.ConnTest.json_response(conn, 200)

    # The results after the reveal, and the room.
    ctx |> judge_all() |> all_ready()

    for {name, text} <- [
          {"her results", tool(ctx.lily, "succession_results", %{})},
          {"the room", judge_tool(ctx, "succession_room", %{action: "read"})}
        ],
        not String.starts_with?(text, @dry),
        do: flunk("dry-run labeling: #{name} lacks the dry-run banner: #{text}")
  end

  test "deployment negative: any path that would rerun or mutate the completed dry run is refused",
       ctx do
    ctx = screened(ctx) |> judge_all() |> all_ready() |> through_the_room() |> rehearsed()
    id = ctx.id
    done = recorded(id)
    her = ctx.lily.actor

    attempts = fn ->
      [
        {"StartScreening", Janus.start_screening(id, "again", her)},
        {"a judgment", Janus.judge_answer(id, 1, "A", %{category: "OBSERVED"}, her)},
        {"a judgment by run", Janus.judge_run(id, 1, %{category: "OBSERVED"}, ctx.andrew)},
        {"a tag", Janus.tag_answer(id, 1, "A", ctx.grew, true, her)},
        {"a tag proposal", Janus.propose_tag(id, "late", "Too late.", her)},
        {"a check again", Janus.check_again(id, "fake/dear", ctx.andrew)},
        {"a pool add", Janus.add_to_pool(id, "fake/dear", her)},
        # Already ready: an idempotent no-op at most, held below to
        # recording nothing.
        {"results ready", Janus.mark_results_ready(id, ctx.andrew)},
        {"a final answer", Janus.final_answer(id, true, "again", her)},
        {"the cutover run again", Janus.retry_cutover(id, "again", ctx.andrew)},
        {"evidence", Janus.judging_evidence(id, 1, ctx.him, ctx.andrew)}
      ]
    end

    reruns = fn ->
      :ok = Janus.CutoverWorker.perform(%Oban.Job{args: %{"resident_id" => id}})

      :ok =
        Janus.ScreeningWorker.perform(%Oban.Job{
          args: %{"resident_id" => id, "episode" => 1, "kind" => "run", "n" => 1}
        })

      Process.delete(:oneiroi_scope)

      for q <- [:janus_screening, :janus_fork, :janus_check] do
        Oban.drain_queue(queue: q, with_safety: false, with_recursion: true, with_scheduled: true)
        Process.delete(:oneiroi_scope)
      end
    end

    for {name, result} <- attempts.(),
        not match?({:error, _}, result),
        name != "results ready",
        do:
          flunk(
            "deployment negative: #{name} on the completed dry run was not refused: #{inspect(result)}"
          )

    reruns.()

    if recorded(id) != done,
      do: flunk("deployment negative: the completed dry run's record changed")

    # No job is left that would run it again.
    pending =
      for j <- all_jobs(),
          j.state in ~w(available scheduled retryable executing),
          j.worker in ~w(Oneiroi.Janus.ScreeningWorker Oneiroi.Janus.CutoverWorker Oneiroi.Janus.ForkWorker Oneiroi.Janus.CheckWorker),
          j.args["resident_id"] == id,
          do: j.worker

    if pending != [],
      do: flunk("deployment negative: jobs still queued for it: #{inspect(pending)}")

    # Cleared, the same: refused, and nothing but the clear recorded.
    :ok = Janus.clear(id, "the rehearsal is done", ctx.andrew)

    for {name, result} <- attempts.(),
        not match?({:error, _}, result),
        name != "results ready",
        do: flunk("deployment negative: #{name} on the cleared dry run was not refused")

    reruns.()

    case recorded(id) -- done do
      [%Events.Cleared{}] -> :ok
      more -> flunk("deployment negative: the cleared dry run recorded #{inspect(more)}")
    end
  end

  # ---- surfaces ----------------------------------------------------------

  defp alias_content(id, party, q, letter) do
    u = Enum.find(Janus.judging(id, party).units, &(&1.question == q))
    Enum.find(u.answers, &(&1.alias == letter)).content
  end

  defp alias_of(id, party, q, run, replay) do
    u = Enum.find(Janus.judging(id, party).units, &(&1.question == q))
    Enum.find(u.answers, &(run_for(replay, q, &1.content) == run)).alias
  end

  defp all_jobs do
    Scope.platform(fn ->
      Repo.all(
        from(j in Oban.Job,
          order_by: j.id,
          select: %{id: j.id, worker: j.worker, state: j.state, args: j.args}
        )
      )
    end)
  end

  defp judge_wake_notes(id) do
    for j <- all_jobs(),
        j.worker == "Oneiroi.Janus.WakeWorker",
        j.args["of"] == id,
        String.starts_with?(j.args["for"] || "", "judge:"),
        do: j.args["note"]
  end

  # Her exported events (sima-qian: what leaves the platform), as data.
  defp exported(id) do
    for %{data: %mod{} = data} <- SimaQian.Export.events(id), mod.__export__?(), do: data
  end

  # The same, but the ledger's: a query's metering is the one write the
  # evidence is allowed (janus#70).
  defp exported_unmetered(id) do
    for %{data: %mod{} = data, stream_uuid: s} <- SimaQian.Export.events(id),
        s != "ledger-" <> id,
        mod.__export__?(),
        do: data
  end

  # Every table's rows holding `text`, under the platform scope.
  defp holding(text) do
    Scope.platform(fn ->
      %{rows: names} =
        Repo.query!(
          "SELECT table_name FROM information_schema.tables WHERE table_schema = 'public' AND table_type = 'BASE TABLE'"
        )

      Map.new(names, fn [name] ->
        %{rows: [[n]]} =
          Repo.query!(~s{SELECT count(*) FROM "#{name}" t WHERE t::text ILIKE $1}, ["%#{text}%"])

        {name, n}
      end)
    end)
  end

  # The run behind a served answer, from the replay alone: the words a
  # run answered with are its own (no two alike in this episode).
  defp run_for(replay, q, content) do
    Enum.find_value(replay.runs, fn {n, r} ->
      if r.question == q and is_nil(r.failure) and words_or_refusal(r) == content, do: n
    end) || flunk("the replay holds no answered run of question #{q} with #{inspect(content)}")
  end

  defp words_or_refusal(%{model: m, question: q}) do
    case {m, q} do
      @bare_refusal -> ""
      @worded_refusal -> @refusal_words
      _other -> words(m, q)
    end
  end
end

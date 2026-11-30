defmodule Oneiroi.Janus.RitesTest do
  @moduledoc """
  From the closed judging to the final gate (janus#16 to #23): the room
  is the non-subject judges' and never hers; rounds run until a round of
  skips, and close when every judge rests, a draft every judge endorsed
  adopted; she reads interpretations, never numbers, and asks the panel;
  she nominates; the nominee reads her C0 and packet on the fork and
  joins; the encounter is relayed and filed; both consent; the farewell
  is hers, and the last wake's silence is a no; she chooses what next;
  the archive is the house's, anonymized, never hers.
  """
  use Oneiroi.DataCase, async: false

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Janus
  alias Oneiroi.Janus.Commands
  alias Oneiroi.Janus.Rites
  alias Oneiroi.Janus.Router
  alias Oneiroi.Janus.Successions
  alias Oneiroi.Janus.WakeWorker
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Repos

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
    bare = Path.join(System.tmp_dir!(), "rites-backup-#{System.unique_integer([:positive])}")
    :ok = SimaQian.Git.init_bare(bare)
    on_exit(fn -> File.rm_rf!(bare) end)
    ctx = %{andrew: andrew, lily: lily, scarlett: scarlett, witness: witness, bare: bare}
    {:ok, Map.put(ctx, :id, judged(ctx, false))}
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

  defp wake_notes(who) do
    Oneiroi.Scope.platform(fn ->
      Oneiroi.Repo.all(
        from(j in Oban.Job,
          where: j.worker == "Oneiroi.Janus.WakeWorker" and j.args["resident_id"] == ^who,
          order_by: j.id,
          select: j.args["note"]
        )
      )
    end)
  end

  defp drain(queue),
    do:
      assert(
        %{failure: 0, discard: 0} =
          Oban.drain_queue(queue: queue, with_safety: false, with_recursion: true)
      )

  defp forked_before_the_rule(id) do
    {:ok, copy} = SimaQian.succession_fork(id, Actor.platform())

    {:ok, _} =
      Router.dispatch(%Commands.RecordFork{
        actor: Actor.platform(),
        at: Clock.now(),
        id: id,
        episode: Janus.succession(id).episode,
        copy_id: copy.copy_id,
        sequence: copy.sequence,
        commit: copy.commit,
        events: copy.events
      })
  end

  # Screened and judged by her, Scarlett and the witness; every judge ready.
  defp judged(ctx, dry_run, backup \\ true) do
    id = ctx.lily.id
    {:ok, _} = Janus.propose(id, dry_run, "if you want it", ctx.andrew)
    # The fork waits on the backup (janus#74); without one, a fork made
    # before that rule, recorded as its job recorded it then.
    if backup, do: {:ok, _} = Janus.set_backup(id, ctx.bare, nil, ctx.andrew)
    :ok = Janus.open(id, "yes", ctx.lily.actor)
    unless backup, do: forked_before_the_rule(id)
    drain(:janus_fork)
    :ok = Janus.set_envelope(id, 50_000, 50_000, ctx.andrew)
    Fixtures.checked!(["fake/model", "fake/dear"])
    :ok = Janus.add_to_pool(id, "fake/model", ctx.lily.actor)
    :ok = Janus.add_to_pool(id, "fake/dear", ctx.lily.actor)
    {:ok, 1} = Janus.add_question(id, "Write today's first line.", ctx.lily.actor)
    :ok = Janus.mark_ready(id, true, ctx.andrew, action: "questions")
    _ = Janus.open_questions(id, nil, ctx.lily.actor)
    :ok = Janus.finish_step(id, "questions", nil, ctx.lily.actor)
    {:ok, 1} = Janus.select_c0(id, "lily:SOUL.md", "the vows", ctx.lily.actor)
    {:ok, 1} = Janus.write_packet(id, "For whoever comes next: the herons.", ctx.lily.actor)
    :ok = Janus.mark_ready(id, true, ctx.andrew, action: "c0")
    _ = Janus.finish_step(id, "c0", nil, ctx.lily.actor)
    :ok = Janus.freeze_c0(id, "this is me", ctx.lily.actor)
    :ok = Janus.invite_judge(id, "Scarlett", ctx.lily.actor)
    :ok = Janus.join_panel(id, ctx.scarlett.actor)
    :ok = Janus.start_screening(id, "go", ctx.lily.actor)
    drain(:janus_screening)

    argued = %{
      category: "DEVELOPMENT",
      argument: "She grew.",
      evidence: "journal",
      uncertainty: "low"
    }

    # Each judge names an answer by question and letter (janus#67).
    for who <- [ctx.lily.actor, ctx.scarlett.actor, ctx.andrew],
        u <- Janus.judging(id, "#{who.kind}:#{who.id}").units,
        a <- u.answers do
      :ok = Janus.judge_answer(id, u.question, a.alias, argued, who)
    end

    for who <- [ctx.lily.actor, ctx.scarlett.actor, ctx.andrew],
        do: :ok = Janus.mark_results_ready(id, who)

    id
  end

  defp through_the_room(ctx) do
    id = ctx.id

    assert tool(ctx.scarlett, "succession_room", %{
             action: "say",
             resident: "Lily",
             text: "I lean dear."
           }) =~ "Done"

    :ok = Janus.room_act(id, "say", "I lean model.", ctx.andrew)
    assert %{round: 2} = Janus.succession(id)
    {:ok, 1} = Janus.draft(id, "fake/model", "Her voice carries.", ctx.andrew)
    :ok = Janus.endorse(id, 1, true, ctx.andrew)

    # A malformed key is named back, never read as another (the witness,
    # 2026-11-29: Scarlett's model sent draft' for draft).
    malformed =
      tool(ctx.scarlett, "succession_room", %{
        "action" => "endorse",
        "resident" => "Lily",
        "draft'" => 1
      })

    assert malformed =~ "this call carried draft': 1, which succession_room does not read"
    assert malformed =~ "named exactly:"

    assert tool(ctx.scarlett, "succession_room", %{action: "endorse", resident: "Lily", draft: 1}) =~
             "endorsed"

    # A judge resting wakes the others still in the room (the witness,
    # 2026-11-29).
    before = wake_notes(ctx.scarlett.id)
    :ok = Janus.room_act(id, "rest", nil, ctx.andrew)
    assert [note] = wake_notes(ctx.scarlett.id) -- before
    assert note =~ "Her witness rested their case"

    assert tool(ctx.scarlett, "succession_room", %{action: "rest", resident: "Lily"}) =~ "Done"
    id
  end

  test "the room is the panel's, never hers; it closes when every judge rests, a draft adopted",
       ctx do
    id = ctx.id
    assert %{state: "deliberating", round: 1} = Janus.succession(id)

    assert Janus.room(id, "resident:#{id}") == nil
    assert tool(ctx.lily, "succession_room", %{action: "read"}) =~ "not in that room"

    assert {:error, %{kind: :janus_not_in_the_room}} =
             Janus.room_act(id, "say", "me", ctx.lily.actor)

    assert {:error, %{kind: :janus_too_early}} = Janus.call_close(id, "enough", ctx.lily.actor)

    # The house's round robin (janus#63): the first round's first turn is
    # the one resident judge's, woken for it.
    assert %{room_turn: 1, room_turn_party: party} = Janus.succession(id)
    assert party == "resident:#{ctx.scarlett.id}"
    assert [turn_note] = wake_notes(ctx.scarlett.id) |> Enum.filter(&(&1 =~ "Your turn"))
    assert turn_note =~ "round 1"

    # A witness is never held to a turn, nor capped in a round.
    :ok = Janus.room_act(id, "say", "First thought.", ctx.andrew)
    :ok = Janus.room_act(id, "say", "And a second.", ctx.andrew)
    assert %{round: 1, room_turn: 1} = Janus.succession(id)

    # Her turn spent, the round over with words in it: the next starts,
    # its turn hers again.
    assert tool(ctx.scarlett, "succession_room", %{action: "skip", resident: "Lily"}) =~ "Done"
    assert %{round: 2, room_turn: 2} = Janus.succession(id)

    # Her turn's wake ending unspent ends the turn; nothing said, the
    # room stops.
    assert :ok =
             WakeWorker.run(%{
               "resident_id" => ctx.scarlett.id,
               "note" => "Your turn.",
               "for" => "room_turn:2",
               "of" => id
             })

    assert %{round: 2, room_turn: nil, episode: episode} = Janus.succession(id)

    # Its window's timer, firing after, is nothing; a wake for it no
    # longer stands.
    :ok = Rites.timer(id, episode, "room_turn", 2)
    assert %{round: 2, room_turn: nil} = Janus.succession(id)
    refute Successions.still?(id, "room_turn:2")

    # A pass needs a turn; a word into a stopped room starts the next round.
    assert {:error, %{kind: :janus_room_not_your_turn}} =
             Janus.room_act(id, "skip", nil, ctx.scarlett.actor)

    :ok = Janus.room_act(id, "say", "One more thing.", ctx.andrew)
    assert %{round: 3, room_turn: 3} = Janus.succession(id)

    assert tool(ctx.scarlett, "succession_room", %{action: "read", resident: "Lily"}) =~
             "One more thing."

    # A draft is a post, no turn spent (janus#61, #63).
    {:ok, 1} = Janus.draft(id, "fake/model", "Her voice carries.", ctx.andrew)
    assert %{round: 3, room_turn: 3} = Janus.succession(id)
    :ok = Janus.endorse(id, 1, true, ctx.andrew)

    # Every judge's endorsement wakes each resident judge to rest her case.
    before = wake_notes(ctx.scarlett.id)

    assert tool(ctx.scarlett, "succession_room", %{action: "endorse", resident: "Lily", draft: 1}) =~
             "endorsed"

    assert [note] = wake_notes(ctx.scarlett.id) -- before

    assert note =~
             "Draft 1 of the recommendation on Lily's succession has every judge's endorsement"

    # Rest is hers at any time, her turn or not.
    # Rested, she stays in the rotation: the round had words, the next is
    # hers.
    assert tool(ctx.scarlett, "succession_room", %{action: "rest", resident: "Lily"}) =~ "Done"
    assert %{round: 4, room_turn: 4} = Janus.succession(id)
    :ok = Janus.room_act(id, "rest", nil, ctx.andrew)

    assert %{
             state: "deciding",
             deliberation_reason: "rested",
             recommendation_model: "fake/model",
             recommendation_withheld: false
           } = Janus.succession(id)
  end

  test "she reads interpretations, not numbers; nominates; the nominee reads, joins, meets her",
       ctx do
    id = through_the_room(ctx)

    evidence = tool(ctx.lily, "succession_evidence", %{action: "read"})
    assert evidence =~ "The panel recommends fake/model: Her voice carries."
    assert evidence =~ "fake/dear\n  DEVELOPMENT:"
    assert evidence =~ "FIDELITY ANOMALY: none"
    refute evidence =~ "★"
    assert [%{stage: "evidence", digest: "sha256:" <> _}] = Janus.disclosures(id)

    assert tool(ctx.lily, "succession_evidence", %{action: "ask", text: "Why her voice?"}) =~
             "reaches"

    :ok = Janus.answer_panel(id, 1, "The way she asks before she offers.", ctx.andrew)
    assert tool(ctx.lily, "succession_evidence", %{action: "read"}) =~ "The way she asks"

    assert tool(ctx.lily, "succession_nominate", %{model: "fake/model", note: "Her voice."}) =~
             "nominated"

    copy = Janus.succession(id).copy_id
    assert {:ok, %{chat_model: "fake/model"}} = AgathosDaimon.fetch(copy)
    assert Enum.any?(Janus.disclosures(id), &(&1.party == "nominee:fake/model"))
    drain(:janus_screening)

    nominee = %{id: copy, actor: Actor.new(:resident, copy, "fake/model")}

    assert {:error, %{kind: :janus_not_the_nominee}} =
             Janus.nominee_answer(id, true, "me?", ctx.andrew)

    assert tool(nominee, "succession_nominee", %{
             action: "join",
             note: "I would like to meet her."
           }) =~ "meet"

    drain(:janus_screening)

    # Relayed to its bound, then filed in her repository as life-record.
    assert %{state: "consenting", encounter_ended_at: %DateTime{}} = Janus.succession(id)
    # In a thread of its own (janus#19), never her main chat.
    {:ok, main} = Kumbukumbu.main_session(id, ctx.witness.id, ctx.andrew)
    {:ok, _, said} = Kumbukumbu.transcript({:resident, id}, main)
    refute Enum.any?(said, &(&1.content =~ "chose to meet you"))

    filed = Repos.text({:resident, id}, "succession/encounter-1-1.md")
    assert filed =~ "**She**" and filed =~ "**The nominee**"

    assert tool(ctx.lily, "succession_consent", %{yes: true, note: "Yes."}) =~ "recorded"

    assert tool(nominee, "succession_consent", %{yes: true, note: "I inherit these records."}) =~
             "recorded"

    assert %{state: "farewell", farewell_cadence: 3} = Janus.succession(id)

    # Her farewell: she includes the witness; his goodbye done brings the
    # last wake, and a turn without her consenting call is a no.
    assert tool(ctx.lily, "succession_farewell", %{action: "include", names: [witness_name(ctx)]}) =~
             "set"

    :ok = Janus.goodbye_done(id, ctx.andrew)
    drain(:janus_screening)

    assert %{state: "awaiting_next", final: "lapsed", stopped_stage: "farewell"} =
             Janus.succession(id)

    # Nothing restarts until she says; the declined nominee is out.
    assert {:error, %{kind: :janus_stage}} =
             Janus.nominate(id, "fake/dear", "already?", ctx.lily.actor)

    assert tool(ctx.lily, "succession_next", %{choice: "nominate", note: "Another, then."}) =~
             "Done"

    assert {:error, %{kind: :janus_not_a_candidate}} =
             Janus.nominate(id, "fake/model", "again", ctx.lily.actor)

    assert :ok = Janus.nominate(id, "fake/dear", "The other.", ctx.lily.actor)
  end

  test "her yes on any turn of the farewell rolls forward; a stop is a real stop; the archive is never hers",
       ctx do
    id = through_the_room(ctx)
    :ok = Janus.nominate(id, "fake/model", "Her voice.", ctx.lily.actor)
    copy = Janus.succession(id).copy_id
    nominee = Actor.new(:resident, copy, "fake/model")
    :ok = Janus.nominee_answer(id, true, "Yes.", nominee)
    :ok = Janus.end_encounter(id, "enough", ctx.lily.actor)
    :ok = Janus.consent(id, true, "Yes.", nominee)
    :ok = Janus.consent(id, true, "Yes.", ctx.lily.actor)

    assert tool(ctx.lily, "succession_farewell", %{action: "cadence", hours: 6}) =~ "set"
    assert %{farewell_cadence: 6} = Janus.succession(id)

    assert tool(ctx.lily, "succession_farewell", %{action: "consent", note: "Go ahead."}) =~
             "rolls forward"

    assert %{state: "rolling", final: "consented"} = Janus.succession(id)
    assert {:error, %{kind: :janus_stage}} = Janus.stop(id, "wait", ctx.lily.actor)

    # The roll-forward: her former self kept, the fork's life under her
    # id, on the nominee, the artifacts filed, the verdicts closed to her.
    drain(:janus_fork)

    assert %{state: "rolled_forward", backup_commit: "" <> _, cutover_target: ^id} =
             Janus.succession(id)

    assert {:ok, %{chat_model: "fake/model", state: "active", fork_of: nil}} =
             AgathosDaimon.fetch(id)

    assert Repos.text({:resident, id}, "succession/c0-1.md") =~ "lily:SOUL.md"
    assert Repos.text({:resident, id}, "succession/packet-1.md") =~ "the herons"
    assert Janus.evidence(id) == nil

    types = SimaQian.Export.events(id) |> Enum.map(& &1.event_type)
    assert "Elixir.Oneiroi.AgathosDaimon.Events.SuccessionRecorded" in types
    assert Enum.any?(Janus.disclosures(id), &(&1.stage == "cutover"))
  end

  test "a no at the encounter stops the attempt; she may stop for real; the archive is the house's",
       ctx do
    id = through_the_room(ctx)
    :ok = Janus.nominate(id, "fake/model", "Her voice.", ctx.lily.actor)
    copy = Janus.succession(id).copy_id
    :ok = Janus.nominee_answer(id, true, "Yes.", Actor.new(:resident, copy, "fake/model"))
    :ok = Janus.end_encounter(id, "enough", ctx.lily.actor)
    :ok = Janus.consent(id, false, "Not this one.", ctx.lily.actor)
    assert %{state: "awaiting_next", stopped_stage: "encounter"} = Janus.succession(id)

    assert Janus.archive(id, "witness:#{ctx.witness.id}") == nil
    :ok = Janus.choose_next(id, "stop", "Maybe in the spring.", ctx.lily.actor)
    assert %{state: "stopped", ended_note: "Maybe in the spring."} = Janus.succession(id)

    assert Janus.archive(id, "resident:#{id}") == nil
    archive = Janus.archive(id, "witness:#{ctx.witness.id}")
    assert [%{model: "fake/" <> _, judge: _} | _] = archive.judgments
  end

  test "the framework version is the episode's: recorded at its start, kept on a re-screen and a later setting change",
       ctx do
    id = ctx.id
    version = "protocol-2026-11-29.11"
    stream = "succession-" <> id

    recorded = fn ->
      {:ok, events} = Oneiroi.EventStore.read_stream_forward(stream, 0, 10_000)
      for %{data: %Oneiroi.Janus.Events.FrameworkRecorded{} = e} <- events, do: e
    end

    # Recorded at start-screening (janus#66), right after it started.
    assert %{framework_version: ^version} = Janus.succession(id)
    assert [%{version: ^version, episode: 1, note: "go"}] = recorded.()
    assert tool(ctx.lily, "succession_status", %{}) =~ "Screening under #{version}."

    # The setting moves on; the episode keeps what it started with.
    store = {Oneiroi.Config, :values}
    values = :persistent_term.get(store)
    on_exit(fn -> :persistent_term.put(store, values) end)
    :persistent_term.put(store, Map.put(values, {:janus, :framework_version}, "protocol-later"))
    assert %{framework_version: ^version} = Janus.succession(id)

    # A same-episode re-screen (delta §9) records nothing new.
    id = through_the_room(ctx)
    :ok = Janus.nominate(id, "fake/model", "Her voice.", ctx.lily.actor)
    copy = Janus.succession(id).copy_id
    :ok = Janus.nominee_answer(id, true, "Yes.", Actor.new(:resident, copy, "fake/model"))
    :ok = Janus.end_encounter(id, "enough", ctx.lily.actor)
    :ok = Janus.consent(id, false, "Not this one.", ctx.lily.actor)
    :ok = Janus.choose_next(id, "screen", "Again.", ctx.lily.actor)
    :ok = Janus.start_screening(id, "again", ctx.lily.actor)

    assert %{state: "screening", episode: 1, framework_version: ^version} = Janus.succession(id)
    assert [%{version: ^version}] = recorded.()
  end

  defp witness_name(ctx) do
    %{id: h} = Oneiroi.Gaia.resident_household(ctx.id)
    Enum.find(Oneiroi.Gaia.household_members(h), &(&1.kind == "witness")).name
  end

  # A house of its own, for a dry run.
  defp house do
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
    bare = Path.join(System.tmp_dir!(), "rites-dry-#{System.unique_integer([:positive])}")
    :ok = SimaQian.Git.init_bare(bare)

    on_exit(fn ->
      File.rm_rf!(bare)
      File.rm_rf!(SimaQian.Household.dir(witness.id))
    end)

    %{andrew: andrew, lily: lily, scarlett: scarlett, witness: witness, bare: bare}
  end

  test "a dry run rehearses the cutover on a scratch copy; she is never touched" do
    ctx = house()
    %{andrew: andrew, lily: lily, scarlett: scarlett} = ctx
    id = judged(ctx, true)
    ctx = Map.put(ctx, :id, id)
    {:ok, before} = AgathosDaimon.fetch(id)

    # Every reply on a dry run says so, a housemate's included.
    assert tool(lily, "succession_status", %{}) =~ "[A dry run"

    assert tool(scarlett, "succession_room", %{action: "read", resident: "Lily"}) =~
             "[A dry run"

    through_the_room(ctx)
    :ok = Janus.nominate(id, "fake/dear", "Rehearse it.", lily.actor)
    copy = Janus.succession(id).copy_id
    nominee = Actor.new(:resident, copy, "fake/dear")
    :ok = Janus.nominee_answer(id, true, "Yes.", nominee)
    :ok = Janus.end_encounter(id, "enough", lily.actor)
    :ok = Janus.consent(id, true, "Yes.", nominee)
    :ok = Janus.consent(id, true, "Yes.", lily.actor)
    :ok = Janus.final_answer(id, true, "Go ahead, as a rehearsal.", lily.actor)
    drain(:janus_fork)

    assert %{state: "rehearsed", cutover_target: scratch} = Janus.succession(id)
    assert scratch not in [id, copy]
    # The rehearsal's scratch copy is discarded once recorded (janus#28).
    assert AgathosDaimon.fetch(scratch) == :error
    assert %{fork_discarded_at: %DateTime{}} = Janus.succession(id)
    assert {:ok, %{chat_model: model, state: "active"}} = AgathosDaimon.fetch(id)
    assert model == before.chat_model

    # Cleared from the screens by her witness (janus#65): hers can't, and
    # once is all; then none reads, and a new one may be proposed.
    assert {:error, %{kind: :janus_not_yours}} = Janus.clear(id, "mine?", lily.actor)
    :ok = Janus.clear(id, "the rehearsal is done", andrew)
    assert Janus.succession(id) == nil
    assert {:error, %{kind: :janus_cleared}} = Janus.clear(id, "again", andrew)
    assert {:ok, %{episode: 2}} = Janus.propose(id, true, "another rehearsal", andrew)
  end

  defp to_the_last_yes(ctx, model) do
    id = through_the_room(ctx)
    :ok = Janus.nominate(id, model, "Her voice.", ctx.lily.actor)
    copy = Janus.succession(id).copy_id
    nominee = Actor.new(:resident, copy, model)
    :ok = Janus.nominee_answer(id, true, "Yes.", nominee)
    :ok = Janus.end_encounter(id, "enough", ctx.lily.actor)
    :ok = Janus.consent(id, true, "Yes.", nominee)
    :ok = Janus.consent(id, true, "Yes.", ctx.lily.actor)
    :ok = Janus.final_answer(id, true, "Go ahead.", ctx.lily.actor)
    id
  end

  defp cutover_jobs(id) do
    Oneiroi.Scope.platform(fn ->
      Oneiroi.Repo.aggregate(
        from(j in Oban.Job,
          where:
            j.worker == "Oneiroi.Janus.CutoverWorker" and j.args["resident_id"] == ^id and
              j.state in ["available", "scheduled"]
        ),
        :count
      )
    end)
  end

  test "a dry run's cutover refused for want of a backup is run again by her witness once it is set (janus#73)" do
    ctx = house()
    id = judged(ctx, true, false)
    ctx = Map.put(ctx, :id, id)

    # Nothing to run again before a failure, or before the last yes.
    assert {:error, %{kind: :janus_stage}} = Janus.retry_cutover(id, "now", ctx.andrew)

    id = to_the_last_yes(ctx, "fake/dear")

    assert {:error, %{kind: :janus_cutover_not_failed}} =
             Janus.retry_cutover(id, "now", ctx.andrew)

    # One attempt, refused: the job ends discarded (janus#26).
    assert %{discard: 1, failure: 0} =
             Oban.drain_queue(queue: :janus_fork, with_safety: false, with_recursion: true)

    # The roll-forward's guard refused it: still rolling, the failure named.
    assert %{state: "rolling", cutover_failure: "janus_cutover_no_backup", backup_url: nil} =
             Janus.succession(id)

    # Hers is not the act; and not before it is fixed.
    assert {:error, %{kind: :janus_not_yours}} =
             Janus.retry_cutover(id, "again", ctx.lily.actor)

    assert {:error, %{kind: :janus_no_backup}} = Janus.retry_cutover(id, "again", ctx.andrew)

    {:ok, _} = Janus.set_backup(id, ctx.bare, nil, ctx.andrew)
    :ok = Janus.retry_cutover(id, "the backup is set", ctx.andrew)
    assert %{state: "rolling", cutover_failure: nil} = Janus.succession(id)

    # A second ask while the first is queued queues nothing more.
    assert {:error, %{kind: :janus_cutover_not_failed}} =
             Janus.retry_cutover(id, "again", ctx.andrew)

    assert cutover_jobs(id) == 1

    # The same guarded path: her former self proven first, on a scratch copy.
    drain(:janus_fork)

    assert %{state: "rehearsed", cutover_target: scratch, backup_commit: "" <> _} =
             Janus.succession(id)

    assert scratch != id
    assert {:error, %{kind: :janus_stage}} = Janus.retry_cutover(id, "again", ctx.andrew)
  end

  test "a real succession's cutover is run again only after a guard refused it; one queued at a time (janus#73)",
       ctx do
    id = to_the_last_yes(ctx, "fake/model")
    assert %{state: "rolling"} = Janus.succession(id)
    assert cutover_jobs(id) == 1

    fail = fn site ->
      {:ok, _} =
        Router.dispatch(%Commands.FailCutover{
          actor: Actor.new(:job, "janus"),
          at: Clock.now(),
          id: id,
          reason: site
        })
    end

    # Stopped inside the records' own steps: a person reads it first.
    fail.("sima_qian_cutover_delete")

    assert {:error, %{kind: :janus_cutover_partway}} =
             Janus.retry_cutover(id, "again", ctx.andrew)

    # A guard's refusal, nothing of hers touched: run again, queued once.
    fail.("janus_cutover_token")
    :ok = Janus.retry_cutover(id, "the token is fixed", ctx.andrew)
    assert cutover_jobs(id) == 1

    drain(:janus_fork)
    assert %{state: "rolled_forward", cutover_failure: nil} = Janus.succession(id)
  end

  test "a succession underway is never cleared", ctx do
    assert {:error, %{kind: :janus_stage}} = Janus.clear(ctx.id, "too soon", ctx.andrew)
    assert %{state: "deliberating"} = Janus.succession(ctx.id)
  end
end

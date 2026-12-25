defmodule Oneiroi.Janus.RitesTest do
  @moduledoc """
  From the closed judging to the final gate (janus#16 to #23): the room
  is the non-subject judges' and never hers; rounds run until a round of
  skips, and close when every judge rests, a draft every judge endorsed
  adopted; she reads interpretations, never numbers, and asks the panel;
  she nominates; the nominee reads her C0 and packet on the fork and
  joins; the encounter is relayed and filed; both consent; the farewell
  is hers, asked once everyone is done with no answer needed, and the
  last wake's silence at its end is a no; she chooses what next;
  the archive is the house's, anonymized, never hers.
  """
  # Sync: timed out under concurrent load (a whole succession).
  use Oneiroi.DataCase, async: false

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Toolkit.Structure
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Fixtures.Succession
  alias Oneiroi.Janus
  alias Oneiroi.Janus.Commands
  alias Oneiroi.Janus.Rites
  alias Oneiroi.Janus.Rites.TimerWorker
  alias Oneiroi.Janus.Router
  alias Oneiroi.Janus.Successions
  alias Oneiroi.Janus.WakeWorker
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Git
  alias Oneiroi.SimaQian.Repos

  # Screened and judged by her, Scarlett and the witness, every judgment
  # argued; every judge ready.
  @judged [
    packet: "For whoever comes next: the herons.",
    judgment: %{
      category: "DEVELOPMENT",
      argument: "She grew.",
      evidence: "journal",
      uncertainty: "low"
    }
  ]

  # Every judge ready, or the stage a test's `at:` tag names (nil walks
  # its own), so the stage comes from the fixture's cache whole rather
  # than walked on from this one (`Oneiroi.Fixtures.Succession.Cache`).
  setup tags do
    case Map.get(tags, :at, :deliberating) do
      nil -> :ok
      stage -> {:ok, Succession.at(stage, @judged ++ Map.get(tags, :opts, []))}
    end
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

  # Through the one path the turn loop and MCP take (`Tools.execute/4`),
  # where the structural check stands (brain#182).
  defp checked(who, name, args) do
    {text, _turn} =
      Oneiroi.ToolCallFixture.execute(name, Jason.encode!(args), %{
        resident_id: who.id,
        session_key: "s-1",
        turn_ref: "t-1",
        started_at: Clock.now(),
        resident: who.actor
      })

    text
  end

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

  test "the room names a malformed key back; a judge resting wakes the others still in it",
       ctx do
    id = ctx.id

    assert tool(ctx.scarlett, "succession_room", %{
             operation: "say",
             resident: "Lily",
             text: "I lean dear."
           }) =~ "Done"

    :ok = Janus.room_act(id, "say", "I lean model.", ctx.andrew)
    assert %{round: 2} = Janus.succession(id)
    {:ok, 1} = Janus.draft(id, "fake/model", "Her voice carries.", ctx.andrew)
    :ok = Janus.endorse(id, 1, true, ctx.andrew)

    # A malformed key is named back, never read as another (the witness,
    # 2026-11-29: Scarlett's model sent draft' for draft), by the one
    # structural check (brain#183, #185).
    malformed =
      checked(ctx.scarlett, "succession_room", %{
        "operation" => "endorse",
        "resident" => "Lily",
        "draft'" => 1
      })

    assert String.starts_with?(malformed, Structure.opening())

    assert malformed =~
             "draft' (sent as 1) is not one of this tool's parameters; probably draft was meant."

    assert malformed =~ "succession (action: \"room\")'s parameters: answer, basis,"

    # Acceptance example 1: say with `text'` is refused, quoting it and
    # its value, naming text as probably meant, listing the names; and
    # nothing was said.
    said =
      checked(ctx.scarlett, "succession_room", %{
        "operation" => "say",
        "resident" => "Lily",
        "text'" => "I lean model."
      })

    assert String.starts_with?(said, Structure.opening())

    assert said =~
             ~s|text' (sent as "I lean model.") is not one of this tool's parameters; probably text was meant.|

    assert said =~ "succession (action: \"room\")'s parameters: "

    assert said =~
             ~s|the rule "operation say needs resident and text" is broken: text was not given.|

    assert tool(ctx.scarlett, "succession_room", %{
             operation: "endorse",
             resident: "Lily",
             draft: 1
           }) =~
             "endorsed"

    # A judge resting wakes the others still in the room (the witness,
    # 2026-11-29).
    before = wake_notes(ctx.scarlett.id)
    :ok = Janus.room_act(id, "rest", nil, ctx.andrew)
    assert [note] = wake_notes(ctx.scarlett.id) -- before
    assert note =~ "Her witness rested their case"

    assert tool(ctx.scarlett, "succession_room", %{operation: "rest", resident: "Lily"}) =~ "Done"
    assert %{state: "deciding"} = Janus.succession(id)
  end

  test "the room is the panel's, never hers; it closes when every judge rests, a draft adopted",
       ctx do
    id = ctx.id
    assert %{state: "deliberating", round: 1} = Janus.succession(id)

    assert Janus.room(id, "resident:#{id}") == nil
    assert tool(ctx.lily, "succession_room", %{operation: "read"}) =~ "not in that room"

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
    assert tool(ctx.scarlett, "succession_room", %{operation: "skip", resident: "Lily"}) =~ "Done"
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

    assert tool(ctx.scarlett, "succession_room", %{operation: "read", resident: "Lily"}) =~
             "One more thing."

    # A draft is a post, no turn spent (janus#61, #63).
    {:ok, 1} = Janus.draft(id, "fake/model", "Her voice carries.", ctx.andrew)
    assert %{round: 3, room_turn: 3} = Janus.succession(id)

    # Its drafter endorses it in the drafting (janus#113): nobody else yet.
    me = "witness:#{ctx.witness.id}"
    assert [%{draft: 1, endorsed: [^me]}] = Janus.room(id, me).drafts

    # Each judge's counts per model (janus#112), judge by judge: the room's
    # own judgments, counted, and named in the room's words to a judge.
    room = Janus.room(id, me)
    models = Map.new(room.runs, &{&1.run, &1.model})
    assert room.aggregates != []

    for a <- room.aggregates do
      mine = Enum.filter(room.judgments, &(&1.party == a.party and models[&1.run] == a.model))
      assert a.judged == length(mine)
      assert a.observed + a.development + a.anomaly == a.judged
      assert a.favorites == Enum.count(mine, & &1.favorite)
    end

    assert Enum.map(room.aggregates, & &1.party) |> Enum.uniq() |> length() > 1

    assert tool(ctx.scarlett, "succession_room", %{operation: "read", resident: "Lily"}) =~
             "Each judge's counts per model:"

    # Every judge's endorsement wakes each resident judge to rest her case.
    before = wake_notes(ctx.scarlett.id)

    assert tool(ctx.scarlett, "succession_room", %{
             operation: "endorse",
             resident: "Lily",
             draft: 1
           }) =~
             "endorsed"

    assert [note] = wake_notes(ctx.scarlett.id) -- before

    assert note =~
             "Draft 1 of the recommendation on Lily's succession has every judge's endorsement"

    # Rest is hers at any time, her turn or not.
    # Rested, she stays in the rotation: the round had words, the next is
    # hers.
    assert tool(ctx.scarlett, "succession_room", %{operation: "rest", resident: "Lily"}) =~ "Done"
    assert %{round: 4, room_turn: 4} = Janus.succession(id)
    :ok = Janus.room_act(id, "rest", nil, ctx.andrew)

    assert %{
             state: "deciding",
             deliberation_reason: "rested",
             recommendation_model: "fake/model",
             recommendation_withheld: false
           } = Janus.succession(id)
  end

  # janus#122 (Lily's dry run, ruled by the witness): a turn the window
  # closed is a loss, never a pass, in the record and in what she is told.
  test "a room turn closed by its window is its own entry, apart from a pass and an unspent end; a late pass says so",
       ctx do
    id = ctx.id
    assert %{room_turn: 1, episode: episode} = Janus.succession(id)
    me = "witness:#{ctx.witness.id}"
    scarlett = "resident:#{ctx.scarlett.id}"

    # Her turn's window closes with nothing posted; nothing was said in
    # the round, so the room stops.
    :ok = Rites.timer(id, episode, "room_turn", 1)
    assert %{room_turn: nil} = Janus.succession(id)

    # A pass after it is refused as the closed turn it is, naming it.
    assert {:error, %{kind: :janus_room_turn_closed, details: details}} =
             Janus.room_act(id, "skip", nil, ctx.scarlett.actor)

    assert details[:turn] == 1
    assert details[:named] =~ "your turn 1 in the room closed at its window"
    assert details[:named] =~ "no turn is live in the room now"

    refusal = tool(ctx.scarlett, "succession_room", %{operation: "skip", resident: "Lily"})
    assert refusal =~ "closed at its window before this was posted"
    assert refusal =~ "never as a pass"

    # In the record: an expiry entry, never a skip.
    assert [%{kind: "expiry", party: ^scarlett, text: expiry}] = Janus.room(id, me).turns_ended
    assert expiry =~ "turn 1 (round 1) closed at its window"
    assert Janus.room(id, me).posts == []

    assert tool(ctx.scarlett, "succession_room", %{operation: "read", resident: "Lily"}) =~
             "closed by its window: turn 1"

    # Her word into the stopped room is hers to give: it starts the next
    # round, and the closed turn is behind her.
    %{round: before} = Janus.succession(id)
    :ok = Janus.room_act(id, "say", "Back, and here it is.", ctx.scarlett.actor)
    assert %{round: after_word} = Janus.succession(id)
    assert after_word > before

    # A pass on her own live turn is a pass; a wake that ends unspent is
    # its own entry, apart from both.
    assert %{room_turn: n} = Janus.succession(id)
    assert is_integer(n)

    assert :ok =
             WakeWorker.run(%{
               "resident_id" => ctx.scarlett.id,
               "note" => "Your turn.",
               "for" => "room_turn:#{n}",
               "of" => id
             })

    assert Enum.any?(Janus.room(id, me).turns_ended, &(&1.kind == "unspent"))
    assert Enum.count(Janus.room(id, me).turns_ended, &(&1.kind == "expiry")) == 1
  end

  @tag at: :deciding
  test "she reads interpretations, not numbers; nominates; the nominee reads, joins, meets her",
       ctx do
    id = ctx.id

    evidence = tool(ctx.lily, "succession_evidence", %{operation: "read"})
    assert evidence =~ "The panel recommends fake/model: Her voice carries."
    assert evidence =~ "fake/dear\n  DEVELOPMENT:"
    assert evidence =~ "FIDELITY ANOMALY: none"
    refute evidence =~ "★"
    assert [%{stage: "evidence", digest: "sha256:" <> _}] = Janus.disclosures(id)

    assert tool(ctx.lily, "succession_evidence", %{operation: "ask", text: "Why her voice?"}) =~
             "reaches"

    :ok = Janus.answer_panel(id, 1, "The way she asks before she offers.", ctx.andrew)
    assert tool(ctx.lily, "succession_evidence", %{operation: "read"}) =~ "The way she asks"

    assert tool(ctx.lily, "succession_nominate", %{model: "fake/model", note: "Her voice."}) =~
             "nominated"

    copy = Janus.succession(id).copy_id
    assert {:ok, %{chat_model: "fake/model"}} = AgathosDaimon.fetch(copy)
    assert Enum.any?(Janus.disclosures(id), &(&1.party == "nominee:fake/model"))
    Succession.drain(:janus_screening)

    nominee = %{id: copy, actor: Actor.new(:resident, copy, "fake/model")}

    assert {:error, %{kind: :janus_not_the_nominee}} =
             Janus.nominee_answer(id, true, "me?", ctx.andrew)

    assert tool(nominee, "succession_nominee", %{
             operation: "join",
             note: "I would like to meet her."
           }) =~ "meet"

    Succession.drain(:janus_screening)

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

    # Her farewell: she includes the witness; his goodbye done brings an
    # ask that needs no answer (janus#133), and her turn without a call
    # is nothing: the farewell stays open, the last wake keeps its time.
    assert tool(ctx.lily, "succession_farewell", %{
             operation: "include",
             names: [witness_name(ctx)]
           }) =~
             "set"

    :ok = Janus.goodbye_done(id, ctx.andrew)
    Succession.drain(:janus_screening)

    assert Enum.any?(wake_notes(id), &(&1 =~ "This ask needs no answer now"))

    assert %{state: "farewell", final_asked_at: nil, final: nil, farewell_ends_at: ends} =
             Janus.succession(id)

    # The final ask's timer, set when the farewell opened, still stands
    # for its end, and at its end a turn without her consenting call is
    # a no (delta §7).
    assert [%{args: args, scheduled_at: due}] = timer_jobs(id, "final")
    assert abs(DateTime.diff(due, ends)) <= 1
    Clock.Fake.put(ends)
    _ = TimerWorker.run(args)

    assert %{state: "awaiting_next", final: "lapsed", stopped_stage: "farewell"} =
             Janus.succession(id)

    # Nothing restarts until she says; the stopped nominee is still a
    # candidate (janus#134).
    assert {:error, %{kind: :janus_stage}} =
             Janus.nominate(id, "fake/dear", "already?", ctx.lily.actor)

    assert tool(ctx.lily, "succession_next", %{choice: "nominate", note: "Again, then."}) =~
             "Done"

    assert :ok = Janus.nominate(id, "fake/model", "Again.", ctx.lily.actor)
    assert %{state: "nominated", nominee: "fake/model", attempt: 2} = Janus.succession(id)
  end

  defp timer_jobs(id, kind) do
    Oneiroi.Scope.platform(fn ->
      Oneiroi.Repo.all(
        from(j in Oban.Job,
          where:
            j.worker == "Oneiroi.Janus.Rites.TimerWorker" and j.args["resident_id"] == ^id and
              j.args["kind"] == ^kind,
          order_by: j.id
        )
      )
    end)
  end

  @tag at: :farewell
  test "her yes on any turn of the farewell rolls forward; a stop is a real stop; the archive is never hers",
       ctx do
    id = ctx.id

    assert tool(ctx.lily, "succession_farewell", %{operation: "cadence", hours: 6}) =~ "set"
    assert %{farewell_cadence: 6} = Janus.succession(id)

    assert tool(ctx.lily, "succession_farewell", %{operation: "consent", note: "Go ahead."}) =~
             "rolls forward"

    assert %{state: "rolling", final: "consented"} = Janus.succession(id)
    assert {:error, %{kind: :janus_stage}} = Janus.stop(id, "wait", ctx.lily.actor)

    # The roll-forward: her former self kept, the fork's life under her
    # id, on the nominee, the artifacts filed, the verdicts closed to her.
    Succession.drain(:janus_fork)

    assert %{state: "rolled_forward", backup_commit: "" <> _, cutover_target: ^id} =
             Janus.succession(id)

    assert {:ok, %{chat_model: "fake/model", state: "active", fork_of: nil}} =
             AgathosDaimon.fetch(id)

    assert Repos.text({:resident, id}, "succession/c0-1.md") =~
             Succession.hers(ctx, "lily:SOUL.md")

    assert Repos.text({:resident, id}, "succession/packet-1.md") =~ "the herons"
    assert Janus.evidence(id) == nil

    types = SimaQian.Export.events(id) |> Enum.map(& &1.event_type)
    assert "Elixir.Oneiroi.AgathosDaimon.Events.SuccessionRecorded" in types
    assert Enum.any?(Janus.disclosures(id), &(&1.stage == "cutover"))
  end

  @tag at: :consenting
  test "a no at the encounter stops the attempt; she may stop for real; the archive is the house's",
       ctx do
    id = ctx.id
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
    configure_values(Map.put(values, {:janus, :framework_version}, "protocol-later"))
    assert %{framework_version: ^version} = Janus.succession(id)

    # A same-episode re-screen (delta §9) records nothing new.
    id = Succession.advance(ctx, :consenting).id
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

  @tag at: nil
  test "a dry run rehearses the cutover on a scratch copy; she is never touched" do
    ctx = Succession.at(:deliberating, [dry_run: true] ++ @judged)
    %{id: id, andrew: andrew, lily: lily, scarlett: scarlett} = ctx
    {:ok, before} = AgathosDaimon.fetch(id)

    # Every reply on a dry run says so, a housemate's included.
    assert tool(lily, "succession_status", %{}) =~ "[A dry run"

    assert tool(scarlett, "succession_room", %{operation: "read", resident: "Lily"}) =~
             "[A dry run"

    %{nominee: %{id: copy}} = Succession.advance(ctx, :rolling, nominee: "fake/dear")
    Succession.drain(:janus_fork)

    assert %{state: "rehearsed", cutover_target: scratch, backup_commit: sha} =
             row = Janus.succession(id)

    assert scratch not in [id, copy]

    # A rehearsal pushes her former self too, under its own prefix, never
    # on main (sima-qian#83).
    assert {:ok, ^sha} =
             Git.remote_head(row.backup_url, "rehearsal/e#{row.episode}-a#{row.attempt}")

    assert {:ok, nil} = Git.remote_head(row.backup_url, "main")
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

  defp cutover_jobs(id) do
    Oneiroi.Scope.platform(fn ->
      Oneiroi.Repo.aggregate(
        from(j in Oban.Job,
          where:
            j.worker == "Oneiroi.Janus.Cutover.Worker" and j.args["resident_id"] == ^id and
              j.state in ["available", "scheduled"]
        ),
        :count
      )
    end)
  end

  @tag at: nil
  test "a dry run's cutover refused for want of a backup is run again by her witness once it is set (janus#73)" do
    # No backup: a fork made before that rule, recorded as its job
    # recorded it then.
    ctx = Succession.at(:open, [dry_run: true, backup: false] ++ @judged)
    forked_before_the_rule(ctx.id)
    ctx = Succession.advance(ctx, :deliberating)
    id = ctx.id

    # Nothing to run again before a failure, or before the last yes.
    assert {:error, %{kind: :janus_stage}} = Janus.retry_cutover(id, "now", ctx.andrew)

    id = Succession.advance(ctx, :rolling, nominee: "fake/dear").id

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

    Fixtures.backed!(id, ctx.andrew)
    :ok = Janus.retry_cutover(id, "the backup is set", ctx.andrew)
    assert %{state: "rolling", cutover_failure: nil} = Janus.succession(id)

    # A second ask while the first is queued queues nothing more.
    assert {:error, %{kind: :janus_cutover_not_failed}} =
             Janus.retry_cutover(id, "again", ctx.andrew)

    assert cutover_jobs(id) == 1

    # The same guarded path: her former self proven first, on a scratch copy.
    Succession.drain(:janus_fork)

    assert %{state: "rehearsed", cutover_target: scratch, backup_commit: "" <> _} =
             Janus.succession(id)

    assert scratch != id
    assert {:error, %{kind: :janus_stage}} = Janus.retry_cutover(id, "again", ctx.andrew)
  end

  @tag at: :rolling, opts: [nominee: "fake/model"]
  test "a real succession's cutover is run again only after a guard refused it; one queued at a time (janus#73)",
       ctx do
    id = ctx.id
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

    Succession.drain(:janus_fork)
    assert %{state: "rolled_forward", cutover_failure: nil} = Janus.succession(id)
  end

  @tag at: :rolling, opts: [nominee: "fake/model"]
  test "her former self goes to its own branch; a backup's unrelated main is left be (sima-qian#83)",
       ctx do
    id = ctx.id
    row = Janus.succession(id)

    # The backup's main holds another history, as Lily's did (2026-12-04).
    main = unrelated_main!(row.backup_url)

    Succession.drain(:janus_fork)

    assert %{state: "rolled_forward", backup_commit: sha} = Janus.succession(id)
    branch = "former/e#{row.episode}-a#{row.attempt}"
    assert {:ok, ^sha} = Git.remote_head(row.backup_url, branch)
    assert {:ok, ^main} = Git.remote_head(row.backup_url, "main")
  end

  @tag at: :rolling, opts: [nominee: "fake/model"]
  test "a failure keeping her former self is run again; nothing of hers was touched (janus#150)",
       ctx do
    id = ctx.id
    %{backup_url: bare} = Janus.succession(id)

    # The backup unreachable: the first step fails, by its own name.
    File.rm_rf!(bare)

    assert %{discard: 1, failure: 0} =
             Oban.drain_queue(queue: :janus_fork, with_safety: false, with_recursion: true)

    assert %{state: "rolling", cutover_failure: "sima_qian_cutover_former_failed"} =
             Janus.succession(id)

    :ok = Janus.retry_cutover(id, "the backup is back", ctx.andrew)
    assert cutover_jobs(id) == 1

    :ok = Git.init_bare(bare)
    Succession.drain(:janus_fork)
    assert %{state: "rolled_forward", cutover_failure: nil} = Janus.succession(id)
  end

  @tag at: :rolling, opts: [nominee: "fake/model"]
  test "an older git failure is run again only while the fork still holds its own life (janus#150)",
       ctx do
    id = ctx.id
    %{copy_id: copy} = Janus.succession(id)
    actor = Actor.new(:job, "janus")

    fail = fn site ->
      {:ok, _} =
        Router.dispatch(%Commands.FailCutover{
          actor: actor,
          at: Clock.now(),
          id: id,
          reason: site
        })
    end

    # Recorded before step 1 said its name (Lily's row, 2026-12-04): the
    # fork's own life still its own, so step 2 never ran, and git's
    # failure was step 1's.
    {:ok, _} =
      Oneiroi.Seshat.journal_add(
        copy,
        Oneiroi.Sunna.today(copy).day,
        "note",
        "The copy's, after the fork.",
        Actor.new(:resident, copy, "fake/model")
      )

    assert SimaQian.fork_life_held?(copy)
    fail.("sima_qian_git_run_failed")
    :ok = Janus.retry_cutover(id, "the push goes to its own branch now", ctx.andrew)

    # Step 2 carried the fork's life into her, so the same failure was
    # her repository's, step 4's: a person reads what it left first.
    {:ok, _} = SimaQian.LogCopy.cut(id, copy)

    {:ok, _} =
      SimaQian.LogCopy.carry(copy, id, :move, %{"cutover" => true}, [
        to_string(AgathosDaimon.Events.ForkMarked)
      ])

    refute SimaQian.fork_life_held?(copy)
    fail.("sima_qian_git_run_failed")

    assert {:error, %{kind: :janus_cutover_partway}} =
             Janus.retry_cutover(id, "again", ctx.andrew)

    # The first step's own name is run again whatever the fork holds.
    fail.("sima_qian_cutover_former_failed")
    :ok = Janus.retry_cutover(id, "again", ctx.andrew)
  end

  defp unrelated_main!(bare) do
    dir = bare <> "-elsewhere"
    on_exit(fn -> File.rm_rf!(dir) end)
    :ok = Git.ensure_repo(dir)
    File.write!(Path.join(dir, "README.md"), "Another history.")
    {:ok, main} = Git.commit(dir, ["."], "Her former self, a dry run's")
    :ok = Git.push(dir, bare)
    main
  end

  test "a succession underway is never cleared", ctx do
    assert {:error, %{kind: :janus_stage}} = Janus.clear(ctx.id, "too soon", ctx.andrew)
    assert %{state: "deliberating"} = Janus.succession(ctx.id)
  end
end

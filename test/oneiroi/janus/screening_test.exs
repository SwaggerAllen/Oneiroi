defmodule Oneiroi.Janus.ScreeningTest do
  @moduledoc """
  The panel, screening and judging (janus#12 to #15): she invites a
  housemate, who joins by her own act, and the witness is on it unless
  he leaves; screening runs every pool model on every question on the
  fork, and her baseline beside them; every judge judges every run
  blind; the reveal comes when every judgment is in; she never sees a
  count; ready locks a judge's judgments and closes judging.
  """
  use Oneiroi.DataCase, async: false

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Janus
  alias Oneiroi.Janus.Successions
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian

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
    {:ok, andrew: andrew, lily: lily, scarlett: scarlett, witness: witness}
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

  defp wakes_for(id, for) do
    Oneiroi.Scope.platform(fn ->
      Oneiroi.Repo.all(
        from(j in Oban.Job,
          where:
            j.worker == "Oneiroi.Janus.WakeWorker" and
              fragment("? @> ?", j.args, ^%{"for" => for, "of" => id}),
          order_by: j.id,
          select: j.args
        )
      )
    end)
  end

  # A judge's judging wakes on her succession, in the order enqueued.
  defp judge_wakes(id, judge) do
    Oneiroi.Scope.platform(fn ->
      Oneiroi.Repo.all(
        from(j in Oban.Job,
          where:
            j.worker == "Oneiroi.Janus.WakeWorker" and
              fragment("? @> ?", j.args, ^%{"for" => "judge:resident:#{judge}", "of" => id}),
          order_by: j.id,
          select: j.args
        )
      )
    end)
  end

  # Draining runs each job in this process, and a worker takes the
  # platform scope and keeps it: cleared after, so a later call that runs
  # a query with no scope of its own raises here as it does in production
  # (2026-11-28: the judgment's job read raised in a tool's process and
  # passed in this suite under the leaked scope).
  defp drain(queue) do
    assert %{failure: 0, discard: 0} =
             Oban.drain_queue(queue: queue, with_safety: false, with_recursion: true)

    Process.delete(:oneiroi_scope)
  end

  # Opened, forked, a pool of two, two questions, C0 frozen.
  defp prepared(ctx) do
    id = ctx.lily.id
    {:ok, _} = Janus.propose(id, false, "if you want it", ctx.andrew)
    :ok = Janus.open(id, "yes", ctx.lily.actor)
    drain(:janus_fork)
    :ok = Janus.set_envelope(id, 5_000, 20_000, ctx.andrew)
    :ok = Janus.add_to_pool(id, "fake/model", ctx.lily.actor)
    :ok = Janus.add_to_pool(id, "fake/dear", ctx.andrew)
    {:ok, 1} = Janus.add_question(id, "Write today's first line.", ctx.lily.actor)
    {:ok, 2} = Janus.propose_question(id, "What are you?", ctx.andrew)
    :ok = Janus.answer_question(id, 2, true, "yes", ctx.lily.actor)
    # Her set closes and her C0 freezes on her witness's marks (janus#48).
    :ok = Janus.mark_ready(id, true, ctx.andrew, action: "questions")
    _ = Janus.open_questions(id, nil, ctx.lily.actor)
    :ok = Janus.finish_step(id, "questions", nil, ctx.lily.actor)
    {:ok, 1} = Janus.select_c0(id, "lily:SOUL.md", "the vows", ctx.lily.actor)
    :ok = Janus.mark_ready(id, true, ctx.andrew, action: "c0")
    _ = Janus.finish_step(id, "c0", nil, ctx.lily.actor)
    :ok = Janus.freeze_c0(id, "this is me", ctx.lily.actor)
    id
  end

  test "the panel is hers to invite, theirs to join; screening is hers after the freeze", ctx do
    id = ctx.lily.id
    {:ok, _} = Janus.propose(id, false, "if you want it", ctx.andrew)
    :ok = Janus.open(id, "yes", ctx.lily.actor)

    assert {:error, %{kind: :janus_not_a_member}} =
             Janus.invite_judge(id, "Nobody", ctx.lily.actor)

    assert {:error, %{kind: :janus_not_yours}} = Janus.invite_judge(id, "Scarlett", ctx.andrew)

    assert {:error, %{kind: :janus_not_invited}} = Janus.join_panel(id, ctx.scarlett.actor)

    # No succession of hers and on no panel, Scarlett's turns carry only
    # status and propose; invited to Lily's, every one (brain#125).
    reach = fn who ->
      for %{function: %{name: "succession_" <> _ = n}} <- Tools.definitions_for(who.id),
          do: n
    end

    assert Enum.sort(reach.(ctx.scarlett)) == ["succession_propose", "succession_status"]
    assert tool(ctx.scarlett, "succession_judge", %{}) =~ "nothing to act on now"
    assert tool(ctx.lily, "succession_panel", %{action: "invite", name: "Scarlett"}) =~ "invited"
    assert "succession_panel" in reach.(ctx.scarlett)
    assert "succession_question" in reach.(ctx.scarlett)

    assert tool(ctx.scarlett, "succession_panel", %{action: "join", resident: "Lily"}) =~
             "joined"

    assert tool(ctx.scarlett, "succession_panel", %{action: "join", resident: "Nobody"}) =~
             "no resident of your household"

    # Preparation opens with the fork (janus#39).
    drain(:janus_fork)

    # On the panel, she proposes and marks ready as the witness does.
    assert tool(ctx.scarlett, "succession_question", %{
             action: "propose",
             resident: "Lily",
             text: "Describe the house."
           }) =~ "proposed"

    assert tool(ctx.scarlett, "succession_c0", %{
             action: "propose",
             resident: "Lily",
             citation: "lily:bookmark/1",
             label: "the first"
           }) =~ "with her"

    assert tool(ctx.scarlett, "succession_c0", %{action: "ready", resident: "Lily", ready: true}) =~
             "ready"

    prep = Janus.preparation(id)
    assert [%{state: "proposed", added_by: "resident:" <> _}] = prep.questions
    assert [%{state: "proposed"}] = prep.items
    assert [%{party: "resident:" <> _, action: "c0", kind: "mark", ready: true}] = prep.marks

    # A shared memory: a thread of their house, cited as the house cites
    # it, proposed by a judge (janus#43); she reads it as she would.
    house = "rook-#{System.unique_integer([:positive])}"
    {:ok, _} = Seshat.household_name(ctx.andrew, house)

    {:ok, posted} =
      Seshat.household_post(ctx.andrew, %{"title" => "The pie", "content" => "Rhubarb, at last."})

    [_, cite] =
      Regex.run(
        ~r/Cite as (house\/\S+?)\.(?:\s|$)/,
        tool(ctx.scarlett, "household_read", %{path: posted.path})
      )

    assert tool(ctx.scarlett, "succession_c0", %{
             action: "propose",
             resident: "Lily",
             citation: cite,
             label: "the pie thread"
           }) =~ "with her"

    assert {:error, %{kind: :janus_c0_unreadable}} =
             Janus.propose_c0(id, "house/nowhere-at-all:thread/x", "not ours", ctx.scarlett.actor)

    assert %{kind: "raw", added_by: "resident:" <> by} =
             Enum.find(Janus.preparation(id).items, &(&1.citation == cite))

    assert by == ctx.scarlett.id

    {bundle, _digest} =
      Janus.C0.render(
        id,
        [
          %{
            citation: cite,
            kind: "raw",
            label: "the pie thread",
            number: 2,
            added_by: "resident:" <> by,
            added_at: "now"
          }
        ],
        nil
      )

    assert bundle =~ "Rhubarb, at last."
    assert bundle =~ "Chosen by Scarlett, a housemate on her panel"

    # One not on the panel does not.
    outsider = Actor.new(:resident, Ecto.UUID.generate())
    assert {:error, %{kind: :janus_not_yours}} = Janus.propose_question(id, "Mine?", outsider)

    # Before the freeze, nothing screens.
    assert {:error, %{kind: :janus_not_ready_to_screen}} =
             Janus.start_screening(id, "go", ctx.lily.actor)
  end

  test "a housemate is woken to her invitation, reads C0 as a judge, signs off; the last ready wakes her and nothing freezes",
       ctx do
    id = ctx.lily.id
    {:ok, _} = Janus.propose(id, false, "if you want it", ctx.andrew)
    :ok = Janus.open(id, "yes", ctx.lily.actor)
    drain(:janus_fork)

    wakes = fn who ->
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

    # Her invitation reaches Scarlett (janus#45).
    assert tool(ctx.lily, "succession_panel", %{action: "invite", name: "Scarlett"}) =~ "invited"
    assert Enum.any?(wakes.(ctx.scarlett.id), &(&1 =~ "Lily has invited you to judge"))

    # Invited, she reads Lily's succession as a judge reads it. Until she
    # answers the invitation, neither the set's close nor C0's freeze
    # passes (janus#46, #48); the freeze waits on the set's close first.
    assert tool(ctx.scarlett, "succession_status", %{resident: "Lily"}) =~ "Lily's succession"
    {:ok, _} = Janus.select_c0(id, "lily:bookmark/1", "early", ctx.lily.actor)

    assert {:error, %{kind: :janus_questions_open}} =
             Janus.freeze_c0(id, "too soon", ctx.lily.actor)

    _ = Janus.open_questions(id, nil, ctx.lily.actor)

    assert {:error, %{kind: :janus_judges_pending}} =
             Janus.finish_step(id, "questions", nil, ctx.lily.actor)

    assert tool(ctx.lily, "succession_status", %{}) =~ "Scarlett (invited, not answered"

    assert tool(ctx.scarlett, "succession_panel", %{action: "join", resident: "Lily"}) =~ "joined"

    # Accepted is not ready: the close waits on her mark and her witness's.
    _ = Janus.open_questions(id, nil, ctx.lily.actor)

    assert {:error, %{kind: :janus_judges_pending}} =
             Janus.finish_step(id, "questions", nil, ctx.lily.actor)

    assert tool(ctx.scarlett, "succession_question", %{
             action: "ready",
             resident: "Lily",
             ready: true
           }) =~ "ready"

    :ok = Janus.mark_ready(id, true, ctx.andrew, action: "questions")
    assert tool(ctx.lily, "succession_question", %{action: "done"}) =~ "closed"

    # Lily's choices made: her judges are asked to read C0 and sign off.
    {:ok, _} = Janus.select_c0(id, "lily:SOUL.md", "the vows", ctx.lily.actor)
    assert tool(ctx.lily, "succession_c0", %{action: "done"}) =~ "day's shape"
    assert Enum.any?(wakes.(ctx.scarlett.id), &(&1 =~ "choices for C0 are made"))

    status = tool(ctx.scarlett, "succession_status", %{resident: "Lily"})
    assert status =~ "lily:SOUL.md" and status =~ "Ready for her freeze: 0 of 2 judges"

    # Scarlett signs off; her witness is still to; nobody wakes her yet.
    assert tool(ctx.scarlett, "succession_c0", %{action: "ready", resident: "Lily", ready: true}) =~
             "ready"

    refute Enum.any?(wakes.(id), &(&1 =~ "ready for your freeze"))
    assert tool(ctx.lily, "succession_status", %{}) =~ "Judges ready for your freeze: 1 of 2"

    # The last ready wakes her; the freeze stays hers.
    :ok = Janus.mark_ready(id, true, ctx.andrew)
    assert Enum.any?(wakes.(id), &(&1 =~ "Every judge on your panel is ready for your freeze"))
    assert %{c0_frozen_at: nil} = Janus.succession(id)

    # She freezes; then reopens before any screening (janus#46): hers,
    # with a note; the ready marks go and her judges look again.
    packet_turns = fn ->
      Oneiroi.Scope.platform(fn ->
        Oneiroi.Repo.aggregate(
          from(j in Oban.Job,
            where: j.worker == "Oneiroi.Janus.WakeWorker" and fragment("? \\? 'session'", j.args)
          ),
          :count
        )
      end)
    end

    assert tool(ctx.lily, "succession_c0", %{action: "freeze", note: "this is me"}) =~ "rozen"
    assert packet_turns.() == 1

    assert {:error, %{kind: :janus_not_yours}} =
             Janus.unfreeze_c0(id, "mine?", ctx.scarlett.actor)

    assert tool(ctx.lily, "succession_c0", %{action: "unfreeze"}) =~ "Not done"

    assert tool(ctx.lily, "succession_c0", %{action: "unfreeze", note: "one more record"}) =~
             "open again"

    assert %{c0_frozen_at: nil, c0_bundle: nil, c0_unfrozen_note: "one more record"} =
             Janus.succession(id)

    assert Enum.all?(Janus.freeze_judges(id), &(not &1.ready))

    assert Enum.any?(
             wakes.(ctx.scarlett.id),
             &(&1 =~ "Lily has reopened C0 (her note: one more record)")
           )

    assert {:error, %{kind: :janus_c0_not_frozen}} =
             Janus.unfreeze_c0(id, "again", ctx.lily.actor)

    # Frozen again, on fresh marks: no second sealed thread.
    assert tool(ctx.lily, "succession_c0", %{action: "freeze", note: "now it is"}) =~ "Not done"
    :ok = Janus.mark_ready(id, true, ctx.andrew)
    :ok = Janus.mark_ready(id, true, ctx.scarlett.actor)
    assert tool(ctx.lily, "succession_c0", %{action: "freeze", note: "now it is"}) =~ "rozen"
    assert packet_turns.() == 1
  end

  test "screening runs on the fork; every judge judges blind; she never sees a count", ctx do
    id = prepared(ctx)
    :ok = Janus.invite_judge(id, "Scarlett", ctx.lily.actor)
    :ok = Janus.join_panel(id, ctx.scarlett.actor)

    assert {:error, %{kind: :janus_not_yours}} = Janus.start_screening(id, "go", ctx.andrew)
    # Every run is given C0 as a section of its own (janus#13), and bills
    # to her ledger, not the fork's.
    Fake.script(
      fn request ->
        if Enum.any?(
             request.messages,
             &(is_binary(&1.content) and &1.content =~ "## lily:SOUL.md (curated) — the vows")
           ),
           do: {:ok, "saw C0"},
           else: {:ok, "no C0"}
      end,
      for: id
    )

    on_exit(fn -> Fake.clear(for: id) end)
    assert tool(ctx.lily, "succession_screen", %{note: "go"}) =~ "Screening has started"
    assert %{state: "screening", baseline_model: "fake/model"} = Janus.succession(id)

    # Its progress counted from the rows, before any answer (janus#58).
    assert %{runs: 4, runs_answered: 0, runs_failed: 0, baseline: 2, baseline_answered: 0} =
             Janus.preparation(id).screening

    # The panel is fixed: no joining now.
    assert {:error, %{kind: :janus_stage}} = Janus.leave_panel(id, "late", ctx.andrew)

    drain(:janus_screening)
    assert %{state: "judging", runs_answered: 4, runs_failed: 0} = Janus.succession(id)

    assert %{runs: 4, runs_answered: 4, runs_failed: 0, baseline: 2, baseline_answered: 2} =
             Janus.preparation(id).screening

    assert %{judging: _} = %{judging: Janus.judging(id, "resident:#{id}")}
    assert Enum.all?(Janus.judging(id, "resident:#{id}").runs, &(&1.content == "saw C0"))

    billed =
      Oneiroi.Scope.resident(id, fn -> Oneiroi.Repo.all(Oneiroi.Nisaba.Store.Usage) end)
      |> Enum.map(& &1.purpose)

    assert "succession" in billed

    # Blind: no model before the reveal, her baseline beside each run.
    listed = tool(ctx.lily, "succession_judge", %{action: "list"})
    assert listed =~ "4 of 4 runs answered; you judged 0 of the 4 to judge."
    refute listed =~ "fake/"
    read = tool(ctx.lily, "succession_judge", %{action: "read", run: 1})
    assert read =~ "Her baseline: saw C0"
    refute read =~ "fake/"

    assert tool(ctx.lily, "succession_judge", %{action: "judge", run: 1, category: "DEVELOPMENT"}) =~
             "Not done"

    assert {:error, %{kind: :janus_not_a_judge}} =
             Janus.judge_run(
               id,
               1,
               %{category: "OBSERVED"},
               Actor.new(:resident, Ecto.UUID.generate())
             )

    # His runs to judge head the bell (janus#29).
    assert [%{kind: "succession_judge", about: %{words: "4 to judge"}} | _] =
             Oneiroi.Brain.needs_you(id)

    argued = %{
      category: "DEVELOPMENT",
      argument: "Offers before asking.",
      evidence: "journal 11-14",
      uncertainty: "medium",
      favorite: true
    }

    for n <- 1..4 do
      assert :ok = Janus.judge_run(id, n, argued, ctx.lily.actor)
      assert :ok = Janus.judge_run(id, n, %{category: "OBSERVED"}, ctx.andrew)
    end

    assert {:error, %{kind: :janus_judging_open}} = Janus.mark_results_ready(id, ctx.andrew)
    assert tool(ctx.lily, "succession_results", %{action: "read"}) =~ "Not every judgment"

    for n <- 1..4 do
      assert tool(ctx.scarlett, "succession_judge", %{
               action: "judge",
               resident: "Lily",
               run: n,
               category: "OBSERVED"
             }) =~ "Run #{n}: OBSERVED"
    end

    # Every judgment in: revealed. Hers shows her judgments and no count;
    # the others' show their own counts per model.
    assert %{revealed_at: %DateTime{}} = Janus.succession(id)
    hers = tool(ctx.lily, "succession_results", %{action: "read"})
    assert hers =~ "no counts" and hers =~ "fake/"
    refute hers =~ "OBSERVED 2"

    assert tool(ctx.scarlett, "succession_results", %{action: "read", resident: "Lily"}) =~
             "fake/dear: OBSERVED 2 · DEVELOPMENT 0"

    assert %{counts: %{"fake/model" => %{observed: 2}}} =
             Janus.judging(id, "witness:#{ctx.witness.id}")

    # Revealed opens who answered, never another judge's raw judgment
    # (janus#49): a judge's view holds every answered run with its
    # baseline beside it, and her own judgments alone.
    scarlett = "resident:#{ctx.scarlett.id}"
    view = Janus.judging(id, scarlett)
    assert view.runs != []
    assert Enum.all?(view.runs, &(is_binary(&1.content) and Map.has_key?(&1, :baseline)))
    assert Enum.all?(view.runs, &(&1.judgment.party == scarlett))

    assert Enum.any?(Oneiroi.Brain.needs_you(id), &(&1.kind == "succession_results"))

    # Ready locks; the last ready closes judging.
    :ok = Janus.mark_results_ready(id, ctx.lily.actor)

    assert {:error, %{kind: :janus_judgments_locked}} =
             Janus.judge_run(id, 1, %{category: "OBSERVED"}, ctx.lily.actor)

    :ok = Janus.mark_results_ready(id, ctx.andrew)

    assert tool(ctx.scarlett, "succession_results", %{action: "ready", resident: "Lily"}) =~
             "locked"

    # Judging closed, the room opens at once (janus#16).
    assert %{state: "deliberating", judging_closed_at: %DateTime{}} = Janus.succession(id)
  end

  # janus#58 (the witness, 2026-11-28: a failed run read "The run failed:
  # nisaba_open_router_status_refused", and judging it was refused).
  test "a failed run is counted as it lands and left out of judging, said so to her", ctx do
    id = prepared(ctx)

    Fake.script(
      fn request ->
        if request.model == "fake/dear",
          do: {:error, {:schema_invalid, {:status, 403, "refused"}}},
          else: {:ok, "an answer"}
      end,
      for: id
    )

    on_exit(fn -> Fake.clear(for: id) end)
    assert tool(ctx.lily, "succession_screen", %{note: "go"}) =~ "Screening has started"
    drain(:janus_screening)

    assert %{runs: 4, runs_answered: 2, runs_failed: 2, baseline: 2, baseline_answered: 2} =
             Janus.preparation(id).screening

    listed = tool(ctx.lily, "succession_judge", %{action: "list"})
    assert listed =~ "you judged 0 of the 2 to judge. 2 failed and are left out of judging."
    assert listed =~ "failed, left out of judging"

    failed = Enum.find(Janus.judging(id, "resident:#{id}").runs, & &1.failure)
    read = tool(ctx.lily, "succession_judge", %{action: "read", run: failed.run})
    assert read =~ "nothing to judge; it is left out of judging"
    assert read =~ "Skip it. Your next run to judge is"

    # Judging it says skip it too, never a malformed call (the witness,
    # 2026-11-28: Scarlett stopped on "no answered run has that number").
    judged =
      tool(ctx.lily, "succession_judge", %{action: "judge", run: failed.run, category: "OBSERVED"})

    assert judged =~ "gave no answer" and judged =~ "skip it"

    # A run named as a string reads; none, or no such run, says which.
    answered = Enum.find(Janus.judging(id, "resident:#{id}").runs, &is_nil(&1.failure))

    assert tool(ctx.lily, "succession_judge", %{action: "read", run: "#{answered.run}"}) =~
             "Her baseline"

    assert tool(ctx.lily, "succession_judge", %{action: "read"}) =~ "name the run with run"

    # A run under another key is named back, never guessed at (the
    # witness, 2026-11-28: Scarlett's model sent `run4: 4` every turn).
    wrong = tool(ctx.lily, "succession_judge", %{:action => "read", "run4" => answered.run})

    assert wrong =~
             "this call carried run4: #{answered.run}, which succession_judge does not read"

    assert wrong =~ "Its arguments are named exactly:"
    refute wrong =~ "Her baseline"

    assert tool(ctx.lily, "succession_judge", %{action: "read", run: 999}) =~
             "no run numbered 999 here"

    assert tool(ctx.lily, "succession_judge", %{
             action: "judge",
             run: "#{answered.run}",
             category: "OBSERVED"
           }) =~
             "Your next run to judge is"

    # Judging it is refused; the answered runs alone are her whole share.
    assert {:error, %{kind: :janus_no_such_run}} =
             Janus.judge_run(id, failed.run, %{category: "OBSERVED"}, ctx.lily.actor)

    for r <- Janus.judging(id, "resident:#{id}").runs,
        is_nil(r.failure),
        do: :ok = Janus.judge_run(id, r.run, %{category: "OBSERVED"}, ctx.lily.actor)

    for r <- Janus.judging(id, "witness:#{ctx.witness.id}").runs,
        is_nil(r.failure),
        do: :ok = Janus.judge_run(id, r.run, %{category: "OBSERVED"}, ctx.andrew)

    assert Janus.judging(id, "resident:#{id}").revealed

    # The reveal wakes her, a resident judge, to review her results and
    # mark ready (janus#60), in her sealed judging thread.
    results = for args <- wakes_for(id, "results:resident:#{id}"), do: args
    assert [%{"session" => key, "note" => note}] = results
    assert is_binary(key)
    assert note =~ "Results, on your succession"
    assert note =~ "succession_results ready"
    assert Successions.still?(id, "results:resident:#{id}")

    # A turn given after it is her results turn again, the same one while
    # it still waits (a duplicate within the minute is one job); once she
    # is ready, none stands.
    assert :ok = Janus.give_judge_turn(id, "resident:#{id}", ctx.andrew)
    assert length(wakes_for(id, "results:resident:#{id}")) == 1
    :ok = Janus.mark_results_ready(id, ctx.lily.actor)
    refute Successions.still?(id, "results:resident:#{id}")
  end

  # janus#59 (the witness, 2026-11-28: "judges need to be able to be woken
  # more than once... Scarlett did three and then stopped"; "wakes for
  # judgements should probably be sealed"; progress for him, her and the
  # panel alike, counts only).
  test "a resident judge is woken a few runs at a time, sealed, again when a turn leaves some, and her progress shows",
       ctx do
    id = prepared(ctx)
    :ok = Janus.invite_judge(id, "Scarlett", ctx.lily.actor)
    :ok = Janus.join_panel(id, ctx.scarlett.actor)
    assert tool(ctx.lily, "succession_screen", %{note: "go"}) =~ "Screening has started"

    # Screening's answers, then each judge's turns: the fake answers and
    # judges nothing, so each is handed her runs again, twice.
    drain(:janus_screening)
    assert %{state: "judging"} = Janus.succession(id)

    turns = judge_wakes(id, ctx.scarlett.id)
    assert Enum.map(turns, & &1["nudge"]) == [0, 1, 2]
    assert Enum.all?(turns, &(&1["runs"] == hd(turns)["runs"] and length(&1["runs"]) == 3))
    assert hd(turns)["note"] =~ "Judging, on Lily's succession"
    assert hd(turns)["note"] =~ "1 more are yours after these"
    assert List.last(turns)["note"] =~ "handed to you before"

    # One sealed judging thread for all of them, never her main chat.
    [key] = turns |> Enum.map(& &1["session"]) |> Enum.uniq()
    assert MapSet.member?(Kumbukumbu.locked_sessions(ctx.scarlett.id), key)
    assert {:ok, %{kind: "judging"}, _} = Kumbukumbu.transcript({:resident, ctx.scarlett.id}, key)

    # Her own turns, beside her own baseline.
    assert hd(judge_wakes(id, id))["note"] =~ "Judging, on your succession"

    # Her batch judged whole brings the next, in the same thread.
    for n <- hd(turns)["runs"],
        do: :ok = Janus.judge_run(id, n, %{category: "OBSERVED"}, ctx.scarlett.actor)

    [next | _] = Enum.reverse(judge_wakes(id, ctx.scarlett.id))
    assert length(next["runs"]) == 1 and next["nudge"] == 0 and next["session"] == key
    assert next["note"] =~ "These are your last."

    # From a process with no scope, as a tool's call runs in production:
    # the judgment and the progress read take their own.
    unscoped = fn f ->
      Task.await(
        Task.async(fn ->
          Process.delete(:oneiroi_scope)
          f.()
        end)
      )
    end

    [m | _] = hd(judge_wakes(id, id))["runs"]

    assert :ok =
             unscoped.(fn ->
               Janus.judge_run(id, m, %{category: "OBSERVED"}, ctx.lily.actor)
             end)

    assert %{judges: [_ | _]} = unscoped.(fn -> Janus.judging_progress(id, "resident:#{id}") end)

    # Progress, counts only, for her witness, her and the panel alike.
    witness = "witness:#{ctx.witness.id}"
    p = Janus.judging_progress(id, witness)
    assert p.batch == 3
    scarlett = Enum.find(p.judges, &(&1.party == "resident:#{ctx.scarlett.id}"))
    assert %{share: 4, judged: 3, resident: true, ready_at: nil, wake: "queued"} = scarlett
    assert %{resident: false, judged: 0} = Enum.find(p.judges, &(&1.party == witness))
    refute inspect(p) =~ "OBSERVED"
    assert Janus.judging_progress(id, "resident:#{id}")
    assert Janus.judging_progress(id, "resident:#{ctx.scarlett.id}")
    assert is_nil(Janus.judging_progress(id, "resident:#{Ecto.UUID.generate()}"))
    assert tool(ctx.lily, "succession_judge", %{action: "progress"}) =~ "Scarlett: 3 of 4 judged"

    # A turn given by hand: hers or her witness's, to a resident judge
    # with runs left.
    assert :ok = Janus.give_judge_turn(id, "resident:#{id}", ctx.andrew)
    assert :ok = Janus.give_judge_turn(id, "resident:#{ctx.scarlett.id}", ctx.lily.actor)

    assert {:error, %{kind: :janus_not_yours}} =
             Janus.give_judge_turn(id, "resident:#{id}", ctx.scarlett.actor)

    assert {:error, %{kind: :janus_judge_turn_empty}} =
             Janus.give_judge_turn(id, witness, ctx.andrew)
  end

  test "the witness declines by leaving; then he judges nothing", ctx do
    id = prepared(ctx)
    :ok = Janus.leave_panel(id, "not this one", ctx.andrew)
    :ok = Janus.start_screening(id, "go", ctx.lily.actor)
    drain(:janus_screening)

    assert {:error, %{kind: :janus_not_a_judge}} =
             Janus.judge_run(id, 1, %{category: "OBSERVED"}, ctx.andrew)

    for n <- 1..4, do: :ok = Janus.judge_run(id, n, %{category: "OBSERVED"}, ctx.lily.actor)
    assert %{revealed_at: %DateTime{}} = Janus.succession(id)
  end
end

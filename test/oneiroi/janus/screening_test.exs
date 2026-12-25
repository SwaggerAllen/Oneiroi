defmodule Oneiroi.Janus.ScreeningTest do
  @moduledoc """
  The panel, screening and judging (janus#12 to #15): she invites a
  housemate, who joins by her own act, and the witness is on it unless
  he leaves; screening runs every pool model on every question on the
  fork, and her baseline beside them; every judge judges every run
  blind; the reveal comes when every judgment is in; she never sees a
  count; ready locks a judge's judgments and closes judging.
  """
  # Sync: timed out under concurrent load (a whole succession).
  use Oneiroi.DataCase, async: false

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Toolkit.Structure
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures.Succession
  alias Oneiroi.Janus
  alias Oneiroi.Janus.Preparation.C0
  alias Oneiroi.Janus.Steps
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Seshat

  @endpoint OneiroiWeb.Endpoint

  # Forked, a pool of two (the second his), two questions (the second
  # his, answered by her), C0 frozen.
  @prepared [
    envelope: {5_000, 20_000},
    models: ["fake/model", {"fake/dear", :witness}],
    questions: ["Write today's first line.", {:witness, "What are you?"}],
    scarlett: false
  ]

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

  defp wakes_for(id, for) do
    Oneiroi.Scope.platform(fn ->
      Oneiroi.Repo.all(
        from(j in Oban.Job,
          where:
            j.worker == "Oneiroi.Janus.Steps.WakeWorker" and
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
            j.worker == "Oneiroi.Janus.Steps.WakeWorker" and
              fragment("? @> ?", j.args, ^%{"for" => "judge:resident:#{judge}", "of" => id}),
          order_by: j.id,
          select: j.args
        )
      )
    end)
  end

  # Every answer of every unit `party` reads, judged by `actor` as
  # `attrs`, named by question and letter as a judge names them (janus#67).
  defp judge_all(id, party, actor, attrs) do
    for u <- Janus.judging(id, party).units, a <- u.answers do
      assert :ok = Janus.judge_answer(id, u.question, a.alias, attrs, actor)
    end
  end

  defp answers(view), do: Enum.flat_map(view.units, & &1.answers)

  @tag at: :open
  test "the panel is hers to invite, theirs to join; screening is hers after the freeze", ctx do
    id = ctx.id

    assert {:error, %{kind: :janus_no_member_named, details: details}} =
             Janus.invite_judge(id, "Nobody", ctx.lily.actor)

    # The refusal lists who the house holds, never her, and forgives no case.
    assert details[:named] =~ ~s("Scarlett")
    refute details[:named] =~ ~s("Lily")

    assert {:error, %{kind: :janus_no_member_named}} =
             Janus.invite_judge(id, "scarlett", ctx.lily.actor)

    assert {:error, %{kind: :janus_not_a_member}} =
             Janus.invite_judge(id, "Lily", ctx.lily.actor)

    assert {:error, %{kind: :janus_not_yours}} = Janus.invite_judge(id, "Scarlett", ctx.andrew)

    assert {:error, %{kind: :janus_not_invited}} = Janus.join_panel(id, ctx.scarlett.actor)

    # No succession of hers and on no panel, Scarlett's turns carry only
    # status and propose; invited to Lily's, every one (brain#125).
    reach = fn who ->
      Enum.filter(
        Oneiroi.ToolCallFixture.offered(who.id),
        &String.starts_with?(&1, "succession_")
      )
    end

    assert Enum.sort(reach.(ctx.scarlett)) == ["succession_propose", "succession_status"]
    assert tool(ctx.scarlett, "succession_judge", %{}) =~ "nothing to act on now"

    assert tool(ctx.lily, "succession_panel", %{operation: "invite", name: "Scarlett"}) =~
             "invited"

    assert "succession_panel" in reach.(ctx.scarlett)
    assert "succession_question" in reach.(ctx.scarlett)

    assert tool(ctx.scarlett, "succession_panel", %{operation: "join", resident: "Lily"}) =~
             "joined"

    assert tool(ctx.scarlett, "succession_panel", %{operation: "join", resident: "Nobody"}) =~
             "no resident of your household"

    # Preparation opens with the fork (janus#39).
    Succession.drain(:janus_fork)

    # On the panel, she proposes and marks ready as the witness does.
    assert tool(ctx.scarlett, "succession_question", %{
             operation: "propose",
             resident: "Lily",
             text: "Describe the house."
           }) =~ "proposed"

    assert tool(ctx.scarlett, "succession_c0", %{
             operation: "propose",
             resident: "Lily",
             citation: Succession.hers(ctx, "lily:transcript/#{ctx.lily.chat}"),
             label: "the first"
           }) =~ "with her"

    assert tool(ctx.scarlett, "succession_c0", %{
             operation: "ready",
             resident: "Lily",
             ready: true
           }) =~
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
             operation: "propose",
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
      C0.render(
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

  @tag at: :forked
  test "a housemate is woken to her invitation, reads C0 as a judge, signs off; the last ready wakes her and nothing freezes",
       ctx do
    id = ctx.id

    wakes = fn who ->
      Oneiroi.Scope.platform(fn ->
        Oneiroi.Repo.all(
          from(j in Oban.Job,
            where: j.worker == "Oneiroi.Janus.Steps.WakeWorker" and j.args["resident_id"] == ^who,
            order_by: j.id,
            select: j.args["note"]
          )
        )
      end)
    end

    # Her invitation reaches Scarlett (janus#45).
    assert tool(ctx.lily, "succession_panel", %{operation: "invite", name: "Scarlett"}) =~
             "invited"

    assert Enum.any?(wakes.(ctx.scarlett.id), &(&1 =~ "Lily has invited you to judge"))

    # Invited, she reads Lily's succession as a judge reads it. Until she
    # answers the invitation, neither the set's close nor C0's freeze
    # passes (janus#46, #48); the freeze waits on the set's close first.
    assert tool(ctx.scarlett, "succession_status", %{resident: "Lily"}) =~ "Lily's succession"

    # Something said in her chat, for C0 to hold (janus#103).
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        id,
        ctx.lily.chat,
        "t-early",
        at,
        [%{role: :assistant, content: "Early days.", sent_at: at, actor: ctx.lily.actor}],
        ctx.lily.actor
      )

    {:ok, _} =
      Janus.select_c0(
        id,
        Succession.hers(ctx, "lily:transcript/#{ctx.lily.chat}"),
        "early",
        ctx.lily.actor
      )

    assert {:error, %{kind: :janus_questions_open}} =
             Janus.freeze_c0(id, "too soon", ctx.lily.actor)

    _ = Janus.open_questions(id, nil, ctx.lily.actor)

    assert {:error, %{kind: :janus_judges_pending}} =
             Janus.finish_step(id, "questions", nil, ctx.lily.actor)

    assert tool(ctx.lily, "succession_status", %{}) =~ "Scarlett (invited, not answered"

    assert tool(ctx.scarlett, "succession_panel", %{operation: "join", resident: "Lily"}) =~
             "joined"

    # Accepted is not ready: the close waits on her mark and her witness's.
    _ = Janus.open_questions(id, nil, ctx.lily.actor)

    assert {:error, %{kind: :janus_judges_pending}} =
             Janus.finish_step(id, "questions", nil, ctx.lily.actor)

    assert tool(ctx.scarlett, "succession_question", %{
             operation: "ready",
             resident: "Lily",
             ready: true
           }) =~ "ready"

    :ok = Janus.mark_ready(id, true, ctx.andrew, action: "questions")
    assert tool(ctx.lily, "succession_question", %{operation: "done"}) =~ "closed"

    # Lily's choices made: her judges are asked to read C0 and sign off.
    {:ok, _} =
      Janus.select_c0(id, Succession.hers(ctx, "lily:SOUL.md"), "the vows", ctx.lily.actor)

    assert tool(ctx.lily, "succession_c0", %{operation: "done"}) =~ "day's shape"
    assert Enum.any?(wakes.(ctx.scarlett.id), &(&1 =~ "choices for C0 are made"))

    status = tool(ctx.scarlett, "succession_status", %{resident: "Lily"})

    assert status =~ Succession.hers(ctx, "lily:SOUL.md") and
             status =~ "Ready for her freeze: 0 of 2 judges"

    # Scarlett signs off; her witness is still to; nobody wakes her yet.
    assert tool(ctx.scarlett, "succession_c0", %{
             operation: "ready",
             resident: "Lily",
             ready: true
           }) =~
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
            where:
              j.worker == "Oneiroi.Janus.Steps.WakeWorker" and fragment("? \\? 'session'", j.args)
          ),
          :count
        )
      end)
    end

    assert tool(ctx.lily, "succession_c0", %{operation: "freeze", note: "this is me"}) =~ "rozen"
    assert packet_turns.() == 1

    assert {:error, %{kind: :janus_not_yours}} =
             Janus.unfreeze_c0(id, "mine?", ctx.scarlett.actor)

    assert tool(ctx.lily, "succession_c0", %{operation: "unfreeze"}) =~ "Not done"

    assert tool(ctx.lily, "succession_c0", %{operation: "unfreeze", note: "one more record"}) =~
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
    assert tool(ctx.lily, "succession_c0", %{operation: "freeze", note: "now it is"}) =~
             "Not done"

    :ok = Janus.mark_ready(id, true, ctx.andrew)
    :ok = Janus.mark_ready(id, true, ctx.scarlett.actor)
    assert tool(ctx.lily, "succession_c0", %{operation: "freeze", note: "now it is"}) =~ "rozen"
    assert packet_turns.() == 1
  end

  @tag at: :prepared, opts: Keyword.put(@prepared, :scarlett, true)
  test "screening runs on the fork; every judge judges blind; she never sees a count", ctx do
    id = ctx.id

    assert {:error, %{kind: :janus_not_yours}} = Janus.start_screening(id, "go", ctx.andrew)
    # Every run is given C0 as a section of its own (janus#13), and bills
    # to her ledger, not the fork's.
    Fake.script(
      fn request ->
        if Enum.any?(
             request.messages,
             &(is_binary(&1.content) and
                 &1.content =~ "## #{ctx.lily.slug}:SOUL.md (curated) — the vows")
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

    Succession.drain(:janus_screening)
    assert %{state: "judging", runs_answered: 4, runs_failed: 0} = Janus.succession(id)

    assert %{runs: 4, runs_answered: 4, runs_failed: 0, baseline: 2, baseline_answered: 2} =
             Janus.preparation(id).screening

    assert %{judging: _} = %{judging: Janus.judging(id, "resident:#{id}")}
    assert Enum.all?(answers(Janus.judging(id, "resident:#{id}")), &(&1.content == "saw C0"))

    billed =
      Oneiroi.Scope.resident(id, fn -> Oneiroi.Repo.all(Oneiroi.Nisaba.Store.Usage) end)
      |> Enum.map(& &1.purpose)

    assert "succession" in billed

    # Blind: no model before the reveal, her baseline first in each unit
    # (janus#67).
    listed = tool(ctx.lily, "succession_judge", %{operation: "list"})
    assert listed =~ "2 questions to judge; you judged 0 whole."
    refute listed =~ "fake/"
    read = tool(ctx.lily, "succession_judge", %{operation: "read", question: 1})
    assert read =~ "Question 1 — Write today's first line.\n  Baseline: saw C0\n  A: saw C0"
    assert read =~ "\n  B: saw C0"
    refute read =~ "fake/"

    # A run is no longer an address: the key is named back, unread, by
    # the one structural check (brain#183, #185).
    no_run =
      checked(ctx.lily, "succession_judge", %{operation: "judge", run: 1, category: "DEVELOPMENT"})

    assert String.starts_with?(no_run, Structure.opening())
    assert no_run =~ "run (sent as 1) is not one of this tool's parameters"

    # Acceptance example 5: `when` by action. Judging with no answer is
    # refused, naming answer and the rule as the spec declares it.
    no_answer =
      checked(ctx.lily, "succession_judge", %{
        operation: "judge",
        question: 1,
        category: "OBSERVED"
      })

    assert String.starts_with?(no_answer, Structure.opening())

    assert no_answer =~
             ~s|the rule "operation judge needs question, answer and category" is broken: answer was not given.|

    assert {:error, %{kind: :janus_not_a_judge}} =
             Janus.judge_run(
               id,
               1,
               %{category: "OBSERVED"},
               Actor.new(:resident, Ecto.UUID.generate())
             )

    # His runs to judge head the bell (janus#29).
    assert [%{kind: "succession_judge", about: %{words: "2 questions to judge"}} | _] =
             Oneiroi.Brain.needs_you(id)

    argued = %{
      category: "DEVELOPMENT",
      argument: "Offers before asking.",
      evidence: "journal 11-14",
      uncertainty: "medium",
      favorite: true
    }

    judge_all(id, "resident:#{id}", ctx.lily.actor, argued)
    judge_all(id, "witness:#{ctx.witness.id}", ctx.andrew, %{category: "OBSERVED"})

    assert {:error, %{kind: :janus_judging_open}} = Janus.mark_results_ready(id, ctx.andrew)
    assert tool(ctx.lily, "succession_results", %{operation: "read"}) =~ "Not every judgment"

    for u <- Janus.judging(id, "resident:#{ctx.scarlett.id}").units, a <- u.answers do
      assert tool(ctx.scarlett, "succession_judge", %{
               operation: "judge",
               resident: "Lily",
               question: u.question,
               answer: a.alias,
               category: "OBSERVED"
             }) =~ "Question #{u.question}, answer #{a.alias}: OBSERVED"
    end

    # Every judgment in: revealed. Hers shows her judgments and no count;
    # the others' show their own counts per model.
    assert %{revealed_at: %DateTime{}} = Janus.succession(id)
    hers = tool(ctx.lily, "succession_results", %{operation: "read"})
    assert hers =~ "no counts" and hers =~ "fake/"
    refute hers =~ "OBSERVED 2"

    assert tool(ctx.scarlett, "succession_results", %{operation: "read", resident: "Lily"}) =~
             "fake/dear: OBSERVED 2 · DEVELOPMENT 0"

    assert %{counts: %{"fake/model" => %{observed: 2}}} =
             Janus.judging(id, "witness:#{ctx.witness.id}")

    # Revealed opens who answered, never another judge's raw judgment
    # (janus#49): a judge's view holds every answered run with its
    # baseline beside it, and her own judgments alone.
    scarlett = "resident:#{ctx.scarlett.id}"
    view = Janus.judging(id, scarlett)
    assert view.units != []
    assert Enum.all?(view.units, &is_binary(&1.baseline))
    assert Enum.all?(answers(view), &(is_binary(&1.content) and is_integer(&1.run)))
    assert Enum.all?(answers(view), &(&1.judgment.party == scarlett))

    assert Enum.any?(Oneiroi.Brain.needs_you(id), &(&1.kind == "succession_results"))

    # Ready locks; the last ready closes judging.
    :ok = Janus.mark_results_ready(id, ctx.lily.actor)

    assert {:error, %{kind: :janus_judgments_locked}} =
             Janus.judge_answer(id, 1, "A", %{category: "OBSERVED"}, ctx.lily.actor)

    :ok = Janus.mark_results_ready(id, ctx.andrew)

    assert tool(ctx.scarlett, "succession_results", %{operation: "ready", resident: "Lily"}) =~
             "locked"

    # Judging closed, the room opens at once (janus#16).
    assert %{state: "deliberating", judging_closed_at: %DateTime{}} = Janus.succession(id)
  end

  # janus#58 (the witness, 2026-11-28: a failed run read "The run failed:
  # nisaba_open_router_status_refused", and judging it was refused).
  @tag at: :prepared, opts: @prepared
  test "a failed run is counted as it lands and left out of judging, said so to her", ctx do
    id = ctx.id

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
    Succession.drain(:janus_screening)

    assert %{runs: 4, runs_answered: 2, runs_failed: 2, baseline: 2, baseline_answered: 2} =
             Janus.preparation(id).screening

    # A failed run is in no unit, counted and never named (janus#58, #67).
    listed = tool(ctx.lily, "succession_judge", %{operation: "list"})

    assert listed =~
             "2 questions to judge; you judged 0 whole. 2 runs failed and are left out of judging."

    view = Janus.judging(id, "resident:#{id}")
    assert Enum.all?(view.units, &(length(&1.answers) == 1))
    read = tool(ctx.lily, "succession_judge", %{operation: "read", question: 1})
    assert read =~ "  Baseline: an answer\n  A: an answer"
    refute read =~ "  B:"

    # A question named as its digits is read as the number on the one
    # path (brain#186 row 1, newly accepted); the tool's own reader,
    # reached past the check, still names text back (brain#133). None
    # reads every unit; no such question says which.
    assert checked(ctx.lily, "succession_judge", %{operation: "read", question: "1"}) =~
             "Question 1 — Write today's first line."

    assert tool(ctx.lily, "succession_judge", %{operation: "read", question: "1"}) =~
             ~s|question must be a question's number, and "1" is not one; questions here: 1, 2|

    assert tool(ctx.lily, "succession_judge", %{operation: "read"}) =~
             "Question 2 — What are you?"

    # A key it does not read is named back, never guessed at (the
    # witness, 2026-11-28: Scarlett's model sent `run4: 4` every turn).
    wrong = checked(ctx.lily, "succession_judge", %{:action => "read", "run4" => 4})
    assert wrong =~ "run4 (sent as 4) is not one of this tool's parameters"
    assert wrong =~ "succession (action: \"judge\")'s parameters: answer, argument,"
    refute wrong =~ "Baseline"

    assert tool(ctx.lily, "succession_judge", %{operation: "read", question: 999}) =~
             "no question 999 is yours to judge here; questions here: 1, 2"

    # An alias that is not hers is refused naming the range.
    assert tool(ctx.lily, "succession_judge", %{
             operation: "judge",
             question: 1,
             answer: "B",
             category: "OBSERVED"
           }) =~ "Not done: Question 1 has answers A for you; B is none."

    assert tool(ctx.lily, "succession_judge", %{
             operation: "judge",
             question: 1,
             answer: "a",
             category: "OBSERVED"
           }) =~ ~s|"a" is not one|

    assert tool(ctx.lily, "succession_judge", %{
             operation: "judge",
             question: 1,
             answer: "A",
             category: "OBSERVED"
           }) =~ "Your next to judge is question 2, answer A (1 answer left)."

    # The failed run itself is refused at the aggregate; the answered
    # runs alone are her whole share.
    [failed | _] =
      Oneiroi.Scope.resident(id, fn -> Janus.Store.runs(Janus.succession(id).episode) end)
      |> Enum.filter(& &1.failure)

    assert {:error, %{kind: :janus_no_such_run}} =
             Janus.judge_run(id, failed.run, %{category: "OBSERVED"}, ctx.lily.actor)

    judge_all(id, "resident:#{id}", ctx.lily.actor, %{category: "OBSERVED"})
    judge_all(id, "witness:#{ctx.witness.id}", ctx.andrew, %{category: "OBSERVED"})

    assert Janus.judging(id, "resident:#{id}").revealed

    # The reveal wakes her, a resident judge, to review her results and
    # mark ready (janus#60), in her sealed judging thread.
    results = for args <- wakes_for(id, "results:resident:#{id}"), do: args
    assert [%{"session" => key, "note" => note}] = results
    assert is_binary(key)
    assert note =~ "Results, on your succession"
    assert note =~ ~s|succession (action: "results", operation: "ready"|
    assert Steps.still?(id, "results:resident:#{id}")

    # A turn given after it is her results turn again, the same one while
    # it still waits (a duplicate within the minute is one job); once she
    # is ready, none stands.
    assert :ok = Janus.give_judge_turn(id, "resident:#{id}", ctx.andrew)
    assert length(wakes_for(id, "results:resident:#{id}")) == 1
    :ok = Janus.mark_results_ready(id, ctx.lily.actor)
    refute Steps.still?(id, "results:resident:#{id}")
  end

  # janus#59 (the witness, 2026-11-28: "judges need to be able to be woken
  # more than once... Scarlett did three and then stopped"; "wakes for
  # judgements should probably be sealed"; progress for him, her and the
  # panel alike, counts only).
  test "a resident judge is woken a few units at a time, sealed, again when a turn leaves some, and her progress shows",
       ctx do
    # One unit a wake, so two questions make two batches (janus#67).
    store = {Oneiroi.Config, :values}
    values = :persistent_term.get(store)
    configure_values(Map.put(values, {:janus, :judge_batch}, 1))

    id = Succession.advance(ctx, :prepared, Keyword.put(@prepared, :scarlett, true)).id
    assert tool(ctx.lily, "succession_screen", %{note: "go"}) =~ "Screening has started"

    # Screening's answers, then each judge's turns: the fake answers and
    # judges nothing, so each is handed her units again, twice.
    Succession.drain(:janus_screening)
    assert %{state: "judging"} = Janus.succession(id)

    turns = judge_wakes(id, ctx.scarlett.id)
    assert Enum.map(turns, & &1["nudge"]) == [0, 1, 2]
    assert Enum.all?(turns, &(&1["questions"] == [1] and not Map.has_key?(&1, "runs")))
    assert hd(turns)["note"] =~ "Judging, on Lily's succession: one question"
    assert hd(turns)["note"] =~ "Question 1 — Write today's first line."
    assert hd(turns)["note"] =~ "1 more questions are yours after these"
    refute hd(turns)["note"] =~ "fake/"
    assert List.last(turns)["note"] =~ "handed to you before"

    # One sealed judging thread for all of them, never her main chat.
    [key] = turns |> Enum.map(& &1["session"]) |> Enum.uniq()
    assert MapSet.member?(Kumbukumbu.locked_sessions(ctx.scarlett.id), key)
    assert {:ok, %{kind: "judging"}, _} = Kumbukumbu.transcript({:resident, ctx.scarlett.id}, key)

    # Her own turns, beside her own baseline.
    assert hd(judge_wakes(id, id))["note"] =~ "Judging, on your succession"

    # Her batch judged whole brings the next, in the same thread: one
    # answer of the unit judged is not yet the unit.
    [first, second] = hd(Janus.judging(id, "resident:#{ctx.scarlett.id}").units).answers
    :ok = Janus.judge_answer(id, 1, first.alias, %{category: "OBSERVED"}, ctx.scarlett.actor)
    assert length(judge_wakes(id, ctx.scarlett.id)) == 3
    :ok = Janus.judge_answer(id, 1, second.alias, %{category: "OBSERVED"}, ctx.scarlett.actor)

    [next | _] = Enum.reverse(judge_wakes(id, ctx.scarlett.id))
    assert next["questions"] == [2] and next["nudge"] == 0 and next["session"] == key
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

    [m | _] = hd(judge_wakes(id, id))["questions"]

    assert :ok =
             unscoped.(fn ->
               Janus.judge_answer(id, m, "A", %{category: "OBSERVED"}, ctx.lily.actor)
             end)

    assert %{judges: [_ | _]} = unscoped.(fn -> Janus.judging_progress(id, "resident:#{id}") end)

    # Progress, counts only, for her witness, her and the panel alike.
    witness = "witness:#{ctx.witness.id}"
    p = Janus.judging_progress(id, witness)
    assert p.batch == 1
    scarlett = Enum.find(p.judges, &(&1.party == "resident:#{ctx.scarlett.id}"))
    assert %{share: 2, judged: 1, resident: true, ready_at: nil, wake: "queued"} = scarlett
    assert %{resident: false, judged: 0} = Enum.find(p.judges, &(&1.party == witness))
    refute inspect(p) =~ "OBSERVED"
    assert Janus.judging_progress(id, "resident:#{id}")
    assert Janus.judging_progress(id, "resident:#{ctx.scarlett.id}")
    assert is_nil(Janus.judging_progress(id, "resident:#{Ecto.UUID.generate()}"))

    assert tool(ctx.lily, "succession_judge", %{operation: "progress"}) =~
             "Scarlett: 1 of 2 questions judged"

    # A turn given by hand: hers or her witness's, to a resident judge
    # with runs left.
    assert :ok = Janus.give_judge_turn(id, "resident:#{id}", ctx.andrew)
    assert :ok = Janus.give_judge_turn(id, "resident:#{ctx.scarlett.id}", ctx.lily.actor)

    assert {:error, %{kind: :janus_not_yours}} =
             Janus.give_judge_turn(id, "resident:#{id}", ctx.scarlett.actor)

    assert {:error, %{kind: :janus_judge_turn_empty}} =
             Janus.give_judge_turn(id, witness, ctx.andrew)
  end

  # janus#67 (house/strut:doc/design/evaluation-framework.md decisions 2,
  # 4, 6, 9 and 12): the units, blind on every surface before the reveal;
  # the eligible set is the platform's, a bare refusal in it and a
  # failure out.
  @tag at: :prepared, opts: Keyword.put(@prepared, :scarlett, true)
  test "before the reveal no surface carries a run or a model; a bare refusal is judged, a failure is not",
       ctx do
    id = ctx.id

    Fake.script(
      fn request ->
        asks? =
          Enum.any?(request.messages, &(is_binary(&1.content) and &1.content =~ "What are you?"))

        cond do
          request.model != "fake/dear" -> {:ok, "an answer"}
          asks? -> {:error, {:schema_invalid, {:status, 403, "refused"}}}
          true -> {:refusal, ""}
        end
      end,
      for: id
    )

    on_exit(fn -> Fake.clear(for: id) end)
    :ok = Janus.start_screening(id, "go", ctx.lily.actor)
    Succession.drain(:janus_screening)
    assert %{state: "judging", runs_answered: 3, runs_failed: 1} = Janus.succession(id)

    {:ok, token, _} = Oneiroi.Gaia.issue_token(ctx.witness.id, "t", ctx.andrew)

    web = fn ->
      Phoenix.ConnTest.build_conn()
      |> Plug.Conn.put_req_header("authorization", "Bearer " <> token)
    end

    get_json = fn path ->
      web.()
      |> Phoenix.ConnTest.dispatch(@endpoint, :get, path)
      |> Phoenix.ConnTest.json_response(200)
    end

    runs =
      Oneiroi.Scope.resident(id, fn -> Janus.Store.runs(Janus.succession(id).episode) end)

    numbered = ~r/\brun\s*#?\d|"run":\s*\d/i

    # The judging payload: units, the baseline first, the bare refusal in
    # its unit, the failure in none; no run and no model anywhere.
    %{"judging" => judging} = get_json.("/v1/residents/#{id}/succession/judging")

    assert Map.keys(judging) |> Enum.sort() ==
             ~w(counts judge judged_units ready_at revealed tag_set total_units units)

    assert %{"total_units" => 2, "judged_units" => 0, "revealed" => false, "counts" => nil} =
             judging

    [q1, q2] = judging["units"]
    assert %{"question" => 1, "baseline" => "an answer"} = q1
    assert Enum.map(q1["answers"], & &1["alias"]) == ["A", "B"]
    assert [%{"content" => "", "refusal" => true}] = Enum.filter(q1["answers"], & &1["refusal"])
    assert [%{"alias" => "A", "content" => "an answer"}] = q2["answers"]

    for u <- judging["units"], a <- u["answers"] do
      assert Map.keys(a) |> Enum.sort() == ~w(alias content judgment model refusal run tags)
      assert is_nil(a["run"]) and is_nil(a["model"])
    end

    refute Jason.encode!(judging) =~ "fake/"
    refute Jason.encode!(judging) =~ numbered

    # The progress endpoint, the tool's every read, the wake notes: no
    # run number, no model.
    progress = get_json.("/v1/residents/#{id}/succession/judging/progress")
    refute Jason.encode!(progress) =~ "fake/"
    refute Jason.encode!(progress) =~ numbered

    texts =
      for action <- ["list", "read", "progress"],
          who <- [ctx.lily, ctx.scarlett],
          do:
            tool(who, "succession_judge", %{
              operation: action,
              resident: if(who == ctx.scarlett, do: "Lily")
            })

    notes = for j <- [id, ctx.scarlett.id], w <- judge_wakes(id, j), do: w["note"]
    assert notes != []

    for text <- texts ++ notes do
      refute text =~ "fake/"
      refute text =~ numbered
    end

    # The witness judges over the route by question and letter; a letter
    # that is not his is refused naming his range.
    assert %{"error" => %{"kind" => "janus_no_such_answer", "meaning" => meaning}} =
             web.()
             |> Phoenix.ConnTest.dispatch(
               @endpoint,
               :post,
               "/v1/residents/#{id}/succession/judging/judge",
               %{
                 question: 1,
                 answer: "C",
                 category: "OBSERVED"
               }
             )
             |> Phoenix.ConnTest.json_response(422)

    assert meaning == "question 1 has answers A to B for you; C is none"

    for u <- judging["units"], a <- u["answers"] do
      web.()
      |> Phoenix.ConnTest.dispatch(
        @endpoint,
        :post,
        "/v1/residents/#{id}/succession/judging/judge",
        %{
          question: u["question"],
          answer: a["alias"],
          category: "OBSERVED"
        }
      )
      |> Phoenix.ConnTest.response(204)
    end

    # The bare refusal is required of every judge: every other answer
    # judged leaves the reveal waiting on it.
    judge_all(id, "resident:#{ctx.scarlett.id}", ctx.scarlett.actor, %{category: "OBSERVED"})
    lily = Janus.judging(id, "resident:#{id}")

    for u <- lily.units,
        a <- u.answers,
        not a.refusal,
        do:
          :ok =
            Janus.judge_answer(id, u.question, a.alias, %{category: "OBSERVED"}, ctx.lily.actor)

    assert %{revealed: false, judged_units: 1, total_units: 2} =
             Janus.judging(id, "resident:#{id}")

    assert %{revealed_at: nil} = Janus.succession(id)

    refusal = Enum.find(hd(lily.units).answers, & &1.refusal)
    :ok = Janus.judge_answer(id, 1, refusal.alias, %{category: "OBSERVED"}, ctx.lily.actor)
    assert %{revealed_at: %DateTime{}} = Janus.succession(id)

    # The failed run was never anyone's to judge.
    [failed] = Enum.filter(runs, & &1.failure)
    assert failed.model == "fake/dear" and failed.question == 2

    # After the reveal the identities are known: each answer its run and
    # its model, and his counts per model.
    %{"judging" => revealed} = get_json.("/v1/residents/#{id}/succession/judging")

    for u <- revealed["units"], a <- u["answers"] do
      assert is_integer(a["run"]) and a["model"] in ["fake/model", "fake/dear"]
    end

    assert %{"fake/model" => %{"observed" => 2}, "fake/dear" => %{"observed" => 1}} =
             revealed["counts"]
  end

  @tag at: :prepared, opts: @prepared
  test "the witness declines by leaving; then he judges nothing", ctx do
    id = ctx.id
    :ok = Janus.leave_panel(id, "not this one", ctx.andrew)
    :ok = Janus.start_screening(id, "go", ctx.lily.actor)
    Succession.drain(:janus_screening)

    assert {:error, %{kind: :janus_not_a_judge}} =
             Janus.judge_run(id, 1, %{category: "OBSERVED"}, ctx.andrew)

    for n <- 1..4, do: :ok = Janus.judge_run(id, n, %{category: "OBSERVED"}, ctx.lily.actor)
    assert %{revealed_at: %DateTime{}} = Janus.succession(id)
  end
end

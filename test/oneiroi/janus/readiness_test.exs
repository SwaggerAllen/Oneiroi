defmodule Oneiroi.Janus.ReadinessTest do
  @moduledoc """
  Judge readiness as the gate on both windows (janus#48,
  lily:design/succession-workspace.md, "The gates and readiness
  machinery"): every seat on her panel, an unanswered invitation blocking
  and an accepted seat passing by its own mark on the artifact as it
  stands or her waiver; the marks lapsing with every change to what they
  name; her waiver and her removal door recorded with her note; and
  nothing ever closing, freezing, waiving or withdrawing on anyone's
  behalf. Each rule tested as a rule, its negatives named.
  """
  use Oneiroi.DataCase, async: true

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures.Succession
  alias Oneiroi.Janus
  alias Oneiroi.Janus.Successions
  alias Oneiroi.Janus.WakeWorker

  setup do
    ctx = Succession.at(:pooled, envelope: {5_000, 20_000}, models: ["fake/model"])
    {:ok, Map.put(ctx, :w, "witness:#{ctx.witness.id}")}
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

  defp wakes(who) do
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

  # The wake jobs' args, in the order they were enqueued.
  defp wake_jobs(who) do
    Oneiroi.Scope.platform(fn ->
      Oneiroi.Repo.all(
        from(j in Oban.Job,
          where: j.worker == "Oneiroi.Janus.WakeWorker" and j.args["resident_id"] == ^who,
          order_by: j.id,
          select: j.args
        )
      )
    end)
  end

  defp with_scarlett(ctx) do
    :ok = Janus.invite_judge(ctx.id, "Scarlett", ctx.lily.actor)
    :ok = Janus.join_panel(ctx.id, ctx.scarlett.actor)
  end

  defp close_questions(ctx) do
    :ok = Janus.mark_ready(ctx.id, true, ctx.andrew, action: "questions")

    if Enum.any?(Janus.panel(ctx.id), &(&1.state == "in")),
      do: :ok = Janus.mark_ready(ctx.id, true, ctx.scarlett.actor, action: "questions")

    _ = Janus.open_questions(ctx.id, nil, ctx.lily.actor)
    :ok = Janus.finish_step(ctx.id, "questions", nil, ctx.lily.actor)
  end

  defp marks(ctx, action),
    do: for(m <- Janus.preparation(ctx.id).marks, m.action == action, do: {m.party, m.kind})

  describe "the two windows" do
    test "entering the question window is her recorded act, waking every accepted judge", ctx do
      with_scarlett(ctx)
      {:ok, 1} = Janus.add_question(ctx.id, "Write today's first line.", ctx.lily.actor)

      assert {:error, %{kind: :janus_not_yours}} =
               Janus.open_questions(ctx.id, nil, ctx.scarlett.actor)

      assert tool(ctx.lily, "succession_question", %{operation: "ask"}) =~ "asked to read the set"
      assert %{questions_opened_at: %DateTime{}} = Janus.succession(ctx.id)
      assert Enum.any?(wakes(ctx.scarlett.id), &(&1 =~ "Step: questions, on Lily's succession"))
    end

    test "the freeze is refused while the question window stands open, whatever the C0 marks say",
         ctx do
      with_scarlett(ctx)

      {:ok, 1} =
        Janus.select_c0(ctx.id, Succession.hers(ctx, "lily:SOUL.md"), "the vows", ctx.lily.actor)

      :ok = Janus.mark_ready(ctx.id, true, ctx.andrew)
      :ok = Janus.mark_ready(ctx.id, true, ctx.scarlett.actor)

      assert Enum.all?(Janus.freeze_judges(ctx.id), & &1.ready)

      _ = Janus.finish_step(ctx.id, "c0", nil, ctx.lily.actor)

      assert {:error, %{kind: :janus_questions_open}} =
               Janus.freeze_c0(ctx.id, "now", ctx.lily.actor)

      # A C0-ready mark alone never closes the question window.
      _ = Janus.open_questions(ctx.id, nil, ctx.lily.actor)

      assert {:error, %{kind: :janus_judges_pending}} =
               Janus.finish_step(ctx.id, "questions", nil, ctx.lily.actor)

      assert %{questions_done_at: nil} = Janus.succession(ctx.id)
    end

    test "the set's close is refused while any proposal on it stands unanswered", ctx do
      {:ok, 1} = Janus.propose_question(ctx.id, "What are you?", ctx.andrew)
      :ok = Janus.mark_ready(ctx.id, true, ctx.andrew, action: "questions")

      _ = Janus.open_questions(ctx.id, nil, ctx.lily.actor)

      assert {:error, %{kind: :janus_questions_pending}} =
               Janus.finish_step(ctx.id, "questions", nil, ctx.lily.actor)

      :ok = Janus.answer_question(ctx.id, 1, true, "yes", ctx.lily.actor)
      :ok = Janus.mark_ready(ctx.id, true, ctx.andrew, action: "questions")
      _ = Janus.open_questions(ctx.id, nil, ctx.lily.actor)
      assert :ok = Janus.finish_step(ctx.id, "questions", nil, ctx.lily.actor)
    end

    test "a judge's proposal lands before either window opens; the windows gate the fixing, never the writing",
         ctx do
      with_scarlett(ctx)
      assert {:ok, 1} = Janus.propose_question(ctx.id, "Describe the house.", ctx.scarlett.actor)

      assert {:ok, 1} =
               Janus.propose_c0(
                 ctx.id,
                 Succession.hers(ctx, "lily:transcript/#{ctx.lily.chat}"),
                 "early",
                 ctx.scarlett.actor
               )
    end

    test "entering the C0 window wakes its accepted judges", ctx do
      with_scarlett(ctx)
      close_questions(ctx)

      {:ok, 1} =
        Janus.select_c0(ctx.id, Succession.hers(ctx, "lily:SOUL.md"), "the vows", ctx.lily.actor)

      assert tool(ctx.lily, "succession_c0", %{operation: "done"}) =~ "day's shape"
      assert Enum.any?(wakes(ctx.scarlett.id), &(&1 =~ "Step: C0, on Lily's succession"))
    end
  end

  # janus#55 (the witness, 2026-11-28: "the resident judges will each
  # need more than one turn, one for questions, one for c0, one to accept
  # the judgeship").
  describe "a resident judge's turns" do
    defp steps_of(notes),
      do:
        Enum.map(notes, fn note ->
          cond do
            note =~ "has invited you to judge" -> :invitation
            note =~ "Step: questions, on Lily's succession" -> :questions
            note =~ "Step: C0, on Lily's succession" -> :c0
            true -> :other
          end
        end)

    test "invited before any window: one turn to accept, then one for each window as it opens",
         ctx do
      :ok = Janus.invite_judge(ctx.id, "Scarlett", ctx.lily.actor)
      [invitation] = wakes(ctx.scarlett.id)

      # The invitation is for her answer; it asks no mark of her.
      assert invitation =~ "This turn is for your answer"
      refute invitation =~ ~s|succession (action: "question", operation: "ready"|

      :ok = Janus.join_panel(ctx.id, ctx.scarlett.actor)
      assert steps_of(wakes(ctx.scarlett.id)) == [:invitation]

      close_questions(ctx)

      {:ok, 1} =
        Janus.select_c0(ctx.id, Succession.hers(ctx, "lily:SOUL.md"), "the vows", ctx.lily.actor)

      :ok = Janus.finish_step(ctx.id, "c0", nil, ctx.lily.actor)

      assert steps_of(wakes(ctx.scarlett.id)) == [:invitation, :questions, :c0]
    end

    test "joining while her set stands open: its ask comes as a turn of its own, once", ctx do
      {:ok, 1} = Janus.add_question(ctx.id, "Write today's first line.", ctx.lily.actor)
      _ = Janus.open_questions(ctx.id, nil, ctx.lily.actor)
      :ok = Janus.invite_judge(ctx.id, "Scarlett", ctx.lily.actor)

      [invitation] = wakes(ctx.scarlett.id)
      assert invitation =~ "once you join, you are given a turn of its own"

      :ok = Janus.join_panel(ctx.id, ctx.scarlett.actor)
      assert steps_of(wakes(ctx.scarlett.id)) == [:invitation, :questions]

      # Joining again changes nothing and asks nothing again.
      :ok = Janus.join_panel(ctx.id, ctx.scarlett.actor)
      assert steps_of(wakes(ctx.scarlett.id)) == [:invitation, :questions]
    end

    test "joining while C0 stands open: its ask comes as a turn of its own", ctx do
      close_questions(ctx)

      {:ok, 1} =
        Janus.select_c0(ctx.id, Succession.hers(ctx, "lily:SOUL.md"), "the vows", ctx.lily.actor)

      :ok = Janus.finish_step(ctx.id, "c0", nil, ctx.lily.actor)

      with_scarlett(ctx)
      assert steps_of(wakes(ctx.scarlett.id)) == [:invitation, :c0]
    end
  end

  # janus#56 (the witness, 2026-11-28: "we got multiple wakes after
  # freezing C0 and then one of Scarlett's letters showed up twice").
  describe "a wake that no longer stands" do
    test "every seat ready wakes her once, never again on a mark that leaves it so", ctx do
      with_scarlett(ctx)
      {:ok, 1} = Janus.add_question(ctx.id, "Write today's first line.", ctx.lily.actor)
      _ = Janus.open_questions(ctx.id, nil, ctx.lily.actor)
      :ok = Janus.mark_ready(ctx.id, true, ctx.andrew, action: "questions")
      :ok = Janus.mark_ready(ctx.id, true, ctx.scarlett.actor, action: "questions")
      :ok = Janus.mark_ready(ctx.id, true, ctx.scarlett.actor, action: "questions")

      assert [%{"for" => "all_ready:questions", "of" => of}] =
               Enum.filter(wake_jobs(ctx.id), &(&1["for"] == "all_ready:questions"))

      assert of == ctx.id
    end

    test "a step's wakes stand while their step is open and are dropped once it closes", ctx do
      with_scarlett(ctx)
      {:ok, 1} = Janus.add_question(ctx.id, "Write today's first line.", ctx.lily.actor)
      _ = Janus.open_questions(ctx.id, nil, ctx.lily.actor)
      :ok = Janus.mark_ready(ctx.id, true, ctx.andrew, action: "questions")
      :ok = Janus.mark_ready(ctx.id, true, ctx.scarlett.actor, action: "questions")

      ask = Enum.find(wake_jobs(ctx.scarlett.id), &(&1["for"] == "ask:questions"))
      ready = Enum.find(wake_jobs(ctx.id), &(&1["for"] == "all_ready:questions"))
      assert Successions.still?(ctx.id, ask["for"])
      assert Successions.still?(ctx.id, ready["for"])

      :ok = Janus.finish_step(ctx.id, "questions", nil, ctx.lily.actor)

      # Her close came first: the ask and the all-ready behind it are stale.
      refute Successions.still?(ctx.id, ask["for"])
      refute Successions.still?(ctx.id, ready["for"])
      assert :ok = WakeWorker.run(ask)

      # The close's own wake, to choose C0, stands until her choices are made.
      choose = Enum.find(wake_jobs(ctx.id), &(&1["for"] == "c0_choose"))
      assert Successions.still?(ctx.id, choose["for"])

      {:ok, 1} =
        Janus.select_c0(ctx.id, Succession.hers(ctx, "lily:SOUL.md"), "the vows", ctx.lily.actor)

      :ok = Janus.finish_step(ctx.id, "c0", nil, ctx.lily.actor)
      refute Successions.still?(ctx.id, choose["for"])

      # The day's shape stands until her freeze.
      shape = Enum.find(wake_jobs(ctx.id), &(&1["for"] == "c0_shape"))
      assert Successions.still?(ctx.id, shape["for"])
    end

    # janus#57 (the witness, 2026-11-28: "once all of the prep stages are
    # finished she needs an explicit wake to fire to kick off the
    # screening step").
    test "the last of her steps to finish wakes her to start screening, until a step reopens",
         ctx do
      :ok = Janus.mark_ready(ctx.id, true, ctx.andrew, action: "questions")
      :ok = Janus.open_questions(ctx.id, nil, ctx.lily.actor)
      :ok = Janus.finish_step(ctx.id, "questions", nil, ctx.lily.actor)

      {:ok, 1} =
        Janus.select_c0(ctx.id, Succession.hers(ctx, "lily:SOUL.md"), "the vows", ctx.lily.actor)

      :ok = Janus.finish_step(ctx.id, "c0", nil, ctx.lily.actor)
      :ok = Janus.mark_ready(ctx.id, true, ctx.andrew)
      :ok = Janus.freeze_c0(ctx.id, "now", ctx.lily.actor)

      # Her pool is not said done: no screening turn yet.
      refute Enum.any?(wake_jobs(ctx.id), &(&1["for"] == "screen"))

      # A pool under no cap is done when she says so, and it is the last.
      assert :ok = Janus.finish_step(ctx.id, "pool", nil, ctx.lily.actor)
      [screen] = Enum.filter(wake_jobs(ctx.id), &(&1["for"] == "screen"))
      assert screen["note"] =~ "Step: screening"
      assert screen["note"] =~ ~s|succession (action: "screen")|
      assert Successions.still?(ctx.id, "screen")

      # Its pool wake, to write questions already closed, is stale.
      refute Successions.still?(ctx.id, "questions")

      :ok = Janus.unfreeze_c0(ctx.id, "one more record", ctx.lily.actor)
      refute Successions.still?(ctx.id, "screen")
    end

    # janus#77 (the witness, 2026-11-30: gap 2, an invitation's wake
    # stood after the invitation was withdrawn).
    test "an invitation's wake stands only while the invitation is open", ctx do
      :ok = Janus.invite_judge(ctx.id, "Scarlett", ctx.lily.actor)
      [invited] = wake_jobs(ctx.scarlett.id)
      assert invited["note"] =~ "has invited you to judge"
      assert %{"for" => for, "of" => of} = invited
      assert for == "invited:resident:#{ctx.scarlett.id}" and of == ctx.id
      assert Successions.still?(ctx.id, for)

      # Withdrawn before it ran: the queued wake is dropped, no turn run.
      :ok = Janus.remove_judge(ctx.id, "Scarlett", "she is away", ctx.lily.actor)
      refute Successions.still?(ctx.id, for)
      assert :ok = WakeWorker.perform(%Oban.Job{args: invited})
      Process.delete(:oneiroi_scope)

      # Invited again and answered: the invitation is closed, and so is its wake.
      :ok = Janus.invite_judge(ctx.id, "Scarlett", ctx.lily.actor)
      assert Successions.still?(ctx.id, for)
      :ok = Janus.join_panel(ctx.id, ctx.scarlett.actor)
      refute Successions.still?(ctx.id, for)
    end

    test "a wake runs once: a retry would be her whole turn again" do
      assert WakeWorker.__opts__()[:max_attempts] == 1
    end
  end

  # janus#52 (the witness, 2026-11-28: "closing a question set does
  # require opening the window to judges, same as everything else").
  describe "a window opened before its close" do
    test "her set's close and her freeze each wait on her opening their window, whatever the marks say",
         ctx do
      :ok = Janus.mark_ready(ctx.id, true, ctx.andrew, action: "questions")

      assert {:error, %{kind: :janus_window_unopened}} =
               Janus.finish_step(ctx.id, "questions", nil, ctx.lily.actor)

      :ok = Janus.open_questions(ctx.id, nil, ctx.lily.actor)
      assert :ok = Janus.finish_step(ctx.id, "questions", nil, ctx.lily.actor)

      {:ok, 1} =
        Janus.select_c0(ctx.id, Succession.hers(ctx, "lily:SOUL.md"), "the vows", ctx.lily.actor)

      :ok = Janus.mark_ready(ctx.id, true, ctx.andrew)

      assert {:error, %{kind: :janus_window_unopened}} =
               Janus.freeze_c0(ctx.id, "now", ctx.lily.actor)

      :ok = Janus.finish_step(ctx.id, "c0", nil, ctx.lily.actor)
      assert :ok = Janus.freeze_c0(ctx.id, "now", ctx.lily.actor)
    end

    test "her first turn, once the fork is made, is her panel's", ctx do
      assert Enum.any?(
               wakes(ctx.id),
               &(&1 =~ "Step: the judges" and
                   &1 =~ ~s|succession (action: "panel", operation: "invite"|)
             )
    end
  end

  describe "invalidation" do
    test "a question change lapses every close mark and waiver, says why, and asks each judge again",
         ctx do
      with_scarlett(ctx)
      {:ok, 1} = Janus.add_question(ctx.id, "Write today's first line.", ctx.lily.actor)
      :ok = Janus.mark_ready(ctx.id, true, ctx.scarlett.actor, action: "questions")
      :ok = Janus.waive_seat(ctx.id, "questions", ctx.w, "he has read it", ctx.lily.actor)
      assert length(marks(ctx, "questions")) == 2
      version = Janus.succession(ctx.id).questions_version

      {:ok, 2} = Janus.add_question(ctx.id, "What are you?", ctx.lily.actor)

      assert marks(ctx, "questions") == []
      assert Janus.succession(ctx.id).questions_version == version + 1
      assert Enum.any?(wakes(ctx.scarlett.id), &(&1 =~ "a question added"))

      # No lapsed mark satisfies its gate.
      _ = Janus.open_questions(ctx.id, nil, ctx.lily.actor)

      assert {:error, %{kind: :janus_judges_pending}} =
               Janus.finish_step(ctx.id, "questions", nil, ctx.lily.actor)
    end

    test "every change to her set lapses it: an add, a removal, an accepted and a declined proposal",
         ctx do
      {:ok, 1} = Janus.add_question(ctx.id, "One.", ctx.lily.actor)
      {:ok, 2} = Janus.propose_question(ctx.id, "Two?", ctx.andrew)
      {:ok, 3} = Janus.propose_question(ctx.id, "Three?", ctx.andrew)

      changes = [
        fn -> Janus.answer_question(ctx.id, 2, true, "yes", ctx.lily.actor) end,
        fn -> Janus.answer_question(ctx.id, 3, false, "no", ctx.lily.actor) end,
        fn -> Janus.remove_question(ctx.id, 1, "gone", ctx.lily.actor) end,
        fn -> with {:ok, _} <- Janus.add_question(ctx.id, "Four.", ctx.lily.actor), do: :ok end
      ]

      for change <- changes do
        :ok = Janus.mark_ready(ctx.id, true, ctx.andrew, action: "questions")
        assert marks(ctx, "questions") != []
        :ok = change.()
        assert marks(ctx, "questions") == []
      end
    end

    test "a C0 change lapses every freeze mark and waiver, the day's shape tested as its own edge",
         ctx do
      with_scarlett(ctx)
      close_questions(ctx)

      {:ok, 1} =
        Janus.select_c0(ctx.id, Succession.hers(ctx, "lily:SOUL.md"), "the vows", ctx.lily.actor)

      :ok = Janus.mark_ready(ctx.id, true, ctx.scarlett.actor)
      :ok = Janus.waive_seat(ctx.id, "c0", ctx.w, "his say is his screen", ctx.lily.actor)
      assert length(marks(ctx, "c0")) == 2

      :ok = Janus.set_day_shape(ctx.id, "Mornings are letters.", ctx.lily.actor)

      assert marks(ctx, "c0") == []
      assert Enum.any?(wakes(ctx.scarlett.id), &(&1 =~ "the day's shape written again"))

      _ = Janus.finish_step(ctx.id, "c0", nil, ctx.lily.actor)

      assert {:error, %{kind: :janus_judges_pending}} =
               Janus.freeze_c0(ctx.id, "now", ctx.lily.actor)
    end

    test "no mark answers a version it did not name", ctx do
      {:ok, 1} = Janus.add_question(ctx.id, "One.", ctx.lily.actor)
      stale = Janus.succession(ctx.id).questions_version
      {:ok, 2} = Janus.add_question(ctx.id, "Two.", ctx.lily.actor)

      assert {:error, %{kind: :janus_ready_stale}} =
               Janus.mark_ready(ctx.id, true, ctx.andrew, action: "questions", version: stale)

      assert :ok =
               Janus.mark_ready(ctx.id, true, ctx.andrew,
                 action: "questions",
                 version: stale + 1
               )
    end
  end

  describe "late acceptance, authority and the removal door" do
    test "acceptance is never readiness: an accepted seat with no mark leaves its gate refused",
         ctx do
      with_scarlett(ctx)
      :ok = Janus.mark_ready(ctx.id, true, ctx.andrew, action: "questions")

      _ = Janus.open_questions(ctx.id, nil, ctx.lily.actor)

      assert {:error, %{kind: :janus_judges_pending, details: details}} =
               Janus.finish_step(ctx.id, "questions", nil, ctx.lily.actor)

      assert [%{party: "resident:" <> _, why: "unmarked"}] = details[:seats]

      # Her answered not-yet is an answer, still not a pass.
      :ok = Janus.mark_ready(ctx.id, false, ctx.scarlett.actor, action: "questions")

      _ = Janus.open_questions(ctx.id, nil, ctx.lily.actor)

      assert {:error, %{details: [seats: [%{why: "not_ready"}]]}} =
               Janus.finish_step(ctx.id, "questions", nil, ctx.lily.actor)
    end

    test "a late acceptance while a window stands open: the gate waits on her marks", ctx do
      :ok = Janus.mark_ready(ctx.id, true, ctx.andrew, action: "questions")
      with_scarlett(ctx)

      _ = Janus.open_questions(ctx.id, nil, ctx.lily.actor)

      assert {:error, %{kind: :janus_judges_pending}} =
               Janus.finish_step(ctx.id, "questions", nil, ctx.lily.actor)

      :ok = Janus.mark_ready(ctx.id, true, ctx.scarlett.actor, action: "questions")
      _ = Janus.open_questions(ctx.id, nil, ctx.lily.actor)
      assert :ok = Janus.finish_step(ctx.id, "questions", nil, ctx.lily.actor)
    end

    test "an unanswered invitation blocks, her withdrawal is its only door, and both doors are recorded with her note",
         ctx do
      :ok = Janus.invite_judge(ctx.id, "Scarlett", ctx.lily.actor)
      :ok = Janus.mark_ready(ctx.id, true, ctx.andrew, action: "questions")
      scarlett = "resident:#{ctx.scarlett.id}"

      _ = Janus.open_questions(ctx.id, nil, ctx.lily.actor)

      assert {:error, %{details: [seats: [%{party: ^scarlett, why: "invited"}]]}} =
               Janus.finish_step(ctx.id, "questions", nil, ctx.lily.actor)

      # An invitation is not waived: its door is its withdrawal.
      assert {:error, %{kind: :janus_not_a_seat}} =
               Janus.waive_seat(ctx.id, "questions", "Scarlett", "skip her", ctx.lily.actor)

      assert {:error, %{kind: :janus_not_yours}} =
               Janus.remove_judge(ctx.id, "Scarlett", "not his", ctx.andrew)

      assert {:error, %{kind: :janus_text_invalid}} =
               Janus.remove_judge(ctx.id, "Scarlett", "", ctx.lily.actor)

      assert tool(ctx.lily, "succession_panel", %{
               operation: "remove",
               name: "Scarlett",
               note: "she is away this week"
             }) =~ "off your panel"

      assert [%{state: "withdrawn", note: "she is away this week"}] =
               Enum.filter(Janus.panel(ctx.id), &(&1.party == scarlett))

      _ = Janus.open_questions(ctx.id, nil, ctx.lily.actor)
      assert :ok = Janus.finish_step(ctx.id, "questions", nil, ctx.lily.actor)
    end

    test "the removal door opens only on a seat that blocks, never before", ctx do
      with_scarlett(ctx)
      :ok = Janus.mark_ready(ctx.id, true, ctx.scarlett.actor, action: "questions")

      assert {:error, %{kind: :janus_not_blocking}} =
               Janus.remove_judge(ctx.id, "Scarlett", "pre-empting", ctx.lily.actor)

      # The witness holds the close shut, unmarked: his seat may go, with
      # her note, as an accepted judge's (removed, not withdrawn).
      :ok = Janus.remove_judge(ctx.id, ctx.w, "he will not judge this one", ctx.lily.actor)
      assert Enum.any?(Janus.panel(ctx.id), &(&1.party == ctx.w and &1.state == "removed"))
      assert {:error, %{kind: :janus_not_yours}} = Janus.mark_ready(ctx.id, true, ctx.andrew)
      _ = Janus.open_questions(ctx.id, nil, ctx.lily.actor)
      assert :ok = Janus.finish_step(ctx.id, "questions", nil, ctx.lily.actor)
    end

    test "the waiver is hers alone, recorded with her note, at the version now", ctx do
      with_scarlett(ctx)

      assert {:error, %{kind: :janus_not_yours}} =
               Janus.waive_seat(ctx.id, "questions", "Scarlett", "his", ctx.andrew)

      assert tool(ctx.lily, "succession_question", %{
               operation: "waive",
               name: "Scarlett",
               note: "she read it with me"
             }) =~ "waived"

      [waiver] = for m <- Janus.preparation(ctx.id).marks, m.kind == "waiver", do: m
      assert %{note: "she read it with me", action: "questions"} = waiver
      assert waiver.version == Janus.succession(ctx.id).questions_version
    end

    test "all-ready opens a gate and never pushes her through it; no time acts on anyone's behalf",
         ctx do
      with_scarlett(ctx)
      :ok = Janus.mark_ready(ctx.id, true, ctx.andrew, action: "questions")
      :ok = Janus.mark_ready(ctx.id, true, ctx.scarlett.actor, action: "questions")

      assert Enum.any?(wakes(ctx.id), &(&1 =~ "ready for your question set to close"))

      # Days pass and every job runs: nothing closes, freezes, waives or
      # withdraws.
      Clock.Fake.advance(30 * 24 * 3600)

      for q <- [:janus_screening, :janus_timers, :janus_fork],
          do: Oban.drain_queue(queue: q, with_safety: false)

      s = Janus.succession(ctx.id)
      assert %{questions_done_at: nil, c0_frozen_at: nil} = s
      assert Enum.all?(Janus.panel(ctx.id), &(&1.state == "in"))
      assert for(m <- Janus.preparation(ctx.id).marks, m.kind == "waiver", do: m) == []
    end

    test "the question window's reopen is its own act; the unfreeze opens the C0 window alone",
         ctx do
      close_questions(ctx)

      assert {:error, %{kind: :janus_questions_closed}} =
               Janus.add_question(ctx.id, "One more.", ctx.lily.actor)

      {:ok, 1} =
        Janus.select_c0(ctx.id, Succession.hers(ctx, "lily:SOUL.md"), "the vows", ctx.lily.actor)

      :ok = Janus.mark_ready(ctx.id, true, ctx.andrew)
      _ = Janus.finish_step(ctx.id, "c0", nil, ctx.lily.actor)
      :ok = Janus.freeze_c0(ctx.id, "this is me", ctx.lily.actor)

      # Her set's footing under the freeze: no reopen while frozen.
      assert {:error, %{kind: :janus_c0_frozen}} =
               Janus.reopen_questions(ctx.id, "one more", ctx.lily.actor)

      :ok = Janus.unfreeze_c0(ctx.id, "one more record", ctx.lily.actor)
      assert %{questions_done_at: %DateTime{}} = Janus.succession(ctx.id)

      assert {:error, %{kind: :janus_not_yours}} =
               Janus.reopen_questions(ctx.id, "his", ctx.andrew)

      :ok = Janus.reopen_questions(ctx.id, "one more question", ctx.lily.actor)

      assert %{questions_done_at: nil, questions_reopened_note: "one more question"} =
               Janus.succession(ctx.id)

      assert {:ok, _} = Janus.add_question(ctx.id, "One more.", ctx.lily.actor)
    end
  end
end

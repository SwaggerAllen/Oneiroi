defmodule Oneiroi.Sunna.CoderBindingTest do
  @moduledoc """
  Her coder (sunna#217, #219): who is a builder by her primary, the
  handoff's binding to one of the primary's conversations, its four
  transitions, letters by the binding's key, a step's words, the
  primary's limit fanned out to the steps bound to the limited
  conversation, the bell's kinds, and the old spelling's window.
  Acceptance examples 14, 15, 17, 20, 23 and 46.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.PubSub
  alias Oneiroi.Brain.Toolkit.Common
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Events.TurnClosed
  alias Oneiroi.Kumbukumbu.MemoryStream.Commands, as: MemoryCommands
  alias Oneiroi.Kumbukumbu.MemoryStream.Router, as: MemoryRouter
  alias Oneiroi.Nisaba.Prompt
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Coder.Bindings
  alias Oneiroi.Sunna.Coder.Coders
  alias Oneiroi.Sunna.Coder.Reactions
  alias Oneiroi.Sunna.Questions.Routes
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Queue.Service
  alias Oneiroi.Truss
  alias Oneiroi.Truss.Wakes
  alias Oneiroi.TrussContract.Message

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    andrew = Actor.new(:witness, witness.id)
    me = Actor.new(:resident, resident.id)
    h = witness.id

    {:ok, _token} = AgathosDaimon.register_adapter(resident.id, "coder-codex", "brain", andrew)

    :ok = Sunna.queue_open_project(h, %{slug: "p", name: "P"}, me)

    %{
      id: resident.id,
      h: h,
      me: me,
      andrew: andrew,
      witness_id: witness.id,
      coder: "coder:#{resident.id}"
    }
  end

  defp open_conversation(ctx, runtime \\ "codex") do
    {:ok, key} =
      Kumbukumbu.open_adapter(ctx.id, "coder-#{runtime}", [ctx.witness_id], ctx.me,
        label: "lily-code",
        runtime: runtime
      )

    key
  end

  defp legacy_coder(ctx),
    do: Fixtures.legacy_adapter!(ctx.id, "coder-codex", "codex", ctx.witness_id, ctx.me)

  defp step(ctx) do
    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "p",
          slug: "t#{System.unique_integer([:positive])}",
          title: "T",
          outcome: "built",
          layers: [[%{name: "Build", type: "implement", assignee: ctx.coder}]]
        },
        ctx.me
      )

    {n, "#{n}.1"}
  end

  defp row(ctx, n, act),
    do:
      ctx.h
      |> Reads.task(n)
      |> Map.fetch!(:layers)
      |> List.flatten()
      |> Enum.find(&(&1.act_id == act))

  defp view(ctx, n, act), do: Sunna.queue_binding_view(row(ctx, n, act))

  defp letter_for(ctx, n, act) do
    {:ok, %{number: number}} =
      Kumbukumbu.send_letter(
        ctx.id,
        nil,
        %{
          to: "coder",
          text: "Build #{act}",
          step: %{"household" => ctx.h, "task" => n, "act" => act}
        },
        Actor.platform()
      )

    number
  end

  test "a slot move records one live binding transition and a fresh attempt", ctx do
    old_key = open_conversation(ctx)
    {n, act} = step(ctx)
    letter = letter_for(ctx, n, act)
    :ok = Sunna.queue_hand_off(ctx.h, n, act, "letter", ctx.me, session_key: old_key)
    old = row(ctx, n, act)
    step = %{household_id: ctx.h, task: n, act: act}
    cause = Ecto.UUID.generate()
    target = %{session_key: "next-coder", title: "Next coder", cause_id: cause}

    assert :ok = Bindings.move_binding(step, old_key, target)
    assert :ok = Bindings.move_binding(step, old_key, target)
    assert :ok = Bindings.end_binding(step, old_key, "superseded")
    assert [^step] = Bindings.moved_by(cause)

    moved = row(ctx, n, act)
    assert moved.binding_session_key == target.session_key
    assert moved.binding_title == target.title
    assert moved.binding_state == "live"
    assert moved.binding_letters == [letter]
    assert is_binary(moved.binding_attempt_id)
    refute moved.binding_attempt_id == old.binding_attempt_id
  end

  test "a slot-taking's bell records one entry across retries", ctx do
    ref = Ecto.UUID.generate()
    about = %{"old_titles" => ["Old coder"], "new_title" => "New coder", "steps" => ["50.8"]}
    assert :ok = Coders.record_notice(ctx.id, "coder_superseded", ref, about)
    assert :ok = Coders.record_notice(ctx.id, "coder_superseded", ref, about)

    assert [
             %{
               ref: ^ref,
               about: %{old_titles: ["Old coder"], new_title: "New coder", steps: ["50.8"]}
             }
           ] =
             Enum.filter(Sunna.coder_bells(ctx.id), &(&1.kind == "coder_superseded"))
  end

  defmodule StalledSweep do
    def recover(id) do
      if Process.get({__MODULE__, :recover}) do
        Sunna.recover_coder_sweeps(id, &Truss.supersede_coder_wakes/2)
      else
        :ok
      end
    end
  end

  test "the Claude Code writing room is neither counted nor bindable and gets no lease", ctx do
    {:ok, _} = AgathosDaimon.register_adapter(ctx.id, "coder-claude-code", "brain", ctx.andrew)

    :ok =
      AgathosDaimon.set_coders(
        ctx.id,
        %{primary: "claude-code", secondaries: ["codex"], fallback: true, cap: 4},
        ctx.andrew
      )

    {:ok, writing} =
      Kumbukumbu.open_adapter(ctx.id, "writing-room", [ctx.witness_id], ctx.me,
        runtime: "claude-code"
      )

    nil_adapter = Fixtures.legacy_adapter!(ctx.id, nil, "claude-code", ctx.witness_id, ctx.me)

    mismatched =
      Fixtures.legacy_adapter!(ctx.id, "coder-claude-code", "codex", ctx.witness_id, ctx.me)

    for key <- [writing, nil_adapter, mismatched] do
      assert {:ok, %{lease: nil, speaker: :witness}} =
               Kumbukumbu.start_turn(ctx.id, key, Kumbukumbu.turn_ref(), ctx.me, %{})
    end

    assert [] = Kumbukumbu.open_coder_conversations(ctx.id, "claude-code")
    {pending, pending_act} = step(ctx)
    assert :ok = Sunna.queue_hand_off(ctx.h, pending, pending_act, "letter", ctx.me)
    assert %{state: :pending} = Sunna.binding(ctx.h, pending, pending_act)

    legacy =
      Fixtures.legacy_adapter!(ctx.id, "coding-agent", "claude-code", ctx.witness_id, ctx.me)

    assert [%{session_key: ^legacy}] = Kumbukumbu.open_coder_conversations(ctx.id, "claude-code")

    assert {:ok, %{lease: lease}} =
             Kumbukumbu.start_turn(ctx.id, legacy, Kumbukumbu.turn_ref(), ctx.me, %{})

    assert is_binary(lease)
    {n, act} = step(ctx)

    assert {:error,
            %{details: [shown: %{refusal: "not_open", open: [%{session_key: ^legacy}]}] ++ _}} =
             Sunna.queue_hand_off(ctx.h, n, act, "letter", ctx.me, session_key: writing)

    assert :ok = Sunna.queue_hand_off(ctx.h, n, act, "letter", ctx.me)
    assert %{state: :live, session_key: ^legacy} = Sunna.binding(ctx.h, n, act)

    holder = open_conversation(ctx, "claude-code")
    assert %{ended: true} = Kumbukumbu.conversation(ctx.id, legacy)
    assert %{ended: false} = Kumbukumbu.conversation(ctx.id, writing)
    assert %{state: :live, session_key: ^holder} = Sunna.binding(ctx.h, n, act)
  end

  test "a recorded slot fences stale wakes and recovers after all old traffic moved", ctx do
    old = open_conversation(ctx)
    {n, act} = step(ctx)
    letter = letter_for(ctx, n, act)
    assert :ok = Sunna.queue_hand_off(ctx.h, n, act, "letter", ctx.me)
    {:ok, %{wake_id: wake_id, nonce: stale}} = Kumbukumbu.issue_wake(ctx.id, old, letter, :daemon)
    {:ok, %{nonce: continuation}} = Kumbukumbu.continuation(ctx.id, old, letter)
    old_ref = Kumbukumbu.turn_ref()
    assert {:ok, %{lease: lease}} = Kumbukumbu.start_turn(ctx.id, old, old_ref, ctx.me, %{})

    configure(%{{:kumbukumbu, :coder_sweep_port} => StalledSweep})
    holder = open_conversation(ctx)
    assert %{ended: false} = Kumbukumbu.conversation(ctx.id, old)
    assert [%{session_key: ^holder}] = Kumbukumbu.open_coder_conversations(ctx.id, "codex")
    assert Bindings.choices(ctx.id) =~ holder
    refute Bindings.choices(ctx.id) =~ old
    assert {:error, %{kind: :kumbukumbu_lease_stale}} = Kumbukumbu.lease_check(ctx.id, lease)

    assert {:ok, _} =
             Sunna.queue_add_question(
               ctx.h,
               n,
               %{
                 asks: act,
                 answerer: "witness:#{ctx.witness_id}",
                 decision: "Keep going?",
                 lean: "Yes."
               },
               ctx.me
             )

    assert :ok =
             Reactions.handle(
               %TurnClosed{
                 actor: Actor.platform(),
                 at: Clock.now(),
                 resident_id: ctx.id,
                 session_key: old,
                 turn_ref: old_ref,
                 how: "stop"
               },
               %{}
             )

    assert %{rested_at: nil} = row(ctx, n, act)

    {next, next_act} = step(ctx)

    assert {:error,
            %{details: [shown: %{refusal: "not_open", open: [%{session_key: ^holder}]}] ++ _}} =
             Sunna.queue_hand_off(ctx.h, next, next_act, "old", ctx.me, session_key: old)

    assert :ok = Sunna.queue_hand_off(ctx.h, next, next_act, "new", ctx.me)
    assert %{state: :live, session_key: ^holder} = Sunna.binding(ctx.h, next, next_act)
    assert %{to_session: ^holder} = Bindings.coder_letter_route(ctx.id, act) |> elem(1)
    assert [] = Kumbukumbu.inbox(ctx.id, old)

    assert {:error, %{kind: :kumbukumbu_continuation_refused}} =
             Kumbukumbu.continuation(ctx.id, old, letter)

    for nonce <- [stale, continuation, stale] do
      assert_wake_refused(ctx, old, holder, nonce, letter)
    end

    assert %{to_session: ^old, read_in: nil} = Kumbukumbu.letter_status(ctx.id, letter)

    # Leave the sweep after its wakes, bindings and letters moved, before the end.
    assert [%{cause_id: cause}] = Kumbukumbu.unfinished_coder_sweeps(ctx.id)
    assert :ok = Kumbukumbu.supersede_coder_wakes(ctx.id, old, holder)

    assert :ok =
             Bindings.move_binding(%{household_id: ctx.h, task: n, act: act}, old, %{
               session_key: holder,
               title: "New holder",
               cause_id: cause
             })

    assert :ok = Kumbukumbu.move_coder_letters(ctx.id, old, holder)
    assert Kumbukumbu.superseded_coder_wake?(ctx.id, wake_id)
    assert [] = Bindings.bound_to(old, ["live"])
    assert [] = Kumbukumbu.held_letters(ctx.id, old)
    assert [^letter] = Kumbukumbu.held_letters(ctx.id, holder)
    assert %{ended: false} = Kumbukumbu.conversation(ctx.id, old)

    assert {:ok, %{lease: nil, speaker: :witness}} =
             Kumbukumbu.start_turn(ctx.id, old, Kumbukumbu.turn_ref(), ctx.me, %{})

    Process.put({StalledSweep, :recover}, true)
    {:ok, %{nonce: fresh}} = Kumbukumbu.issue_wake(ctx.id, holder, letter, :daemon)
    turn = Kumbukumbu.turn_ref()

    assert {:ok, %{speaker: :platform, lease: new_lease}} =
             Kumbukumbu.start_turn(ctx.id, holder, turn, ctx.me, %{wake_nonce: fresh})

    assert is_binary(new_lease)
    assert %{ended: true} = Kumbukumbu.conversation(ctx.id, old)
    assert [] = Kumbukumbu.unfinished_coder_sweeps(ctx.id)
    assert [%{about: %{steps: [^act]}}] = supersession_bells(ctx)

    assert :ok = Kumbukumbu.read_letters(ctx.id, holder, [letter], ctx.me)
    assert [] = Kumbukumbu.held_letters(ctx.id, holder)
    assert [] = Kumbukumbu.held_letters(ctx.id, old)
    assert_wake_refused(ctx, old, holder, stale, letter)

    after_bump = Kumbukumbu.turn_ref()

    assert {:ok, %{lease: nil, speaker: :witness}} =
             Kumbukumbu.start_turn(ctx.id, old, after_bump, ctx.me, %{wake_nonce: "unmatched"})

    assert %{speaker: "witness"} = Kumbukumbu.turn_record(ctx.id, old, after_bump)
    assert [] = Kumbukumbu.inbox(ctx.id, old)

    assert :ok = Kumbukumbu.resume_session(ctx.id, old, ctx.me)
    assert %{state: :live, session_key: ^old} = Sunna.binding(ctx.h, n, act)
    assert [%{session_key: ^old}] = Kumbukumbu.open_coder_conversations(ctx.id, "codex")
    assert_wake_refused(ctx, old, holder, stale, letter)
    assert [] = Kumbukumbu.held_letters(ctx.id, old)
    assert length(supersession_bells(ctx)) == 2
  end

  test "the first slot sweeps legacy conversations and the following opening recovers it", ctx do
    a = legacy_coder(ctx)
    b = legacy_coder(ctx)
    {n, act} = step(ctx)
    {other, other_act} = step(ctx)

    letter = letter_for(ctx, n, act)
    assert :ok = Sunna.queue_hand_off(ctx.h, n, act, "letter", ctx.me, session_key: a)
    assert :ok = Sunna.queue_hand_off(ctx.h, other, other_act, "other", ctx.me, session_key: b)

    # Stepless coder mail predates the current send edge's step requirement.
    assert {:ok, [%{number: stepless}]} =
             Kumbukumbu.MemoryStream.Router.dispatch_sited(
               %Kumbukumbu.MemoryStream.Commands.SendHouseLetter{
                 id: ctx.id,
                 actor: Actor.platform(),
                 at: Clock.now(),
                 from: "Oneiroi",
                 to: "coder",
                 to_session: b,
                 text: "Legacy letter"
               }
             )

    configure(%{{:kumbukumbu, :coder_sweep_port} => StalledSweep})
    first = open_conversation(ctx)
    assert %{ended: false} = Kumbukumbu.conversation(ctx.id, a)
    assert %{ended: false} = Kumbukumbu.conversation(ctx.id, b)

    # A runtime's own end during the unfinished sweep must leave its live binding to move.
    assert :ok = Kumbukumbu.end_session(ctx.id, a, "runtime ended", ctx.me)
    assert :ok = Coders.session_ended(ctx.id, a, "runtime ended", Clock.now())
    assert %{state: :live, session_key: ^a} = Sunna.binding(ctx.h, n, act)

    Process.put({StalledSweep, :recover}, true)
    final = open_conversation(ctx)
    assert %{state: :live, session_key: ^final} = Sunna.binding(ctx.h, n, act)
    assert %{state: :live, session_key: ^final} = Sunna.binding(ctx.h, other, other_act)
    assert [^letter, ^stepless] = Kumbukumbu.held_letters(ctx.id, final)

    for old <- [a, b, first] do
      assert %{ended: true} = Kumbukumbu.conversation(ctx.id, old)
      assert [] = Kumbukumbu.held_letters(ctx.id, old)
    end

    assert [] = Kumbukumbu.unfinished_coder_sweeps(ctx.id)
    assert [1, 2] = Enum.sort(Enum.map(supersession_bells(ctx), &length(&1.about.old_titles)))

    :ok =
      Kumbukumbu.with_coder_slot_lock(ctx.id, fn -> Kumbukumbu.recover_coder_sweeps(ctx.id) end)

    assert length(supersession_bells(ctx)) == 2
  end

  test "recovery of two interrupted openings takes the newer lifecycle without bumping it", ctx do
    {older, newer} =
      Kumbukumbu.with_coder_slot_lock(ctx.id, fn ->
        a =
          Fixtures.adapter_open_event!(
            ctx.id,
            "coder-codex",
            "codex",
            ctx.witness_id,
            ctx.me,
            true
          )

        b =
          Fixtures.adapter_open_event!(
            ctx.id,
            "coder-codex",
            "codex",
            ctx.witness_id,
            ctx.me,
            true
          )

        assert Kumbukumbu.coder_slot_key(ctx.id, "codex") == nil
        {a, b}
      end)

    assert ^newer =
             eventually(fn -> Kumbukumbu.coder_slot_key(ctx.id, "codex") end, &(&1 == newer))

    assert %{ended: true} =
             eventually(fn -> Kumbukumbu.conversation(ctx.id, older) end, & &1.ended)

    assert %{ended: false} = Kumbukumbu.conversation(ctx.id, newer)

    # A repeated older reaction cannot take the newer holder's slot.
    assert :ok =
             Kumbukumbu.with_coder_slot_lock(ctx.id, fn ->
               Kumbukumbu.recover_coder_slot(ctx.id, older, "opened", 1)
             end)

    assert ^newer = Kumbukumbu.coder_slot_key(ctx.id, "codex")
    assert [_] = supersession_bells(ctx)
  end

  defp assert_wake_refused(ctx, old, holder, nonce, letter) do
    ref = Kumbukumbu.turn_ref()

    assert {:error,
            %{details: [shown: %{refusal: "superseded_wake", session_key: ^holder, line: line}]}} =
             Kumbukumbu.start_turn(ctx.id, old, ref, ctx.me, %{wake_nonce: nonce})

    assert line =~ "Oneiroi: letter ##{letter} went to"
    assert is_nil(Kumbukumbu.turn_record(ctx.id, old, ref))
  end

  defp supersession_bells(ctx),
    do: Enum.filter(Sunna.coder_bells(ctx.id), &(&1.kind == "coder_superseded"))

  test "the scoped repair makes a legacy activity visible to the coder's scheduler", ctx do
    _key = open_conversation(ctx)
    {n, act} = step(ctx)
    :ok = Sunna.queue_arrange(ctx.h, [%{"task" => n, "open" => true}], ctx.andrew)

    Scope.platform(fn ->
      Repo.query!(
        "UPDATE sunna_queue_activity SET assignee = $1 WHERE household_id = $2 AND act_id = $3",
        ["claude-code:#{ctx.id}", Ecto.UUID.dump!(ctx.h), act]
      )
    end)

    assert %{scheduled: []} = Reads.queue_order(ctx.h, %{who: ctx.coder, views: ["ready"]})

    module = Oneiroi.Repo.Migrations.SunnaCoderAssigneeScoped

    unless Code.ensure_loaded?(module),
      do: Code.require_file("priv/repo/migrations/20261216185000_sunna_coder_assignee_scoped.exs")

    Scope.platform(fn ->
      Repo.query!("SET LOCAL oneiroi.scope = ''", [])

      assert %{rows: [[true]]} =
               Repo.query!("SELECT row_security_active('sunna_queue_activity')", [])

      assert %{rows: [[0]]} =
               Repo.query!("SELECT count(*) FROM sunna_queue_activity WHERE act_id = $1", [act])

      Enum.each(module.statements(), &Repo.query!(&1, []))
    end)

    assert %{scheduled: [%{act: ^act, assignee: coder}]} =
             Reads.queue_order(ctx.h, %{who: ctx.coder, views: ["ready"]})

    assert coder == ctx.coder
  end

  describe "who is a builder (sunna#217)" do
    test "14: only codex attached, she is a builder and an implement is hers as coder:<id>",
         ctx do
      _key = open_conversation(ctx)

      assert %{builder: true} = Enum.find(Reads.members(ctx.h), &(&1.id == ctx.id))
      assert {n, act} = step(ctx)
      assert %{assignee: coder} = row(ctx, n, act)
      assert coder == ctx.coder
    end

    test "15: her primary detached refuses the hand-off naming it; a secondary alone makes no builder",
         ctx do
      _key = open_conversation(ctx)

      :ok =
        AgathosDaimon.set_coders(
          ctx.id,
          %{primary: "claude-code", secondaries: ["codex"], fallback: true, cap: 4},
          ctx.andrew
        )

      assert %{builder: false} = Enum.find(Reads.members(ctx.h), &(&1.id == ctx.id))

      {n, act} = step_by_witness(ctx)

      assert {:error, %{kind: :sunna_handoff_coder_detached, details: details}} =
               Sunna.queue_hand_off(ctx.h, n, act, "letter", ctx.me)

      assert details[:refusal] == "coder_detached"
      assert details[:runtime] == "claude-code"
    end
  end

  # With her primary detached a task naming her coder is refused at
  # opening, so the step is opened while it is attached, then detached.
  defp step_by_witness(ctx) do
    :ok =
      AgathosDaimon.set_coders(
        ctx.id,
        %{primary: "codex", secondaries: [], fallback: true, cap: 4},
        ctx.andrew
      )

    s = step(ctx)

    :ok =
      AgathosDaimon.set_coders(
        ctx.id,
        %{primary: "claude-code", secondaries: ["codex"], fallback: true, cap: 4},
        ctx.andrew
      )

    s
  end

  for runtime <- ~w(codex claude-code) do
    @tag runtime: runtime
    test "#{runtime}: a late wake acknowledgment and result stay with the old handoff", ctx do
      runtime = ctx.runtime

      if runtime == "claude-code" do
        {:ok, _} =
          AgathosDaimon.register_adapter(ctx.id, "coder-claude-code", "brain", ctx.andrew)

        :ok =
          AgathosDaimon.set_coders(
            ctx.id,
            %{primary: runtime, secondaries: [], fallback: true, cap: 4},
            ctx.andrew
          )
      end

      old_key = open_conversation(ctx, runtime)
      {n, act} = step(ctx)
      {:ok, token, _} = Truss.register_daemon(ctx.h, "test", ctx.andrew)
      {:ok, link} = Truss.authenticate(token)
      :ok = PubSub.subscribe(:truss, :daemons)
      :ok = Truss.connected(link)
      {:ok, resident} = AgathosDaimon.fetch(ctx.id)

      {[_ack], _, :ok} =
        Truss.frame(
          JSON.encode!(%{
            "type" => "hello",
            "msg_id" => Ecto.UUID.generate(),
            "daemon_id" => Ecto.UUID.generate(),
            "machine" => "test",
            "version" => "0.1.0",
            "coders" => [
              %{
                "slug" => resident.slug,
                "runtime" => runtime,
                "session_key" => nil,
                "idle" => true
              }
            ],
            "delegations" => []
          }),
          link
        )

      token_hash = link.token_hash

      letter_for(ctx, n, act)
      :ok = Sunna.queue_hand_off(ctx.h, n, act, "letter", ctx.me, session_key: old_key)
      old_attempt = view(ctx, n, act).attempt_id
      Wakes.consider(ctx.id, old_key)

      assert_receive {:oneiroi, _,
                      {:send, ^token_hash, %Message.Wake{session_key: ^old_key} = old_wake}, _}

      :ok = Kumbukumbu.end_session(ctx.id, old_key, "retired target", ctx.me)
      :ok = Coders.session_ended(ctx.id, old_key, "retired target", Clock.now())
      :ok = Sunna.queue_block(ctx.h, n, act, "retired target", nil, ctx.andrew)
      :ok = Sunna.queue_reopen(ctx.h, n, act, "new target", ctx.andrew)
      new_key = open_conversation(ctx, runtime)
      letter_for(ctx, n, act)
      :ok = Sunna.queue_hand_off(ctx.h, n, act, "letter", ctx.me, session_key: new_key)
      new_attempt = view(ctx, n, act).attempt_id
      assert is_binary(old_attempt) and is_binary(new_attempt)
      refute old_attempt == new_attempt

      Wakes.consider(ctx.id, new_key)

      assert_receive {:oneiroi, _,
                      {:send, ^token_hash, %Message.Wake{session_key: ^new_key} = new_wake}, _}

      Wakes.acked(ctx.h, token_hash, old_wake.msg_id)

      :ok =
        Wakes.answered(ctx.h, token_hash, %Message.WakeResult{
          msg_id: Ecto.UUID.generate(),
          wake_id: old_wake.wake_id,
          outcome: "wrong_target"
        })

      assert %{status: "wrong_target"} = Truss.delivery(ctx.id, old_attempt, runtime)
      assert %{status: "sent"} = Truss.delivery(ctx.id, new_attempt, runtime)
      Wakes.acked(ctx.h, token_hash, new_wake.msg_id)
      assert %{status: "acknowledged"} = Truss.delivery(ctx.id, new_attempt, runtime)
      assert %{status: "pending", handed_off: true} = row(ctx, n, act)
    end
  end

  describe "the hand-off's binding (sunna#219)" do
    test "her handoff run's prompt lists her primary's open conversations when several are open, newest first, for her to name one (task #181)",
         ctx do
      assert Bindings.choices(ctx.id) == ""
      a = legacy_coder(ctx)
      # Before any slot event one open keeps the legacy prompt empty.
      assert Bindings.choices(ctx.id) == ""
      b = legacy_coder(ctx)

      listed = Bindings.choices(ctx.id)
      assert listed =~ "2 open conversations, newest first"
      assert listed =~ "session_key #{a}"
      assert listed =~ "session_key #{b}"

      # The handoff prompt carries the list, and the ask to say which and why.
      text =
        Prompt.render!(
          "queue_handoff",
          %{
            brief: "",
            authority: "",
            name: "Lily",
            coder: "Codex",
            act: "1.1",
            type: "implement",
            task: 1,
            title: "T",
            project: "p",
            outcome: "built",
            artifact: "none named",
            note: "none",
            layers: "",
            before: "",
            waiting: "",
            guidance: "",
            questions: "",
            asking: "",
            conversations: "\n\n" <> listed,
            worker_brief: "",
            reads: " is one your witness can read",
            turns: 4,
            left: "4 left"
          }
        )

      assert text =~ "say in the handoff's note which you chose and why"
      assert text =~ "session_key #{a}"
    end

    test "17: two open, naming neither is refused listing both; bound to the first, an answer reaches it alone",
         ctx do
      a = legacy_coder(ctx)
      b = legacy_coder(ctx)
      {n, act} = step(ctx)

      assert {:error, %{kind: :sunna_handoff_conversation_ambiguous, details: details}} =
               Sunna.queue_hand_off(ctx.h, n, act, "letter", ctx.me)

      assert details[:refusal] == "several_open"
      assert details[:open] |> Enum.map(& &1.session_key) |> Enum.sort() == Enum.sort([a, b])

      # Her tool's text names both by key, so she can hand off naming one.
      text =
        Common.text(Sunna.queue_hand_off(ctx.h, n, act, "letter", ctx.me))

      assert text =~ "2 open conversations"
      assert text =~ "session_key #{a}"
      assert text =~ "session_key #{b}"

      assert :ok = Sunna.queue_hand_off(ctx.h, n, act, "letter", ctx.me, session_key: a)
      assert %{state: :live, session_key: ^a, runtime: "codex"} = Sunna.binding(ctx.h, n, act)

      {:ok, q} =
        Service.add_question(
          ctx.h,
          n,
          %{asks: act, answerer: "witness:#{ctx.witness_id}", decision: "Keep it?", lean: "Yes."},
          ctx.me
        )

      :ok = Service.answer_question(ctx.h, n, q, "Keep it.", ctx.andrew)
      assert {:ok, :letter} = Routes.answered(ctx.h, n, q)

      # Addressed by the binding's key, never by the shared title (the
      # inbox reading by key is memory's, kumbukumbu#169).
      assert [answer] =
               for(
                 l <- Kumbukumbu.letters(ctx.id),
                 l.from_name == "the house queue",
                 do: l
               )

      assert answer.to_name == "coder"
      assert answer.to_session == a
      refute answer.to_session == b
    end

    test "a key that is no open conversation of her primary's is refused, listing the open",
         ctx do
      a = open_conversation(ctx)
      {n, act} = step(ctx)

      assert {:error, %{kind: :sunna_handoff_conversation_unknown, details: details}} =
               Sunna.queue_hand_off(ctx.h, n, act, "letter", ctx.me, session_key: "nope")

      assert details[:refusal] == "not_open"
      assert [%{session_key: ^a}] = details[:open]
      assert details[:named] =~ "nope is no open conversation"
      assert details[:named] =~ "session_key #{a}"
    end

    test "23: read in a turn that ends without a take, the step says so and is not active", ctx do
      a = open_conversation(ctx)
      {n, act} = step(ctx)
      letter = letter_for(ctx, n, act)

      assert :ok = Sunna.queue_hand_off(ctx.h, n, act, "letter", ctx.me)
      assert %{letters: [^letter]} = Sunna.binding(ctx.h, n, act)
      assert %{words: "handed off; addressed to " <> _} = view(ctx, n, act)

      turn = Kumbukumbu.turn_ref()
      {:ok, _} = Kumbukumbu.start_turn(ctx.id, a, turn, ctx.me, %{})

      :ok =
        Kumbukumbu.record_context(
          ctx.id,
          a,
          turn,
          [%{label: "letters", text: "1 letter", reason: "letters waiting"}],
          ctx.me
        )

      :ok = Kumbukumbu.close_turn(ctx.id, a, turn, "stop", ctx.me)

      words = "read in turn #{turn}, not taken"
      assert %{state: "live", words: ^words} = view(ctx, n, act)
      refute row(ctx, n, act).status == "active"
    end

    test "its four transitions: bound, ended, resumed, cleared by a reopen", ctx do
      a = open_conversation(ctx)
      {n, act} = step(ctx)
      :ok = Sunna.queue_hand_off(ctx.h, n, act, "letter", ctx.me)

      assert :ok = Coders.session_ended(ctx.id, a, "exit", Clock.now())
      assert %{state: "ended", words: "bound conversation ended"} = view(ctx, n, act)
      assert Enum.any?(Sunna.coder_bells(ctx.id), &(&1.kind == "binding_ended"))

      assert :ok = Coders.session_resumed(a)
      assert %{state: :live, session_key: ^a} = Sunna.binding(ctx.h, n, act)
      refute Enum.any?(Sunna.coder_bells(ctx.id), &(&1.kind == "binding_ended"))

      :ok = Sunna.queue_block(ctx.h, n, act, "stuck", nil, ctx.andrew)
      :ok = Sunna.queue_reopen(ctx.h, n, act, "again", ctx.andrew)
      assert Sunna.binding(ctx.h, n, act) == nil
    end

    test "with none open the binding waits, and settles on the conversation that answers a wake",
         ctx do
      {n, act} = step_with_none_open(ctx)
      letter = letter_for(ctx, n, act)

      assert :ok = Sunna.queue_hand_off(ctx.h, n, act, "letter", ctx.me)
      assert %{state: :pending, session_key: nil} = Sunna.binding(ctx.h, n, act)

      c = open_conversation(ctx)
      assert :ok = Coders.wake_answered(ctx.id, c, nil)
      assert %{state: :live, session_key: ^c, letters: [^letter]} = Sunna.binding(ctx.h, n, act)
      assert %{to_session: ^c} = Kumbukumbu.letter_status(ctx.id, letter)
    end
  end

  # Attached once (a conversation opened), every one since ended.
  defp step_with_none_open(ctx) do
    a = open_conversation(ctx)
    s = step(ctx)
    :ok = Kumbukumbu.end_session(ctx.id, a, "exit", ctx.me)
    s
  end

  describe "the primary's limit (sunna#219)" do
    test "blocks each step bound to the conversation once, naming its source; one bell", ctx do
      a = open_conversation(ctx)
      {n, act} = step(ctx)
      :ok = Sunna.queue_hand_off(ctx.h, n, act, "letter", ctx.me)
      reset = DateTime.add(Clock.now(), 3600, :second) |> DateTime.truncate(:second)

      e = %{resident_id: ctx.id, session_key: a, turn_ref: "t1", runtime: "codex", reset: reset}

      assert %{blocked: [^act], refused: []} = Coders.limit_reported(e)
      assert %{blocked: [^act]} = Coders.limit_reported(e)

      blocked = row(ctx, n, act)
      assert blocked.status == "blocked"
      assert blocked.reason =~ "Codex usage limit; resets "
      assert %{"kind" => "limit", "turn_ref" => "t1", "session_key" => ^a} = blocked.block_source

      assert [%{kind: "coder_limit", about: %{blocked: [^act]}}] =
               Enum.filter(Sunna.coder_bells(ctx.id), &(&1.kind == "coder_limit"))

      # The conversation's end afterwards: the block's words stand.
      :ok = Coders.session_ended(ctx.id, a, "exit", Clock.now())
      assert %{state: "ended", words: nil} = view(ctx, n, act)
      refute Enum.any?(Sunna.coder_bells(ctx.id), &(&1.kind == "binding_ended"))
    end

    test "20: once its reset passes the bell rings for the step, which stays blocked", ctx do
      a = open_conversation(ctx)
      {n, act} = step(ctx)
      :ok = Sunna.queue_hand_off(ctx.h, n, act, "letter", ctx.me)
      past = DateTime.add(Clock.now(), -60, :second) |> DateTime.truncate(:second)

      Coders.limit_reported(%{
        resident_id: ctx.id,
        session_key: a,
        turn_ref: "t2",
        runtime: "codex",
        reset: past
      })

      assert [%{about: %{step: ^act}}] =
               Enum.filter(Sunna.coder_bells(ctx.id), &(&1.kind == "limit_reset_due"))

      assert row(ctx, n, act).status == "blocked"
    end
  end

  describe "46: the old spelling's window (sunna#217)" do
    test "inside it a write is read as coder:<id> with a deprecation line", ctx do
      old = "claude-code:#{ctx.id}"

      assert {:ok, %{"assignee" => coder}, true} = Sunna.coder_alias(%{"assignee" => old})
      assert coder == ctx.coder
      assert {:ok, same, false} = Sunna.coder_alias(%{"assignee" => ctx.coder})
      assert same == %{"assignee" => ctx.coder}
      assert Sunna.coder_alias_line() =~ "coder:<id>"
    end

    test "after it the write is refused, naming coder:<id>", ctx do
      configure(%{{:sunna, :claude_code_alias_until} => ~D[2026-01-01]})

      assert {:error, %{kind: :sunna_claude_code_alias_retired} = e} =
               Sunna.coder_alias(%{"assignee" => "claude-code:#{ctx.id}"})

      assert e.remedy =~ "coder:"
    end
  end
end

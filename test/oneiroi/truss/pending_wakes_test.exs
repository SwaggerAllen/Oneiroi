defmodule Oneiroi.Truss.PendingWakesTest do
  @moduledoc """
  The wake with no session key (truss#10) and the settle at her
  primary's opening (sunna#221): a step handed off with no conversation
  open sends one null-key wake, at most one standing; a `no_session`
  parks it under start-needed with no automatic retry; the hello and Try
  again each consider once; a conversation of her primary opening by
  hand settles every pending binding, once; the offline bell and the
  no-daemon case read the pending letters. Acceptance examples 25 (its
  platform half), 26, 27, 30, 31, 32 and 33 of the proposal behind
  truss#10 and sunna#221, and a genuine busy (truss#10's *Already
  running*).
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.PubSub
  alias Oneiroi.Brain.NeedsYou.Truss, as: Bell
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Scope
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Coder.Coders
  alias Oneiroi.Sunna.Events.Queue.StepBound
  alias Oneiroi.Truss
  alias Oneiroi.Truss.LetterWakes
  alias Oneiroi.Truss.Store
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

    # Attached once (a conversation opened), every one since ended: a
    # handoff binds pending.
    {:ok, first} = open(resident.id, witness.id, me, "coder-codex", "codex")
    :ok = Kumbukumbu.end_session(resident.id, first, "exit", me)

    :ok = PubSub.subscribe(:truss, :daemons)

    %{
      id: resident.id,
      slug: resident.slug,
      h: h,
      me: me,
      andrew: andrew,
      account_id: witness.id,
      coder: "coder:#{resident.id}"
    }
  end

  defp open(id, account_id, actor, adapter, runtime),
    do:
      Kumbukumbu.open_adapter(id, adapter, [account_id], actor,
        label: "lily-code",
        runtime: runtime
      )

  defp open_by_hand(ctx, adapter \\ "coder-codex", runtime \\ "codex") do
    {:ok, key} = open(ctx.id, ctx.account_id, ctx.me, adapter, runtime)
    key
  end

  # A daemon on the witness's machine listing her Codex coder with no
  # conversation running; its link, online.
  defp daemon(ctx) do
    {:ok, token, _} = Truss.register_daemon(ctx.account_id, "andre-pc", ctx.andrew)
    {:ok, link} = Truss.authenticate(token)
    :ok = Truss.connected(link)
    {[%Message.Ack{}], link, :ok} = hello(ctx, link)
    assert_receive {:truss_hello, _coders}
    link
  end

  defp hello(ctx, link) do
    Truss.frame(
      JSON.encode!(%{
        "type" => "hello",
        "msg_id" => Ecto.UUID.generate(),
        "daemon_id" => "6f1c3a52-1d2e-4b8a-9c3d-0e1f2a3b4c5d",
        "machine" => "andre-pc",
        "version" => "0.1.0",
        "coders" => [
          %{"slug" => ctx.slug, "runtime" => "codex", "session_key" => nil, "idle" => true}
        ],
        "delegations" => []
      }),
      link
    )
  end

  # A step handed off with no conversation open, its letter written
  # first, as the handoff prompt asks: bound pending, the letter held
  # with no key.
  defp hand_off(ctx) do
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

    act = "#{n}.1"

    {:ok, %{number: letter}} =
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

    :ok = Sunna.queue_hand_off(ctx.h, n, act, "letter ##{letter}", ctx.me)
    assert %{state: :pending, session_key: nil} = Sunna.binding(ctx.h, n, act)
    %{n: n, act: act, letter: letter}
  end

  # The handoff's own trigger: the eventual handler's clause for a
  # pending StepBound.
  defp handed(ctx, step) do
    :ok =
      LetterWakes.handle(
        %StepBound{
          actor: ctx.me,
          at: Clock.now(),
          id: ctx.h,
          task: step.n,
          act: step.act,
          resident_id: ctx.id,
          session_key: nil
        },
        %{}
      )
  end

  defp wake_sent(link) do
    hash = link.token_hash

    assert_receive {:oneiroi, _, {:send, ^hash, %Message.Wake{session_key: nil} = wake}, _},
                   1_000

    wake
  end

  defp no_wake(link) do
    hash = link.token_hash
    refute_receive {:oneiroi, _, {:send, ^hash, %Message.Wake{session_key: nil}}, _}, 300
  end

  defp answer(ctx, link, wake, outcome),
    do:
      Wakes.answered(ctx.account_id, link.token_hash, %Message.WakeResult{
        msg_id: Ecto.UUID.generate(),
        wake_id: wake.wake_id,
        outcome: outcome
      })

  # The opening's settle is the coder reactions' (sunna#221), an eventual
  # subscription: read until the step is live on the key. It settles her
  # pending bindings one dispatch at a time, oldest binding first, and
  # under the test clock every binding's since is the same instant, so
  # their order is the table's: one step live says nothing of another.
  # A test of several steps waits on each of them.
  defp settled(ctx, steps, key) when is_list(steps),
    do: Enum.each(steps, &settled(ctx, &1, key))

  defp settled(ctx, step, key) do
    assert %{state: :live, session_key: ^key} =
             eventually(
               fn -> Sunna.binding(ctx.h, step.n, step.act) end,
               &match?(%{state: :live}, &1)
             )
  end

  defp kinds(ctx, kind), do: Enum.filter(Bell.entries(ctx.id), &(&1.kind == kind))

  describe "the wake with no session key (truss#10)" do
    for outcome <- ~w(no_session busy) do
      test "a pending consideration in flight cannot send after another wake answers #{outcome}",
           ctx do
        outcome = unquote(outcome)
        link = daemon(ctx)
        test = self()
        probe = make_ref()
        first = :atomics.new(1, [])

        :ok =
          :telemetry.attach(
            probe,
            [:oneiroi, :kumbukumbu, :issue_wake, :stop],
            fn _event, _measurements, _metadata, _config ->
              if test in (Process.get(:"$callers") || []) and :atomics.add_get(first, 1, 1) == 1 do
                send(test, {:wake_in_flight, self()})

                receive do
                  ^probe -> :ok
                after
                  5_000 -> :ok
                end
              end
            end,
            nil
          )

        on_exit(fn -> :telemetry.detach(probe) end)

        a = hand_off(ctx)
        assert_receive {:wake_in_flight, caller}, 2_000

        assert {:sent, wake_id} = Wakes.consider_pending(ctx.id)
        assert %Message.Wake{wake_id: ^wake_id, letter: letter} = wake = wake_sent(link)
        assert letter == a.letter
        :ok = answer(ctx, link, wake, outcome)
        send(caller, probe)

        no_wake(link)

        assert %{outcome: ^outcome} =
                 Scope.account(ctx.account_id, fn -> Store.wake(wake_id) end)
      end
    end

    test "26: two handoffs before an answer send one wake, naming the oldest letter; the opening settles both",
         ctx do
      link = daemon(ctx)
      a = hand_off(ctx)
      handed(ctx, a)
      wake = wake_sent(link)
      assert wake.session_key == nil
      assert wake.letter == a.letter
      assert wake.runtime == "codex"
      assert byte_size(wake.nonce) == 32

      b = hand_off(ctx)
      handed(ctx, b)
      no_wake(link)
      assert :standing = Wakes.consider_pending(ctx.id)

      # 25's platform half: the conversation the wake started opens,
      # settling both bindings live, their letters routed to its key.
      key = open_by_hand(ctx)
      settled(ctx, [a, b], key)
      :ok = answer(ctx, link, wake, "started")

      for s <- [a, b] do
        assert %{state: :live, session_key: ^key} = Sunna.binding(ctx.h, s.n, s.act)
        assert %{to_session: ^key} = Kumbukumbu.letter_status(ctx.id, s.letter)
      end

      assert :nothing_pending = Wakes.consider_pending(ctx.id)
      no_wake(link)
    end

    test "30: one no_session is one wake and one bell entry; a handoff while parked sends nothing; Try again sends exactly one more",
         ctx do
      link = daemon(ctx)
      a = hand_off(ctx)
      handed(ctx, a)
      wake = wake_sent(link)
      :ok = answer(ctx, link, wake, "no_session")

      command = "oneiroi-codex #{ctx.slug}"

      assert [
               %{
                 ref: "start-needed:" <> _,
                 about: %{
                   command: ^command,
                   reason: "parked",
                   machine: "andre-pc",
                   held_letters: 1
                 }
               }
             ] = kinds(ctx, "truss_start_needed")

      assert [] = kinds(ctx, "truss_wrong_target")
      assert [] = Truss.wrong_targets(ctx.id)

      # No automatic retry, and the consideration answers parked.
      no_wake(link)
      assert :parked = Wakes.consider_pending(ctx.id)

      # A second handoff while parked joins the batch and sends nothing.
      b = hand_off(ctx)
      handed(ctx, b)
      no_wake(link)
      assert [%{about: %{held_letters: 2}}] = kinds(ctx, "truss_start_needed")

      # Try again considers once, past the park: exactly one more wake.
      assert {:ok, "sent"} = Truss.retry_start(ctx.account_id, ctx.id)
      again = wake_sent(link)
      assert again.letter == a.letter
      no_wake(link)
      assert :standing = Wakes.consider_pending(ctx.id)
    end

    test "31: a hand start recovers a parked start on its opening alone; a repeated opening moves nothing",
         ctx do
      link = daemon(ctx)
      a = hand_off(ctx)
      handed(ctx, a)
      :ok = answer(ctx, link, wake_sent(link), "no_session")
      b = hand_off(ctx)
      assert [_] = kinds(ctx, "truss_start_needed")

      # The witness runs oneiroi-codex by hand: its opening alone, through
      # the coder reactions' own subscription, with no hello and no
      # consideration.
      key = open_by_hand(ctx)
      settled(ctx, [a, b], key)

      for s <- [a, b] do
        assert %{state: :live, session_key: ^key} = Sunna.binding(ctx.h, s.n, s.act)
        assert %{to_session: ^key} = Kumbukumbu.letter_status(ctx.id, s.letter)
      end

      assert [] = kinds(ctx, "truss_start_needed")
      assert Truss.start_needed(ctx.id) == nil

      # A second opening finds no pending binding.
      :ok = Coders.session_opened(ctx.id, key, "coder-codex")
      assert %{state: :live, session_key: ^key} = Sunna.binding(ctx.h, a.n, a.act)

      # The park ended with the settle: once that conversation ends, a
      # fresh handoff sends a wake.
      :ok = Kumbukumbu.end_session(ctx.id, key, "exit", ctx.me)
      c = hand_off(ctx)
      handed(ctx, c)
      assert %Message.Wake{session_key: nil, letter: letter} = wake_sent(link)
      assert letter == c.letter
    end

    test "32: a hand start beats a standing wake; busy is recorded and nothing is considered again",
         ctx do
      link = daemon(ctx)
      a = hand_off(ctx)
      handed(ctx, a)
      wake = wake_sent(link)

      key = open_by_hand(ctx)
      settled(ctx, a, key)
      :ok = answer(ctx, link, wake, "busy")

      assert %{state: :live, session_key: ^key} = Sunna.binding(ctx.h, a.n, a.act)
      no_wake(link)
      assert :nothing_pending = Wakes.consider_pending(ctx.id)
      assert [] = kinds(ctx, "truss_start_needed")
    end

    test "a genuine busy (a Codex running, its conversation not yet opened): recorded, no park, no bell, nothing sent; its opening settles",
         ctx do
      link = daemon(ctx)
      a = hand_off(ctx)
      wake = wake_sent(link)
      :ok = answer(ctx, link, wake, "busy")

      # Recorded and no longer standing; not parked, so no start-needed
      # entry and no wrong target; the answer considers nothing again.
      assert %{outcome: "busy", parked_steps: []} =
               Scope.account(ctx.account_id, fn -> Store.wake(wake.wake_id) end)

      assert [] = Scope.account(ctx.account_id, fn -> Store.standing_null_wakes(ctx.id) end)

      no_wake(link)
      assert [] = kinds(ctx, "truss_start_needed")
      assert Truss.start_needed(ctx.id) == nil
      assert [] = kinds(ctx, "truss_wrong_target")

      # The binding stays pending and the letter held with no key.
      assert %{state: :pending, session_key: nil} = Sunna.binding(ctx.h, a.n, a.act)
      assert %{to_session: nil} = Kumbukumbu.letter_status(ctx.id, a.letter)

      # The running conversation's own opening settles the binding.
      key = open_by_hand(ctx)
      settled(ctx, a, key)
      assert %{to_session: ^key} = Kumbukumbu.letter_status(ctx.id, a.letter)
      assert :nothing_pending = Wakes.consider_pending(ctx.id)
      no_wake(link)
    end

    test "33: no daemon at all: no wake, the consideration says so, start-needed shows; a hand start settles it",
         ctx do
      a = hand_off(ctx)
      assert :no_daemon = Wakes.consider_pending(ctx.id)
      command = "oneiroi-codex #{ctx.slug}"

      assert [%{about: %{command: ^command, reason: "no_daemon", machine: nil}}] =
               kinds(ctx, "truss_start_needed")

      key = open_by_hand(ctx)
      settled(ctx, a, key)
      assert [] = kinds(ctx, "truss_start_needed")
    end

    test "27: offline, the pending letter is on the offline bell; the reconnect's hello sends the wake",
         ctx do
      link = daemon(ctx)
      :ok = Truss.disconnected(link)
      a = hand_off(ctx)
      handed(ctx, a)
      no_wake(link)
      assert :offline = Wakes.consider_pending(ctx.id)

      assert [%{about: %{machine: "andre-pc", held_letters: 1}}] = kinds(ctx, "truss_offline")

      :ok = Truss.connected(link)
      {[%Message.Ack{}], link, :ok} = hello(ctx, link)
      assert_receive {:truss_hello, coders}
      :ok = Truss.hello(link, coders)
      assert %Message.Wake{session_key: nil, letter: letter} = wake_sent(link)
      assert letter == a.letter
    end
  end

  describe "the settle at her primary's opening (sunna#221)" do
    test "only her primary runtime's coder adapter settles; another adapter of the same runtime does not",
         ctx do
      a = hand_off(ctx)

      # Her writing room's adapter, naming the same runtime.
      {:ok, _} = AgathosDaimon.register_adapter(ctx.id, "writing-room", "brain", ctx.andrew)
      room = open_by_hand(ctx, "writing-room", "codex")
      :ok = Coders.session_opened(ctx.id, room, "writing-room")
      assert %{state: :pending} = Sunna.binding(ctx.h, a.n, a.act)

      # Her coder adapter of a runtime that is not her primary.
      {:ok, _} =
        AgathosDaimon.register_adapter(ctx.id, "coder-claude-code", "brain", ctx.andrew)

      :ok =
        AgathosDaimon.set_coders(
          ctx.id,
          %{primary: "codex", secondaries: ["claude-code"], fallback: true, cap: 4},
          ctx.andrew
        )

      other = open_by_hand(ctx, "coder-claude-code", "claude-code")
      :ok = Coders.session_opened(ctx.id, other, "coder-claude-code")
      :ok = Coders.wake_answered(ctx.id, other, nil)
      assert %{state: :pending} = Sunna.binding(ctx.h, a.n, a.act)

      key = open_by_hand(ctx)
      settled(ctx, a, key)
    end

    test "an ended binding never settles on a new conversation", ctx do
      bound = open_by_hand(ctx)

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

      act = "#{n}.1"
      :ok = Sunna.queue_hand_off(ctx.h, n, act, "letter", ctx.me)
      assert :ok = Coders.session_ended(ctx.id, bound, "exit", Clock.now())
      assert %{state: :ended, session_key: ^bound} = Sunna.binding(ctx.h, n, act)

      key = open_by_hand(ctx)
      :ok = Coders.session_opened(ctx.id, key, "coder-codex")
      assert %{state: :ended, session_key: ^bound} = Sunna.binding(ctx.h, n, act)
      assert :nothing_pending = Wakes.consider_pending(ctx.id)
    end

    test "an opening handled after its conversation ended settles nothing", ctx do
      key = open_by_hand(ctx)
      :ok = Kumbukumbu.end_session(ctx.id, key, "exit", ctx.me)
      a = hand_off(ctx)

      :ok = Coders.session_opened(ctx.id, key, "coder-codex")
      :ok = Coders.wake_answered(ctx.id, key, nil)
      assert %{state: :pending, session_key: nil} = Sunna.binding(ctx.h, a.n, a.act)

      live = open_by_hand(ctx)
      settled(ctx, a, live)
    end
  end
end

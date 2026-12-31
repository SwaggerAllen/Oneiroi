defmodule Oneiroi.Brain.TurnLeaseSessionTest do
  @moduledoc """
  The session's side of a work run's turn (sunna/work#13, brain/turn#4):
  a run's wake refused while a turn runs, never queued; the start sent
  from the turn's own task before anything is assembled, its refusal
  cleaned up before the caller hears it; the step's lease renewed off
  the session, the turn killed when it is lost, marked or about to run
  out, and released on every way out. Two nodes are two session
  processes for one key, started unregistered, each with the lease port
  the test gives it; the lease's own rules are `TurnBindingTest`'s.
  """
  # The session runs the turn and its tools outside the test process,
  # against the shared sandbox.
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Turn.Lease
  alias Oneiroi.Brain.Turn.Session
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Sunna.Error, as: SunnaError
  alias Oneiroi.Sunna.Work.TurnLease

  defmodule Port do
    @moduledoc false
    # The lease port as the session calls it: each call told to the test,
    # each answer the test's, else the start's lease of one second and a
    # live renewal.
    @table :turn_lease_session_port

    def answers(key, list), do: :ets.insert(@table, {key, list})

    defp next(key, default) do
      case :ets.lookup(@table, key) do
        [{^key, [answer | rest]}] ->
          :ets.insert(@table, {key, rest})
          answer

        _none ->
          default
      end
    end

    defp tell(message), do: send(:persistent_term.get({__MODULE__, :test}), message)

    # A start answered by a function runs it in the turn's task first.
    def work_turn_start(_resident_id, _refs, ref) do
      tell({:lease_start, ref})

      case next(:start, {:ok, 1}) do
        answer when is_function(answer, 0) -> answer.()
        answer -> answer
      end
    end

    def work_turn_renew(_resident_id, ref) do
      answer = next(:renew, {:ok, :live})
      tell({:lease_renew, ref, answer})
      answer
    end

    def work_turn_release(_resident_id, ref) do
      tell({:lease_release, ref})
      :ok
    end

    def work_turn_refused(_resident_id, _refs, refused) do
      tell({:lease_refused, refused})
      :ok
    end
  end

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    Fixtures.agreed!(resident.id, witness.id)
    andrew = Actor.new(:witness, witness.id)
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", andrew)
    {:ok, dir} = Oneiroi.SimaQian.repository_dir(resident.id)
    on_exit(fn -> File.rm_rf!(dir) end)
    on_exit(fn -> Fake.clear(for: resident.id) end)
    {:ok, key} = Kumbukumbu.main_session(resident.id, witness.id, andrew)

    :ets.new(:turn_lease_session_port, [:named_table, :public])
    :persistent_term.put({Port, :test}, self())
    on_exit(fn -> :persistent_term.erase({Port, :test}) end)

    test = self()

    # Each model call told to the test, and held until it says go.
    Fake.script(
      fn _request ->
        send(test, {:model, self()})

        receive do
          :go -> {:ok, "Done."}
        after
          5_000 -> {:ok, "Done."}
        end
      end,
      for: resident.id
    )

    {:ok, session} = GenServer.start(Session, {resident.id, key, lease_port: Port})
    on_exit(fn -> if Process.alive?(session), do: Process.exit(session, :kill) end)
    %{id: resident.id, key: key, session: session}
  end

  defp work(ref, household \\ Ecto.UUID.generate()),
    do: %{
      ref: ref,
      text: "a run's turn",
      actor: Actor.platform(),
      opts: [
        as: :note,
        purpose: :work,
        wake_refs: %{
          task: 1,
          act: "1.1",
          space: "house",
          work_run: "run-1",
          work_turn: 1,
          work_household: household
        }
      ]
    }

  defp chat(ref),
    do: %{ref: ref, text: "hello", actor: Actor.platform(), opts: [as: :note, purpose: :chat]}

  defp wake(ctx, item) do
    tag = make_ref()
    :ok = GenServer.call(ctx.session, {:wake, item, {self(), tag}})
    tag
  end

  defp ref, do: "t-#{System.unique_integer([:positive])}"

  defp renewals(ref, acc \\ []) do
    receive do
      {:lease_renew, ^ref, answer} -> renewals(ref, [answer | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  test "example 6: a run's wake while a turn runs is refused as busy and never queued", ctx do
    chat_tag = wake(ctx, chat(ref()))
    assert_receive {:model, model}, 2_000

    r = ref()
    tag = wake(ctx, work(r))
    assert_receive {^tag, {:error, %{kind: :brain_session_busy}}}, 1_000
    assert %{queued: []} = GenServer.call(ctx.session, :working)
    refute_received {:lease_start, ^r}

    send(model, :go)
    assert_receive {^chat_tag, {:ok, _}}, 5_000
    refute_receive {:lease_start, ^r}, 200
  end

  test "a refused start: its own work, then the lease's release, then the caller's answer; no model is called",
       ctx do
    refused = {:error, SunnaError.new(:sunna_work_turn_paused, :sunna_work_turn_paused)}
    Port.answers(:start, [refused])
    r = ref()
    tag = wake(ctx, work(r))

    assert_receive {:lease_start, ^r}, 2_000
    assert_receive {:lease_refused, ^refused}, 2_000
    assert_receive {:lease_release, ^r}, 2_000
    assert_receive {^tag, ^refused}, 2_000
    refute_received {:model, _}
  end

  test "example 14: a renewal that fails is tried again, the next gets through, and the turn goes on",
       ctx do
    fault =
      {:error, SunnaError.new(:sunna_work_turn_lease_fault, :sunna_work_lease_fault)}

    Port.answers(:renew, [fault])
    r = ref()
    tag = wake(ctx, work(r))
    assert_receive {:model, model}, 2_000

    # Past the first lease's deadline (one second, killed at 5/6 of it).
    Process.sleep(1_300)
    assert [^fault, {:ok, :live} | _] = renewals(r)
    send(model, :go)
    assert_receive {^tag, {:ok, _}}, 5_000
    assert_receive {:lease_release, ^r}, 1_000
  end

  test "example 14a: renewals failing to the end: the turn is killed with a sixth of its lease left, then released",
       ctx do
    fault =
      {:error, SunnaError.new(:sunna_work_turn_lease_fault, :sunna_work_lease_fault)}

    Port.answers(:renew, List.duplicate(fault, 100))
    r = ref()
    started = System.monotonic_time(:millisecond)
    tag = wake(ctx, work(r))
    assert_receive {:model, _model}, 2_000

    assert_receive {^tag, {:error, %{kind: :brain_turn_lease_lost}}}, 3_000
    took = System.monotonic_time(:millisecond) - started
    assert took >= 800 and took < 1_000 + 500
    assert_receive {:lease_release, ^r}, 1_000
    assert Enum.all?(renewals(r), &(&1 == fault))
  end

  test "examples 13 and 14b: a renewal that returns the mark kills the turn, and nothing renews it again",
       ctx do
    Port.answers(:renew, [{:ok, :stop_asked}])
    r = ref()
    tag = wake(ctx, work(r))
    assert_receive {:model, _model}, 2_000

    assert_receive {^tag, {:error, %{kind: :brain_turn_lease_lost}}}, 2_000
    assert_receive {:lease_release, ^r}, 1_000
    assert [{:ok, :stop_asked}] = renewals(r)
    refute_receive {:lease_renew, ^r, _}, 800
  end

  test "examples 9 and 14d: a lost lease kills the turn in its model call, and it starts no further call",
       ctx do
    lost = {:error, SunnaError.new(:sunna_work_turn_lease_lost, :sunna_work_lease_lost)}
    Port.answers(:renew, [lost])
    r = ref()
    tag = wake(ctx, work(r))
    assert_receive {:model, model}, 2_000

    assert_receive {^tag, {:error, %{kind: :brain_turn_lease_lost}}}, 2_000
    refute Process.alive?(model)
    refute_receive {:model, _}, 500
    assert_receive {:lease_release, ^r}, 1_000

    # The session takes its next item.
    chat_tag = wake(ctx, chat(ref()))
    assert_receive {:model, next}, 2_000
    send(next, :go)
    assert_receive {^chat_tag, {:ok, _}}, 5_000
  end

  test "a passed deadline is below any monotonic reading, and moving it never lifts it" do
    deadline = :atomics.new(1, signed: true)
    :atomics.put(deadline, 1, System.monotonic_time(:millisecond) + 60_000)
    refute Lease.lapsed?(%{lease: deadline})

    :ok = Lease.lapse(%{lease: deadline})
    assert Lease.lapsed?(%{lease: deadline})
    assert :atomics.get(deadline, 1) == Lease.passed()
    assert Lease.passed() < System.monotonic_time(:millisecond)

    assert Lease.move(deadline, System.monotonic_time(:millisecond) + 60_000) == :passed
    assert Lease.lapsed?(%{lease: deadline})
  end

  test "a write refused as stop asked passes the deadline: the turn starts no further tool call and no model call",
       ctx do
    # The step's lease as the check left it: the turn's own, marked.
    household = Ecto.UUID.generate()
    r = ref()
    Port.answers(:start, [{:ok, 30}])

    :ok =
      TurnLease.take(ctx.id, %{
        household: household,
        act: "1.1",
        run_id: "run-1",
        turn: 1,
        turn_ref: r
      })

    assert TurnLease.ask_stop(ctx.id, "run-1") == 1
    test = self()

    Fake.script(
      fn _request ->
        send(test, {:model, self()})

        {:calls,
         [
           %{
             name: "queue",
             arguments: %{action: "move", task: 1, act: "1.1", move: "finish", note: "drafted"}
           },
           %{name: "bookmark", arguments: %{action: "add", line: "after the stop", summary: "s"}}
         ]}
      end,
      for: ctx.id
    )

    tag = wake(ctx, work(r, household))
    assert_receive {:model, _}, 2_000
    # The next round's model call refused by the loop itself, not a kill.
    assert_receive {^tag, {:error, %{cause: :brain_loop_lease_lapsed}}}, 5_000
    refute_received {:model, _}
    assert Kumbukumbu.bookmarks(ctx.id) == []
    assert_receive {:lease_release, ^r}, 1_000
  end

  test "a live renewal that lands after a write passed the deadline does not lift it", ctx do
    r = ref()
    Port.answers(:start, [{:ok, 30}])
    tag = wake(ctx, work(r))
    assert_receive {:model, model}, 2_000

    %{lease: %{ref: ^r, deadline: deadline}} = :sys.get_state(ctx.session)
    :ok = Lease.lapse(deadline)

    # A renewal sent before the write, answered live after it.
    send(ctx.session, {:lease_renewed, r, System.monotonic_time(:millisecond), {:ok, :live}})
    _ = :sys.get_state(ctx.session)
    assert :atomics.get(deadline, 1) == Lease.passed()
    assert Lease.lapsed?(%{lease: deadline})

    send(model, :go)
    assert_receive {^tag, _}, 5_000
    assert_receive {:lease_release, ^r}, 1_000
  end

  test "example 22: a turn that ends in time releases its lease, its renewals all live", ctx do
    r = ref()
    tag = wake(ctx, work(r))
    assert_receive {:model, model}, 2_000
    Process.sleep(700)
    send(model, :go)
    assert_receive {^tag, {:ok, _}}, 5_000
    assert_receive {:lease_release, ^r}, 1_000
    assert Enum.all?(renewals(r), &(&1 == {:ok, :live}))
  end

  # brain/turn#4 and sunna/work#13 for the compaction's own calls: the
  # flush's model calls and tool calls and the summary's call read the
  # deadline as the loop's do. Compaction on and due in each.
  describe "a compaction at the start of a work turn" do
    @flushing "This conversation is about to be compacted"
    @summarising "You are the compaction machinery"

    setup ctx do
      # For the test and for the session the test started, whose turn
      # tasks read the settings through it (`$callers`).
      changes = %{{:brain, :compaction} => true, {:brain, :compact_after_messages} => 1}
      configure(changes)
      session = ctx.session
      :ok = Oneiroi.Config.override(session, changes)
      on_exit(fn -> Oneiroi.Config.clear_override(session) end)
      actor = Actor.new(:resident, ctx.id)

      :ok =
        Kumbukumbu.capture(
          ctx.id,
          ctx.key,
          "seed",
          Clock.now(),
          [
            %{role: :user, content: "seed"}
          ],
          actor
        )

      :ok
    end

    # The flush answers `flush.(round)`, the summary and the reply as
    # given; each call is told to the test as `{:called, kind}`.
    defp script_compaction(ctx, flush) do
      test = self()

      Fake.script(
        fn request ->
          kind =
            cond do
              says?(request, @flushing) -> :flush
              says?(request, @summarising) -> :summary
              true -> :reply
            end

          send(test, {:called, kind})

          case kind do
            :flush -> flush.(Enum.count(request.messages, &Map.get(&1, :tool_calls)))
            :summary -> {:ok, "The witness said seed."}
            :reply -> {:ok, "Answered."}
          end
        end,
        for: ctx.id
      )
    end

    defp says?(request, text),
      do:
        Enum.any?(request.messages, &String.starts_with?(to_string(Map.get(&1, :content)), text))

    defp called do
      receive do
        {:called, kind} -> [kind | called()]
      after
        0 -> []
      end
    end

    defp compacted(ctx) do
      for e <- Oneiroi.EventStore.stream_all_forward(),
          String.contains?(e.stream_uuid, ctx.id),
          String.ends_with?(e.event_type, "Compacted"),
          do: e
    end

    defp running_deadline(session) do
      %{running: %{deadline: deadline}} = :sys.get_state(session)
      deadline
    end

    defp uncompacted!(ctx),
      do: assert({:ok, %{summary: nil}, _count} = Kumbukumbu.uncompacted(ctx.id, ctx.key))

    test "a deadline passed as the flush begins: no flush call, no summary call, no Compacted, no model call from the loop",
         ctx do
      session = ctx.session

      # Passed in the turn's own task, once its start has gone through.
      Port.answers(:start, [
        fn ->
          :ok = Lease.lapse(running_deadline(session))
          {:ok, 30}
        end
      ])

      script_compaction(ctx, fn _round -> {:ok, "Kept nothing."} end)
      r = ref()
      tag = wake(ctx, work(r))

      assert_receive {^tag, {:error, %{cause: :brain_loop_lease_lapsed}}},
                     5_000

      assert called() == []
      assert compacted(ctx) == []
      uncompacted!(ctx)
      assert_receive {:lease_release, ^r}, 1_000
    end

    test "a queue write in the flush refused as stop asked: the next call in its batch does not run, and no model call follows",
         ctx do
      household = Ecto.UUID.generate()
      r = ref()
      Port.answers(:start, [{:ok, 30}])

      :ok =
        TurnLease.take(ctx.id, %{
          household: household,
          act: "1.1",
          run_id: "run-1",
          turn: 1,
          turn_ref: r
        })

      assert TurnLease.ask_stop(ctx.id, "run-1") == 1

      script_compaction(ctx, fn _round ->
        {:calls,
         [
           %{
             name: "queue",
             arguments: %{action: "move", task: 1, act: "1.1", move: "finish", note: "drafted"}
           },
           %{name: "bookmark", arguments: %{action: "add", line: "after the stop", summary: "s"}}
         ]}
      end)

      tag = wake(ctx, work(r, household))

      assert_receive {^tag, {:error, %{cause: :brain_loop_lease_lapsed}}},
                     5_000

      assert called() == [:flush]
      assert Kumbukumbu.bookmarks(ctx.id) == []
      assert compacted(ctx) == []
      uncompacted!(ctx)
      assert_receive {:lease_release, ^r}, 1_000
    end

    test "a deadline passing between the flush and the summary: no summary call, no Compacted",
         ctx do
      session = ctx.session
      Port.answers(:start, [{:ok, 30}])

      script_compaction(ctx, fn _round ->
        :ok = Lease.lapse(running_deadline(session))
        {:ok, "Kept nothing."}
      end)

      r = ref()
      tag = wake(ctx, work(r))

      assert_receive {^tag, {:error, %{cause: :brain_loop_lease_lapsed}}},
                     5_000

      assert called() == [:flush]
      assert compacted(ctx) == []
      uncompacted!(ctx)
      assert_receive {:lease_release, ^r}, 1_000
    end

    test "a turn with no lease compacts as before", ctx do
      script_compaction(ctx, fn _round -> {:ok, "Kept nothing."} end)
      tag = wake(ctx, chat(ref()))
      assert_receive {^tag, {:ok, _}}, 5_000
      assert called() == [:flush, :summary, :reply]
      assert [_] = compacted(ctx)
    end
  end
end

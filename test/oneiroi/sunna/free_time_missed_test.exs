defmodule Oneiroi.Sunna.FreeTimeMissedTest do
  @moduledoc """
  A free-time slot that never ran says so (sunna/free_time#3; Lily's
  design/missed-free-time-slots.md, revision 2, its tests 1 to 34 and 42
  to 44): on the fake clock, driving `Sunna.tick/1`, a slot owed whose
  window closed with nothing recorded is recorded missed once, unless it
  is still under way; a later run, rest or failure replaces it.
  """
  use Oneiroi.DataCase, async: true
  use Oban.Testing, repo: Oneiroi.Repo

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.AgathosDaimon.Projectors.Residents
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Error, as: BrainError
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Events
  alias Oneiroi.Sunna.FreeTime.FreeTimes
  alias Oneiroi.Sunna.FreeTime.Worker
  alias Oneiroi.Sunna.Schedules.Projector
  alias Oneiroi.Sunna.Schedules.Schedule
  alias Oneiroi.Sunna.Store
  alias Oneiroi.Sunna.Wake

  @start ~U[2026-10-26 07:00:00.000000Z]
  @day "2026-10-26"
  @next "2026-10-27"
  @since ~U[2026-01-01 00:00:00.000000Z]

  defmodule Failing do
    @moduledoc false
    alias Oneiroi.Brain.Error

    # The wake port failing the first turn, as a provider does.
    def wake(_resident_id, _key, _note, _purpose),
      do: {:error, Error.new(:brain_turn_failed, :brain_turn_provider_failed)}

    def wake_for(_resident_id, _key, _note, _purpose, _opts),
      do: {:error, Error.new(:brain_turn_failed, :brain_turn_provider_failed)}
  end

  defmodule Outlasted do
    @moduledoc false
    alias Oneiroi.Brain.Error

    def wake(_resident_id, _key, _note, _purpose),
      do: {:error, Error.new(:brain_wake_outlasted, :brain_session_wake_outlasted)}

    def wake_for(_resident_id, _key, _note, _purpose, _opts),
      do: {:error, Error.new(:brain_wake_outlasted, :brain_session_wake_outlasted)}
  end

  setup do
    Clock.Fake.put(@start)
    {:ok, resident(nil)}
  end

  # A resident made now, in `zone` (UTC by default), with a key and a
  # fake provider that answers.
  defp resident(zone) do
    witness = Fixtures.account!()
    r = Fixtures.resident!(witness)
    actor = Actor.new(:witness, witness.id)
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", actor)
    if zone, do: :ok = AgathosDaimon.set_timezone(r.id, zone, actor)
    Fake.reply("Herons.", for: r.id)
    on_exit(fn -> Fake.clear(for: r.id) end)
    %{id: r.id, actor: actor, witness: witness}
  end

  defp tick(id, at) do
    Clock.Fake.put(at)
    assert :ok = Sunna.tick(id)
  end

  defp rows(id),
    do:
      Scope.resident(id, fn ->
        Repo.all(from(r in Store.FreeTimeRun, order_by: [r.at, r.slot]))
      end)

  defp settings(id), do: Scope.resident(id, fn -> Store.settings() end)

  defp missed(id), do: for(r <- rows(id), r.noticed_at, do: r)

  defp events(id) do
    case Oneiroi.EventStore.read_stream_forward("schedule-" <> id, 0, 10_000) do
      {:ok, events} -> Enum.map(events, & &1.data)
      {:error, :stream_not_found} -> []
    end
  end

  defp missed_events(id), do: for(%Events.FreeTimeMissed{} = e <- events(id), do: e)

  defp sessions(id),
    do: for(%{kind: "free_time", key: k} <- Kumbukumbu.sessions({:resident, id}), do: k)

  defp same?(a, b), do: DateTime.compare(a, b) == :eq

  defp dispatch!(command), do: assert({:ok, _} = Commands.schedule_dispatch_sited(command))

  defp record(id, day, slot, at, opts \\ []) do
    Clock.Fake.put(at)

    dispatch!(%Commands.RecordFreeTime{
      actor: Actor.platform(),
      at: at,
      id: id,
      day: day,
      slot: slot,
      session_key: Keyword.get(opts, :session_key, "k-" <> slot),
      reason: Keyword.get(opts, :reason)
    })
  end

  defp rest(id, day, slot, at) do
    Clock.Fake.put(at)

    dispatch!(%Commands.RestFreeTime{
      actor: Actor.platform(),
      at: at,
      id: id,
      day: day,
      slot: slot,
      reason: "not enough left tonight"
    })
  end

  defp setting(key, value), do: configure(%{{:sunna, key} => value})

  defp port(module), do: setting(:wake, module)

  # ---- the miss itself ----

  test "1, 2: back after the window, one missed row, at the slot, noticed now; once, whatever the ticks",
       ctx do
    :ok = Sunna.set_free_time(ctx.id, ["08:00"], ctx.actor)
    tick(ctx.id, ~U[2026-10-26 08:20:00.000000Z])

    assert [%{day: @day, slot: "08:00", outcome: "missed", session_key: nil} = r] = rows(ctx.id)
    assert same?(r.at, ~U[2026-10-26 08:00:00Z])
    assert same?(r.noticed_at, ~U[2026-10-26 08:20:00Z])
    # Nothing opened, nothing spent.
    assert sessions(ctx.id) == []
    assert Nisaba.spend(ctx.id, :witness, :purpose, @since) == []

    for n <- 1..10, do: tick(ctx.id, DateTime.add(~U[2026-10-26 08:20:00.000000Z], n * 60))

    # Two ticks at the same instant.
    tick(ctx.id, ~U[2026-10-26 08:40:00.000000Z])
    tick(ctx.id, ~U[2026-10-26 08:40:00.000000Z])

    assert [_one] = rows(ctx.id)
    assert [%Events.FreeTimeMissed{slot: "08:00", reason: "never_began"}] = missed_events(ctx.id)
  end

  test "2: the same candidate twice in one command, or two commands, is one miss", ctx do
    :ok = Sunna.set_free_time(ctx.id, ["08:00"], ctx.actor)
    Clock.Fake.put(~U[2026-10-26 08:20:00.000000Z])

    miss = %{day: @day, slot: "08:00", due: ~U[2026-10-26 08:00:00.000000Z], reason: :never_began}

    command = %Commands.RecordFreeTimeMissed{
      actor: Actor.platform(),
      at: Clock.now(),
      id: ctx.id,
      misses: [miss, miss],
      default_times: ["14:30", "22:30"]
    }

    dispatch!(command)
    dispatch!(command)
    assert [_one] = missed(ctx.id)
    assert [_one_event] = missed_events(ctx.id)
  end

  test "3: inside the window the slot still runs, and no miss is recorded", ctx do
    :ok = Sunna.set_free_time(ctx.id, ["08:00"], ctx.actor)
    tick(ctx.id, ~U[2026-10-26 08:05:00.000000Z])
    tick(ctx.id, ~U[2026-10-26 08:20:00.000000Z])
    tick(ctx.id, ~U[2026-10-26 09:00:00.000000Z])

    assert [%{slot: "08:00", outcome: "ran", noticed_at: nil}] = rows(ctx.id)
    assert missed_events(ctx.id) == []
  end

  test "4: down over midnight, both slots are recorded on the day they were due", ctx do
    :ok = Sunna.set_free_time(ctx.id, ["14:30", "22:30"], ctx.actor)
    tick(ctx.id, ~U[2026-10-27 05:24:00.000000Z])

    assert [%{day: @day, slot: "14:30"}, %{day: @day, slot: "22:30"}] = missed(ctx.id)
  end

  test "5: the next slot still runs after a miss", ctx do
    :ok = Sunna.set_free_time(ctx.id, ["00:00", "09:30"], ctx.actor)
    tick(ctx.id, ~U[2026-10-26 09:31:00.000000Z])
    tick(ctx.id, ~U[2026-10-27 09:31:00.000000Z])

    assert [%{day: @next, slot: "00:00", outcome: "missed"}] = missed(ctx.id)

    assert [%{day: @day, slot: "09:30"}, %{day: @next, slot: "09:30"}] =
             for(r <- rows(ctx.id), r.outcome == "ran", do: r)
  end

  test "6: a one-off whose window passed is missed, today and across midnight", ctx do
    :ok = Sunna.set_free_time(ctx.id, ["14:30"], ctx.actor)
    :ok = Sunna.add_free_time_once(ctx.id, @day, "10:00", ctx.actor)
    :ok = Sunna.add_free_time_once(ctx.id, @day, "23:30", ctx.actor)
    tick(ctx.id, ~U[2026-10-26 10:20:00.000000Z])

    assert [%{day: @day, slot: "once 10:00", outcome: "missed"} = r] = missed(ctx.id)
    assert same?(r.at, ~U[2026-10-26 10:00:00Z])

    tick(ctx.id, ~U[2026-10-26 14:31:00.000000Z])
    tick(ctx.id, ~U[2026-10-27 00:10:00.000000Z])

    assert ["once 10:00", "once 23:30"] = for(r <- missed(ctx.id), do: r.slot)
    assert Enum.all?(missed(ctx.id), &(&1.day == @day))
  end

  test "7: more than seven days down, only today and the six days before it", ctx do
    :ok = Sunna.set_free_time(ctx.id, ["08:00"], ctx.actor)
    tick(ctx.id, ~U[2026-11-04 09:00:00.000000Z])

    assert ~w(2026-10-29 2026-10-30 2026-10-31 2026-11-01 2026-11-02 2026-11-03 2026-11-04) ==
             for(r <- missed(ctx.id), do: r.day)
  end

  test "8: paused two days, then woken: nothing from before the waking", ctx do
    :ok = Sunna.set_free_time(ctx.id, ["08:00"], ctx.actor)
    Clock.Fake.put(~U[2026-10-26 07:30:00.000000Z])

    {:ok, _} =
      AgathosDaimon.Router.dispatch(%AgathosDaimon.Commands.PauseResident{
        actor: ctx.actor,
        at: Clock.now(),
        id: ctx.id,
        reason: "away"
      })

    # Paused, the tick skips her.
    Clock.Fake.put(~U[2026-10-27 09:00:00.000000Z])
    assert :skipped = Sunna.tick(ctx.id)
    Clock.Fake.put(~U[2026-10-28 09:00:00.000000Z])

    {:ok, _} =
      AgathosDaimon.Router.dispatch(%AgathosDaimon.Commands.WakeResident{
        actor: ctx.actor,
        at: Clock.now(),
        id: ctx.id,
        reason: "back"
      })

    tick(ctx.id, ~U[2026-10-28 09:00:00.000000Z])
    assert missed(ctx.id) == []

    tick(ctx.id, ~U[2026-10-29 08:20:00.000000Z])
    assert [%{day: "2026-10-29"}] = missed(ctx.id)
  end

  test "8: formed today, and opened by her first agreement today: nothing from before it" do
    witness = Fixtures.account!()
    actor = Actor.new(:witness, witness.id)

    {:ok, id} =
      AgathosDaimon.create_forming(
        "Wren",
        "wren-#{System.unique_integer([:positive])}",
        witness.id,
        actor
      )

    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", actor)
    :ok = Sunna.set_free_time(id, ["08:00", "13:00"], actor)

    Clock.Fake.put(~U[2026-10-26 09:00:00.000000Z])
    :ok = AgathosDaimon.pin_model(id, "fake/model", "witness", actor)
    :ok = AgathosDaimon.awaken(id, "awake", actor)
    # Awake, the witness's alone: the tick skips her until the agreement.
    Clock.Fake.put(~U[2026-10-26 10:00:00.000000Z])
    assert :skipped = Sunna.tick(id)

    Clock.Fake.put(~U[2026-10-26 12:00:00.000000Z])
    Fixtures.agreed!(id, witness.id)
    tick(id, ~U[2026-10-26 13:20:00.000000Z])

    assert [%{slot: "13:00"}] = missed(id)
  end

  test "8: an import completed today: nothing from before it", ctx do
    :ok = Sunna.set_free_time(ctx.id, ["08:00", "13:00"], ctx.actor)

    # The residents' fold of an import's completion, as the import lands it.
    completed = %AgathosDaimon.Events.ImportCompleted{
      actor: ctx.actor,
      at: ~U[2026-10-26 12:00:00.000000Z],
      id: ctx.id,
      seeded: [],
      adopted: 0,
      not_transferred: [],
      reasons: %{}
    }

    assert :ok =
             Residents.handle(completed, %{
               handler_name: "import_#{System.unique_integer([:positive])}",
               event_number: 1,
               stream_id: "resident-" <> ctx.id
             })

    tick(ctx.id, ~U[2026-10-26 13:20:00.000000Z])
    assert [%{slot: "13:00"}] = missed(ctx.id)
  end

  defp release_migration do
    module = Oneiroi.Repo.Migrations.SunnaFreeTimeMissed

    unless Code.ensure_loaded?(module),
      do: Code.require_file("priv/repo/migrations/20261230000000_sunna_free_time_missed.exs")

    module
  end

  test "9: after the migration, nothing due before the release is recorded, and a loss after it is, for a set list and the default",
       ctx do
    setting(:free_time_default, ["08:00", "13:00"])
    :ok = Sunna.set_free_time(ctx.id, ["08:00", "13:00"], ctx.actor)
    other = resident(nil)

    # The release at noon: both starting points set to its instant.
    release = "'2026-10-26 12:00:00+00'::timestamptz"
    m = release_migration()

    Scope.platform(fn ->
      Repo.query!(m.lists(release), [])
      Repo.query!(m.schedulable(release), [])
    end)

    tick(ctx.id, ~U[2026-10-26 13:20:00.000000Z])
    tick(other.id, ~U[2026-10-26 13:20:00.000000Z])

    assert [%{slot: "13:00"}] = missed(ctx.id)
    assert [%{slot: "13:00"}] = missed(other.id)

    # The set list's seed row, from the release's instant.
    assert Enum.any?(
             Scope.resident(ctx.id, fn -> Store.free_time_lists() end),
             &(same?(&1.from_at, ~U[2026-10-26 12:00:00Z]) and &1.times == ["08:00", "13:00"])
           )
  end

  test "10: a failed or rested slot gains no miss", ctx do
    :ok = Sunna.set_free_time(ctx.id, ["08:00", "09:00"], ctx.actor)
    port(Failing)
    tick(ctx.id, ~U[2026-10-26 08:05:00.000000Z])
    rest(ctx.id, @day, "09:00", ~U[2026-10-26 09:01:00.000000Z])
    tick(ctx.id, ~U[2026-10-26 10:00:00.000000Z])

    assert [
             %{slot: "08:00", outcome: "failed: brain_turn_failed"},
             %{slot: "09:00", outcome: "rested: " <> _}
           ] =
             rows(ctx.id)

    assert missed_events(ctx.id) == []
  end

  test "11: a slot another tick holds under the lock is left alone", ctx do
    :ok = Sunna.set_free_time(ctx.id, ["08:00"], ctx.actor)
    test = self()

    holder =
      spawn(fn ->
        true =
          :global.set_lock({{:sunna_free_time_slot, ctx.id, @day, "08:00"}, self()}, [node()], 0)

        send(test, :held)

        receive do
          :release ->
            :global.del_lock({{:sunna_free_time_slot, ctx.id, @day, "08:00"}, self()}, [node()])
        end

        send(test, :released)
      end)

    assert_receive :held
    tick(ctx.id, ~U[2026-10-26 08:20:00.000000Z])
    assert missed(ctx.id) == []

    send(holder, :release)
    assert_receive :released
    tick(ctx.id, ~U[2026-10-26 08:21:00.000000Z])
    assert [_one] = missed(ctx.id)
  end

  # ---- the row (B3) ----

  test "12: a run, a rest or a failure after a miss replaces it; both events stay; no miss again",
       ctx do
    :ok = Sunna.set_free_time(ctx.id, ["08:00", "09:00", "10:00"], ctx.actor)
    tick(ctx.id, ~U[2026-10-26 10:20:00.000000Z])
    assert [_, _, _] = missed(ctx.id)

    record(ctx.id, @day, "08:00", ~U[2026-10-26 10:30:00.000000Z])
    rest(ctx.id, @day, "09:00", ~U[2026-10-26 10:31:00.000000Z])

    record(ctx.id, @day, "10:00", ~U[2026-10-26 10:32:00.000000Z],
      session_key: nil,
      reason: "brain_turn_failed"
    )

    assert [
             %{slot: "08:00", outcome: "ran", noticed_at: nil} = ran,
             %{slot: "09:00", outcome: "rested: " <> _, noticed_at: nil},
             %{slot: "10:00", outcome: "failed: brain_turn_failed", noticed_at: nil}
           ] = rows(ctx.id)

    # The run's row keeps its own instant.
    assert same?(ran.at, ~U[2026-10-26 10:30:00Z])

    kinds = for e <- events(ctx.id), do: e.__struct__
    assert Enum.count(kinds, &(&1 == Events.FreeTimeMissed)) == 3

    assert Events.FreeTimeRan in kinds and Events.FreeTimeRested in kinds and
             Events.FreeTimeFailed in kinds

    tick(ctx.id, ~U[2026-10-26 11:00:00.000000Z])
    tick(ctx.id, ~U[2026-10-26 12:00:00.000000Z])
    assert missed(ctx.id) == []
    assert length(missed_events(ctx.id)) == 3
  end

  test "13: a run whose instant is the miss's due instant: the run's row is there", ctx do
    :ok = Sunna.set_free_time(ctx.id, ["08:00"], ctx.actor)
    tick(ctx.id, ~U[2026-10-26 08:20:00.000000Z])
    record(ctx.id, @day, "08:00", ~U[2026-10-26 08:00:00.000000Z])

    assert [%{outcome: "ran", noticed_at: nil} = r] = rows(ctx.id)
    assert same?(r.at, ~U[2026-10-26 08:00:00Z])
  end

  test "14: rebuilt from the start, the table matches the live one", ctx do
    :ok = Sunna.set_free_time(ctx.id, ["08:00", "09:00", "10:00"], ctx.actor)
    # 08:00 a miss; 09:00 a miss then a run; 10:00 a run alone; and two
    # runs under one label (a change of zone, sunna#27).
    tick(ctx.id, ~U[2026-10-26 09:20:00.000000Z])
    record(ctx.id, @day, "09:00", ~U[2026-10-26 09:25:00.000000Z])
    tick(ctx.id, ~U[2026-10-26 10:05:00.000000Z])
    record(ctx.id, @next, "07:00", ~U[2026-10-27 07:00:00.000000Z])
    record(ctx.id, @next, "07:00", ~U[2026-10-27 15:00:00.000000Z])

    live = shape(rows(ctx.id))
    assert length(live) == 5

    Scope.platform(fn ->
      Repo.delete_all(from(r in Store.FreeTimeRun, where: r.resident_id == ^ctx.id))
    end)

    name = "sunna_schedules_replay_#{System.unique_integer([:positive])}"

    for {e, i} <- Enum.with_index(events(ctx.id), 1) do
      assert :ok =
               Projector.handle(e, %{
                 handler_name: name,
                 event_number: i,
                 stream_id: "schedule-" <> ctx.id
               })
    end

    assert shape(rows(ctx.id)) == live
  end

  defp shape(rows),
    do:
      for(
        r <- rows,
        do:
          {r.day, r.slot, r.outcome, DateTime.to_unix(r.at, :microsecond),
           r.noticed_at && DateTime.to_unix(r.noticed_at, :microsecond)}
      )

  test "15: the settings row is unchanged by a miss and changed by what follows; the heartbeat finds the last run behind 28 misses",
       ctx do
    :ok = Sunna.set_free_time(ctx.id, ["01:00", "07:00", "13:00", "19:00"], ctx.actor)
    record(ctx.id, @day, "13:00", ~U[2026-10-26 13:01:00.000000Z])
    before = settings(ctx.id)

    tick(ctx.id, ~U[2026-11-02 23:50:00.000000Z])
    assert length(missed(ctx.id)) == 28
    after_misses = settings(ctx.id)

    assert Map.take(after_misses, [:free_time_day, :free_time_outcome, :free_time_session_key]) ==
             Map.take(before, [:free_time_day, :free_time_outcome, :free_time_session_key])

    # The ten newest rows are all misses; the last run is still found.
    refute Enum.any?(Sunna.free_time_history(ctx.id, 10), &(&1.outcome == "ran"))
    assert %{day: @day, slot: "13:00", outcome: "ran"} = Sunna.free_time_last_ran(ctx.id)

    record(ctx.id, "2026-11-02", "19:00", ~U[2026-11-02 23:55:00.000000Z])
    assert %{free_time_day: "2026-11-02", free_time_outcome: "ran"} = settings(ctx.id)
  end

  # ---- the list (B1) ----

  test "16: a slot added after its time is not owed that day, and is the next", ctx do
    :ok = Sunna.set_free_time(ctx.id, ["08:00"], ctx.actor)
    tick(ctx.id, ~U[2026-10-26 08:05:00.000000Z])
    Clock.Fake.put(~U[2026-10-26 16:00:00.000000Z])
    :ok = Sunna.set_free_time(ctx.id, ["08:00", "14:30"], ctx.actor)
    tick(ctx.id, ~U[2026-10-26 16:01:00.000000Z])
    assert missed(ctx.id) == []

    tick(ctx.id, ~U[2026-10-27 08:05:00.000000Z])
    tick(ctx.id, ~U[2026-10-27 14:50:00.000000Z])
    assert [%{day: @next, slot: "14:30"}] = missed(ctx.id)
  end

  test "17: removed at 13:00 and added back at 15:00, 14:30 is not owed that day", ctx do
    :ok = Sunna.set_free_time(ctx.id, ["08:00", "14:30"], ctx.actor)
    tick(ctx.id, ~U[2026-10-26 08:05:00.000000Z])
    Clock.Fake.put(~U[2026-10-26 13:00:00.000000Z])
    :ok = Sunna.set_free_time(ctx.id, ["08:00"], ctx.actor)
    Clock.Fake.put(~U[2026-10-26 15:00:00.000000Z])
    :ok = Sunna.set_free_time(ctx.id, ["08:00", "14:30"], ctx.actor)
    tick(ctx.id, ~U[2026-10-26 15:01:00.000000Z])
    assert missed(ctx.id) == []
  end

  test "18: a slot kept while another moves, even during its own window, is still owed", ctx do
    :ok = Sunna.set_free_time(ctx.id, ["14:30", "22:30"], ctx.actor)
    Clock.Fake.put(~U[2026-10-26 14:40:00.000000Z])
    :ok = Sunna.set_free_time(ctx.id, ["14:30", "23:00"], ctx.actor)
    tick(ctx.id, ~U[2026-10-26 15:00:00.000000Z])
    assert [%{slot: "14:30"}] = missed(ctx.id)
  end

  test "19: removed at 14:50 after it was lost, it is still recorded", ctx do
    :ok = Sunna.set_free_time(ctx.id, ["14:30", "22:30"], ctx.actor)
    Clock.Fake.put(~U[2026-10-26 14:50:00.000000Z])
    :ok = Sunna.set_free_time(ctx.id, ["22:30"], ctx.actor)
    tick(ctx.id, ~U[2026-10-26 14:55:00.000000Z])
    assert [%{slot: "14:30"}] = missed(ctx.id)
  end

  test "20: the default list, never set, is owed; a first list set at noon leaves the morning to the default",
       ctx do
    setting(:free_time_default, ["08:00", "14:30"])
    tick(ctx.id, ~U[2026-10-26 08:20:00.000000Z])
    assert [%{slot: "08:00"}] = missed(ctx.id)

    Clock.Fake.put(@start)
    other = resident(nil)
    Clock.Fake.put(~U[2026-10-26 12:00:00.000000Z])
    :ok = Sunna.set_free_time(other.id, ["14:30"], other.actor)
    tick(other.id, ~U[2026-10-26 12:01:00.000000Z])
    assert [%{slot: "08:00"}] = missed(other.id)
  end

  test "21: the aggregate rebuilt from its events decides the same: nothing new again, and the same misses from before them",
       ctx do
    :ok = Sunna.set_free_time(ctx.id, ["08:00", "14:30"], ctx.actor)
    Clock.Fake.put(~U[2026-10-26 13:00:00.000000Z])
    :ok = Sunna.set_free_time(ctx.id, ["08:00"], ctx.actor)
    Clock.Fake.put(~U[2026-10-26 15:00:00.000000Z])
    :ok = Sunna.set_free_time(ctx.id, ["08:00", "14:30", "16:00"], ctx.actor)
    tick(ctx.id, ~U[2026-10-26 16:20:00.000000Z])

    all = events(ctx.id)

    misses =
      for %Events.FreeTimeMissed{} = e <- all,
          do: %{day: e.day, slot: e.slot, due: e.due, reason: e.reason}

    assert [%{slot: "08:00"}, %{slot: "16:00"}] = misses

    command = %Commands.RecordFreeTimeMissed{
      actor: Actor.platform(),
      at: Clock.now(),
      id: ctx.id,
      # 14:30 offered too: the history still refuses it.
      misses:
        misses ++
          [
            %{
              day: @day,
              slot: "14:30",
              due: ~U[2026-10-26 14:30:00.000000Z],
              reason: "never_began"
            }
          ],
      default_times: ["14:30", "22:30"]
    }

    rebuilt = Enum.reduce(all, %Schedule{}, &Schedule.apply(&2, &1))
    assert [] = Schedule.execute(rebuilt, command)

    before =
      all
      |> Enum.take_while(&(not match?(%Events.FreeTimeMissed{}, &1)))
      |> Enum.reduce(%Schedule{}, &Schedule.apply(&2, &1))

    assert for(e <- Schedule.execute(before, command), do: {e.day, e.slot, e.reason}) ==
             for(m <- misses, do: {m.day, m.slot, m.reason})
  end

  # ---- the wake (B2.2) ----

  defp opened(id, day, label, at) do
    Clock.Fake.put(at)
    {:ok, wake_id} = Wake.log_run(id, "free_time", [%{kind: "run", day: day, label: label}])
    wake_id
  end

  test "22: just opened, its row not yet written: no miss", ctx do
    :ok = Sunna.set_free_time(ctx.id, ["08:00"], ctx.actor)
    opened(ctx.id, @day, "08:00", ~U[2026-10-26 08:14:00.000000Z])
    tick(ctx.id, ~U[2026-10-26 08:16:00.000000Z])
    assert missed(ctx.id) == []
  end

  test "23: cut off: read with no row, nothing at 29 minutes, cut_off at 31", ctx do
    :ok = Sunna.set_free_time(ctx.id, ["08:00"], ctx.actor)
    opened(ctx.id, @day, "08:00", ~U[2026-10-26 08:14:00.000000Z])
    tick(ctx.id, ~U[2026-10-26 08:43:00.000000Z])
    assert missed(ctx.id) == []

    tick(ctx.id, ~U[2026-10-26 08:45:00.000000Z])
    assert [%{outcome: "missed: it began, and no end was recorded"}] = missed(ctx.id)
    assert [%{reason: "cut_off"}] = missed_events(ctx.id)
  end

  test "24: a wake that is not this slot's holds nothing, and the reason is never_began", ctx do
    :ok = Sunna.set_free_time(ctx.id, ["08:00", "09:00"], ctx.actor)
    other = resident(nil)
    at = ~U[2026-10-26 08:14:00.000000Z]
    opened(ctx.id, @day, "09:00", at)
    opened(ctx.id, "2026-10-25", "08:00", at)
    opened(other.id, @day, "08:00", at)
    opened(ctx.id, @day, "woken 08:14", at)
    opened(ctx.id, @day, "retry-1", at)

    {:ok, _} =
      Wake.log_run(ctx.id, "night_pass", [%{kind: "pass", pass: "scene", day: @day, turn: 1}])

    tick(ctx.id, ~U[2026-10-26 08:16:00.000000Z])
    assert [%{slot: "08:00", outcome: "missed"}] = missed(ctx.id)
    assert [%{reason: "never_began"}] = missed_events(ctx.id)
  end

  test "25: a wake manifested and never read, or not delivered, holds nothing: never_began",
       ctx do
    :ok = Sunna.set_free_time(ctx.id, ["08:00", "08:01"], ctx.actor)
    Clock.Fake.put(~U[2026-10-26 08:14:00.000000Z])
    {:ok, _} = Wake.log_manifest(ctx.id, "free_time", [%{kind: "run", day: @day, label: "08:00"}])

    {:ok, undelivered} =
      Wake.log_manifest(ctx.id, "free_time", [%{kind: "run", day: @day, label: "08:01"}],
        delivered: false
      )

    :ok = Wake.log_read(ctx.id, undelivered)

    tick(ctx.id, ~U[2026-10-26 08:17:00.000000Z])

    assert [%{slot: "08:00", outcome: "missed"}, %{slot: "08:01", outcome: "missed"}] =
             missed(ctx.id)
  end

  test "26: an old failed wake, and one failed two minutes ago, hold nothing: cut_off", ctx do
    :ok = Sunna.set_free_time(ctx.id, ["08:00", "08:05"], ctx.actor)
    failed = {:error, BrainError.new(:brain_turn_failed, :brain_turn_provider_failed)}

    old = opened(ctx.id, @day, "08:00", ~U[2026-10-26 08:01:00.000000Z])
    Clock.Fake.put(~U[2026-10-26 08:02:00.000000Z])
    _ = Wake.log_fail(ctx.id, old, failed)

    fresh = opened(ctx.id, @day, "08:05", ~U[2026-10-26 08:10:00.000000Z])
    Clock.Fake.put(~U[2026-10-26 08:19:00.000000Z])
    _ = Wake.log_fail(ctx.id, fresh, failed)

    tick(ctx.id, ~U[2026-10-26 08:21:00.000000Z])
    assert [%{slot: "08:00"}, %{slot: "08:05"}] = missed(ctx.id)
    assert [%{reason: "cut_off"}, %{reason: "cut_off"}] = missed_events(ctx.id)
  end

  test "27: a first turn that fails marks its wake failed and leaves its failed row and no miss",
       ctx do
    :ok = Sunna.set_free_time(ctx.id, ["08:00"], ctx.actor)
    port(Failing)
    tick(ctx.id, ~U[2026-10-26 08:05:00.000000Z])

    assert [
             %{
               channel: "free_time",
               failed_at: %DateTime{},
               failure: %{"kind" => "brain_turn_failed"}
             }
           ] =
             for(w <- Sunna.wakes([ctx.id], 50), w.channel == "free_time", do: w)

    tick(ctx.id, ~U[2026-10-26 09:00:00.000000Z])
    assert [%{outcome: "failed: brain_turn_failed"}] = rows(ctx.id)
    assert missed_events(ctx.id) == []
  end

  test "27: a first turn that outlasts its wait is not marked failed, and is a run", ctx do
    :ok = Sunna.set_free_time(ctx.id, ["08:00"], ctx.actor)
    port(Outlasted)
    tick(ctx.id, ~U[2026-10-26 08:05:00.000000Z])

    assert [%{channel: "free_time", failed_at: nil, read_at: %DateTime{}}] =
             for(w <- Sunna.wakes([ctx.id], 50), w.channel == "free_time", do: w)

    tick(ctx.id, ~U[2026-10-26 09:00:00.000000Z])
    assert [%{outcome: "ran"}] = rows(ctx.id)
  end

  # ---- the night (B2.3) ----

  defp night_job!(id, day, state, attempted_at, slot \\ "22:30") do
    Scope.platform(fn ->
      {:ok, job} =
        Oban.insert(
          Worker.new(%{
            "resident_id" => id,
            "turn" => "scene",
            "day" => day,
            "slot" => slot,
            "n" => 1
          })
        )

      Repo.update_all(from(j in Oban.Job, where: j.id == ^job.id),
        set: [state: state, attempted_at: attempted_at]
      )

      job
    end)
  end

  defp pass_read(id, day, at) do
    Clock.Fake.put(at)

    {:ok, _} =
      Wake.log_run(id, "night_pass", [%{kind: "pass", pass: "people", day: day, turn: 1}])
  end

  defp night(ctx) do
    setting(:scene_slot, "22:30")
    :ok = Sunna.set_free_time(ctx.id, ["22:30"], ctx.actor)
    ctx
  end

  test "28: passes under way at 23:10 hold the slot; when free time then runs there is one ran row",
       ctx do
    night(ctx)
    tick(ctx.id, ~U[2026-10-26 22:30:00.000000Z])
    assert [%{args: %{"turn" => "scene", "slot" => "22:30"}}] = all_enqueued(worker: Worker)

    tick(ctx.id, ~U[2026-10-26 23:10:00.000000Z])
    assert missed(ctx.id) == []

    assert :ok = FreeTimes.scene_pass(ctx.id, @day, "22:30", nil, 1)
    tick(ctx.id, ~U[2026-10-26 23:30:00.000000Z])
    assert [%{slot: "22:30", outcome: "ran"}] = rows(ctx.id)
  end

  test "29: available, scheduled and retryable jobs each hold the slot, until 24 hours past due" do
    for state <- ~w(available scheduled retryable) do
      Clock.Fake.put(@start)
      ctx = night(resident(nil))
      night_job!(ctx.id, @day, state, nil)

      tick(ctx.id, ~U[2026-10-27 06:00:00.000000Z])
      assert missed(ctx.id) == [], state

      tick(ctx.id, ~U[2026-10-27 22:31:00.000000Z])
      assert [%{day: @day, outcome: "missed"}] = for(r <- missed(ctx.id), r.day == @day, do: r)
    end
  end

  test "30: enqueued long ago and started just now: still under way", ctx do
    night(ctx)
    night_job!(ctx.id, @day, "executing", ~U[2026-10-27 05:59:00.000000Z])
    tick(ctx.id, ~U[2026-10-27 06:00:00.000000Z])
    assert missed(ctx.id) == []
  end

  test "31: executing, with its start and the newest pass both over an hour old: after_passes",
       ctx do
    night(ctx)
    night_job!(ctx.id, @day, "executing", ~U[2026-10-26 22:31:00.000000Z])
    pass_read(ctx.id, @day, ~U[2026-10-26 23:35:00.000000Z])
    tick(ctx.id, ~U[2026-10-27 00:40:00.000000Z])

    assert [%{outcome: "missed: the night's passes began, and free time never followed"}] =
             missed(ctx.id)

    assert [%{reason: "after_passes"}] = missed_events(ctx.id)
  end

  test "32: past the hour and still moving: no miss; free time opening from that job holds it; then one ran row",
       ctx do
    night(ctx)
    night_job!(ctx.id, @day, "executing", ~U[2026-10-26 22:31:00.000000Z])
    pass_read(ctx.id, @day, ~U[2026-10-26 23:31:00.000000Z])
    tick(ctx.id, ~U[2026-10-26 23:41:00.000000Z])
    assert missed(ctx.id) == []

    opened(ctx.id, @day, "22:30", ~U[2026-10-26 23:46:00.000000Z])
    tick(ctx.id, ~U[2026-10-26 23:50:00.000000Z])
    assert missed(ctx.id) == []

    record(ctx.id, @day, "22:30", ~U[2026-10-26 23:51:00.000000Z])
    tick(ctx.id, ~U[2026-10-27 01:00:00.000000Z])
    assert [%{slot: "22:30", outcome: "ran"}] = rows(ctx.id)
  end

  test "33: ended jobs: after_passes when a pass was read, never_began when none was or none was queued" do
    cases =
      for state <- ~w(discarded cancelled completed), read? <- [true, false], do: {state, read?}

    Enum.each(cases, fn {state, read?} ->
      Clock.Fake.put(@start)
      ctx = night(resident(nil))
      night_job!(ctx.id, @day, state, ~U[2026-10-26 22:31:00.000000Z])
      if read?, do: pass_read(ctx.id, @day, ~U[2026-10-26 22:40:00.000000Z])
      tick(ctx.id, ~U[2026-10-26 23:30:00.000000Z])

      expected = if read?, do: "after_passes", else: "never_began"
      assert [%{reason: ^expected}] = missed_events(ctx.id)
    end)

    Clock.Fake.put(@start)
    ctx = night(resident(nil))
    tick(ctx.id, ~U[2026-10-26 23:30:00.000000Z])
    assert [%{reason: "never_began"}] = missed_events(ctx.id)
  end

  test "34: another day's job, another resident's, or a free-time turn's holds nothing", ctx do
    night(ctx)
    other = resident(nil)
    just = ~U[2026-10-26 23:29:00.000000Z]
    night_job!(ctx.id, "2026-10-25", "executing", just)
    night_job!(other.id, @day, "executing", just)

    Scope.platform(fn ->
      {:ok, job} =
        Oban.insert(
          Worker.new(%{
            "resident_id" => ctx.id,
            "session_key" => "k",
            "turn" => 2,
            "run" => @day <> " 22:30"
          })
        )

      Repo.update_all(from(j in Oban.Job, where: j.id == ^job.id),
        set: [state: "executing", attempted_at: just]
      )
    end)

    tick(ctx.id, ~U[2026-10-26 23:30:00.000000Z])
    assert [%{reason: "never_began"}] = missed_events(ctx.id)
  end

  # ---- clock changes (B7), in America/Los_Angeles ----

  test "42: forward, 2027-03-14: 02:30 owed at the first instant after the gap, missed once when down, run when up" do
    Clock.Fake.put(~U[2027-03-14 07:00:00.000000Z])
    down = resident("America/Los_Angeles")
    :ok = Sunna.set_free_time(down.id, ["02:30", "09:30"], down.actor)
    tick(down.id, ~U[2027-03-14 09:50:00.000000Z])
    tick(down.id, ~U[2027-03-14 10:20:00.000000Z])

    assert [%{slot: "02:30", day: "2027-03-14"} = m] = missed(down.id)
    assert same?(m.at, ~U[2027-03-14 10:00:00Z])

    tick(down.id, ~U[2027-03-14 10:21:00.000000Z])
    tick(down.id, ~U[2027-03-14 16:30:00.000000Z])
    assert [_one] = missed(down.id)
    assert [%{slot: "09:30", outcome: "ran"}] = for(r <- rows(down.id), r.outcome == "ran", do: r)

    Clock.Fake.put(~U[2027-03-14 07:00:00.000000Z])
    up = resident("America/Los_Angeles")
    :ok = Sunna.set_free_time(up.id, ["02:30", "09:30"], up.actor)
    tick(up.id, ~U[2027-03-14 10:00:00.000000Z])
    tick(up.id, ~U[2027-03-14 10:20:00.000000Z])
    assert [%{slot: "02:30", outcome: "ran"}] = rows(up.id)
  end

  test "43: the tie: 02:30 and 03:00 due at one instant; down, two misses; up, one run and one miss" do
    Clock.Fake.put(~U[2027-03-14 07:00:00.000000Z])
    down = resident("America/Los_Angeles")
    :ok = Sunna.set_free_time(down.id, ["02:30", "03:00"], down.actor)
    tick(down.id, ~U[2027-03-14 09:50:00.000000Z])
    tick(down.id, ~U[2027-03-14 10:20:00.000000Z])

    assert [%{slot: "02:30"} = a, %{slot: "03:00"} = b] = missed(down.id)
    assert same?(a.at, ~U[2027-03-14 10:00:00Z]) and same?(b.at, ~U[2027-03-14 10:00:00Z])

    Clock.Fake.put(~U[2027-03-14 07:00:00.000000Z])
    up = resident("America/Los_Angeles")
    :ok = Sunna.set_free_time(up.id, ["02:30", "03:00"], up.actor)
    tick(up.id, ~U[2027-03-14 10:00:00.000000Z])
    tick(up.id, ~U[2027-03-14 10:20:00.000000Z])

    assert [%{slot: "02:30", outcome: "ran"}, %{slot: "03:00", outcome: "missed"} = m] =
             rows(up.id)

    assert same?(m.at, ~U[2027-03-14 10:00:00Z])
  end

  test "44: back, 2027-11-07: 01:30 owed once, the first time; no run and no second miss at the second" do
    Clock.Fake.put(~U[2027-11-07 07:00:00.000000Z])
    ctx = resident("America/Los_Angeles")
    :ok = Sunna.set_free_time(ctx.id, ["01:30"], ctx.actor)
    tick(ctx.id, ~U[2027-11-07 08:20:00.000000Z])
    tick(ctx.id, ~U[2027-11-07 08:50:00.000000Z])

    assert [%{slot: "01:30", day: "2027-11-07"} = m] = missed(ctx.id)
    assert same?(m.at, ~U[2027-11-07 08:30:00Z])

    tick(ctx.id, ~U[2027-11-07 09:30:00.000000Z])
    tick(ctx.id, ~U[2027-11-07 09:50:00.000000Z])
    assert [_one] = rows(ctx.id)
  end
end

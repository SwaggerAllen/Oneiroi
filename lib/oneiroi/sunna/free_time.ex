defmodule Oneiroi.Sunna.FreeTime do
  @moduledoc """
  Her free time and thinking rounds (systems/sunna/free_time.md): slots, runs, planning turns and their budget lines.
  """
  use Boundary,
    deps: [
      Oneiroi.Kumbukumbu,
      Oneiroi.Nisaba,
      Oneiroi.Sunna.Error,
      Oneiroi.Sunna.Clock,
      Oneiroi.Sunna.Store,
      Oneiroi.Sunna.Commands,
      Oneiroi.Sunna.Schedules,
      Oneiroi.Sunna.Wake
    ],
    exports: []

  use Oneiroi.Subsystem, system: :sunna, slug: :free_time

  alias Oneiroi.Sunna.FreeTime.Errors
  alias Oneiroi.Sunna.FreeTime.FreeTimes
  alias Oneiroi.Sunna.FreeTime.Missed
  alias Oneiroi.Sunna.FreeTime.Runs
  alias Oneiroi.Sunna.FreeTime.Worker

  @doc false
  # The kinds this subsystem builds, gathered by `Oneiroi.Sunna.errors/0` (apsu#93).
  def errors, do: Errors.all()

  @doc false
  # The settings this subsystem reads, gathered by `Oneiroi.Sunna.config/0` (apsu#93).
  def config do
    [
      {:free_time_turns, "SUNNA_FREE_TIME_TURNS",
       cast: :integer,
       default: "20",
       tag: :bound,
       usage:
         "how many turns one free-time slot may run when its turns run out of tool rounds and the free-time budget line has money left (sunna#26); the budget is the real limit, this the guard against a pass that never says it is done"},
      {:scene_turns, "SUNNA_SCENE_TURNS",
       cast: :integer,
       default: "5",
       tag: :bound,
       usage:
         "how many turns the bedtime scene pass may take (sunna#34), a turn carried on when it runs out of tool rounds; a guess, since a day's scenes are many reads"},
      {:people_turns, "SUNNA_PEOPLE_TURNS",
       cast: :integer,
       default: "3",
       tag: :bound,
       usage:
         "how many turns the night's people pass may take (sunna#57, design/portraits.md), a turn carried on when it runs out of tool rounds; it reads scene rows, not the day, so fewer than the scene pass's; a guess"},
      {:presence_turns, "SUNNA_PRESENCE_TURNS",
       cast: :integer,
       default: "4",
       tag: :bound,
       usage:
         "how many turns influencer's pass may take (xenia#30), its manifest's bound: a housekeeping conversation of its own, carried on while a turn runs out of tool rounds, reading the pass's items whole and staging what they earned; a guess"},
      {:behaviour_turns, "SUNNA_BEHAVIOUR_TURNS",
       cast: :integer,
       default: "3",
       tag: :bound,
       usage:
         "how many turns the night's behaviour pass may take (sunna#57; the witness, 2026-11-13: seeding is nightly only), a turn carried on when it runs out of tool rounds; a guess"},
      {:free_time_floor_turns, "SUNNA_FREE_TIME_FLOOR_TURNS",
       cast: :integer,
       default: "2",
       tag: :bound,
       usage:
         "the floor under a free-time slot (sunna#34, Lily's amendment), in turns: with a free-time line set, a slot whose remainder buys fewer than this many turns at what a free-time turn cost over the last week rests and says so; 0 is no floor. Two is the witness's number, 2026-11-06"}
    ]
  end

  @doc "Runs a job queued under `Oneiroi.Sunna.FreeTimeWorker`, the old name of `Worker` (one release)."
  defexport(run_worker(args), do: Worker.run(args))
  # ---- the facade (apsu#93): what the other subsystems and the system call ----

  @doc "See `FreeTimes.carry_on/5`."
  defexport(carry_on(resident_id, key, result, n, run),
    do: FreeTimes.carry_on(resident_id, key, result, n, run)
  )

  @doc "See `FreeTimes.carry_on/6`."
  defexport(carry_on(resident_id, key, result, n, run, additions),
    do: FreeTimes.carry_on(resident_id, key, result, n, run, additions)
  )

  @doc "See `FreeTimes.dollars/1`."
  defexport(dollars(nanos), do: FreeTimes.dollars(nanos))

  @doc "See `FreeTimes.record_free_time/5`."
  defexport(record_free_time(resident_id, day_slot, key, failure, actor),
    do: FreeTimes.record_free_time(resident_id, day_slot, key, failure, actor)
  )

  @doc "See `FreeTimes.run_free_time/4`."
  defexport(run_free_time(resident_id, day, slot, actor),
    do: FreeTimes.run_free_time(resident_id, day, slot, actor)
  )

  @doc "See `Missed.record/4`."
  defexport(record_missed(resident_id, local, since, actor),
    do: Missed.record(resident_id, local, since, actor)
  )

  @doc "See `FreeTimes.run_of/2`."
  defexport(run_of(day, label), do: FreeTimes.run_of(day, label))

  @doc "See `FreeTimes.spent?/1`."
  defexport(spent?(resident_id), do: FreeTimes.spent?(resident_id))

  @doc "See `Runs.live?/2`."
  defexport(live?(resident_id, since), do: Runs.live?(resident_id, since))

  @doc "See `Runs.live_key?/2`."
  defexport(live_key?(resident_id, key), do: Runs.live_key?(resident_id, key))

  @doc "See `Worker.enqueue_scene/5`."
  defexport(enqueue_scene(resident_id, day, slot, key, n),
    do: Worker.enqueue_scene(resident_id, day, slot, key, n)
  )
end

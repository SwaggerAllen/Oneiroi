defmodule Oneiroi.Sunna.Checkins do
  @moduledoc """
  Check-ins (systems/sunna/checkins.md): claims, the house and resident schedules' firings, steps, history and the memory backfill.
  """
  use Boundary,
    deps: [
      Oneiroi.AgathosDaimon,
      Oneiroi.Gaia,
      Oneiroi.Kumbukumbu,
      Oneiroi.Nisaba,
      Oneiroi.Sunna.Error,
      Oneiroi.Sunna.Clock,
      Oneiroi.Sunna.Store,
      Oneiroi.Sunna.Events,
      Oneiroi.Sunna.Commands,
      Oneiroi.Sunna.Rules,
      Oneiroi.Sunna.Schedules,
      Oneiroi.Sunna.Wake,
      Oneiroi.Sunna.Queue,
      Oneiroi.Sunna.FreeTime,
      Oneiroi.Sunna.Work
    ],
    exports: :all

  use Oneiroi.Subsystem, system: :sunna, slug: :checkins

  alias Oneiroi.Sunna.Checkins.Steps

  @doc false
  # The port this subsystem provides (systems/sunna/ports.md): a check-in
  # task's steps, retried or run by hand from the queue and run on the
  # work line's worker.
  def provides, do: [checkin_step: __MODULE__]

  @doc "Retries a check-in task's step."
  defexport(retry_step(h, n, act, note, actor), do: Steps.retry(h, n, act, note, actor))

  @doc "A check-in task's step run by hand."
  defexport(manual_step(h, command), do: Steps.manual(h, command))

  @doc "Runs a scheduled check-in step's job."
  defexport(perform_step(args), do: Steps.perform(args))

  @doc false
  # The kinds this subsystem builds, gathered by `Oneiroi.Sunna.errors/0` (apsu#93).
  def errors, do: Oneiroi.Sunna.Checkins.Errors.all()

  @doc false
  # The settings this subsystem reads, gathered by `Oneiroi.Sunna.config/0` (apsu#93).
  def config do
    [
      {:digest_wait_minutes, "SUNNA_DIGEST_WAIT_MINUTES",
       cast: :integer,
       default: "30",
       tag: :bound,
       usage:
         "how long a check-in carrying the digest part waits on the digest it asked before firing without it (sunna#61); the reader answers within minutes when it runs, so this is the bound for a reader that does not; a guess"},
      {:late_minutes, "SUNNA_LATE_MINUTES",
       cast: :integer,
       default: "15",
       tag: :bound,
       usage:
         "how late a check-in or free time may fire before it is missed (spec §6.7's 15-minute window); a bound carried from David"},
      {:backfill_scene_turns, "SUNNA_BACKFILL_SCENE_TURNS",
       cast: :integer,
       default: "8",
       tag: :bound,
       usage:
         "how many turns the backfill's scenes pass may take for one day (sunna#59): an imported day runs to near a million characters, so more than a night's; a guess"},
      {:backfill_domain_turns, "SUNNA_BACKFILL_DOMAIN_TURNS",
       cast: :integer,
       default: "3",
       tag: :bound,
       usage:
         "how many turns the backfill's domains pass may take for one day (sunna#59), a turn carried on when it runs out of tool rounds; a guess"},
      {:days_span, "SUNNA_DAYS_SPAN",
       cast: :integer,
       default: "62",
       tag: :bound,
       usage:
         "the most days one calendar range (`GET /v1/residents/:id/days`, sunna#48) may span, both ends included: two months, so a month view with its spill-over weeks is one read; each future day's schedule is computed on the read, so the bound is the read's cost; a bound, not measured"}
    ]
  end

  @doc "Runs a job queued under `Oneiroi.Sunna.BackfillWorker`, the old name of `BackfillWorker` (one release)."
  defexport(run_backfill_worker(args), do: Oneiroi.Sunna.Checkins.BackfillWorker.run(args))
end

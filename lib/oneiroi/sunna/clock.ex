defmodule Oneiroi.Sunna.Clock do
  @moduledoc """
  Her local time, pure (systems/sunna/clock.md).
  """
  use Boundary,
    deps: [],
    exports: []

  use Oneiroi.Subsystem, system: :sunna, slug: :clock

  alias Oneiroi.Sunna.Clock.Ticks
  # ---- the facade (apsu#93): what the other subsystems and the system call ----

  @doc "See `Ticks.at_time/2`."
  defexport(at_time(local, time), span: false, do: Ticks.at_time(local, time))

  @doc "See `Ticks.at_time/3`."
  defexport(at_time(local, day, time), span: false, do: Ticks.at_time(local, day, time))

  @doc "See `Ticks.due/5`."
  defexport(due(checkin, local, quiet, outcome, late),
    span: false,
    do: Ticks.due(checkin, local, quiet, outcome, late)
  )

  @doc "See `Ticks.hour_key/1`."
  defexport(hour_key(local), span: false, do: Ticks.hour_key(local))

  @doc "See `Ticks.local_day/1`."
  defexport(local_day(local), span: false, do: Ticks.local_day(local))

  @doc "See `Ticks.next_checkin/2`."
  defexport(next_checkin(checkins, now), span: false, do: Ticks.next_checkin(checkins, now))

  @doc "See `Ticks.now_hhmm/1`."
  defexport(now_hhmm(local), span: false, do: Ticks.now_hhmm(local))

  @doc "See `Ticks.once_label/1`."
  defexport(once_label(time), span: false, do: Ticks.once_label(time))

  @doc "See `Ticks.quiet?/2`."
  defexport(quiet?(local, quiet), span: false, do: Ticks.quiet?(local, quiet))

  @doc "See `Ticks.quiet_end/2`."
  defexport(quiet_end(local, quiet), span: false, do: Ticks.quiet_end(local, quiet))

  @doc "See `Ticks.quiet_of/1`."
  defexport(quiet_of(row), span: false, do: Ticks.quiet_of(row))

  @doc "See `Ticks.round_times/5`."
  defexport(round_times(resident_id, day, quiet, every_hours, waking),
    span: false,
    do: Ticks.round_times(resident_id, day, quiet, every_hours, waking)
  )

  @doc "See `Ticks.standing?/1`."
  defexport(standing?(slot), span: false, do: Ticks.standing?(slot))
end

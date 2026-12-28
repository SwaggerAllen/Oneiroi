defmodule Oneiroi.Sunna.TicksTest do
  @moduledoc "The schedule's local-time arithmetic, pure: no database, no clock, no settings."
  use ExUnit.Case, async: true

  alias Oneiroi.Sunna.Clock.Ticks

  @zone "America/New_York"

  defp local(utc), do: DateTime.shift_zone!(utc, @zone)

  test "a local instant's day, hour key and HH:MM are its zone's" do
    # 02:30Z on the 27th is 22:30 on the 26th in New York.
    at = local(~U[2026-10-27 02:30:00Z])
    assert Ticks.local_day(at) == "2026-10-26"
    assert Ticks.hour_key(at) == "2026-10-26T22"
    assert Ticks.now_hhmm(at) == "22:30"
  end

  test "a time of day falls on the local day, its first reading when ambiguous and after a gap" do
    noon = local(~U[2026-10-26 16:00:00Z])
    assert Ticks.at_time(noon, "06:00") == local(~U[2026-10-26 10:00:00Z])

    # 2026-11-01 01:30 happens twice in New York: the first is EDT.
    fall = local(~U[2026-11-01 12:00:00Z])
    assert Ticks.at_time(fall, "01:30") == local(~U[2026-11-01 05:30:00Z])

    # 2026-03-08 02:30 never happens: the instant after the gap.
    spring = local(~U[2026-03-08 17:00:00Z])
    assert Ticks.at_time(spring, "02:30").hour == 3
  end

  test "quiet hours hold across midnight and end on the right day" do
    night = %{from: "22:00", to: "06:00"}
    late = local(~U[2026-10-27 03:00:00Z])
    early = local(~U[2026-10-27 09:00:00Z])
    day = local(~U[2026-10-27 16:00:00Z])

    assert Ticks.quiet?(late, night)
    assert Ticks.quiet?(early, night)
    refute Ticks.quiet?(day, night)
    refute Ticks.quiet?(day, nil)

    assert Ticks.quiet_end(late, night) == local(~U[2026-10-27 10:00:00Z])
    assert Ticks.quiet_end(early, night) == local(~U[2026-10-27 10:00:00Z])

    afternoon = %{from: "13:00", to: "15:00"}
    assert Ticks.quiet?(local(~U[2026-10-27 18:00:00Z]), afternoon)
    assert Ticks.quiet_end(local(~U[2026-10-27 18:00:00Z]), afternoon).hour == 15
  end

  test "quiet hours crossing midnight end on the next calendar day across a clock change" do
    night = %{from: "23:00", to: "07:00"}
    # 23:20 EST on 2026-03-07; the clocks go forward at 02:00 on the 8th.
    spring = local(~U[2026-03-08 04:20:00Z])
    assert Ticks.quiet_end(spring, night) == local(~U[2026-03-08 11:00:00Z])
    # 23:20 EDT on 2026-10-31; the clocks go back at 02:00 on 11-01.
    fall = local(~U[2026-11-01 03:20:00Z])
    assert Ticks.quiet_end(fall, night) == local(~U[2026-11-01 12:00:00Z])
  end

  test "a time of day falls on a named day in the local zone" do
    late = local(~U[2026-10-27 03:00:00Z])
    assert Ticks.at_time(late, "2026-10-26", "23:20") == local(~U[2026-10-27 03:20:00Z])
    assert Ticks.at_time(late, "2026-10-26", "23:20") == Ticks.at_time(late, "23:20")
    assert Ticks.at_time(late, "2026-10-25", "23:20") == local(~U[2026-10-26 03:20:00Z])
  end

  test "quiet hours read off a settings row only when both ends are set" do
    assert Ticks.quiet_of(%{quiet_from: "22:00", quiet_to: "06:00"}) == %{
             from: "22:00",
             to: "06:00"
           }

    assert Ticks.quiet_of(%{quiet_from: "22:00", quiet_to: nil}) == nil
    assert Ticks.quiet_of(nil) == nil
  end

  describe "due" do
    @checkin %{time: "08:00", changed_day: nil, set_at: ~U[2026-10-01 00:00:00Z]}
    @late 15 * 60

    test "waits before its time, fires inside the late window, misses past it" do
      assert Ticks.due(@checkin, local(~U[2026-10-26 11:59:00Z]), nil, nil, @late) == :wait
      assert Ticks.due(@checkin, local(~U[2026-10-26 12:10:00Z]), nil, nil, @late) == :fire
      assert Ticks.due(@checkin, local(~U[2026-10-26 12:16:00Z]), nil, nil, @late) == :miss
    end

    test "defers to the end of quiet hours, then fires at it" do
      quiet = %{from: "07:00", to: "09:00"}
      now = local(~U[2026-10-26 12:05:00Z])
      until = local(~U[2026-10-26 13:00:00Z])

      assert Ticks.due(@checkin, now, quiet, nil, @late) == {:defer, until}
      assert Ticks.due(@checkin, now, quiet, {:deferred, until}, @late) == :wait
      assert Ticks.due(@checkin, until, quiet, {:deferred, until}, @late) == :fire
    end

    test "a final outcome waits, and a check-in set after its time today waits for tomorrow" do
      now = local(~U[2026-10-26 12:05:00Z])
      assert Ticks.due(@checkin, now, nil, :fired, @late) == :wait

      moved = %{@checkin | changed_day: "2026-10-26", set_at: ~U[2026-10-26 12:01:00Z]}
      assert Ticks.due(moved, now, nil, nil, @late) == :wait
    end
  end

  test "the next check-in is today's next, or tomorrow's first" do
    checkins = [%{label: "morning", time: "08:00"}, %{label: "evening", time: "20:00"}]

    assert Ticks.next_checkin(checkins, local(~U[2026-10-26 16:00:00Z])) ==
             %{label: "evening", time: "20:00", tomorrow: false}

    assert Ticks.next_checkin(checkins, local(~U[2026-10-27 02:00:00Z])) ==
             %{label: "morning", time: "08:00", tomorrow: true}

    assert Ticks.next_checkin([], local(~U[2026-10-26 16:00:00Z])) == nil
  end

  test "slot labels: a standing slot is a time, a one-off is labelled apart" do
    assert Ticks.standing?("22:30")
    assert Ticks.standing?(nil)
    refute Ticks.standing?(Ticks.once_label("22:30"))
    assert Ticks.once_label("22:30") == "once 22:30"
  end

  test "rounds: one a window inside the waking hours, the same draw for the same day and resident" do
    times = Ticks.round_times("res-a", "2026-11-05", nil, 4, "08:00-20:00")
    assert length(times) == 3
    assert times == Enum.sort(times)
    assert Enum.all?(times, &(&1 >= "08:00" and &1 < "20:00"))
    assert Ticks.round_times("res-a", "2026-11-05", nil, 4, "08:00-20:00") == times

    # Quiet hours, when set, are what bound the waking hours.
    quiet = %{from: "23:00", to: "07:00"}
    assert [_ | _] = by_quiet = Ticks.round_times("res-a", "2026-11-05", quiet, 4, "08:00-09:00")
    assert Enum.all?(by_quiet, &(&1 >= "07:00" and &1 < "23:00"))

    assert Ticks.round_times("res-a", "2026-11-05", nil, 0, "08:00-20:00") == []
  end
end

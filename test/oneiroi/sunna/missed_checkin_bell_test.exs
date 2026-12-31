defmodule Oneiroi.Sunna.MissedCheckinBellTest do
  @moduledoc """
  sunna/checkins#22: a check-in recorded missed rings the witness's bell
  once, naming it, whose it is, its due time in its scope's zone and why;
  a check-in that ran, or one skipped by design, rings nothing. It is
  counted toward the badge (the house's once, on the first resident's
  bell), and a pause, of the resident or the house queue, does not hide
  it.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.AgathosDaimon.Commands.PauseResident
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.NeedsYou
  alias Oneiroi.Brain.NeedsYou.NeedsYouPushWorker
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Gaia.Push.Fake, as: Push
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Seshat
  alias Oneiroi.Sunna

  @apple "https://web.push.apple.com/QGuQyavXutnMjhCkC"

  setup do
    Push.clear()
    on_exit(&Push.clear/0)
    Clock.Fake.put(~U[2026-12-10 06:00:00.000000Z])
    w = Fixtures.account!()
    a = Actor.new(:witness, w.id)
    :ok = Gaia.store_key(w.id, "sk-or-test", a)
    r = Fixtures.resident!(w)
    Fixtures.agreed!(r.id, w.id)
    Fake.reply("Good morning.", for: r.id)
    {:ok, id: r.id, h: w.id, a: a, account: w.id}
  end

  # What the bell's badge and the check-in's count of what waits on him
  # count (brain#174, sunna/checkins#22): rung on this bell and counted.
  defp counted(id),
    do:
      Enum.filter(
        NeedsYou.list(id),
        &(&1.kind != "notifications" and &1.counted != false and NeedsYou.queue_rings?(&1))
      )

  defp missed(id), do: Enum.filter(NeedsYou.list(id), &(&1.kind == "checkin_missed"))
  defp tick(c, seconds), do: Clock.Fake.advance(seconds) && Sunna.tick(c.id)
  defp house_tick(c, seconds), do: Clock.Fake.advance(seconds) && Seshat.tick_house_checkins(c.h)

  # A house check-in whose template the household does not have: made
  # unfit outside the schedule's own check (sunna/checkins#3), as a holder
  # leaving the house would.
  defp unfit_house(c) do
    :ok =
      Gaia.set_house_checkin(c.h, "evening", "Evening", "19:00", c.a,
        template: "gone",
        project: "check-ins"
      )
  end

  test "a missed house check-in rings once: one entry, one push, no second on a later tick", c do
    unfit_house(c)
    :ok = Gaia.subscribe_push(c.account, @apple, c.a)
    # 19:00: due, unfit, left unclaimed; 19:16: its window closed, missed.
    house_tick(c, 13 * 3600)
    assert missed(c.id) == []
    house_tick(c, 16 * 60)
    assert [%{status: "missed"}] = Sunna.checkin_occurrences(:house, c.h)

    assert [e] = missed(c.id)
    assert e.ref == "house:evening:2026-12-10"
    assert e.screen == "schedule" and e.about.kind == "house"
    assert e.counted == true
    assert e.about.rings
    assert [^e] = counted(c.id)

    assert {:ok, [%{"kind" => "checkin_missed", "ref" => "house:evening:2026-12-10"}]} =
             NeedsYouPushWorker.push(c.id, c.account)

    # A later tick, and the push again: the same one entry, never pushed twice.
    house_tick(c, 60)
    assert [^e] = missed(c.id)
    assert {:ok, []} = NeedsYouPushWorker.push(c.id, c.account)
  end

  test "the words name the check-in, whose it is, its time in its zone and why", c do
    unfit_house(c)
    {:ok, _} = Sunna.set_checkin(c.id, "morning", "Morning", "07:00", c.a)
    :ok = AgathosDaimon.set_timezone(c.id, "America/New_York", c.a)
    # 07:00 New York is 12:00Z; at 12:16Z hers is past its window, and at
    # 19:16Z the house's.
    tick(c, 6 * 3600 + 16 * 60)
    house_tick(c, 7 * 3600)

    assert [hers, house] = missed(c.id)

    assert hers.about.what ==
             "Her check-in Morning at 07:00 America/New_York on 2026-12-10 was missed: " <>
               "nothing ran it within 15 minutes of its time, so it was not sent later."

    assert hers.screen == "schedule" and hers.about.kind == "resident"

    assert house.about.what ==
             "The house's check-in Evening at 19:00 Etc/UTC on 2026-12-10 was missed: " <>
               ~s|its template could not be opened (the household has no template named "gone").|
  end

  test "a check-in that ran rings nothing", c do
    {:ok, _} = Sunna.set_checkin(c.id, "morning", "Morning", "07:00", c.a)
    {:ok, _} = Seshat.set_house_checkin(c.a, "evening", "Evening", "19:00")
    tick(c, 3600)
    house_tick(c, 12 * 3600)
    assert [_, _] = Sunna.queue_tasks(c.h, project: "check-ins")
    tick(c, 3600)
    house_tick(c, 3600)
    assert missed(c.id) == []
  end

  test "a check-in skipped by design rings nothing: held by quiet hours, or set after its time",
       c do
    Sunna.set_quiet_hours(c.id, "23:00", "07:30", c.a)
    {:ok, _} = Sunna.set_checkin(c.id, "morning", "Morning", "07:00", c.a)
    # 07:00 to 07:29, quiet: deferred past its window, never missed.
    tick(c, 3600)
    tick(c, 1740)
    assert missed(c.id) == []
    # Set at 07:29 for 07:10: today has no occurrence and no miss.
    {:ok, _} = Sunna.set_checkin(c.id, "late", "Late", "07:10", c.a)
    tick(c, 3600)
    assert missed(c.id) == []
  end

  test "a check-in missed while she is paused is recorded and rings: pauses are not respected",
       c do
    {:ok, _} = Sunna.set_checkin(c.id, "morning", "Morning", "07:00", c.a)

    {:ok, _} =
      AgathosDaimon.Router.dispatch(%PauseResident{
        actor: c.a,
        at: Clock.now(),
        id: c.id,
        reason: "away"
      })

    # 07:00 passes with nothing claimed, and her window closes at 07:15.
    Clock.Fake.advance(3600)
    assert :skipped = Sunna.tick(c.id)
    assert missed(c.id) == []
    Clock.Fake.advance(16 * 60)
    assert :skipped = Sunna.tick(c.id)

    assert [e] = missed(c.id)
    assert e.ref == "resident:morning:2026-12-10" and e.counted
    assert [^e] = counted(c.id)
    # Nothing ran: no task was opened for her while she is paused.
    assert Sunna.queue_tasks(c.h, project: "check-ins") == []
    # A second tick makes no second entry.
    Clock.Fake.advance(60)
    Sunna.tick(c.id)
    assert [^e] = missed(c.id)
  end

  test "a lapsed resident's check-in is not recorded missed: she is not active", c do
    {:ok, _} = Sunna.set_checkin(c.id, "morning", "Morning", "07:00", c.a)

    {:ok, _} =
      AgathosDaimon.Router.dispatch(%AgathosDaimon.Commands.LapseResident{
        actor: c.a,
        at: Clock.now(),
        id: c.id,
        reason: "lapsed"
      })

    Clock.Fake.advance(2 * 3600)
    assert :skipped = Sunna.tick(c.id)
    assert missed(c.id) == []
  end

  test "a paused house queue does not stop a house check-in being recorded missed", c do
    :ok = Sunna.queue_pause(c.h, "away", c.a)
    unfit_house(c)
    house_tick(c, 13 * 3600 + 16 * 60)
    assert [%{ref: "house:evening:2026-12-10", counted: true}] = missed(c.id)
  end

  test "the house's miss is counted once for the household, not once a resident", c do
    second = Fixtures.resident!(%{id: c.account})
    Fixtures.agreed!(second.id, c.account)
    unfit_house(c)
    house_tick(c, 13 * 3600 + 16 * 60)
    assert [_] = missed(c.id)
    assert [_] = missed(second.id)
    assert length(counted(c.id)) + length(counted(second.id)) == 1
  end

  test "a missed house check-in rings on the household's first resident's bell alone", c do
    second = Fixtures.resident!(%{id: c.account})
    Fixtures.agreed!(second.id, c.account)
    unfit_house(c)
    house_tick(c, 13 * 3600 + 16 * 60)

    rings =
      for id <- [c.id, second.id], [e] = missed(id), do: NeedsYou.queue_rings?(e)

    assert Enum.sort(rings) == [false, true]
  end

  test "a miss two days old is history: off the bell though nothing ticked since", c do
    {:ok, _} = Sunna.set_checkin(c.id, "morning", "Morning", "07:00", c.a)
    tick(c, 3600 + 16 * 60)
    assert [_] = missed(c.id)
    assert [_] = counted(c.id)

    {:ok, _} =
      AgathosDaimon.Router.dispatch(%PauseResident{
        actor: c.a,
        at: Clock.now(),
        id: c.id,
        reason: "away"
      })

    Clock.Fake.advance(47 * 3600)
    assert [_] = counted(c.id)
    Clock.Fake.advance(3600)
    assert missed(c.id) == []
    assert counted(c.id) == []
  end

  test "the next claim takes it off the bell", c do
    unfit_house(c)
    house_tick(c, 13 * 3600 + 16 * 60)
    assert [_] = missed(c.id)

    :ok =
      Gaia.set_house_checkin(c.h, "evening", "Evening", "19:00", c.a,
        template: "house-checkin",
        project: "check-ins"
      )

    house_tick(c, 24 * 3600 - 16 * 60)
    assert missed(c.id) == []
  end
end

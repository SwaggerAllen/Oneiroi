defmodule Oneiroi.Brain.FreeTimeMissedShownTest do
  @moduledoc """
  Where a missed free-time slot shows (sunna/free_time#3; Lily's
  design/missed-free-time-slots.md, B5, its tests 35 to 40): the
  check-in's free-time part, a line a slot with `still ahead`, `due,
  nothing recorded yet` or what was recorded, then the slots missed
  since yesterday that no line above shows; and `free_time_list`.
  """
  use Oneiroi.DataCase, async: true
  use Oban.Testing, repo: Oneiroi.Repo

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain
  alias Oneiroi.Brain.Bookmarks.Schedule
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Brain.Turn.Checkin
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Commands

  @start ~U[2026-10-26 07:00:00.000000Z]
  @day "2026-10-26"

  setup do
    Clock.Fake.put(@start)
    witness = Fixtures.account!()
    r = Fixtures.resident!(witness)
    actor = Actor.new(:witness, witness.id)
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", actor)
    Fake.reply("Herons.", for: r.id)
    on_exit(fn -> Fake.clear(for: r.id) end)
    {:ok, id: r.id, actor: actor, witness: witness}
  end

  defp tick(id, at) do
    Clock.Fake.put(at)
    assert :ok = Sunna.tick(id)
  end

  defp part(id), do: Checkin.part(id, "free_time")

  defp ran(id, day, slot, at) do
    Clock.Fake.put(at)

    assert {:ok, _} =
             Commands.schedule_dispatch_sited(%Commands.RecordFreeTime{
               actor: Actor.platform(),
               at: at,
               id: id,
               day: day,
               slot: slot,
               session_key: "k-" <> slot
             })
  end

  defp turn(id),
    do: %{
      resident_id: id,
      session_key: "k",
      turn_ref: "t",
      resident: Actor.new(:resident, id, "fake/model")
    }

  test "35: a line a slot: missed, due with nothing recorded from its due instant, still ahead",
       ctx do
    :ok = Sunna.set_free_time(ctx.id, ["08:00", "10:00", "12:00"], ctx.actor)
    tick(ctx.id, ~U[2026-10-26 08:20:00.000000Z])

    Clock.Fake.put(~U[2026-10-26 09:59:59.000000Z])
    assert part(ctx.id) =~ "- 10:00: still ahead"

    Clock.Fake.put(~U[2026-10-26 10:00:00.000000Z])
    text = part(ctx.id)

    assert text =~
             "Today's slots:\n- 08:00: missed\n- 10:00: due, nothing recorded yet\n- 12:00: still ahead"

    # Due with nothing recorded is never called missed: only a row is.
    refute text =~ "Missed since yesterday"
  end

  test "36: missed since yesterday: yesterday's slot and one-off and today's one-off, in due order; today's standing miss once; not two days back" do
    Clock.Fake.put(~U[2026-10-25 07:00:00.000000Z])
    witness = Fixtures.account!()
    r = Fixtures.resident!(witness)
    actor = Actor.new(:witness, witness.id)
    :ok = Sunna.set_free_time(r.id, ["08:00", "20:00"], actor)
    :ok = Sunna.add_free_time_once(r.id, @day, "21:00", actor)
    :ok = Sunna.add_free_time_once(r.id, "2026-10-27", "06:00", actor)
    # 25 08:00 and 20:00, 26 08:00, 20:00 and the one-off, 27 06:00 and 08:00.
    tick(r.id, ~U[2026-10-27 08:20:00.000000Z])

    text = part(r.id)
    assert text =~ "- 08:00: missed\n- 20:00: still ahead"

    assert text =~
             "Missed since yesterday: 2026-10-26 08:00; 2026-10-26 20:00; 2026-10-26 21:00 (one-off); 2026-10-27 06:00 (one-off)."

    refute text =~ "2026-10-25"
    # Today's 08:00 is on its own line, and only there.
    refute text =~ "2026-10-27 08:00"
  end

  test "37: all of today's slots missed, nothing missed, and an empty standing list", ctx do
    assert part(ctx.id) =~ "- 14:30: still ahead"
    refute part(ctx.id) =~ "Missed since yesterday"

    :ok = Sunna.set_free_time(ctx.id, ["08:00", "09:00"], ctx.actor)
    tick(ctx.id, ~U[2026-10-26 09:20:00.000000Z])
    text = part(ctx.id)
    assert text =~ "- 08:00: missed\n- 09:00: missed"
    refute text =~ "Missed since yesterday"

    # The standing list empty: the part says so, and the line follows.
    Clock.Fake.put(@start)
    witness = Fixtures.account!()
    other = Fixtures.resident!(witness)
    configure(%{{:sunna, :free_time_default} => []})
    :ok = Sunna.add_free_time_once(other.id, @day, "08:00", Actor.new(:witness, witness.id))
    tick(other.id, ~U[2026-10-26 08:20:00.000000Z])

    assert part(other.id) ==
             "# Free time\n\nNo free time is set.\n\nMissed since yesterday: 2026-10-26 08:00 (one-off)."
  end

  test "38: a miss replaced by a run leaves only the run, in the check-in, free_time_list and the route's read",
       ctx do
    :ok = Sunna.set_free_time(ctx.id, ["08:00"], ctx.actor)
    tick(ctx.id, ~U[2026-10-26 08:20:00.000000Z])
    assert part(ctx.id) =~ "- 08:00: missed"
    assert [%{outcome: "missed"}] = Brain.free_time_missed(ctx.id)

    ran(ctx.id, @day, "08:00", ~U[2026-10-26 08:30:00.000000Z])
    assert part(ctx.id) =~ "- 08:00: ran"
    refute part(ctx.id) =~ "missed"
    assert Brain.free_time_missed(ctx.id) == []
    assert [%{outcome: "ran", due: nil, noticed_at: nil}] = Brain.free_time_history(ctx.id, 10)

    listed = Tools.run("free_time_list", "{}", turn(ctx.id))
    assert listed =~ "2026-10-26 08:00: ran"
    refute listed =~ "missed"
  end

  test "39: on the first tick after an outage, a check-in due on it already reads the misses",
       ctx do
    Fixtures.agreed!(ctx.id, ctx.witness.id)
    :ok = Sunna.set_free_time(ctx.id, ["08:00"], ctx.actor)

    {:ok, _key} =
      Sunna.set_checkin(ctx.id, nil, "morning", "09:00", ctx.actor, parts: ["free_time"])

    # Down from 07:00 to 09:00: the first tick fires the check-in.
    tick(ctx.id, ~U[2026-10-26 09:00:00.000000Z])
    [job] = all_enqueued(worker: Sunna.Work.Worker, args: %{checkin_step: ctx.id})
    assert :ok = perform_job(Sunna.Work.Worker, job.args)

    {:ok, main} = Kumbukumbu.main_session(ctx.id, ctx.witness.id, ctx.actor)
    {:ok, _session, [note | _]} = Kumbukumbu.transcript({:account, ctx.witness.id}, main)
    assert note.content =~ "- 08:00: missed"
  end

  test "40: free_time_list with no rows and with only misses; its description names all four outcomes",
       ctx do
    assert Tools.run("free_time_list", "{}", turn(ctx.id)) == "No free time has run yet."

    :ok = Sunna.set_free_time(ctx.id, ["08:00", "09:00"], ctx.actor)
    tick(ctx.id, ~U[2026-10-26 09:20:00.000000Z])

    assert Tools.run("free_time_list", "{}", turn(ctx.id)) ==
             "2026-10-26 09:00: missed\n2026-10-26 08:00: missed"

    [spec] = for s <- Schedule.specs(), s.name == "free_time_list", do: s
    assert spec.description =~ "whether it ran, rested, failed or was missed, and why"
  end
end

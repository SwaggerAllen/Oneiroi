defmodule Oneiroi.Sunna.SurfaceAdditionsTest do
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Schedules.Service

  test "slots retain item additions and their author when a time moves" do
    account = Fixtures.account!()
    resident = Fixtures.resident!(account)
    witness = Actor.new(:witness, account.id)
    herself = Actor.new(:resident, resident.id)

    assert :ok =
             Sunna.set_free_time(resident.id, ["10:00", "18:00"], herself,
               surface_additions: %{"10:00" => ["substack"]}
             )

    assert :ok = Sunna.set_free_time(resident.id, ["11:00", "18:00"], witness)

    assert [
             %{time: "11:00", surface_additions: ["substack"], surface_additions_by: "resident"},
             _
           ] =
             Sunna.today(resident.id).free_times

    assert Service.free_time_surface_additions(resident.id, "2026-12-16", "11:00") == [
             "substack"
           ]

    day =
      resident.id
      |> Service.local_now()
      |> DateTime.to_date()
      |> Date.add(7)
      |> Date.to_iso8601()

    assert :ok =
             Sunna.add_free_time_once(resident.id, day, "10:00", witness,
               surface_additions: ["writing", "journal"]
             )

    assert [%{day: ^day, added_by: "witness", surface_additions: ["writing", "journal"]}] =
             Sunna.free_time_once(resident.id)

    assert Service.free_time_surface_additions(resident.id, day, "once 10:00") == [
             "writing",
             "journal"
           ]
  end
end

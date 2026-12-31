defmodule OneiroiWeb.ScheduleTest do
  @moduledoc "The schedule over HTTP: the witness sets the zone, check-ins, quiet hours, free time and dates, and reads today."
  use OneiroiWeb.ConnCase, async: true

  import OpenApiSpex.TestAssertions

  alias Oneiroi.Fixtures
  alias Oneiroi.Nisaba.Provider.Fake

  setup do
    account = Fixtures.account!()
    resident = Fixtures.resident!(account)

    conn =
      login(account)

    {:ok, conn: conn, account: account, id: resident.id}
  end

  # sunna#173: her witness sets it, on or held; today and her line's read
  # carry it in the same words.
  test "work in quiet hours: the witness sets it beside her quiet hours, and both reads carry it",
       %{conn: conn, id: id} do
    spec = OneiroiWeb.ApiSpec.spec()

    assert %{"work_in_quiet_hours" => "held", "quiet" => nil} =
             today = conn |> get("/v1/residents/#{id}/schedule") |> json_response(200)

    assert_schema(today, "ScheduleToday", spec)

    assert conn
           |> put("/v1/residents/#{id}/schedule/work-in-quiet-hours", %{setting: "on"})
           |> response(204)

    assert %{"work_in_quiet_hours" => "on"} =
             conn |> get("/v1/residents/#{id}/schedule") |> json_response(200)

    assert %{"work_in_quiet_hours" => "on", "held" => nil} =
             line = conn |> get("/v1/residents/#{id}/work") |> json_response(200)

    assert_schema(line, "WorkQueue", spec)

    assert %{"error" => %{"kind" => "sunna_work_quiet_invalid"}} =
             conn
             |> put("/v1/residents/#{id}/schedule/work-in-quiet-hours", %{setting: "maybe"})
             |> json_response(422)
  end

  test "work in quiet hours is refused to anyone but her witness", %{id: id} do
    other = Fixtures.account!()

    assert login(other)
           |> put("/v1/residents/#{id}/schedule/work-in-quiet-hours", %{setting: "on"})
           |> response(404)
  end

  test "the whole schedule, set and read by its witness", %{conn: conn, id: id} do
    assert conn
           |> put("/v1/residents/#{id}/timezone", %{timezone: "Europe/London"})
           |> response(204)

    assert %{"error" => %{"kind" => "agathos_daimon_timezone_invalid"}} =
             conn
             |> put("/v1/residents/#{id}/timezone", %{timezone: "Mars/Olympus"})
             |> json_response(422)

    assert %{"timezone" => "Europe/London"} =
             conn |> get("/v1/residents/#{id}") |> json_response(200)

    assert %{"key" => key} =
             conn
             |> post("/v1/residents/#{id}/schedule/checkins", %{label: "morning", time: "06:00"})
             |> json_response(201)

    assert %{"error" => %{"kind" => "sunna_time_invalid"}} =
             conn
             |> post("/v1/residents/#{id}/schedule/checkins", %{label: "late", time: "25:00"})
             |> json_response(422)

    assert conn
           |> put("/v1/residents/#{id}/schedule/checkins/#{key}", %{
             label: "morning",
             time: "06:30"
           })
           |> response(204)

    assert conn
           |> put("/v1/residents/#{id}/schedule/free-time", %{times: ["14:30", "22:30"]})
           |> response(204)

    assert conn
           |> put("/v1/residents/#{id}/schedule/quiet-hours", %{from: "23:00", to: "07:00"})
           |> response(204)

    assert %{"number" => 1} =
             conn
             |> post("/v1/residents/#{id}/dates", %{
               title: "visa interview",
               on: "2026-11-05T14:00:00Z",
               kind: "deadline"
             })
             |> json_response(201)

    assert %{"error" => %{"kind" => "sunna_time_invalid"}} =
             conn
             |> post("/v1/residents/#{id}/dates", %{title: "x", on: "next week", kind: "deadline"})
             |> json_response(422)

    assert %{
             "day" => "2026-10-26",
             "timezone" => "Europe/London",
             "checkins" => [%{"key" => ^key, "label" => "morning", "time" => "06:30"}],
             "firings" => [],
             "next" => %{"label" => "morning", "tomorrow" => true},
             "free_times" => [
               %{"time" => "14:30", "today" => nil},
               %{"time" => "22:30", "today" => nil}
             ],
             "free_time_last" => nil,
             "quiet" => %{"from" => "23:00", "to" => "07:00"},
             "dates" => [%{"number" => 1, "title" => "visa interview", "days_to" => 10}]
           } = today = conn |> get("/v1/residents/#{id}/schedule") |> json_response(200)

    # The answer is the client's generated shape (apsu#49).
    spec = OneiroiWeb.ApiSpec.spec()
    assert_schema(today, "ScheduleToday", spec)

    assert [] = conn |> get("/v1/residents/#{id}/schedule/days") |> json_response(200)

    assert conn
           |> put("/v1/residents/#{id}/dates/1", %{
             title: "visa",
             on: "2026-11-06T14:00:00Z",
             kind: "deadline"
           })
           |> response(204)

    assert [%{"number" => 1, "title" => "visa", "days_to" => 11} = date] =
             conn |> get("/v1/residents/#{id}/dates") |> json_response(200)

    assert_schema(date, "ScheduleDate", spec)

    assert conn |> delete("/v1/residents/#{id}/dates/1") |> response(204)
    assert conn |> delete("/v1/residents/#{id}/dates/1") |> json_response(404)
    assert conn |> delete("/v1/residents/#{id}/schedule/checkins/#{key}") |> response(204)
    assert conn |> delete("/v1/residents/#{id}/schedule/checkins/#{key}") |> json_response(404)
  end

  test "free time that ran: today's slot says so, and the run is remembered with its receipts",
       %{conn: conn, account: account, id: id} do
    actor = Oneiroi.Actor.new(:witness, account.id)
    :ok = Oneiroi.Gaia.store_key(account.id, "sk-or-test", actor)
    on_exit(fn -> Fake.clear(for: id) end)

    Oneiroi.ToolCallFixture.calls(
      [%{name: "journal_add", arguments: %{kind: "note", text: "Herons at the weir."}}],
      "Done for tonight.",
      for: id
    )

    # The suite's clock is 12:00 UTC; a slot at 12:00 runs on this tick.
    assert conn
           |> put("/v1/residents/#{id}/schedule/free-time", %{times: ["12:00"]})
           |> response(204)

    assert conn
           |> post("/v1/residents/#{id}/schedule/free-time/once", %{time: "18:00"})
           |> response(204)

    :ok = Oneiroi.Sunna.tick(id)
    spec = OneiroiWeb.ApiSpec.spec()

    assert [%{"outcome" => "ran", "slot" => "12:00", "did" => [_ | _]} = run] =
             conn |> get("/v1/residents/#{id}/schedule/free-time") |> json_response(200)

    assert_schema(run, "FreeTimeRun", spec)

    rounds = conn |> get("/v1/residents/#{id}/schedule/rounds") |> json_response(200)
    Enum.each(rounds, &assert_schema(&1, "FreeTimeRun", spec))

    assert %{
             "free_times" => [%{"time" => "12:00", "today" => "ran"}],
             "free_time_once" => [%{"time" => "18:00"}],
             "free_time_last" => %{"outcome" => "ran"}
           } = today = conn |> get("/v1/residents/#{id}/schedule") |> json_response(200)

    assert_schema(today, "ScheduleToday", spec)
  end

  test "another witness's resident is nobody's schedule", %{conn: conn} do
    other = Fixtures.resident!(Fixtures.account!())
    assert conn |> get("/v1/residents/#{other.id}/schedule") |> json_response(404)

    assert conn
           |> put("/v1/residents/#{other.id}/timezone", %{timezone: "Europe/London"})
           |> json_response(404)
  end

  # sunna/free_time#3 (Lily's design/missed-free-time-slots.md, test 41):
  # each row carries `due` and `noticed_at`, null unless missed, and
  # `missed=true` reads only the misses of the last seven local days.
  test "41: the free-time route gives due and noticed_at on a miss and null otherwise; missed=true is seven days and nothing else",
       %{conn: conn, id: id} do
    alias Oneiroi.Apsu.Clock
    spec = OneiroiWeb.ApiSpec.spec()

    assert conn
           |> put("/v1/residents/#{id}/schedule/free-time", %{times: ["13:00", "14:00"]})
           |> response(204)

    Fake.reply("Herons.", for: id)
    on_exit(fn -> Fake.clear(for: id) end)

    # Made at the suite's 12:00: 13:00 lost; 14:00 runs; a week later,
    # 13:00 lost again.
    Clock.Fake.put(~U[2026-10-26 13:20:00.000000Z])
    :ok = Oneiroi.Sunna.tick(id)
    Clock.Fake.put(~U[2026-10-26 14:00:00.000000Z])
    :ok = Oneiroi.Sunna.tick(id)
    Clock.Fake.put(~U[2026-11-02 13:20:00.000000Z])
    :ok = Oneiroi.Sunna.tick(id)

    rows = conn |> get("/v1/residents/#{id}/schedule/free-time") |> json_response(200)

    for row <- rows, do: assert_schema(row, "FreeTimeRun", spec)

    # 14:00's row, whatever it did, is no miss.
    assert %{"slot" => "14:00", "due" => nil, "noticed_at" => nil} =
             Enum.find(rows, &(&1["slot"] == "14:00" and &1["day"] == "2026-10-26"))

    assert [%{"day" => "2026-10-26", "due" => due, "noticed_at" => noticed, "at" => at} | _] =
             for(r <- rows, r["outcome"] == "missed" and r["day"] == "2026-10-26", do: r)

    assert due == at and is_binary(noticed)

    # The last seven local days only, latest due first: 10-27 to 11-02.
    missed =
      conn |> get("/v1/residents/#{id}/schedule/free-time?missed=true") |> json_response(200)

    assert [_ | _] = missed
    assert Enum.all?(missed, &(&1["outcome"] =~ "missed" and &1["day"] >= "2026-10-27"))
    assert hd(missed)["day"] == "2026-11-02"
    assert Enum.map(missed, & &1["due"]) == Enum.sort(Enum.map(missed, & &1["due"]), :desc)

    # Today's view gives each slot its due instant.
    today = conn |> get("/v1/residents/#{id}/schedule") |> json_response(200)
    assert_schema(today, "ScheduleToday", spec)

    assert [%{"time" => "13:00", "due" => "2026-11-02T13:00:00" <> _, "today" => "missed"} | _] =
             today["free_times"]
  end
end

defmodule OneiroiWeb.ScheduleSettingsRoutesTest do
  @moduledoc """
  A schedule's steps' settings by route (sunna/queue#36, sunna/checkins#3;
  screen:next-time): set with the schedule, listed with it, refused by
  its step's plugin as the schedule's own service refuses them, and what
  each activity's plugin declares listed for the sheet and the template
  editor to offer.
  """
  # Sync: the queue's process manager is one process for the whole node.
  use OneiroiWeb.ConnCase, async: false

  import OpenApiSpex.TestAssertions

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.Sunna

  setup do
    account = Fixtures.account!()
    lily = Fixtures.resident!(account)
    h = account.id
    andrew = Actor.new(:witness, account.id)
    :ok = Sunna.queue_open_project(h, %{slug: "q", name: "Q"}, andrew)

    :ok =
      Sunna.queue_define_template(
        h,
        "community-day",
        %{
          title: "community-day",
          layers: [[%{name: "Say hello", type: "checkin-reply", role: "resident"}]]
        },
        andrew
      )

    body = %{
      label: "Community",
      time: "10:00",
      clock: %{kind: "resident", resident_id: lily.id},
      template: "community-day",
      project: "q",
      holders: %{"resident" => "resident:" <> lily.id},
      holds: %{quiet_hours: false, digest: false}
    }

    {:ok, conn: login(account), lily: lily, body: body, spec: OneiroiWeb.ApiSpec.spec()}
  end

  defp schedules(ctx),
    do: ctx.conn |> get("/v1/household/schedules") |> json_response(200)

  test "A58 (schedule settings): the sheet sets its steps' settings, and the list reads them back",
       ctx do
    settings = [
      %{step: "1.1", key: "words", value: "Who did you meet?"},
      %{step: "1.1", key: "parts", value: ["dates"]}
    ]

    assert %{"ok" => true} =
             ctx.conn
             |> put("/v1/household/schedules/community", Map.put(ctx.body, :settings, settings))
             |> json_response(200)

    body = schedules(ctx)
    assert_schema(body, "TemplateSchedules", ctx.spec)
    assert [%{"key" => "community", "settings" => listed}] = body["schedules"]

    assert listed == [
             %{"step" => "1.1", "key" => "parts", "value" => ["dates"]},
             %{"step" => "1.1", "key" => "words", "value" => "Who did you meet?"}
           ]

    # A save that leaves them out keeps them; one that sends none clears them.
    assert %{"ok" => true} =
             ctx.conn |> put("/v1/household/schedules/community", ctx.body) |> json_response(200)

    assert [%{"settings" => [_, _]}] = schedules(ctx)["schedules"]

    assert %{"ok" => true} =
             ctx.conn
             |> put("/v1/household/schedules/community", Map.put(ctx.body, :settings, []))
             |> json_response(200)

    assert [%{"settings" => []}] = schedules(ctx)["schedules"]
  end

  test "queue#36: a setting the step's plugin does not declare is refused by route, naming it",
       ctx do
    assert %{"error" => %{"kind" => "sunna_queue_setting_refused", "meaning" => meaning}} =
             ctx.conn
             |> put(
               "/v1/household/schedules/community",
               Map.put(ctx.body, :settings, [%{step: "1.1", key: "tone", value: "warm"}])
             )
             |> json_response(422)

    assert meaning =~ "has no setting tone"
    assert [] = schedules(ctx)["schedules"]
  end

  test "queue#36: the plugins list what each activity's manifest lets a template or a schedule give",
       ctx do
    body = ctx.conn |> get("/v1/household/queue/plugins") |> json_response(200)
    for p <- body["plugins"], do: assert_schema(p, "ActivityPluginListed", ctx.spec)
    checkin = Enum.find(body["plugins"], &(&1["key"] == "checkin"))
    reply = Enum.find(checkin["activities"], &String.starts_with?(&1["key"], "checkin.reply"))
    words = Enum.find(reply["settings"], &(&1["key"] == "words"))
    assert %{"kind" => "string", "bound" => 4000, "witness_only" => true} = words
    assert %{"witness_only" => false} = Enum.find(reply["settings"], &(&1["key"] == "label"))
  end
end

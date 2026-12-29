defmodule OneiroiWeb.ActivityPluginsRoutesTest do
  @moduledoc """
  The activity plugins' web surface (sunna/queue#27 to #36 and #43,
  sunna/checkins#3, #6; screen:next-house, screen:next-time): an
  activity's plugin facts and settings, the gate sheet and the gate act
  on a task and a template, the household's plugin units enabled and
  disabled, and the schedules that name a template. Each answers in its
  schema; each write is heard on the household's channel as a queue
  notice. Named by the sunna/queue#41 example each serves.
  """
  # Sync: the queue's process manager is one process for the whole node.
  use OneiroiWeb.ConnCase, async: false

  import OpenApiSpex.TestAssertions

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.PubSub
  alias Oneiroi.Fixtures
  alias Oneiroi.Sunna
  alias Oneiroi.Test.ActivityPlugins
  alias OneiroiWeb.QueuePluginJSON

  setup do
    account = Fixtures.account!()
    lily = Fixtures.resident!(account)
    scarlett = Fixtures.resident!(account)
    h = account.id
    andrew = Actor.new(:witness, account.id)
    :ok = Sunna.queue_open_project(h, %{slug: "q", name: "Q"}, andrew)
    :ok = Sunna.queue_enable_plugin(h, "test", %{}, "the suite's", andrew)

    {:ok,
     conn: login(account),
     h: h,
     andrew: andrew,
     lily: lily,
     a_lily: "resident:#{lily.id}",
     a_scarlett: "resident:#{scarlett.id}",
     scarlett: Actor.new(:resident, scarlett.id),
     spec: OneiroiWeb.ApiSpec.spec()}
  end

  defp open(ctx, layers) do
    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        ctx.h,
        %{
          project: "q",
          slug: "t#{System.unique_integer([:positive])}",
          title: "Day",
          outcome: "sent",
          owner: ctx.a_lily,
          layers: layers
        },
        ctx.andrew
      )

    n
  end

  # Write, review it, deliver it: the review guards the delivery.
  defp guarded(ctx) do
    open(ctx, [
      [%{name: "Write", type: "draft", assignee: ctx.a_lily, artifact: "day"}],
      [
        %{
          name: "Review",
          type: "review",
          assignee: ctx.a_scarlett,
          artifact: "day",
          destination: "outside",
          action: "send"
        }
      ],
      [
        %{
          name: "Deliver",
          type: "test-deliver",
          plugin: "test.deliver",
          assignee: ctx.a_lily,
          artifact: "day"
        }
      ]
    ])
  end

  defp page(ctx, n) do
    page = ctx.conn |> get("/v1/household/queue/tasks/#{n}") |> json_response(200)
    assert_schema(page, "QueueTaskPage", ctx.spec)
    page
  end

  defp gate(ctx, n, body),
    do: post(ctx.conn, "/v1/household/queue/tasks/#{n}/gates", body)

  test "A32: the task page's gate sheet carries the guarded plugin's drop consequence beside an offered drop",
       ctx do
    n = guarded(ctx)
    %{"gates" => %{"reviews" => [row], "dropped" => [], "add_at" => add_at}} = page(ctx, n)

    assert %{
             "act_id" => act,
             "state" => "pending",
             "guards" => [deliver],
             "drop" => %{"offered" => true, "refusal" => nil},
             "drop_consequence" => words
           } = row

    assert act == "#{n}.2" and deliver == "#{n}.3"
    assert words =~ "each one still needs your own approval"
    assert Enum.map(add_at, & &1["position"]) == [1, 2, 3, 4]
  end

  test "A31: a drop by route lists in Dropped offering Add a gate here; the add ends it", ctx do
    n = guarded(ctx)
    :ok = PubSub.subscribe(:apsu, :notices)

    assert %{"ok" => true} =
             gate(ctx, n, %{change: "drop", review: "#{n}.2", note: "trusted"})
             |> json_response(200)

    h = ctx.h
    assert_receive {:oneiroi, _, _, _} = envelope, 2_000
    assert {^h, %{stream: "queue"}} = PubSub.receive(envelope)

    %{"gates" => %{"reviews" => [], "dropped" => [d]}} = page(ctx, n)

    assert %{
             "drop_id" => drop_id,
             "guarded" => [deliver],
             "note" => "trusted",
             "ended" => nil,
             "add_here" => %{"offered" => true}
           } = d

    assert drop_id == "#{n}/drop1" and deliver == "#{n}.3"
    assert d["actor"] == "witness:#{ctx.h}"

    assert %{"ok" => true} =
             gate(ctx, n, %{
               change: "add",
               guards: deliver,
               spec: %{assignee: ctx.a_scarlett},
               note: "back after all"
             })
             |> json_response(200)

    %{"gates" => %{"reviews" => [_back], "dropped" => [ended]}} = page(ctx, n)
    assert %{"ended" => %{"by" => by}, "add_here" => %{"offered" => false}} = ended
    assert by == "witness:#{ctx.h}"
  end

  test "A13: a resident reads the drop refused in the witness's words; the act refuses her the same",
       ctx do
    n = guarded(ctx)

    %{reviews: [row]} =
      ctx.h |> Sunna.queue_gate_sheet(n, ctx.scarlett) |> QueuePluginJSON.sheet()

    assert %{offered: false, refusal: refusal} = row.drop
    assert refusal =~ "dropping a gate is the witness's alone"

    # Nor may she add one on a task she does not own: the row says so.
    assert %{offered: false, refusal: add_refusal} = row.add
    assert add_refusal =~ "is added by its owner or a witness"

    assert {:error, %{site: :sunna_queue_gate_drop_witness_only}} =
             Sunna.queue_change_gate(
               ctx.h,
               n,
               %{change: "drop", review: "#{n}.2", note: "n"},
               ctx.scarlett
             )
  end

  test "A9: a plugin's suggested review shows beside its activity as advice; the gate act at a position applies it",
       ctx do
    n =
      open(ctx, [
        [
          %{
            name: "Write",
            type: "test-suggest",
            plugin: "test.suggest",
            assignee: ctx.a_lily,
            artifact: "x"
          }
        ]
      ])

    %{"layers" => [[act]], "gates" => %{"reviews" => [], "add_at" => [_, after_it]}} =
      page(ctx, n)

    assert act["plugin"] == "test.suggest@1"
    assert [%{"words" => words}] = act["suggested_reviews"]
    assert words =~ "a review of what it wrote"
    assert %{"position" => 2, "offered" => true} = after_it

    assert %{"ok" => true} =
             gate(ctx, n, %{
               change: "add",
               position: 2,
               spec: %{name: "Look", assignee: ctx.a_scarlett, artifact: "x"},
               note: "as it suggests"
             })
             |> json_response(200)

    assert %{"layers" => [[_], [%{"type" => "review", "name" => "Look"}]]} = page(ctx, n)

    # A refusal of the act comes back in the server's words.
    assert %{"error" => %{"meaning" => meaning}} =
             gate(ctx, n, %{
               change: "add",
               position: 9,
               spec: %{name: "Late", assignee: ctx.a_scarlett},
               note: "far"
             })
             |> json_response(422)

    assert meaning =~ "task ##{n} has 2 layers; a gate goes in at 1 to 3"
  end

  test "A30: a review waived by waive_rest reads waived, its drop refused, an add after it offered",
       ctx do
    me = "witness:#{ctx.h}"

    n =
      open(ctx, [
        [%{name: "First", type: "review", assignee: me}],
        [%{name: "Second", type: "review", assignee: me}],
        [%{name: "Write", type: "draft", assignee: ctx.a_lily, artifact: "day"}]
      ])

    ctx.conn
    |> post("/v1/household/queue/tasks/#{n}/activities/#{n}.1/decide", %{
      outcome: "approved",
      waive_rest: true,
      note: "fine"
    })
    |> json_response(200)

    %{"gates" => %{"reviews" => [first, second]}} = page(ctx, n)
    assert first["state"] == "decided" and first["by"] == me
    assert %{"state" => "waived", "drop" => %{"offered" => false, "refusal" => r}} = second
    assert r =~ "waived"
    assert second["add"]["offered"]
  end

  test "A86: an activity's settings are read by the witness; another resident sees only that each is set",
       ctx do
    Enum.each(~w(list mask), &ActivityPlugins.attest(ctx.h, &1))
    :ok = Sunna.queue_enable_plugin(ctx.h, "testkit", %{}, nil, ctx.andrew)

    n =
      open(ctx, [
        [
          %{
            name: "Pass",
            type: "pass",
            plugin: "testkit.pass",
            assignee: ctx.a_lily,
            settings: %{"words" => "How was it?"}
          }
        ]
      ])

    %{"layers" => [[act]]} = page(ctx, n)

    assert [
             %{
               "key" => "words",
               "set" => true,
               "readable" => true,
               "value" => "How was it?",
               "witness_only" => true
             },
             %{"key" => "tone", "set" => false, "value" => nil}
           ] = act["settings"]

    step = Enum.find(List.flatten(Sunna.queue_task(ctx.h, n).layers), &(&1.act_id == "#{n}.1"))

    assert %{settings: [%{key: "words", set: true, readable: false, value: nil} | _]} =
             Sunna.queue_activity_plugin(step, ctx.a_scarlett)

    assert %{settings: [%{readable: true, value: "How was it?"} | _]} =
             Sunna.queue_activity_plugin(step, ctx.a_lily)
  end

  test "the plugin units: conditional with what it needs, enable refused naming it, then enabled and disabled",
       ctx do
    list = fn ->
      body = ctx.conn |> get("/v1/household/queue/plugins") |> json_response(200)
      Enum.each(body["plugins"], &assert_schema(&1, "ActivityPluginListed", ctx.spec))
      Map.new(body["plugins"], &{&1["key"], &1})
    end

    assert %{"queue" => %{"builtin" => true, "state" => "enabled"}} = list.()

    assert %{"state" => "conditional", "needs" => needs, "asks" => [%{"key" => "resident"}]} =
             list.()["testkit"]

    assert Enum.all?(needs, &(&1["met"] == false))

    assert %{"error" => %{"meaning" => meaning}} =
             ctx.conn
             |> post("/v1/household/queue/plugins/testkit/enable", %{note: "now"})
             |> json_response(422)

    assert meaning =~ "the subscription to the community list"

    Enum.each(~w(list mask), &ActivityPlugins.attest(ctx.h, &1))
    assert list.()["testkit"]["state"] == "available"

    assert %{"ok" => true} =
             ctx.conn
             |> post("/v1/household/queue/plugins/testkit/enable", %{
               note: "now",
               asks: %{resident: ctx.a_lily}
             })
             |> json_response(200)

    assert %{"state" => "enabled", "enabled" => %{"note" => "now"}} = list.()["testkit"]

    assert %{"ok" => true} =
             ctx.conn
             |> post("/v1/household/queue/plugins/testkit/disable", %{note: "done"})
             |> json_response(200)

    assert list.()["testkit"]["state"] == "available"
  end

  test "A56: the schedules list a check-in's template, project and clock and never a plugin",
       ctx do
    {:ok, _} = Sunna.set_checkin(ctx.lily.id, "morning", "Morning", "07:00", ctx.andrew)

    body = ctx.conn |> get("/v1/household/schedules") |> json_response(200)
    assert_schema(body, "TemplateSchedules", ctx.spec)

    assert [s] = body["schedules"]

    assert %{
             "key" => "morning",
             "template" => "resident-checkin",
             "project" => "check-ins",
             "clock" => %{"kind" => "resident", "resident_id" => id},
             "holds" => %{"quiet_hours" => true, "digest" => false}
           } = s

    assert id == ctx.lily.id
    refute Map.has_key?(s, "plugin")
  end

  test "A58: a schedule whose template leaves a step with nobody is refused naming it; its holder named, it saves and lists",
       ctx do
    :ok = Sunna.queue_define_template(ctx.h, "doc-to-pr", %{from: "doc-to-pr"}, ctx.andrew)
    :ok = PubSub.subscribe(:apsu, :notices)

    body = %{
      label: "Build",
      time: "10:00",
      clock: %{kind: "resident", resident_id: ctx.lily.id},
      template: "doc-to-pr",
      project: "q",
      holds: %{quiet_hours: false, digest: false}
    }

    assert %{"error" => %{"meaning" => meaning}} =
             ctx.conn |> put("/v1/household/schedules/build", body) |> json_response(422)

    assert meaning =~ "would resolve to nobody"
    assert meaning =~ ~r/step \d\.\d .* would resolve to nobody/

    assert %{"ok" => true} =
             ctx.conn
             |> put(
               "/v1/household/schedules/build",
               Map.put(body, :holders, %{
                 "builder" => "coder:" <> ctx.lily.id,
                 "peer" => ctx.a_scarlett
               })
             )
             |> json_response(200)

    h = ctx.h
    assert_receive {:oneiroi, _, {^h, %{stream: "queue", kind: "ScheduleSet"}}, _}, 2_000

    assert [%{"key" => "build", "holders" => %{"builder" => _}, "holds" => holds}] =
             ctx.conn
             |> get("/v1/household/schedules")
             |> json_response(200)
             |> Map.get("schedules")

    assert holds == %{"quiet_hours" => false, "digest" => false}

    assert %{"ok" => true} =
             ctx.conn
             |> delete("/v1/household/schedules/build", %{
               clock: %{kind: "resident", resident_id: ctx.lily.id},
               note: "not daily"
             })
             |> json_response(200)

    assert [] =
             ctx.conn
             |> get("/v1/household/schedules")
             |> json_response(200)
             |> Map.get("schedules")
  end

  test "a template's gate sheet by route: its review by position, the drop a witness's, the act applied",
       ctx do
    :ok =
      Sunna.queue_define_template(
        ctx.h,
        "day",
        %{
          title: "Day",
          layers: [
            [%{name: "Write", type: "draft", assignee: ctx.a_lily, artifact: "day"}],
            [
              %{
                name: "Review",
                type: "review",
                assignee: ctx.a_scarlett,
                artifact: "day",
                destination: "outside",
                action: "send"
              }
            ],
            [
              %{
                name: "Deliver",
                type: "test-deliver",
                plugin: "test.deliver",
                assignee: ctx.a_lily,
                artifact: "day"
              }
            ]
          ]
        },
        ctx.andrew
      )

    sheet = ctx.conn |> get("/v1/household/queue/templates/day/gates") |> json_response(200)
    assert_schema(sheet, "GateSheet", ctx.spec)

    assert %{
             "reviews" => [
               %{"act_id" => "2.1", "guards" => ["3.1"], "drop" => %{"offered" => true}} = row
             ]
           } =
             sheet

    assert row["drop_consequence"] =~ "your own approval"

    assert %{"reviews" => [%{drop: %{offered: false, refusal: refusal}}]} =
             ctx.h
             |> Sunna.queue_template_gate_sheet("day", ctx.scarlett)
             |> QueuePluginJSON.sheet()
             |> then(&%{"reviews" => &1.reviews})

    assert refusal =~ "witness's alone"

    assert %{"ok" => true} =
             ctx.conn
             |> post("/v1/household/queue/templates/day/gates", %{
               change: "drop",
               review: "2.1",
               note: "trusted days"
             })
             |> json_response(200)

    assert %{
             "reviews" => [],
             "dropped" => [%{"guarded" => ["2.1"], "add_here" => %{"offered" => true}}]
           } =
             ctx.conn |> get("/v1/household/queue/templates/day/gates") |> json_response(200)
  end
end

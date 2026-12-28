defmodule Oneiroi.Sunna.PluginsEnableTest do
  @moduledoc """
  Enabling and disabling an activity plugin (sunna/queue#34) through the
  queue's service and the household's aggregate, with the test-only
  `testkit` unit (`Oneiroi.Test.ActivityPlugins`): one attributed act
  that changes nothing else, conditional until its preconditions are met,
  refused while anything depends on it; the built-ins always on.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.EventStore
  alias Oneiroi.Fixtures
  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Queue
  alias Oneiroi.Sunna.Queue.Household
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Queue.Service
  alias Oneiroi.Test.ActivityPlugins

  setup do
    witness = Fixtures.account!()
    lily = Fixtures.resident!(witness)
    h = witness.id
    andrew = Actor.new(:witness, witness.id)
    :ok = Service.open_project(h, %{slug: "presence", name: "A member's own presence"}, andrew)

    %{
      h: h,
      andrew: andrew,
      lily: Actor.new(:resident, lily.id),
      a_lily: "resident:#{lily.id}",
      andrew_member: "witness:#{witness.id}"
    }
  end

  defp attest_all(h), do: Enum.each(~w(list mask), &ActivityPlugins.attest(h, &1))

  defp household_events(h),
    do: Enum.map(EventStore.stream_forward("queue-" <> h), & &1.data)

  defp pass_layers(ctx),
    do: [[%{type: "pass", plugin: "testkit.pass@1", name: "Pass", assignee: ctx.a_lily}]]

  defp open_pass(ctx, slug) do
    Service.open_task(
      ctx.h,
      %{
        project: "presence",
        slug: slug,
        title: "A pass",
        outcome: "a pass drawn",
        layers: pass_layers(ctx)
      },
      ctx.andrew
    )
  end

  test "A8: enabling changes the layers of no task or template, and the history shows one act",
       ctx do
    attest_all(ctx.h)

    :ok =
      Service.define_template(
        ctx.h,
        "two-step",
        %{title: "Two", layers: [[%{type: "draft", name: "Draft", role: "author"}]]},
        ctx.andrew
      )

    {:ok, n} =
      Service.open_task(
        ctx.h,
        %{
          project: "presence",
          slug: "before",
          title: "Before",
          outcome: "ok",
          template: "two-step"
        },
        ctx.andrew
      )

    template = Reads.template(ctx.h, "two-step").layers
    layers = Reads.task(ctx.h, n).layers
    before = household_events(ctx.h)

    :ok = Queue.enable_plugin(ctx.h, "testkit", %{}, nil, ctx.andrew)

    assert [%E.ActivityPluginEnabled{key: "testkit", version: 1, note: note}] =
             household_events(ctx.h) -- before

    assert note == "enabled activity plugin testkit v1"
    assert Reads.template(ctx.h, "two-step").layers == template
    assert Reads.task(ctx.h, n).layers == layers

    # The same act again is nothing.
    :ok = Queue.enable_plugin(ctx.h, "testkit", %{}, nil, ctx.andrew)
    assert length(household_events(ctx.h) -- before) == 1
  end

  test "A10: before its requirements are attested, testkit lists as conditional with both named, and enabling is refused naming the missing one",
       ctx do
    pass = Enum.find(Queue.plugins(ctx.h), &(&1.key == "testkit.pass"))
    assert %{enabled: false, conditional: conditional} = pass
    assert conditional == ["the subscription to the community list", "the mask"]

    assert {:error, %{kind: :sunna_queue_plugin_conditional} = e} =
             Queue.enable_plugin(ctx.h, "testkit", %{}, nil, ctx.andrew)

    assert e.details[:named] =~ "the subscription to the community list"

    ActivityPlugins.attest(ctx.h, "list")

    assert {:error, %{kind: :sunna_queue_plugin_conditional} = e} =
             Queue.enable_plugin(ctx.h, "testkit", %{}, nil, ctx.andrew)

    assert e.details[:named] =~ "the mask"
    refute e.details[:named] =~ "community list"

    ActivityPlugins.attest(ctx.h, "mask")
    :ok = Queue.enable_plugin(ctx.h, "testkit", %{}, nil, ctx.andrew)

    assert %{enabled: true, conditional: []} =
             Enum.find(Queue.plugins(ctx.h), &(&1.key == "testkit.pass"))

    # Built-ins list enabled, and a resident cannot enable anything.
    assert %{enabled: true, builtin: true} =
             Enum.find(Queue.plugins(ctx.h), &(&1.key == "queue.send"))

    assert {:error, %{kind: :sunna_queue_plugin_witness_only}} =
             Queue.disable_plugin(ctx.h, "testkit", nil, ctx.lily)
  end

  test "A40: a member's project named like the plugin exists; the enable succeeds and touches nothing",
       ctx do
    attest_all(ctx.h)
    projects = Reads.projects(ctx.h)
    templates = Reads.templates(ctx.h)
    before = household_events(ctx.h)

    :ok = Queue.enable_plugin(ctx.h, "testkit", %{}, nil, ctx.andrew)

    assert [%E.ActivityPluginEnabled{}] = household_events(ctx.h) -- before
    assert Reads.projects(ctx.h) == projects
    assert Reads.templates(ctx.h) == templates
  end

  test "a plugin not enabled can't be chosen in a template or a task, the refusal naming it",
       ctx do
    assert {:error, %{kind: :sunna_queue_plugin_refused} = e} = open_pass(ctx, "early")
    assert e.details[:named] =~ "testkit.pass@1 is not enabled"

    assert {:error, %{kind: :sunna_queue_plugin_refused}} =
             Service.define_template(
               ctx.h,
               "day",
               %{
                 title: "Day",
                 layers: [[%{type: "pass", plugin: "testkit.pass", name: "Pass", role: "author"}]]
               },
               ctx.andrew
             )

    attest_all(ctx.h)
    :ok = Queue.enable_plugin(ctx.h, "testkit", %{}, nil, ctx.andrew)
    assert {:ok, n} = open_pass(ctx, "now")
    assert [[%{plugin: "testkit.pass@1"}]] = Reads.task(ctx.h, n).layers
  end

  test "A57: a disable is refused while an open task holds one of its activities, naming the task; then it succeeds, leaving the template",
       ctx do
    attest_all(ctx.h)
    :ok = Queue.enable_plugin(ctx.h, "testkit", %{}, nil, ctx.andrew)

    :ok =
      Service.define_template(
        ctx.h,
        "influencer-day",
        %{
          title: "Day",
          layers: [[%{type: "pass", plugin: "testkit.pass", name: "Pass", role: "author"}]]
        },
        ctx.andrew
      )

    template = Reads.template(ctx.h, "influencer-day").layers
    {:ok, n} = open_pass(ctx, "day-1")

    assert {:error, %{kind: :sunna_queue_plugin_in_use} = e} =
             Queue.disable_plugin(ctx.h, "testkit", nil, ctx.andrew)

    assert e.details[:named] =~ "##{n}"
    assert e.details[:named] =~ "finish or drop"

    :ok = Service.drop(ctx.h, n, "not today", ctx.andrew)
    :ok = Queue.disable_plugin(ctx.h, "testkit", nil, ctx.andrew)
    assert Reads.template(ctx.h, "influencer-day").layers == template
    assert %{enabled: false} = Enum.find(Queue.plugins(ctx.h), &(&1.key == "testkit.pass"))
  end

  test "A57: a disable is refused while a schedule names a template holding one, naming both" do
    s = %Household{
      plugins: %{"testkit" => 1},
      templates: %{"influencer-day" => [[%{"type" => "pass", "plugin" => "testkit.pass@1"}]]}
    }

    c = %C.DisablePlugin{
      actor: Actor.new(:witness, Ecto.UUID.generate()),
      at: DateTime.utc_now(),
      id: Ecto.UUID.generate(),
      key: "testkit",
      holding: [],
      schedules: [%{schedule: "community", template: "influencer-day"}],
      note: "off"
    }

    assert {:error, %{kind: :sunna_queue_plugin_in_use} = e} = Household.execute(s, c)
    assert e.details[:named] =~ "community"
    assert e.details[:named] =~ "influencer-day"

    # The schedule moved to another template, the disable goes through.
    assert %E.ActivityPluginDisabled{key: "testkit"} =
             Household.execute(s, %{c | schedules: [%{schedule: "community", template: "other"}]})
  end

  test "the built-ins are enabled always and cannot be disabled", ctx do
    assert {:error, %{kind: :sunna_queue_plugin_builtin}} =
             Queue.disable_plugin(ctx.h, "queue", nil, ctx.andrew)

    assert {:error, %{kind: :sunna_queue_plugin_builtin}} =
             Queue.disable_plugin(ctx.h, "checkin", nil, ctx.andrew)
  end

  # sunna/queue#26, A21 through the queue: assigning a step, or editing a
  # task, to a holder its plugin does not name is refused, naming who may.
  test "A21: an assign or an edit giving a plugin's step to a holder it does not name is refused",
       ctx do
    attest_all(ctx.h)
    :ok = Queue.enable_plugin(ctx.h, "testkit", %{}, nil, ctx.andrew)
    {:ok, n} = open_pass(ctx, "day-2")
    act = "#{n}.1"

    assert {:error, %{kind: :sunna_queue_holder_refused} = e} =
             Queue.assign(ctx.h, n, act, ctx.andrew_member, "his turn", ctx.andrew)

    assert e.details[:named] =~ "testkit.pass is held by a resident"

    assert {:error, %{kind: :sunna_queue_holder_refused} = e} =
             Queue.edit_layers(
               ctx.h,
               n,
               [[%{id: act, assignee: ctx.andrew_member}]],
               "his turn",
               ctx.andrew
             )

    assert e.details[:named] =~ "testkit.pass is held by a resident"
  end
end

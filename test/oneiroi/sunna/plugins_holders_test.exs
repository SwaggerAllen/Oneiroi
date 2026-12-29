defmodule Oneiroi.Sunna.PluginsHoldersTest do
  @moduledoc """
  A template step's holders and its plugin's settings at a task's opening
  (sunna/queue#36), with the test-only `testkit` unit: a step held by
  each resident opens one for each resident there now, settings given by
  the template and the opener are frozen into the task, a witness's
  setting is refused from anyone else, and a step's settings are read by
  its holder and the witnesses alone.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.Sunna.Queue
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Queue.Service
  alias Oneiroi.Sunna.Rules
  alias Oneiroi.Test.ActivityPlugins

  setup do
    witness = Fixtures.account!()
    a = Fixtures.resident!(witness)
    b = Fixtures.resident!(witness)
    h = witness.id
    andrew = Actor.new(:witness, witness.id)
    Enum.each(~w(list mask), &ActivityPlugins.attest(h, &1))
    :ok = Queue.enable_plugin(h, "testkit", %{}, nil, andrew)
    :ok = Service.open_project(h, %{slug: "presence", name: "Presence"}, andrew)

    :ok =
      Service.define_template(
        h,
        "house-day",
        %{
          title: "Each resident's pass",
          layers: [
            [%{type: "draft", name: "Set the day", role: "witness"}],
            [
              %{
                type: "pass",
                plugin: "testkit.pass",
                name: "Pass",
                role: "each-resident",
                settings: %{"tone" => "warm"}
              }
            ]
          ]
        },
        andrew
      )

    %{
      witness: witness,
      h: h,
      andrew: andrew,
      a: Actor.new(:resident, a.id),
      b: Actor.new(:resident, b.id),
      a_a: "resident:#{a.id}",
      a_b: "resident:#{b.id}",
      a_andrew: "witness:#{witness.id}"
    }
  end

  defp open(ctx, slug, actor, settings \\ %{}) do
    Service.open_task(
      ctx.h,
      %{
        project: "presence",
        slug: slug,
        title: "The house's day",
        outcome: "each resident's pass",
        template: "house-day",
        settings: settings
      },
      actor
    )
  end

  defp passes(ctx, n),
    do: Enum.filter(List.flatten(Reads.task(ctx.h, n).layers), &(&1.type == "pass"))

  defp of(ctx, n, who), do: Enum.find(passes(ctx, n), &(&1.assignee == who))

  test "A85: a resident giving a resident's step the witness's words is refused; opened without them, the step has the default",
       ctx do
    assert {:error, %{kind: :sunna_queue_setting_refused, details: [named: named]}} =
             open(ctx, "b-day", ctx.b, %{"2.1/#{ctx.a_a}" => %{"words" => "How was it?"}})

    assert named =~ "words is the witness's to set"

    {:ok, n} = open(ctx, "b-day", ctx.b)
    assert of(ctx, n, ctx.a_a).settings == %{"tone" => "warm"}
    [words] = for s <- Rules.plugins_settings(of(ctx, n, ctx.a_a)), s.name == "words", do: s
    assert words.absent == "the default question"
  end

  test "A86: the witness's words for a resident's step are read by her and the witness; another resident sees only that they are set",
       ctx do
    {:ok, n} =
      open(ctx, "morning", ctx.andrew, %{
        "2.1/#{ctx.a_a}" => %{"words" => "How did the call go?"},
        "2.1" => %{"tone" => "brisk"}
      })

    step = of(ctx, n, ctx.a_a)
    assert step.settings == %{"tone" => "brisk", "words" => "How did the call go?"}
    assert of(ctx, n, ctx.a_b).settings == %{"tone" => "brisk"}

    assert Queue.settings_seen(step, ctx.a_a) == step.settings
    assert Queue.settings_seen(step, ctx.a_andrew) == step.settings
    assert Queue.settings_seen(step, ctx.a_b) == %{"tone" => "set", "words" => "set"}
  end

  test "A88: a resident who joins is in the next task's each-resident layer, and an open task is not changed",
       ctx do
    {:ok, morning} = open(ctx, "morning", ctx.andrew)
    assert length(passes(ctx, morning)) == 2

    c = Fixtures.resident!(ctx.witness)
    {:ok, evening} = open(ctx, "evening", ctx.andrew)

    assert length(passes(ctx, morning)) == 2

    assert Enum.map(passes(ctx, evening), & &1.assignee) |> Enum.sort() ==
             Enum.sort([ctx.a_a, ctx.a_b, "resident:#{c.id}"])

    # All in the one layer, as the template's step was.
    assert passes(ctx, evening) |> Enum.map(& &1.layer) |> Enum.uniq() |> length() == 1
  end

  test "an each-resident layer that would hold no step is left out, and its throwbacks follow",
       ctx do
    witness = Fixtures.account!()
    h = witness.id
    andrew = Actor.new(:witness, witness.id)
    Enum.each(~w(list mask), &ActivityPlugins.attest(h, &1))
    :ok = Queue.enable_plugin(h, "testkit", %{}, nil, andrew)
    :ok = Service.open_project(h, %{slug: "presence", name: "Presence"}, andrew)

    :ok =
      Service.define_template(
        h,
        "lonely",
        %{
          title: "Nobody home",
          layers: [
            [%{type: "draft", name: "Draft", role: "witness"}],
            [%{type: "pass", plugin: "testkit.pass", name: "Pass", role: "each-resident"}],
            [%{type: "review", name: "Look", role: "witness", throwback: "1.1"}]
          ]
        },
        andrew
      )

    {:ok, n} =
      Service.open_task(
        h,
        %{project: "presence", slug: "x", title: "X", outcome: "x", template: "lonely"},
        andrew
      )

    assert [[%{type: "draft", act_id: draft}], [%{type: "review", throwback: back}]] =
             Reads.task(h, n).layers

    assert back == draft
  end

  test "a template giving a witness's setting is refused from a resident", ctx do
    assert {:error, %{kind: :sunna_queue_setting_refused}} =
             Service.define_template(
               ctx.h,
               "hers",
               %{
                 title: "Hers",
                 layers: [
                   [
                     %{
                       type: "pass",
                       plugin: "testkit.pass",
                       name: "Pass",
                       role: "each-resident",
                       settings: %{"words" => "x"}
                     }
                   ]
                 ]
               },
               ctx.a
             )
  end
end

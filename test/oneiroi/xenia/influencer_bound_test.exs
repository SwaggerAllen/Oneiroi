defmodule Oneiroi.Xenia.InfluencerBoundTest do
  @moduledoc """
  An influencer task is bound to the resident its enable act names
  (xenia#26): the enable names her, and a template defined, a task
  opened (from a template or with its layers given), an assign or a
  layer edit that gives the pass to another resident is refused, naming
  her.
  """
  # Sync: the Substack fake is one for the whole node.
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Queue
  alias Oneiroi.Sunna.Rules
  alias Oneiroi.Xenia
  alias Oneiroi.Xenia.Substack.Fake

  setup do
    w = Fixtures.account!()
    a = Actor.new(:witness, w.id)
    :ok = Gaia.store_key(w.id, "sk-or-test", a)
    r = Fixtures.resident!(w)
    other = Fixtures.resident!(w)
    on_exit(&Fake.clear/0)

    Fake.put_profile(42, [
      %{key: "a", name: "A", host: "https://a.substack.com", publication_id: 1, author_id: 1}
    ])

    :ok = Xenia.set_presence(r.id, true, "allenstrut", a)
    {:ok, _} = Xenia.refresh_follows(r.id, a)
    :ok = Xenia.attest_presence(r.id, "subscription", "subscribed to the list", a)
    :ok = Xenia.attest_presence(r.id, "mask", "the mask is filled in", a)
    :ok = Queue.restream_ensure(w.id)

    :ok =
      Sunna.queue_open_project(
        w.id,
        %{slug: "outreach", name: "Outreach", owner: "witness:" <> w.id},
        a
      )

    {:ok, h: w.id, a: a, her: "resident:" <> r.id, other: "resident:" <> other.id}
  end

  defp enable!(c),
    do: :ok = Queue.enable_plugin(c.h, "influencer", %{"resident" => c.her}, nil, c.a)

  defp open(c, attrs),
    do:
      Oneiroi.Fixtures.queue_open_task(
        c.h,
        Map.merge(
          %{
            project: "outreach",
            slug: "day-#{System.unique_integer([:positive])}",
            title: "A day",
            outcome: "Presence for a day"
          },
          attrs
        ),
        c.a
      )

  defp pass(holder),
    do: %{
      name: "The day's pass",
      type: "influencer-pass",
      plugin: "influencer.pass",
      assignee: holder,
      artifact: "slot:day"
    }

  test "xenia#26: the enable names the resident its tasks are bound to, one of the household's",
       c do
    assert {:error, %{kind: :sunna_queue_plugin_asks} = e} =
             Queue.enable_plugin(c.h, "influencer", %{}, nil, c.a)

    assert e.details[:named] =~ "names the resident its tasks are bound to"

    assert {:error, %{kind: :sunna_queue_plugin_asks} = e} =
             Queue.enable_plugin(
               c.h,
               "influencer",
               %{"resident" => "resident:" <> Ecto.UUID.generate()},
               nil,
               c.a
             )

    assert e.details[:named] =~ "is not a resident of this household"
    enable!(c)
    assert Queue.plugins_bound(c.h) == %{"influencer" => c.her}
  end

  test "xenia#26: a template whose pass names another resident is refused, naming the bound one",
       c do
    enable!(c)

    assert {:error, %{kind: :sunna_queue_bound_refused} = e} =
             Sunna.queue_define_template(
               c.h,
               "influencer-day",
               %{from: "influencer-day", roles: %{"resident" => c.other}},
               c.a
             )

    assert e.details[:named] =~ Sunna.queue_said(c.h, "bound to #{c.her}")

    :ok =
      Sunna.queue_define_template(
        c.h,
        "influencer-day",
        %{from: "influencer-day", roles: %{"resident" => c.her}},
        c.a
      )

    :ok = Sunna.queue_define_template(c.h, "open-day", %{from: "influencer-day"}, c.a)
  end

  test "xenia#26: a task opened from a template or with its layers, its pass held by another resident, is refused",
       c do
    enable!(c)
    :ok = Sunna.queue_define_template(c.h, "influencer-day", %{from: "influencer-day"}, c.a)

    assert {:error, %{kind: :sunna_queue_bound_refused} = e} =
             open(c, %{template: "influencer-day", roles: %{"resident" => c.other}})

    assert e.details[:named] =~ Sunna.queue_said(c.h, "bound to #{c.her}")

    assert {:error, %{kind: :sunna_queue_bound_refused}} = open(c, %{layers: [[pass(c.other)]]})

    assert {:ok, _} = open(c, %{template: "influencer-day", roles: %{"resident" => c.her}})
    assert {:ok, _} = open(c, %{layers: [[pass(c.her)]]})
  end

  test "xenia#26: an assign or a layer edit giving the pass to another resident is refused", c do
    enable!(c)
    {:ok, n} = open(c, %{layers: [[pass("unknown")]]})
    act = "#{n}.1"

    assert {:error, %{kind: :sunna_queue_bound_refused} = e} =
             Sunna.queue_assign(c.h, n, act, c.other, "her turn", c.a)

    assert e.details[:named] =~ Sunna.queue_said(c.h, "bound to #{c.her}")

    assert {:error, %{kind: :sunna_queue_bound_refused}} =
             Queue.edit_layers(
               c.h,
               n,
               [[%{id: act, assignee: c.other}]],
               "her turn",
               c.a
             )

    assert :ok = Sunna.queue_assign(c.h, n, act, c.her, "hers", c.a)
  end

  test "xenia#26: a task reset onto its template, its pass resolving to another resident, is refused and changes nothing",
       c do
    enable!(c)

    # A template whose pass is the task owner's: opened by another
    # resident's task with its author named her, the reset resolves the
    # pass from the owner again, who is not the bound resident.
    :ok =
      Sunna.queue_define_template(
        c.h,
        "author-day",
        %{
          title: "A day",
          layers: [
            [Map.merge(pass(nil), %{role: "author", artifact: "day"}) |> Map.delete(:assignee)],
            [
              %{
                name: "His decisions",
                type: "review",
                plugin: "influencer.review",
                role: "witness",
                artifact: "day",
                destination: "substack",
                action: "send"
              }
            ],
            [
              %{
                name: "Send what he approved",
                type: "influencer-deliver",
                plugin: "influencer.deliver",
                role: "witness",
                artifact: "day",
                destination: "substack"
              }
            ]
          ]
        },
        c.a
      )

    {:ok, n} =
      open(c, %{template: "author-day", owner: c.other, roles: %{"author" => c.her}})

    before = Sunna.queue_task(c.h, n)
    assert pass_holder(before) == c.her

    assert {:error, %{kind: :sunna_queue_bound_refused} = e} =
             Sunna.queue_reset_template(c.h, n, nil, nil, c.a)

    assert e.details[:named] =~ Sunna.queue_said(c.h, "bound to #{c.her}")
    assert pass_holder(Sunna.queue_task(c.h, n)) == c.her
  end

  test "xenia#26: a review or delivery named for anyone but a witness is refused, saying the platform holds it",
       c do
    review = %{
      name: "His decisions",
      type: "review",
      plugin: "influencer.review",
      assignee: c.her,
      artifact: "day",
      destination: "substack",
      action: "send"
    }

    assert Rules.holder_fault([review]) =~
             "influencer.review is held by the platform from its task's opening, a template naming a witness for it"
  end

  defp pass_holder(page) do
    page.layers
    |> List.flatten()
    |> Enum.find_value(&(&1.type == "influencer-pass" && &1.assignee))
  end
end

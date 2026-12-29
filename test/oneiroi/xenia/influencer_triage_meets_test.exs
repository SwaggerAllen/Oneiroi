defmodule Oneiroi.Xenia.InfluencerTriageMeetsTest do
  @moduledoc """
  Where resident triage's bulk and restore acts meet the activity plugins
  (sunna/queue#18 to #20, #29, #34, #37, #42; xenia#26): a bulk drop is a
  drop of its own, refused before anything is settled; a restore of a task
  holding a plugin no longer enabled is refused, naming the unit, and one
  restored after it is enabled again keeps what the plugin recorded; a
  resident's own reset and the bulk one meet the gate rule and the
  binding check, one refusal never stopping the others.
  """
  # Sync: the Substack fake and the fake clock are one for the whole node.
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Nisaba.Provider.Fake, as: Model
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Queue
  alias Oneiroi.Sunna.Work.Loop
  alias Oneiroi.Sunna.Work.StepRuns
  alias Oneiroi.Xenia
  alias Oneiroi.Xenia.Presence
  alias Oneiroi.Xenia.Substack.Fake

  setup do
    Clock.Fake.put(~U[2026-12-10 06:00:00.000000Z])
    w = Fixtures.account!()
    a = Actor.new(:witness, w.id)
    :ok = Gaia.store_key(w.id, "sk-or-test", a)
    r = Fixtures.resident!(w)
    Fixtures.agreed!(r.id, w.id)
    {:ok, dir} = Oneiroi.SimaQian.repository_dir(r.id)
    on_exit(fn -> File.rm_rf!(dir) end)
    on_exit(&Fake.clear/0)
    Model.script(fn _request -> {:ok, "Done for now."} end, for: r.id)

    Fake.put_profile(42, [
      %{key: "a", name: "A", host: "https://a.substack.com", publication_id: 1, author_id: 1}
    ])

    :ok = Xenia.set_presence(r.id, true, "allenstrut", a)
    {:ok, _} = Xenia.refresh_follows(r.id, a)
    :ok = Xenia.attest_presence(r.id, "subscription", "subscribed to the list", a)
    :ok = Xenia.attest_presence(r.id, "mask", "the mask is filled in", a)

    Fake.put_items("a", [
      %{
        key: "p-#{System.unique_integer([:positive])}",
        kind: "post",
        account: "a",
        title: "T1",
        url: "https://a.substack.com/p/p1",
        at: DateTime.add(Clock.now(), -3600),
        likes: 1,
        comments: 0,
        restacks: 0,
        excerpt: "x"
      }
    ])

    :ok = Queue.restream_ensure(w.id)
    :ok = Queue.enable_plugin(w.id, "influencer", %{"resident" => "resident:" <> r.id}, nil, a)

    :ok =
      Sunna.queue_open_project(
        w.id,
        %{slug: "outreach", name: "Outreach", owner: "witness:" <> w.id},
        a
      )

    :ok = Sunna.queue_define_template(w.id, "influencer-day", %{from: "influencer-day"}, a)

    {:ok,
     id: r.id,
     h: w.id,
     a: a,
     her: Actor.new(:resident, r.id, "fake/model"),
     hers: "resident:" <> r.id}
  end

  defp day!(c, slug, actor \\ nil) do
    {:ok, n} =
      Fixtures.queue_open_task(
        c.h,
        %{
          project: "outreach",
          slug: slug,
          title: "A day",
          outcome: "Presence for a day",
          template: "influencer-day",
          roles: %{"resident" => c.hers}
        },
        actor || c.her
      )

    n
  end

  defp page(c, n), do: Sunna.queue_task(c.h, n)
  defp acts(c, n), do: List.flatten(page(c, n).layers)

  defp bulk(c, groups, actor \\ nil),
    do: Sunna.queue_action(c.h, "bulk", %{"groups" => groups}, actor || c.her)

  defp lines!(c, groups) do
    assert {:ok, %{lines: lines}} = bulk(c, groups)
    Enum.map(lines, &{&1.task, &1.result})
  end

  # What a task shows of itself that a refused act must leave alone.
  defp seen(c, n) do
    p = page(c, n)

    {p.task.status, p.task.template, Enum.map(acts(c, n), &{&1.act_id, &1.status, &1.plugin}),
     length(p.history)}
  end

  defp started!(c, n) do
    assert {:started, _} = Loop.check(c.id)

    r =
      StepRuns.latest(c.id, c.id, Enum.find(acts(c, n), &(&1.plugin =~ "influencer.pass")).act_id)

    :ok = StepRuns.perform(%{"step_run" => c.id, "run_id" => r.run_id, "turn" => 1})
  end

  describe "the bulk drop is a drop of its own (sunna/queue#37, #42)" do
    test "a started day is refused before anything is settled; an unstarted one is dropped", c do
      started = day!(c, "started")
      assert {:started, _} = Loop.check(c.id)
      assert %{task: %{status: "open"}} = page(c, started)
      before = seen(c, started)
      pass = Presence.pass_of_task(c.id, started)

      assert [{^started, "refused"}] = lines!(c, [%{"tasks" => [started], "drop" => "done"}])
      assert seen(c, started) == before
      assert pass == Presence.pass_of_task(c.id, started)

      fresh = day!(c, "fresh")
      assert [{^fresh, "done"}] = lines!(c, [%{"tasks" => [fresh], "drop" => "not needed"}])
      assert page(c, fresh).task.status == "dropped"
    end

    test "another resident's bulk drop of her day is refused and changes nothing", c do
      other = Fixtures.resident!(%{id: c.h})
      Fixtures.agreed!(other.id, c.h)
      them = Actor.new(:resident, other.id, "fake/model")
      n = day!(c, "hers")
      before = seen(c, n)

      assert {:ok, %{lines: [%{result: "refused"}]}} =
               bulk(c, [%{"tasks" => [n], "drop" => "x"}], them)

      assert seen(c, n) == before
    end
  end

  describe "restore of a task holding a plugin (sunna/queue#19, #34)" do
    test "refused while its plugin is disabled, naming the unit; kept whole once enabled again",
         c do
      n = day!(c, "dropped")

      :ok =
        Sunna.queue_change_gate(c.h, n, %{change: "drop", review: "#{n}.2", note: "trusted"}, c.a)

      kept = fn ->
        {page(c, n).task.timing, Enum.map(acts(c, n), &{&1.act_id, &1.plugin}),
         Enum.filter(page(c, n).history, &((&1.note || "") =~ "dropped gate"))}
      end

      before = kept.()
      :ok = Sunna.queue_drop(c.h, n, "not today", c.a)
      :ok = Sunna.queue_disable_plugin(c.h, "influencer", nil, c.a)

      assert {:error, e} = Sunna.queue_action(c.h, "restore", %{"task" => n}, c.a)
      assert (e.details[:named] || e.meaning) =~ "influencer"
      assert page(c, n).task.status == "dropped"
      assert %{offered: false, reason: reason} = Sunna.queue_restore_offer(c.h, n, c.a)
      assert reason =~ "influencer"

      :ok = Queue.enable_plugin(c.h, "influencer", %{"resident" => c.hers}, nil, c.a)
      assert {:ok, _} = Sunna.queue_action(c.h, "restore", %{"task" => n}, c.a)
      assert page(c, n).task.status == "open"
      assert kept.() == before
    end
  end

  describe "a resident's own reset and the bulk one (sunna/queue#18, #20, #29; xenia#26)" do
    setup c do
      plain = fn name ->
        :ok =
          Sunna.queue_define_template(
            c.h,
            name,
            %{title: name, layers: [[%{name: "Do it", type: "draft", assignee: c.hers}]]},
            c.a
          )
      end

      plain.("plain")
      plain.("plain2")
      :ok
    end

    test "onto a template whose reviews differ, both paths are refused naming the gate act; the plain task in the same bulk call is done",
         c do
      n = day!(c, "gated")

      {:ok, m} =
        Fixtures.queue_open_task(
          c.h,
          %{project: "outreach", slug: "plain-one", title: "P", outcome: "p", template: "plain"},
          c.her
        )

      before = seen(c, n)

      assert {:error, e} =
               Sunna.queue_action(c.h, "task_reset", %{"task" => n, "template" => "plain"}, c.her)

      assert (e.details[:named] || e.meaning) =~ "gate"
      assert seen(c, n) == before

      assert {:ok, %{lines: lines}} =
               bulk(c, [%{"tasks" => [n, m], "template" => "plain2"}])

      assert [{^n, "refused"}, {^m, "done"}] = Enum.map(lines, &{&1.task, &1.result})
      assert Enum.at(lines, 0).reason =~ "gate"
      assert seen(c, n) == before
    end

    test "a pass that would resolve to another resident is refused on both paths, the others done",
         c do
      other = Fixtures.resident!(%{id: c.h})
      Fixtures.agreed!(other.id, c.h)
      them = Actor.new(:resident, other.id, "fake/model")

      :ok =
        Sunna.queue_define_template(
          c.h,
          "author-day",
          %{
            title: "A day",
            layers: [
              [
                %{
                  name: "The day's pass",
                  type: "influencer-pass",
                  plugin: "influencer.pass",
                  role: "author",
                  artifact: "day"
                }
              ],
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

      :ok =
        Sunna.queue_define_template(
          c.h,
          "author-day2",
          %{
            title: "A day",
            layers: [
              [
                %{
                  name: "The day's pass",
                  type: "influencer-pass",
                  plugin: "influencer.pass",
                  role: "author",
                  artifact: "day"
                }
              ],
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
        Fixtures.queue_open_task(
          c.h,
          %{
            project: "outreach",
            slug: "author",
            title: "A",
            outcome: "a",
            template: "author-day",
            owner: "resident:" <> other.id,
            roles: %{"author" => c.hers}
          },
          c.a
        )

      {:ok, m} =
        Fixtures.queue_open_task(
          c.h,
          %{
            project: "outreach",
            slug: "plain-two",
            title: "P",
            outcome: "p",
            layers: [[%{name: "Do", type: "draft", assignee: "resident:" <> other.id}]]
          },
          them
        )

      before = seen(c, n)

      assert {:error, e} =
               Sunna.queue_action(
                 c.h,
                 "task_reset",
                 %{"task" => n, "template" => "author-day"},
                 them
               )

      assert (e.details[:named] || e.meaning) =~ "bound to #{c.hers}"
      assert seen(c, n) == before

      assert {:ok, %{lines: lines}} =
               bulk(
                 c,
                 [
                   %{"tasks" => [n], "template" => "author-day2"},
                   %{"tasks" => [m], "template" => "plain"}
                 ],
                 them
               )

      assert [{^n, "refused"}, {^m, "done"}] = Enum.map(lines, &{&1.task, &1.result})
      assert seen(c, n) == before
    end
  end
end

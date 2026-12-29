defmodule Oneiroi.Sunna.PluginsScheduleSettingsTest do
  @moduledoc """
  A schedule gives its template's steps their settings (sunna/queue#36,
  sunna/checkins#3, #4): each checked by the step's plugin as a
  schedule's, a witness's only from a witness, frozen in the claim's
  snapshot and handed to the task as it opens; a check-in's words and
  parts are its reply step's settings, by the same path. The schedule
  halves of sunna/queue#41's A58, A85 and A86.
  """
  # The schedule's clock is the fake clock, global to the node.
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Queue

  setup do
    Clock.Fake.put(~U[2026-12-10 06:00:00.000000Z])
    w = Fixtures.account!()
    a = Actor.new(:witness, w.id)
    :ok = Gaia.store_key(w.id, "sk-or-test", a)
    r = Fixtures.resident!(w)
    Fixtures.agreed!(r.id, w.id)
    Fake.reply("Good morning.", for: r.id)
    {:ok, _} = Sunna.set_checkin(r.id, "morning", "Morning", "07:00", a)
    {:ok, id: r.id, h: w.id, a: a}
  end

  defp at(c, instant) do
    Clock.Fake.put(instant)
    :ok = Sunna.tick(c.id)
  end

  defp house_at(c, instant) do
    Clock.Fake.put(instant)
    :ok = Oneiroi.Seshat.tick_house_checkins(c.h)
  end

  defp tasks(c, project \\ "check-ins"), do: Sunna.queue_tasks(c.h, project: project)
  defp page(c, n), do: Sunna.queue_task(c.h, n)
  defp steps(c, n), do: c |> page(n) |> Map.fetch!(:layers) |> List.flatten()

  defp resident(c) do
    r = Fixtures.resident!(%{id: c.h})
    Fixtures.agreed!(r.id, c.h)
    Fake.reply("Here", for: r.id)
    r.id
  end

  defp community(c) do
    assert :ok =
             Sunna.queue_define_template(
               c.h,
               "community-day",
               %{
                 title: "community-day",
                 layers: [[%{name: "Say hello", type: "checkin-reply", role: "resident"}]]
               },
               c.a
             )

    assert :ok =
             Sunna.queue_open_project(
               c.h,
               %{slug: "outreach", name: "outreach", owner: "witness:" <> c.h},
               c.a
             )
  end

  defp set(c, opts, actor \\ nil),
    do:
      Sunna.set_checkin(
        c.id,
        "community",
        "Community",
        "10:00",
        actor || c.a,
        [template: "community-day", project: "outreach"] ++ opts
      )

  test "A58 (schedule settings): the schedule's settings are frozen at the claim and handed to its task; a change after the claim applies from the next",
       c do
    community(c)
    assert {:ok, "community"} = set(c, settings: %{"1.1" => %{"words" => "Who did you meet?"}})
    [row] = for s <- Sunna.Schedules.checkins(c.id), s.key == "community", do: s
    assert row.settings == %{"1.1" => %{"words" => "Who did you meet?"}}

    at(c, ~U[2026-12-10 10:00:00.000000Z])
    [t] = tasks(c, "outreach")
    # Changed after the claim: today's task keeps what was claimed.
    assert {:ok, _} = set(c, settings: %{"1.1" => %{"words" => "What surprised you?"}})
    [step] = steps(c, t.number)
    assert step.settings["words"] == "Who did you meet?"
    # The schedule's key and label are the step's name and label.
    assert step.settings["name"] == "community" and step.settings["label"] == "Community"

    at(c, ~U[2026-12-11 10:00:00.000000Z])
    [tomorrow, _] = tasks(c, "outreach")
    assert [%{settings: %{"words" => "What surprised you?"}}] = steps(c, tomorrow.number)
  end

  test "queue#36: a setting its step's plugin does not declare, out of its bound, or at a step the template lacks is refused on the schedule, naming it",
       c do
    community(c)

    assert {:error, %{kind: :sunna_queue_setting_refused} = e} =
             set(c, settings: %{"1.1" => %{"tone" => "warm"}})

    assert inspect(e) =~ "has no setting tone"

    assert {:error, %{kind: :sunna_queue_setting_refused} = e} =
             set(c, settings: %{"1.1" => %{"words" => String.duplicate("a", 4_001)}})

    assert inspect(e) =~ "words is"

    assert {:error, %{kind: :sunna_queue_setting_refused} = e} =
             set(c, settings: %{"3.1" => %{"words" => "Hello"}})

    assert inspect(e) =~ "community-day has no step 3.1"
    assert [] = for(s <- Sunna.Schedules.checkins(c.id), s.key == "community", do: s)
  end

  test "A85 (through the schedule): a schedule giving the witness's words from anyone else is refused, naming the setting; the witness's saves",
       c do
    community(c)

    assert {:error, %{kind: :sunna_queue_setting_refused} = e} =
             set(c, [settings: %{"1.1" => %{"words" => "Hello"}}], Actor.new(:resident, c.id))

    assert inspect(e) =~ "words is the witness's to set"

    assert {:error, %{kind: :sunna_queue_setting_refused}} =
             set(c, [settings: %{"1.1" => %{"parts" => ["dates"]}}], Actor.new(:job, "schedule"))

    # The schedule's own settings a schedule may give, anyone setting it.
    assert {:ok, _} =
             set(c, [settings: %{"1.1" => %{"label" => "Hi"}}], Actor.new(:resident, c.id))

    assert {:ok, _} = set(c, settings: %{"1.1" => %{"words" => "Hello"}})
  end

  test "A86 (through the schedule): the witness's words for A on the house's schedule are A's and his to read; B sees only that they are set",
       c do
    {:ok, _} = Oneiroi.Seshat.household_propose_contract(c.a, "We share this house.", "first")
    b = resident(c)
    {:ok, _} = Oneiroi.Seshat.set_house_checkin(c.a, "evening", "Evening", "19:00")
    a_a = "resident:" <> c.id

    assert :ok =
             Sunna.set_house_schedule(c.h, "evening", "Evening", "19:00", c.a,
               settings: %{"2.1/#{a_a}" => %{"words" => "How did the call go?"}}
             )

    house_at(c, ~U[2026-12-10 19:00:00.000000Z])
    [t] = tasks(c)
    mine = Enum.find(steps(c, t.number), &(&1.assignee == a_a))
    theirs = Enum.find(steps(c, t.number), &(&1.assignee == "resident:" <> b))
    assert mine.settings["words"] == "How did the call go?"
    refute Map.has_key?(theirs.settings || %{}, "words")
    assert Queue.settings_seen(mine, a_a)["words"] == "How did the call go?"
    assert Queue.settings_seen(mine, "witness:" <> c.h)["words"] == "How did the call go?"
    assert Queue.settings_seen(mine, "resident:" <> b)["words"] == "set"
    # The thread step has the schedule's name and label.
    assert %{settings: %{"name" => "evening", "label" => "Evening"}} =
             Enum.find(steps(c, t.number), &(&1.assignee == "platform"))

    [row] = for s <- Gaia.house_checkins(c.h).checkins, s.key == "evening", do: s
    assert row.settings == %{"2.1/#{a_a}" => %{"words" => "How did the call go?"}}
  end

  test "checkins#4: a check-in's words and parts are its reply step's settings, frozen by the one path",
       c do
    {:ok, _} =
      Sunna.set_checkin(c.id, "morning", "Morning", "07:00", c.a,
        prompt: "What's on today?",
        parts: ["dates"]
      )

    at(c, ~U[2026-12-10 07:00:00.000000Z])
    [t] = tasks(c)

    assert [%{settings: settings}] = steps(c, t.number)

    assert settings == %{
             "name" => "morning",
             "label" => "Morning",
             "words" => "What's on today?",
             "parts" => ["dates"]
           }

    # The schedule's own settings win over its fields.
    {:ok, _} =
      Sunna.set_checkin(c.id, "morning", "Morning", "07:00", c.a,
        settings: %{"1.1" => %{"words" => "Anything new?"}}
      )

    at(c, ~U[2026-12-11 07:00:00.000000Z])
    [tomorrow, _] = tasks(c)

    assert [%{settings: %{"words" => "Anything new?", "name" => "morning"}}] =
             steps(c, tomorrow.number)
  end

  test "queue#36: settings given for one template are not carried to another", c do
    community(c)
    assert {:ok, _} = set(c, settings: %{"1.1" => %{"words" => "Hello"}})

    {:ok, _} =
      Sunna.set_checkin(c.id, "community", "Community", "10:00", c.a,
        template: "resident-checkin"
      )

    [row] = for s <- Sunna.Schedules.checkins(c.id), s.key == "community", do: s
    assert row.settings == %{}
  end
end

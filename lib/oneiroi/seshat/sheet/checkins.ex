defmodule Oneiroi.Seshat.Sheet.Checkins do
  @moduledoc """
  The house check-ins' minute (seshat#75; gaia#41, sunna#65): over every
  household, each check-in due on the household's own clock opens its
  day's thread in the shared workspace, is recorded fired for the day,
  and wakes every resident open to the house at once, each with the
  words the witness set for her on her Rhythm page. Quiet hours do not
  hold it: they keep what reaches the witness, and this is the house's
  own activity (the witness, 2026-11-16).

  Due is the minute of its time or within 15 minutes after, on a
  day it has not fired: a check-in set after its time today waits for
  tomorrow, as a resident's own does.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Gaia
  alias Oneiroi.Seshat.Household
  alias Oneiroi.Seshat.Turns.HouseWorking
  alias Oneiroi.Sunna

  @actor Actor.new(:job, "house_checkins")

  @doc "Every household's minute."
  def tick_all do
    for id <- Gaia.household_ids(), do: tick(id)
    :ok
  end

  @doc "One household's minute: each due check-in fired, once a day."
  def tick(household_id) do
    %{zone: zone, checkins: checkins} = Gaia.house_checkins(household_id)
    local = DateTime.shift_zone!(Clock.now(), zone)
    Sunna.house_checkin_tick(household_id, local, checkins)
  end

  def step(%{id: h, household: h}, s),
    do: Household.open_checkin(h, s["key"], s["label"], s["day"])

  def step(r, s) do
    thread = "threads/checkin-#{s["day"]}-#{s["key"]}"
    prefs = Enum.find(s["recipients"], %{}, &(&1["id"] == r.id))
    note = note(r.id, s, prefs, thread)

    note =
      if r.number > 1,
        do: "Retry of #{s["key"]} #{s["day"]} #{s["time"]} #{s["zone"]}.\n" <> note,
        else: note

    HouseWorking.during(r.household, r.id, thread, fn ->
      Sunna.wake_for_house(r.id, note, @actor, nil,
        wake_refs: %{thread: thread, checkin_run: r.run_id},
        # Her part as the house wrote it, never the frame (kumbukumbu#249).
        recall: if(prefs["prompt"] in [nil, ""], do: :none, else: prefs["prompt"])
      )
    end)
  end

  @doc false
  def note(resident_id, s, prefs, thread) do
    yours = prefs["prompt"] || "Say where your part of the work stands, in a few lines."

    frame =
      "House check-in: #{s["label"]}, #{s["day"]}. The whole house checks in at once, in the shared workspace's thread #{thread}. " <>
        "Your part: #{yours} Answer there with household (action: \"reply\"), once, in your own words; " <>
        "your answer to a house check-in waits on no turn. " <> Household.post_line()

    # Her parts, set for her on her Rhythm (sunna#68), read for her now.
    parts = Sunna.checkin_part_texts(resident_id, prefs["parts"])
    Enum.join([frame | parts], "\n\n")
  end

  # ---- as members read and keep them ----

  @doc "The caller's household's clock and check-ins, each with the day and thread it last opened."
  def list(%Actor{} = actor) do
    with {:ok, id} <- Household.member_household(actor) do
      %{zone: zone, checkins: checkins} = Gaia.house_checkins(id)
      {:ok, %{zone: zone, checkins: Enum.map(checkins, &shape/1)}}
    end
  end

  @doc "The witness sets the workspace's clock."
  def set_clock(%Actor{} = actor, zone) do
    with {:ok, id} <- Household.member_household(actor),
         :ok <- Gaia.set_household_clock(id, to_string(zone || ""), actor),
         do: list(actor)
  end

  @doc "The witness sets a house check-in."
  def set(%Actor{} = actor, key, label, time) do
    with {:ok, id} <- Household.member_household(actor),
         :ok <- Gaia.set_house_checkin(id, key, label, time, actor),
         do: list(actor)
  end

  @doc "The witness removes a house check-in, with a note."
  def remove(%Actor{} = actor, key, note) do
    with {:ok, id} <- Household.member_household(actor),
         :ok <- Gaia.remove_house_checkin(id, key, note, actor),
         do: list(actor)
  end

  defp shape(c),
    do: %{
      key: c.key,
      label: c.label,
      time: c.time,
      last_day: c.last_day,
      last_thread: c.last_thread,
      last_fired_at: c.last_fired_at
    }
end

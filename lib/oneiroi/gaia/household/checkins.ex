defmodule Oneiroi.Gaia.Household.Checkins do
  @moduledoc """
  House check-ins (gaia#41), a part of the household aggregate
  (`Oneiroi.Gaia.Household`, gaia#63): the workspace's clock and its
  check-ins by key, the witness's to keep, and each `{key, day}` fired,
  the platform's to record once.

  Writes `zone`, `checkins` and `fired`.
  """

  alias Oneiroi.Gaia.Commands
  alias Oneiroi.Gaia.Error
  alias Oneiroi.Gaia.Events
  alias Oneiroi.Gaia.Household.Members

  @checkin_key ~r/\A[a-z][a-z0-9-]{0,39}\z/
  @checkin_time ~r/\A([01]\d|2[0-3]):[0-5]\d\z/

  @doc "The commands this part decides."
  @spec handles() :: [module()]
  def handles,
    do: [
      Commands.SetHouseholdClock,
      Commands.SetHouseCheckin,
      Commands.RemoveHouseCheckin,
      Commands.ScheduleHouseCheckin,
      Commands.RecordHouseCheckinFired
    ]

  @doc "The events this part folds."
  @spec folds() :: [module()]
  def folds,
    do: [
      Events.HouseholdClockSet,
      Events.HouseCheckinSet,
      Events.HouseCheckinRemoved,
      Events.HouseCheckinsCutOver,
      Events.HouseCheckinScheduled,
      Events.HouseCheckinFired
    ]

  # ---- execute ----

  def execute(%{} = h, %{actor: actor} = c)
      when is_struct(c, Commands.SetHouseholdClock) or is_struct(c, Commands.SetHouseCheckin) or
             is_struct(c, Commands.RemoveHouseCheckin) do
    case Members.member(h, actor) do
      {"witness", _} -> house_checkin(h, c)
      _other -> {:error, Error.new(:gaia_not_a_member, :gaia_household_checkin_not_witness)}
    end
  end

  def execute(h, %Commands.ScheduleHouseCheckin{} = c) do
    cond do
      c.actor.kind != :job ->
        {:error, Error.new(:gaia_checkin_invalid, :gaia_checkin_schedule_actor)}

      c.outcome == "cutover" and is_nil(h.checkin_cutover) ->
        %Events.HouseCheckinsCutOver{actor: c.actor, id: c.id, at: c.at}

      c.outcome == "cutover" or MapSet.member?(h.fired, {c.key, c.day}) ->
        []

      not current?(h.checkins[c.key], Jason.decode!(c.snapshot)) ->
        []

      true ->
        struct!(Events.HouseCheckinScheduled, Map.from_struct(c))
    end
  end

  def execute(%{} = h, %Commands.RecordHouseCheckinFired{} = c) do
    cond do
      not match?(%{kind: k} when k in [:platform, :job], c.actor) ->
        {:error, Error.new(:gaia_checkin_invalid, :gaia_household_checkin_fired_party)}

      MapSet.member?(h.fired, {c.key, c.day}) ->
        []

      true ->
        %Events.HouseCheckinFired{
          actor: c.actor,
          at: c.at,
          id: c.id,
          key: c.key,
          day: c.day,
          thread: c.thread
        }
    end
  end

  # ---- apply ----

  def apply(h, %Events.HouseCheckinsCutOver{} = e), do: %{h | checkin_cutover: e.at}

  def apply(h, %Events.HouseCheckinScheduled{} = e) do
    claims =
      if e.outcome == "claimed", do: Map.put(h.checkin_claims, e.key, e), else: h.checkin_claims

    %{h | checkin_claims: claims, fired: MapSet.put(h.fired, {e.key, e.day})}
  end

  def apply(%{} = h, %Events.HouseholdClockSet{} = e), do: %{h | zone: e.zone}

  def apply(%{} = h, %Events.HouseCheckinSet{} = e),
    do: %{h | checkins: Map.put(h.checkins, e.key, %{label: e.label, time: e.time})}

  def apply(%{} = h, %Events.HouseCheckinRemoved{} = e),
    do: %{h | checkins: Map.delete(h.checkins, e.key)}

  def apply(%{} = h, %Events.HouseCheckinFired{} = e),
    do: %{h | fired: MapSet.put(h.fired, {e.key, e.day})}

  # ---- helpers ----

  defp current?(%{label: label, time: time}, %{"label" => label, "time" => time}), do: true
  defp current?(_, _), do: false

  defp house_checkin(%{zone: zone}, %Commands.SetHouseholdClock{zone: zone}), do: []

  defp house_checkin(_h, %Commands.SetHouseholdClock{} = c),
    do: %Events.HouseholdClockSet{actor: c.actor, at: c.at, id: c.id, zone: c.zone}

  defp house_checkin(h, %Commands.SetHouseCheckin{} = c) do
    cond do
      not (is_binary(c.key) and Regex.match?(@checkin_key, c.key)) or
        not (is_binary(c.time) and Regex.match?(@checkin_time, c.time)) or
          not (is_binary(c.label) and String.trim(c.label) != "") ->
        {:error, Error.new(:gaia_checkin_invalid, :gaia_household_checkin_invalid)}

      Map.get(h.checkins, c.key) == %{label: String.trim(c.label), time: c.time} ->
        []

      true ->
        %Events.HouseCheckinSet{
          actor: c.actor,
          at: c.at,
          id: c.id,
          key: c.key,
          label: String.trim(c.label),
          time: c.time
        }
    end
  end

  defp house_checkin(h, %Commands.RemoveHouseCheckin{} = c) do
    if Map.has_key?(h.checkins, c.key),
      do: %Events.HouseCheckinRemoved{
        actor: c.actor,
        at: c.at,
        id: c.id,
        key: c.key,
        note: c.note
      },
      else: {:error, Error.new(:gaia_checkin_invalid, :gaia_household_checkin_none)}
  end
end

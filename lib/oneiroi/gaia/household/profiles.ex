defmodule Oneiroi.Gaia.Household.Profiles do
  @moduledoc """
  Each member's wake profile (gaia#37, #74), a part of the household
  aggregate (`Oneiroi.Gaia.Household`, gaia#63): `on_turn`, the default,
  or `self`; a witness's is `self`, and a stored `every_beat` reads as
  `on_turn`.

  The beats retired (gaia#69): their events stay in every house's
  history as they were recorded and fold into nothing here; the sheet
  that replaced them is its own stream (`Oneiroi.Gaia.Sheet`).

  Writes `profiles`; reads the members and the contract's settings.
  """

  alias Oneiroi.Gaia.Commands
  alias Oneiroi.Gaia.Error
  alias Oneiroi.Gaia.Events
  alias Oneiroi.Gaia.Household.Members
  alias Oneiroi.Gaia.HouseSettings, as: Settings

  @doc "The commands this part decides."
  @spec handles() :: [module()]
  def handles, do: [Commands.SetHouseholdWakeProfile]

  @doc "The events this part folds: the profile, and the retired beats' as history."
  @spec folds() :: [module()]
  def folds,
    do: [
      Events.HouseholdWakeProfileSet,
      Events.HouseholdBeatRegistered,
      Events.HouseholdTurnFired,
      Events.HouseholdTurnEnded,
      Events.HouseholdBeatClosed
    ]

  # ---- execute ----

  def execute(%{} = h, %Commands.SetHouseholdWakeProfile{} = c) do
    member = Members.member(h, c.actor)

    cond do
      is_nil(member) ->
        {:error, Error.new(:gaia_not_a_member, :gaia_household_profile_not_member)}

      c.profile not in Settings.profiles() ->
        {:error, Error.new(:gaia_house_settings_invalid, :gaia_household_profile_unknown)}

      # A human is never woken (gaia#37): self is a witness's only profile.
      match?({"witness", _}, member) and c.profile != "self" ->
        {:error, Error.new(:gaia_house_settings_invalid, :gaia_household_profile_witness)}

      profile(h, member) == c.profile and Map.has_key?(h.profiles, member) ->
        []

      true ->
        {kind, id} = member

        %Events.HouseholdWakeProfileSet{
          actor: c.actor,
          at: c.at,
          id: c.id,
          member_kind: kind,
          member_id: id,
          profile: c.profile,
          note: c.note
        }
    end
  end

  # ---- apply ----

  def apply(%{} = h, %Events.HouseholdWakeProfileSet{} = e),
    do: %{h | profiles: Map.put(h.profiles, {e.member_kind, e.member_id}, e.profile)}

  # The retired beats' events (gaia#69): history, folded into nothing.
  def apply(%{} = h, %Events.HouseholdBeatRegistered{}), do: h
  def apply(%{} = h, %Events.HouseholdTurnFired{}), do: h
  def apply(%{} = h, %Events.HouseholdTurnEnded{}), do: h
  def apply(%{} = h, %Events.HouseholdBeatClosed{}), do: h

  # A member's wake profile: her own, or the household's default for a
  # resident (gaia#37), self for a witness; every_beat read as on_turn.
  defp profile(h, {kind, _id} = member) do
    case Map.fetch(h.profiles, member) do
      {:ok, p} -> Settings.profile(p)
      :error when kind == "witness" -> "self"
      :error -> Settings.shape(Members.settings(h)).resident_profile
    end
  end
end

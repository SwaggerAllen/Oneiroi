defmodule Oneiroi.Gaia.Household.Attention do
  @moduledoc """
  What each member hears of the house, a part of the household aggregate
  (`Oneiroi.Gaia.Household`, gaia#63): mentions muted or heard (gaia#46),
  a witness's pushes for the house (gaia#57), and a resident's watch of
  one thread until an instant (gaia#32). Each is recorded on the stream
  and folded by the projection alone; the aggregate keeps no state for
  them.
  """

  alias Oneiroi.Gaia.Commands
  alias Oneiroi.Gaia.Error
  alias Oneiroi.Gaia.Events
  alias Oneiroi.Gaia.Household.Members

  # The watch's term, stated by the resident every time (gaia#32): a day
  # is the model, a week the most, so it always ends.
  @watch_hours_max 168

  @push_kinds ~w(round_end rounds_stopped wakes_failing)

  @doc "The commands this part decides."
  @spec handles() :: [module()]
  def handles,
    do: [
      Commands.SetHouseholdMentions,
      Commands.SetHouseholdPush,
      Commands.WatchHouseholdThread
    ]

  @doc "The events this part folds."
  @spec folds() :: [module()]
  def folds,
    do: [
      Events.HouseholdThreadWatched,
      Events.HouseholdMentionsSet,
      Events.HouseholdPushSet
    ]

  # ---- mentions (gaia#46): each member mutes or hears their own ----

  def execute(%{} = h, %Commands.SetHouseholdMentions{} = c) do
    case Members.member(h, c.actor) do
      nil ->
        {:error, Error.new(:gaia_not_a_member, :gaia_household_mentions_not_member)}

      {kind, id} ->
        if is_boolean(c.muted) and (is_nil(c.thread) or (is_binary(c.thread) and c.thread != "")),
          do: %Events.HouseholdMentionsSet{
            actor: c.actor,
            at: c.at,
            id: c.id,
            member_kind: kind,
            member_id: id,
            thread: c.thread,
            muted: c.muted
          },
          else: {:error, Error.new(:gaia_mentions_invalid, :gaia_household_mentions_shape)}
    end
  end

  # ---- a witness's pushes for the house (gaia#57) ----

  def execute(%{} = h, %Commands.SetHouseholdPush{} = c) do
    case Members.member(h, c.actor) do
      {"witness", id} ->
        if c.kind in @push_kinds and is_boolean(c.on),
          do: %Events.HouseholdPushSet{
            actor: c.actor,
            at: c.at,
            id: c.id,
            member_id: id,
            kind: c.kind,
            on: c.on
          },
          else: {:error, Error.new(:gaia_push_invalid, :gaia_household_push_shape)}

      _not_a_witness ->
        {:error, Error.new(:gaia_not_a_member, :gaia_household_push_not_witness)}
    end
  end

  # ---- the watch (gaia#32) ----

  def execute(%{} = h, %Commands.WatchHouseholdThread{} = c) do
    cond do
      not match?({"resident", _}, Members.member(h, c.actor)) ->
        {:error, Error.new(:gaia_not_a_member, :gaia_household_watch_not_resident)}

      not (is_binary(c.thread) and c.thread != "") ->
        {:error, Error.new(:gaia_watch_invalid, :gaia_household_watch_thread)}

      not (is_integer(c.hours) and c.hours >= 1 and c.hours <= @watch_hours_max) ->
        {:error, Error.new(:gaia_watch_invalid, :gaia_household_watch_hours)}

      true ->
        %Events.HouseholdThreadWatched{
          actor: c.actor,
          at: c.at,
          id: c.id,
          resident_id: c.actor.id,
          thread: c.thread,
          until: DateTime.add(c.at, c.hours * 3600, :second)
        }
    end
  end

  # ---- apply ----

  def apply(%{} = h, %Events.HouseholdThreadWatched{}), do: h
  def apply(%{} = h, %Events.HouseholdMentionsSet{}), do: h
  def apply(%{} = h, %Events.HouseholdPushSet{}), do: h
end

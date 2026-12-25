defmodule Oneiroi.Seshat.Journal.Scenes.Ranges do
  @moduledoc """
  A scene row's range and summary as memory derives a scene's facts
  from them (seshat#195, kumbukumbu#240): by owner for a refold, and in
  bounded pages, in day and number order, for a seed. Memory owns the
  labels and cannot read scenes; the library hands it what it holds.
  """
  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Audience.SceneFacts
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Store.Scene

  @doc "The ranges of the scenes named by owner; an owner with no row is left out."
  @spec for_owners(String.t(), [String.t()]) :: [SceneFacts.Range.t()]
  def for_owners(_resident, []), do: []

  def for_owners(resident, owners) do
    {days, numbers} =
      owners
      |> Enum.flat_map(fn owner ->
        with [day, number] <- String.split(owner, "/", parts: 2),
             {n, ""} <- Integer.parse(number),
             do: [{day, n}],
             else: (_ -> [])
      end)
      |> Enum.unzip()

    Scope.resident(resident, fn ->
      Repo.all(
        from(s in Scene,
          join:
            o in fragment(
              "SELECT * FROM unnest(?::text[], ?::int[]) AS o(day, number)",
              ^days,
              ^numbers
            ),
          on: s.day == o.day and s.number == o.number,
          where: s.resident_id == ^resident
        )
      )
    end)
    |> Enum.map(&Kumbukumbu.scene_facts_range(resident, &1))
  end

  @doc "The next page of ranges after `cursor` (`[day, number]`, or nil for the first)."
  @spec page(String.t(), [term()] | nil, pos_integer()) :: {[SceneFacts.Range.t()], term()}
  def page(resident, cursor, limit) do
    query = from(s in Scene, where: s.resident_id == ^resident, order_by: [s.day, s.number])

    query =
      case cursor do
        [day, number] ->
          from(s in query,
            where: s.day > ^day or (s.day == ^day and s.number > ^number)
          )

        nil ->
          query
      end

    rows = Scope.resident(resident, fn -> Repo.all(from(s in query, limit: ^limit)) end)
    ranges = Enum.map(rows, &Kumbukumbu.scene_facts_range(resident, &1))

    case List.last(rows) do
      %Scene{day: day, number: number} when length(rows) == limit -> {ranges, [day, number]}
      _last -> {ranges, :done}
    end
  end
end

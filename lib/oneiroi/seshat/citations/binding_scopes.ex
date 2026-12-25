defmodule Oneiroi.Seshat.Citations.BindingScopes do
  @moduledoc """
  The scopes a resident's occurrences name, for binding them (seshat
  #145, #147): read by the index, the identity rebuild and records as
  citers alike, apart from each so none depends on another.
  """

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Seshat.Citations.HouseholdPort

  defp household, do: HouseholdPort.impl()

  @doc """
  The scopes a resident's occurrences name, to their repositories: her
  own slug, each house and succession workspace she may read whose name
  a row names, and each housemate a row names (seshat#145's binding, at
  the index and here; a housemate's bound only as far as her published
  commits show, `housemates/2` and `Binding.published_only/2`).
  """
  @spec scopes(String.t(), [map()]) :: map()
  def scopes(resident_id, rows) do
    own =
      case AgathosDaimon.fetch(resident_id) do
        {:ok, %{slug: slug}} -> %{slug => {:resident, resident_id}}
        _none -> %{}
      end

    houses =
      if Enum.any?(rows, &String.contains?(&1.slug || "", "/")),
        do: Map.new(household().citing_scopes(Actor.new(:resident, resident_id))),
        else: %{}

    mates = Map.new(housemates(resident_id, rows), fn {slug, id} -> {slug, {:resident, id}} end)
    own |> Map.merge(houses) |> Map.merge(mates)
  end

  @doc "The housemates a resident's rows name, each slug as written to her id (seshat#147)."
  @spec housemates(String.t(), [map()]) :: %{String.t() => String.t()}
  def housemates(resident_id, rows) do
    me = Actor.new(:resident, resident_id)

    rows
    |> Enum.map(&(&1[:slug] || ""))
    |> Enum.reject(&(&1 == "" or String.contains?(&1, "/")))
    |> Enum.uniq()
    |> Enum.flat_map(fn slug ->
      case household().housemate(me, slug) do
        {:ok, %{id: id}} -> [{slug, id}]
        :none -> []
      end
    end)
    |> Map.new()
  end
end

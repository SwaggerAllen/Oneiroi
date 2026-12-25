defmodule Oneiroi.Brain.Turn.Presentations do
  @moduledoc "The distinct lists offered on a turn, in order of first use (brain#216)."

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  def record(turn, _role, [], _round), do: Map.put(turn, :offered, nil)

  # The list a request carries is named on the turn as `offered`, its
  # digest, for the calls that request answers with (kumbukumbu#257).
  def record(turn, role, tools, round) do
    seen = Map.get(turn.surface, :presentations, [])

    # The working rounds usually share the very same immutable list.
    case Enum.find(seen, &(&1.definitions == tools)) do
      %{digest: digest} ->
        Map.put(turn, :offered, digest)

      nil ->
        json = tools |> ordered() |> Jason.encode_to_iodata!()
        digest = :crypto.hash(:sha256, json) |> Base.encode16(case: :lower)
        entry = %{"role" => role, "digest" => digest, "first_round" => round}
        snapshot = %{digest: digest, definitions: tools, first_seen_at: Clock.now(), entry: entry}

        %{turn | surface: Map.put(turn.surface, :presentations, seen ++ [snapshot])}
        |> Map.put(:offered, digest)
    end
  end

  def store(%{surface: %{presentations: snapshots}}) do
    rows = Enum.map(snapshots, &Map.delete(&1, :entry))

    Scope.platform(fn ->
      Repo.insert_all("brain_surface_snapshot", rows, on_conflict: :nothing)
    end)

    Enum.map(snapshots, & &1.entry)
  end

  def store(_turn), do: []

  @doc "A snapshot's tool list as the text its digest is of: the ordered JSON (kumbukumbu#257 keeps it beside the calls it was given with)."
  @spec json(map()) :: String.t()
  def json(%{definitions: tools}), do: tools |> ordered() |> Jason.encode!()

  defp ordered(map) when is_map(map) do
    map
    |> Enum.map(fn {key, value} -> {to_string(key), ordered(value)} end)
    |> Enum.sort_by(&elem(&1, 0))
    |> Jason.OrderedObject.new()
  end

  defp ordered(list) when is_list(list), do: Enum.map(list, &ordered/1)
  defp ordered(value), do: value
end

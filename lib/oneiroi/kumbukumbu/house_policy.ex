defmodule Oneiroi.Kumbukumbu.HousePolicy do
  @moduledoc "House labels retain the policy owner across the turn ledger and queued delivery."
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Gaia

  def policies(id, inputs, audience) do
    houses =
      for %{labels: labels} <- inputs,
          is_list(labels),
          %{person: "house/" <> house} <- labels,
          uniq: true,
          do: house

    Enum.flat_map(houses, fn house ->
      with {:ok, ^house} <- Ecto.UUID.cast(house),
           %{id: ^house} <- Gaia.resident_household(id),
           false <- AgathosDaimon.held?(id) do
        Enum.map(domains(Gaia.house_domains(house)), &policy(house, &1, audience, id))
      else
        _ -> []
      end
    end)
  end

  def domains(%{"domains" => ds}) do
    common = %{
      "slug" => "common-room",
      "description" => "Members only",
      "default" => "allow",
      "allow" => [],
      "deny" => []
    }

    Enum.uniq_by(ds ++ [common], & &1["slug"])
  end

  defp policy(house, d, audience, id) do
    internal =
      (audience.kind == "dyad" and audience.id == id) or
        (audience.kind == "conversation" and audience.visibility == "private") or
        (audience.kind == "household" and audience.id == house)

    %{
      domain: %{person: "house/" <> house, domain: d["slug"]},
      default: if(internal, do: d["default"], else: "deny"),
      allow: grants(d["allow"]),
      deny: grants(d["deny"])
    }
  end

  defp grants(gs), do: Enum.map(gs, &%{kind: &1["kind"], id: &1["id"]})
end

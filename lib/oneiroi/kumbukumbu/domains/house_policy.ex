defmodule Oneiroi.Kumbukumbu.Domains.HousePolicy do
  @moduledoc """
  A house as the owner of its domains (gaia#86, kumbukumbu/domains#13):
  its catalogue in force read as the dyad's policies are, each domain its
  default, allows and denies for every audience alike. The house's own
  household is no exception and needs none: a house's labels written back
  into it are not leaving it. Its roster is resolved for a household
  audience, and nothing is read while the resident's agreement is held.
  """
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Gaia

  @common "common-room"

  def resolve(id, inputs, audience) do
    houses =
      for %{labels: labels} <- inputs,
          is_list(labels),
          %{person: "house/" <> house} <- labels,
          uniq: true,
          do: house

    sources = for %{source_house: house} <- inputs, uniq: true, do: house

    # The generic audience has no household roster (kumbukumbu#124).
    # Resolve it only for a house decision, using the membership read itself.
    with [_ | _] = relevant <- houses ++ sources,
         %{id: house, members: members} <- Gaia.resident_household(id),
         true <- house in relevant,
         false <- AgathosDaimon.held?(id) do
      {house, policies(house, Gaia.house_domains(house)), participants(audience, house, members)}
    else
      _ -> {nil, [], audience}
    end
  end

  defp participants(%{kind: "household", id: house, participants: []} = audience, house, members),
    do: %{audience | participants: Enum.map(members, &"#{&1.kind}:#{&1.id}")}

  defp participants(audience, _, _), do: audience

  @doc """
  The catalogue's domains, its common room among them: a catalogue that
  writes no common room has the stated one, which a label may name.
  """
  def domains(%{"domains" => ds}) do
    common = %{
      "slug" => @common,
      "description" => "Members only",
      "default" => "allow",
      "allow" => [],
      "deny" => []
    }

    Enum.uniq_by(ds ++ [common], & &1["slug"])
  end

  # Each domain the catalogue writes, as written. An unwritten common
  # room is no policy: the one decision's stated common-room default
  # decides it, as it does hers.
  defp policies(house, %{"domains" => ds}) do
    for d <- ds,
        do: %{
          domain: %{person: "house/" <> house, domain: d["slug"]},
          default: d["default"],
          allow: grants(d["allow"]),
          deny: grants(d["deny"])
        }
  end

  defp grants(gs), do: Enum.map(gs, &%{kind: &1["kind"], id: &1["id"]})
end

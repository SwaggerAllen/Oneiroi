defmodule Oneiroi.Kumbukumbu.Audience.HousePolicy do
  @moduledoc "House labels retain the policy owner across the turn ledger and queued delivery."
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Config
  alias Oneiroi.Gaia

  def resolve(id, inputs, audience) do
    houses =
      for %{labels: labels} <- inputs,
          is_list(labels),
          %{person: "house/" <> house} <- labels,
          uniq: true,
          do: house

    sources = for %{source_house: house} <- inputs, uniq: true, do: house

    # The generic audience has no household roster (#124). Resolve it
    # only for a house decision (#234), using the membership read itself.
    with [_ | _] = relevant <- houses ++ sources,
         %{id: house, members: members} <- Gaia.resident_household(id),
         true <- house in relevant,
         false <- AgathosDaimon.held?(id) do
      policies = Enum.map(domains(Gaia.house_domains(house)), &policy(house, &1, audience, id))
      {house, policies, participants(audience, house, members)}
    else
      _ -> {nil, [], audience}
    end
  end

  defp participants(%{kind: "household", id: house, participants: []} = audience, house, members),
    do: %{audience | participants: Enum.map(members, &"#{&1.kind}:#{&1.id}")}

  defp participants(audience, _, _), do: audience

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

  # The house's own audiences and the platform's one embedding processor
  # take each domain's declared default; every outside audience needs an
  # explicit grant (gaia#85).
  defp policy(house, d, audience, id) do
    internal =
      (audience.kind == "dyad" and audience.id == id) or
        (audience.kind == "conversation" and audience.visibility == "private") or
        (audience.kind == "household" and audience.id == house) or
        embedding_processor?(audience)

    %{
      domain: %{person: "house/" <> house, domain: d["slug"]},
      default: if(internal, do: d["default"], else: "deny"),
      allow: grants(d["allow"]),
      deny: grants(d["deny"])
    }
  end

  defp embedding_processor?(%{kind: "processor", id: model}),
    do: model == Config.fetch!(:kumbukumbu, :embedding_model)

  defp embedding_processor?(_), do: false

  defp grants(gs), do: Enum.map(gs, &%{kind: &1["kind"], id: &1["id"]})
end

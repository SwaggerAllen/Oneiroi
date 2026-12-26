defmodule Oneiroi.Gaia.HouseDomains do
  @moduledoc """
  A ballot replaces the catalogue as one contract term. Its JSON travels
  through the existing immutable bundle, version and contract render.
  """

  @empty %{"domains" => [], "authority" => %{}}
  def decode(text) when is_binary(text) do
    with {:ok, %{"domains" => ds, "reason" => reason} = term} <- Jason.decode(text),
         true <- is_binary(reason) and String.trim(reason) != "",
         true <- is_list(ds) and Enum.all?(ds, &valid?/1),
         true <- Enum.uniq_by(ds, & &1["slug"]) == ds,
         true <- authority?(Map.get(term, "authority", %{})) do
      Map.merge(@empty, term)
    else
      _ -> nil
    end
  end

  def decode(_), do: nil

  def catalogue(nil), do: @empty

  def catalogue(version),
    do: (decode(version.settings["house_domains"]) || @empty) |> Map.update!("domains", &read/1)

  # Who a write reaches (gaia#86, kumbukumbu/domains#13): a grant a
  # catalogue already in force gives the dyad or a conversation names no
  # audience, and is read as nothing.
  @no_audience ~w(dyad conversation)

  @doc """
  Whether a catalogue may be proposed: well formed, and every grant an
  audience (gaia#86); the dyad and a conversation are none.
  """
  def proposable?(text) do
    case decode(text) do
      %{"domains" => ds} ->
        not Enum.any?(
          ds,
          &Enum.any?(&1["allow"] ++ &1["deny"], fn g -> g["kind"] in @no_audience end)
        )

      nil ->
        false
    end
  end

  defp read(ds) do
    for d <- ds do
      %{d | "allow" => audiences(d["allow"]), "deny" => audiences(d["deny"])}
    end
  end

  defp audiences(grants), do: Enum.reject(grants, &(&1["kind"] in @no_audience))

  defp authority?(a) when is_map(a) do
    Enum.all?(a, fn {key, roles} ->
      key in ~w(classify correct resolve bulk) and is_list(roles) and
        Enum.all?(roles, &(&1 in ~w(member owner author) or match?({:ok, _}, Ecto.UUID.cast(&1))))
    end)
  end

  defp authority?(_), do: false

  defp valid?(
         %{
           "slug" => slug,
           "description" => desc,
           "default" => default,
           "allow" => allow,
           "deny" => deny
         } = d
       ) do
    map_size(d) == 5 and is_binary(slug) and Regex.match?(~r/\A[a-z][a-z0-9-]{0,63}\z/, slug) and
      is_binary(desc) and String.trim(desc) != "" and default in ["allow", "deny"] and
      is_list(allow) and is_list(deny) and Enum.all?(allow ++ deny, &grant?/1)
  end

  defp valid?(_), do: false

  defp grant?(%{"kind" => kind, "id" => id}),
    do:
      kind in ~w(dyad conversation person household workspace correspondent publication processor researcher) and
        is_binary(id) and id != ""

  defp grant?(_), do: false
end

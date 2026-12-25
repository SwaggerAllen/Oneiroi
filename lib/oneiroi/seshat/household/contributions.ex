defmodule Oneiroi.Seshat.Household.Contributions do
  @moduledoc """
  An author may classify with a contribution. Keep the house lock until
  the act names the new revision. No supplied domains means no act.
  Only house labels cross into the house record. The turn reference
  points back to the actual input ledger in the contributor's custody.
  """
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu.Audience.HousePolicy
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Household.HouseIndexWorker
  alias Oneiroi.Seshat.Household.Units
  alias Oneiroi.Seshat.Workspace.Core
  alias Oneiroi.Seshat.Workspace.Files

  def write(actor, %{"domains" => domains} = attrs, opts, fun) when is_list(domains) do
    if Keyword.get(opts, :space, :house) == :house do
      contribute(actor, attrs, opts, fun, domains)
    else
      fun.()
    end
  end

  def write(_, _, _, fun), do: fun.()

  defp contribute(actor, attrs, opts, fun, domains) do
    with {:ok, w} <- Core.participate(actor),
         :ok <- declared(w, domains),
         {:ok, _} <- Core.provision_for_write(w) do
      Files.locked(w, fn _ -> classify(fun.(), actor, attrs, opts) end)
    end
  end

  defp declared(w, domains) do
    names = Enum.map(HousePolicy.domains(Gaia.house_domains(w.id)), & &1["slug"])

    if domains != [] and domains -- names == [] do
      :ok
    else
      {:error,
       %{
         Error.new(:seshat_household_invalid, :seshat_contribution_domain)
         | remedy: "Choose domains declared in the current household contract."
       }}
    end
  end

  defp classify({:ok, answer}, actor, attrs, opts) do
    with {:ok, w, rows} <- Units.load(actor),
         row when not is_nil(row) <- Enum.find(rows, &(&1.unit == unit(answer))),
         domains = Enum.uniq(attrs["domains"] ++ inherited(w.id, opts)),
         reason = attrs["reason"] || "Author classified the contribution",
         {:ok, act} <-
           actor
           |> Units.classify(row.citation, domains, "classify", reason, opts[:turn_ref])
           |> HouseIndexWorker.after_classify(actor) do
      {:ok, Map.put(answer, :classification, act)}
    else
      _ -> {:ok, Map.put(answer, :classification, :unclassified)}
    end
  end

  defp classify(other, _, _, _), do: other

  defp inherited(house, opts) do
    for %{"person" => "house/" <> id, "domain" => domain} <- Keyword.get(opts, :inputs, []),
        id == house,
        do: domain
  end

  defp unit(%{thread: thread, number: n}), do: unit(%{path: thread}) <> "/#{n}"
  defp unit(%{path: path, reply: n}) when is_integer(n), do: unit(%{path: path}) <> "/#{n}"
  defp unit(%{path: "threads/" <> id}), do: "thread/" <> id
  defp unit(%{path: path}), do: "doc/" <> path
end

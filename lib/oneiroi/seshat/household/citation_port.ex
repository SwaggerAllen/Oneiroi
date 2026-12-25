defmodule Oneiroi.Seshat.Household.CitationPort do
  @moduledoc "The household's side of citations' port (`Oneiroi.Seshat.Citations.HouseholdPort`, plan 3.7)."
  @behaviour Oneiroi.Seshat.Citations.HouseholdPort

  alias Oneiroi.Seshat.Household
  alias Oneiroi.Seshat.Household.Threads
  alias Oneiroi.Seshat.Household.Units

  @impl true
  defdelegate citing_scopes(actor), to: Household

  @impl true
  defdelegate housemate(actor, slug), to: Household

  @impl true
  defdelegate readable?(actor, repo, path), to: Household

  @impl true
  defdelegate read_cited(actor, cite, opts), to: Household

  @impl true
  defdelegate cited_space(actor, space), to: Household

  @impl true
  def unit_metadata(resident_id, targets), do: Units.metadata(resident_id, targets)

  @impl true
  def thread(actor, resident_id, name), do: Threads.read(actor, resident_id, name)
end

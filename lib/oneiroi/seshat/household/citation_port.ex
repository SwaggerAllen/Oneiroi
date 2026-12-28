defmodule Oneiroi.Seshat.Household.CitationPort do
  @moduledoc "The household's side of citations' port (`Oneiroi.Seshat.Citations.HouseholdPort`, plan 3.7)."

  alias Oneiroi.Seshat.Household.Service
  @behaviour Oneiroi.Seshat.Citations.HouseholdPort

  alias Oneiroi.Seshat.Household.Threads
  alias Oneiroi.Seshat.Household.Units

  @impl true
  defdelegate citing_scopes(actor), to: Service

  @impl true
  defdelegate housemate(actor, slug), to: Service

  @impl true
  defdelegate readable?(actor, repo, path), to: Service

  @impl true
  defdelegate read_cited(actor, cite, opts), to: Service

  @impl true
  defdelegate cited_space(actor, space), to: Service

  @impl true
  def unit_metadata(resident_id, targets), do: Units.metadata(resident_id, targets)

  @impl true
  def unit_metadata_named(resident_id, targets), do: Units.metadata_named(resident_id, targets)

  @impl true
  def unit_texts(resident_id, targets), do: Units.texts(resident_id, targets)

  @impl true
  def thread(actor, resident_id, name), do: Threads.read(actor, resident_id, name)
end

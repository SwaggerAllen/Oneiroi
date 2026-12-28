defmodule Oneiroi.Seshat.Citations.HouseholdPort do
  @moduledoc """
  What citations read of the household: the scopes a reader cites, her housemates, and the reads of what she cites there. A port rather than a call:
  the household calls citations at its writes and reads, so a call back from
  citations would be the cycle Boundary and `mix xref graph --format
  cycles` reject (plan 3.7). The implementation is
  `Oneiroi.Seshat.Household.CitationPort`, which the Household facade declares in the
  system's `ports` registry (`Citations.Ports`, apsu#93).
  """

  alias Oneiroi.Seshat.Citations.Ports

  @doc "The citing scopes a member reads besides her own (`Household.citing_scopes/1`)."
  @callback citing_scopes(actor :: Oneiroi.Actor.t()) :: [{String.t(), term()}]

  @doc "A housemate by slug (`Household.housemate/2`)."
  @callback housemate(actor :: Oneiroi.Actor.t(), slug :: String.t()) :: term()

  @doc "Whether a house path is readable for her (`Household.readable?/3`)."
  @callback readable?(actor :: Oneiroi.Actor.t(), repo :: term(), path :: term()) :: boolean()

  @doc "A cited house thread or document, read for her (`Household.read_cited/3`)."
  @callback read_cited(actor :: Oneiroi.Actor.t(), cite :: map(), opts :: keyword()) :: term()

  @doc "The house or succession space a citation names, for her (`Household.cited_space/2`)."
  @callback cited_space(actor :: Oneiroi.Actor.t(), space :: term()) :: term()

  @doc "The house units' metadata by target (`Household.Units.metadata/2`)."
  @callback unit_metadata(resident_id :: String.t(), targets :: [String.t()]) :: map()

  @doc """
  The current units of her house `targets` name, read by name
  (`Household.Units.texts/2`): `names` maps each target naming one to
  its current citation, `texts` each such citation to its words. Both
  empty once she can no longer read the house.
  """
  @callback unit_texts(resident_id :: String.t(), targets :: [String.t()]) :: %{
              names: %{String.t() => String.t()},
              texts: %{String.t() => String.t()}
            }

  @doc "`unit_metadata/2` read from the named units' rows alone (`Household.Units.metadata_named/2`)."
  @callback unit_metadata_named(resident_id :: String.t(), targets :: [String.t()]) :: map()

  @doc "A house thread, read for her (`Household.Threads.read/3`)."
  @callback thread(actor :: Oneiroi.Actor.t(), resident_id :: String.t(), name :: String.t()) ::
              term()

  @doc "The household's implementation."
  @spec impl() :: module()
  def impl, do: Ports.impl(__MODULE__)
end

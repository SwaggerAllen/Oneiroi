defmodule Oneiroi.Seshat.FindingSources do
  @moduledoc """
  Names Seshat's check for a disclosure finding's source that is a
  housemate's published draft (kumbukumbu#255): open to a reader only
  while that reader may read it now, as the house's own read decides.
  Kumbukumbu cannot call Seshat, so Seshat hands it the check at its
  start; with none, such a source is closed to both.
  """

  alias Oneiroi.Seshat.Household.Housemates

  @doc false
  def child_spec(_opts),
    do: %{id: __MODULE__, start: {__MODULE__, :start_link, []}, restart: :temporary}

  @doc "Registers the check, and starts nothing."
  def start_link do
    :ok = Oneiroi.Kumbukumbu.register_finding_check(:published, &readable?/2)
    :ignore
  end

  @doc "Whether `actor` may read the published draft `cite` now."
  @spec readable?(Oneiroi.Actor.t(), String.t()) :: boolean()
  def readable?(actor, cite) when is_binary(cite),
    do: match?({:ok, _}, Housemates.read_published(actor, cite))

  def readable?(_actor, _cite), do: false
end

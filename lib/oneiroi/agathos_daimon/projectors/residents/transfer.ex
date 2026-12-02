defmodule Oneiroi.AgathosDaimon.Projectors.Residents.Transfer do
  @moduledoc """
  Custody on the registry row (spec §6.12), a part of the residents
  projection (`Oneiroi.AgathosDaimon.Projectors.Residents`,
  agathos-daimon#66): the custodian and its account, a transfer proposed
  and answered, and the export wall.
  """

  alias Ecto.Multi
  alias Oneiroi.AgathosDaimon.Custody
  alias Oneiroi.AgathosDaimon.Events
  alias Oneiroi.AgathosDaimon.Projectors.Residents.Rows

  @doc "The event's rows, added to the projection's multi."
  @spec fold(Multi.t(), struct(), map()) :: Multi.t()
  def fold(multi, event, metadata)

  def fold(multi, %Events.CustodyTransferred{} = e, _metadata) do
    case Custody.from_wire(e.to) do
      {:account, id} ->
        Rows.set(multi, e.id,
          custody: e.to,
          account_id: id,
          custody_proposed_to: nil,
          custody_proposed_at: nil
        )

      :community ->
        Rows.set(multi, e.id,
          custody: e.to,
          account_id: nil,
          state: "community",
          custody_proposed_to: nil,
          custody_proposed_at: nil
        )
    end
  end

  def fold(multi, %Events.CustodyTransferProposed{} = e, _metadata),
    do: Rows.set(multi, e.id, custody_proposed_to: e.to_account_id, custody_proposed_at: e.at)

  def fold(multi, %Events.CustodyTransferDeclined{} = e, _metadata),
    do: Rows.set(multi, e.id, custody_proposed_to: nil, custody_proposed_at: nil)

  def fold(multi, %Events.CustodyTransferWithdrawn{} = e, _metadata),
    do: Rows.set(multi, e.id, custody_proposed_to: nil, custody_proposed_at: nil)

  def fold(multi, %Events.ExportWallSet{} = e, _metadata),
    do: Rows.set(multi, e.id, export_wall: e.wall)
end

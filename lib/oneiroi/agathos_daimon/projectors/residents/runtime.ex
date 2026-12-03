defmodule Oneiroi.AgathosDaimon.Projectors.Residents.Runtime do
  @moduledoc """
  What she runs on, a part of the residents projection
  (`Oneiroi.AgathosDaimon.Projectors.Residents`, agathos-daimon#66): the
  chat model's pin and its telling, her timezone, and her adapters'
  rows (spec §8).
  """

  import Ecto.Query, only: [from: 2]

  alias Ecto.Multi
  alias Oneiroi.AgathosDaimon.Events
  alias Oneiroi.AgathosDaimon.Projectors.Residents.Rows
  alias Oneiroi.AgathosDaimon.Store.Adapter
  alias Oneiroi.AgathosDaimon.Store.Resident

  @doc "The event's rows, added to the projection's multi."
  @spec fold(Multi.t(), struct(), map()) :: Multi.t()
  def fold(multi, event, metadata)

  # Told already when there is nobody to tell: before first contact the
  # pin changes freely (spec §6.4).
  def fold(multi, %Events.ModelPinChanged{} = e, _metadata) do
    query =
      from(r in Resident,
        where: r.id == ^e.id,
        update: [
          set: [
            chat_model: ^e.model,
            model_pinned_at: ^e.at,
            model_told: is_nil(r.first_contact_at)
          ]
        ]
      )

    Multi.update_all(multi, {:pin, e.id}, query, [])
  end

  def fold(multi, %Events.ModelChangeTold{} = e, _metadata),
    do: Rows.set(multi, e.id, model_told: true)

  def fold(multi, %Events.TimezoneSet{} = e, _metadata),
    do: Rows.set(multi, e.id, timezone: e.timezone)

  def fold(multi, %Events.RuntimeSet{} = e, _metadata),
    do:
      Rows.set(multi, e.id,
        runtime: e.runtime,
        runtime_backend: e.backend,
        runtime_offline: e.offline
      )

  def fold(multi, %Events.AdapterRegistered{} = e, _metadata) do
    Multi.insert(
      multi,
      {:adapter, e.adapter},
      %Adapter{
        resident_id: e.id,
        adapter: e.adapter,
        role: e.role,
        token_hash: e.token_hash,
        registered_at: e.at
      },
      on_conflict: [
        set: [role: e.role, token_hash: e.token_hash, registered_at: e.at, revoked_at: nil]
      ],
      conflict_target: [:resident_id, :adapter]
    )
  end

  def fold(multi, %Events.AdapterRevoked{} = e, _metadata) do
    Multi.update_all(
      multi,
      {:adapter, e.adapter},
      from(a in Adapter, where: a.resident_id == ^e.id and a.adapter == ^e.adapter),
      set: [revoked_at: e.at]
    )
  end
end

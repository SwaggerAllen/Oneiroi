defmodule Oneiroi.AgathosDaimon.Projectors.Residents.Letters do
  @moduledoc """
  The self-conversation's rows (spec §12, P41) and the state store's
  (agathos-daimon#32), a part of the residents projection
  (`Oneiroi.AgathosDaimon.Projectors.Residents`, agathos-daimon#66): each
  letter, its delivery, the receipts of its reads and of the export
  (sima-qian#3), and her present's lines.
  """

  import Ecto.Query, only: [from: 2]

  alias Ecto.Multi
  alias Oneiroi.AgathosDaimon.Events
  alias Oneiroi.AgathosDaimon.Projectors.Residents.Rows
  alias Oneiroi.AgathosDaimon.Store.SelfLetter
  alias Oneiroi.AgathosDaimon.Store.SelfLetterReceipt
  alias Oneiroi.AgathosDaimon.Store.StateLine

  @doc "The event's rows, added to the projection's multi."
  @spec fold(Multi.t(), struct(), map()) :: Multi.t()
  def fold(multi, event, metadata)

  # ---- the state store (agathos-daimon#32) ----

  def fold(multi, %Events.StateLineSet{} = e, _metadata) do
    Multi.insert(
      multi,
      {:state_line, e.key},
      %StateLine{
        resident_id: e.id,
        key: e.key,
        text: e.text,
        model: e.model,
        verified_at: e.at
      },
      on_conflict: {:replace, [:text, :model, :verified_at]},
      conflict_target: [:resident_id, :key]
    )
  end

  def fold(multi, %Events.StateLineCleared{} = e, _metadata) do
    Multi.delete_all(
      multi,
      {:state_line_cleared, e.key},
      from(l in StateLine, where: l.resident_id == ^e.id and l.key == ^e.key)
    )
  end

  # ---- the self-conversation (spec §12, P41) ----

  def fold(multi, %Events.SelfLetterWritten{} = e, _metadata) do
    Multi.insert(
      multi,
      {:self_letter, e.number},
      %SelfLetter{
        resident_id: e.id,
        number: e.number,
        text: e.text,
        model: e.model,
        session_key: Map.get(e, :session_key),
        turn_ref: Map.get(e, :turn_ref),
        labels: Map.get(e, :labels),
        written_at: e.at
      },
      on_conflict: :nothing,
      conflict_target: [:resident_id, :number]
    )
  end

  def fold(multi, %Events.SelfLettersDelivered{} = e, _metadata) do
    Multi.update_all(
      multi,
      {:self_letters_delivered, e.at},
      from(l in SelfLetter,
        where: l.resident_id == ^e.id and l.number in ^e.numbers and is_nil(l.delivered_at)
      ),
      set: [delivered_at: e.at, delivered_to: e.model]
    )
  end

  def fold(multi, %Events.SelfLettersRead{} = e, _metadata) do
    Multi.insert(
      multi,
      {:self_letter_receipt, e.at},
      %SelfLetterReceipt{
        resident_id: e.id,
        at: e.at,
        by_kind: Rows.actor_kind(e.actor),
        by_id: Rows.actor_id(e.actor),
        numbers: e.numbers || []
      },
      on_conflict: :nothing,
      conflict_target: [:resident_id, :at, :by_kind]
    )
  end

  # The export's receipt (sima-qian#3): a receipt row of its own kind,
  # and the letters marked carried so the next export names only new ones.
  def fold(multi, %Events.SelfLettersExported{} = e, _metadata) do
    multi
    |> Multi.insert(
      {:self_letter_export_receipt, e.at},
      %SelfLetterReceipt{
        resident_id: e.id,
        at: e.at,
        by_kind: "export",
        by_id: "repository",
        numbers: e.numbers || []
      },
      on_conflict: :nothing,
      conflict_target: [:resident_id, :at, :by_kind]
    )
    |> Multi.update_all(
      {:self_letters_exported, e.at},
      from(l in SelfLetter,
        where: l.resident_id == ^e.id and l.number in ^e.numbers and is_nil(l.exported_at)
      ),
      set: [exported_at: e.at]
    )
  end
end

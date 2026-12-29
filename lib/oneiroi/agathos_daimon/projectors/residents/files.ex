defmodule Oneiroi.AgathosDaimon.Projectors.Residents.Files do
  @moduledoc """
  The identity files' rows (spec §6.2), a part of the residents
  projection (`Oneiroi.AgathosDaimon.Projectors.Residents`,
  agathos-daimon#66): each file written or applied, retired and restored
  (agathos-daimon#50), the witness's proposals and their answers, first
  contact and the formation window it opens, and a gift's read of a
  draft (agathos-daimon#40).
  """

  import Ecto.Query, only: [from: 2]

  alias Ecto.Multi
  alias Oneiroi.AgathosDaimon.Events
  alias Oneiroi.AgathosDaimon.Projectors.Residents.Rows
  alias Oneiroi.AgathosDaimon.Store.GiftRead
  alias Oneiroi.AgathosDaimon.Store.IdentityFile
  alias Oneiroi.AgathosDaimon.Store.SoulEdit

  @doc "The event's rows, added to the projection's multi."
  @spec fold(Multi.t(), struct(), map()) :: Multi.t()
  def fold(multi, event, metadata)

  def fold(multi, %Events.IdentityFileRetired{} = e, _metadata) do
    Multi.update_all(
      multi,
      :retired,
      from(f in IdentityFile, where: f.resident_id == ^e.id and f.name == ^e.file),
      set: [retired_at: e.at]
    )
  end

  def fold(multi, %Events.IdentityFileRestored{} = e, _metadata) do
    Multi.update_all(
      multi,
      :restored,
      from(f in IdentityFile, where: f.resident_id == ^e.id and f.name == ^e.file),
      set: [retired_at: nil]
    )
  end

  def fold(multi, %Events.SeedFileWritten{} = e, _metadata),
    do: put_file(multi, e, e.origin, e.model, e.prompt)

  def fold(multi, %Events.FirstContact{} = e, _metadata) do
    days = Oneiroi.Config.fetch!(:agathos_daimon, :formation_days)
    Rows.set(multi, e.id, first_contact_at: e.at, formation_until: DateTime.add(e.at, days, :day))
  end

  def fold(multi, %Events.SoulEditProposed{} = e, _metadata) do
    Multi.insert(
      multi,
      :soul_edit,
      %SoulEdit{
        resident_id: e.id,
        ref: e.ref,
        file: e.file,
        content: e.content,
        note: e.note,
        proposed_by_kind: Rows.actor_field(e.actor, :kind),
        proposed_by_id: Rows.actor_field(e.actor, :id),
        proposed_at: e.at
      },
      on_conflict: :nothing,
      conflict_target: [:resident_id, :ref]
    )
  end

  def fold(multi, %Events.SoulEditAccepted{} = e, _metadata),
    do: decide_edit(multi, e, "accepted")

  def fold(multi, %Events.SoulEditDeclined{} = e, _metadata),
    do: decide_edit(multi, e, "declined")

  def fold(multi, %Events.SoulEditWithdrawn{} = e, _metadata),
    do: decide_edit(multi, e, "withdrawn")

  def fold(multi, %Events.SoulEditClosed{} = e, _metadata),
    do: decide_edit(multi, e, "closed")

  # GOALS.md's content becomes its rendering for her and him, and the row
  # names the migration it was cut over to (agathos-daimon#78).
  def fold(multi, %Events.GoalsCutOver{} = e, _metadata) do
    Multi.insert(
      multi,
      :goals_cut_over,
      %IdentityFile{
        resident_id: e.id,
        name: "GOALS.md",
        content: e.content,
        origin: "authored",
        rendered_from: e.migration,
        written_by_kind: "platform",
        written_at: e.at
      },
      on_conflict: [
        set: [
          content: e.content,
          rendered_from: e.migration,
          written_by_kind: "platform",
          written_by_id: nil,
          written_at: e.at
        ],
        inc: [version: 1]
      ],
      conflict_target: [:resident_id, :name]
    )
  end

  def fold(multi, %Events.GoalsRendered{} = e, _metadata) do
    Multi.update_all(
      multi,
      :goals_rendered,
      from(f in IdentityFile, where: f.resident_id == ^e.id and f.name == "GOALS.md"),
      set: [content: e.content, written_by_kind: "platform", written_by_id: nil, written_at: e.at],
      inc: [version: 1]
    )
  end

  # An applied edit keeps the seed's origin: the row says where the file
  # first came from and who wrote it last; the log says everything.
  def fold(multi, %Events.SoulEditApplied{} = e, _metadata),
    do: put_file(multi, e, "authored", nil, nil)

  # ---- the gifts' reads (agathos-daimon#40) ----

  def fold(multi, %Events.GiftReadGiven{} = e, _metadata) do
    Multi.insert(
      multi,
      {:gift_read, e.ref},
      %GiftRead{
        resident_id: e.id,
        ref: e.ref,
        gift: e.gift,
        file: e.file,
        draft_sha: e.draft_sha,
        notes: Enum.map(e.notes, &stringed/1),
        model: e.model,
        by_kind: Rows.actor_kind(e.actor),
        by_id: Rows.actor_id(e.actor),
        at: e.at
      },
      on_conflict: :nothing,
      conflict_target: [:resident_id, :ref]
    )
  end

  defp put_file(multi, e, origin, model, prompt) do
    Multi.insert(
      multi,
      {:file, e.file},
      %IdentityFile{
        resident_id: e.id,
        name: e.file,
        content: e.content,
        origin: origin,
        model: model,
        prompt: prompt,
        written_by_kind: Rows.actor_field(e.actor, :kind),
        written_by_id: Rows.actor_field(e.actor, :id),
        written_at: e.at
      },
      on_conflict: [
        set: [
          content: e.content,
          written_by_kind: Rows.actor_field(e.actor, :kind),
          written_by_id: Rows.actor_field(e.actor, :id),
          written_at: e.at
        ],
        inc: [version: 1]
      ],
      conflict_target: [:resident_id, :name]
    )
  end

  defp decide_edit(multi, e, state) do
    Multi.update_all(
      multi,
      {:soul_edit, e.ref},
      from(s in SoulEdit, where: s.resident_id == ^e.id and s.ref == ^e.ref),
      set: [state: state, decided_note: e.note, decided_at: e.at]
    )
  end

  # A note as the log returns it (string keys) or as dispatched (atoms):
  # stored with string keys either way.
  defp stringed(note) when is_map(note) do
    %{
      "kind" => to_string(Map.get(note, :kind) || Map.get(note, "kind")),
      "text" => Map.get(note, :text) || Map.get(note, "text"),
      "quote" => Map.get(note, :quote, Map.get(note, "quote"))
    }
  end
end

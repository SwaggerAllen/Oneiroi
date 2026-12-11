defmodule Oneiroi.Gaia.Projectors.Feedback do
  @moduledoc "Folds the platform reports (gaia#20), memory reports among them (gaia#67), into a row a report, with its triage candidate (gaia#66)."
  use Oneiroi.Projection, name: "gaia_feedback"

  import Ecto.Query, only: [from: 2]

  alias Ecto.Multi
  alias Oneiroi.Gaia.Events
  alias Oneiroi.Gaia.Store.Feedback

  fold(%Events.FeedbackFiled{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :feedback,
      %Feedback{
        id: "#{e.id}:#{e.number}",
        stream_key: e.id,
        number: e.number,
        kind: e.kind,
        surface: e.surface,
        body: e.body,
        trace_id: e.trace_id,
        author_kind: e.author_kind,
        author_id: e.author_id,
        account_id: e.account_id,
        resident_id: e.resident_id,
        status: "new",
        filed_at: e.at
      },
      on_conflict: :nothing,
      conflict_target: [:id]
    )
  end)

  # A memory report (gaia#67, #68): its kind is the stream's third, its
  # words the account alone (or none), its description in columns of
  # its own.
  fold(%Events.MemoryReportFiled{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :feedback,
      %Feedback{
        id: "#{e.id}:#{e.number}",
        stream_key: e.id,
        number: e.number,
        kind: "memory_report",
        surface: nil,
        body: e.body,
        trace_id: nil,
        author_kind: e.author_kind,
        author_id: e.author_id,
        account_id: e.account_id,
        resident_id: e.resident_id,
        status: "new",
        filed_at: e.at,
        memory_key: e.key,
        memory_kind: e.memory_kind,
        memory_reason: e.reason,
        memory_other: e.other,
        memory_record_kind: e.record_kind,
        memory_day: e.day,
        memory_restricted: e.restricted == true
      },
      on_conflict: :nothing,
      conflict_target: [:id]
    )
  end)

  fold(%Events.FeedbackMoved{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      :moved,
      from(f in Feedback, where: f.id == ^"#{e.id}:#{e.number}"),
      set: [status: e.status, note: e.note, moved_at: e.at, moved_by: by(e.actor)]
    )
  end)

  fold(%Events.FeedbackConverted{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      :converted,
      from(f in Feedback, where: f.id == ^"#{e.id}:#{e.number}"),
      set: [
        candidate_disposition: e.disposition,
        candidate_duplicate_of: e.duplicate_of,
        candidate_delivered_by: e.delivered_by,
        candidate_task: e.task,
        candidate_note: e.note,
        candidate_by: by(e.actor),
        candidate_at: e.at
      ]
    )
  end)

  defp by(%{kind: kind, id: id}) when is_binary(id), do: "#{kind}:#{id}"
  defp by(%{kind: kind}), do: Atom.to_string(kind)
  defp by(_other), do: nil
end

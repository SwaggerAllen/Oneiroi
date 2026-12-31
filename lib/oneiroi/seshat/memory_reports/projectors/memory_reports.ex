defmodule Oneiroi.Seshat.MemoryReports.Projectors.MemoryReports do
  @moduledoc """
  Folds the memory door's stream (seshat#134 to #141): filings, his
  proposals and her answers, and the durable notices and their reads.

  Eventual, from the log's current end (conventions §16, apsu#39): new to
  a long-lived log, it holds no dispatch and replays nothing, and no
  filing was made before it. The door's commands wait on it by name
  (`Oneiroi.Seshat.MemoryReports.MemoryReportsRouter`).
  """
  use Oneiroi.Projection,
    name: "seshat_memory_reports",
    consistency: :eventual,
    start_from: :current

  import Ecto.Query, only: [from: 2]

  alias Ecto.Multi
  alias Oneiroi.Seshat.Annotations
  alias Oneiroi.Seshat.Events

  alias Oneiroi.Seshat.Store.MemoryFiling

  alias Oneiroi.Seshat.Store.MemoryNotice

  alias Oneiroi.Seshat.Store.MemoryProposal

  fold(%Events.MemoryFiled{} = e, _metadata, fn multi ->
    multi
    |> Multi.insert(
      :filing,
      %MemoryFiling{
        resident_id: e.id,
        number: e.number,
        key: e.key,
        effect: Annotations.effect_initial(e, by(e.actor)),
        kind: e.kind,
        subject: e.subject,
        record_kind: e.record_kind,
        how: e.how,
        base: e.base,
        version: e.version,
        old: e.old,
        new: e.new,
        reason: e.reason,
        other: e.other,
        account: e.account,
        what: e.what,
        looked: e.looked,
        found: e.found,
        report: e.report,
        notice_to: e.notice_to,
        proposal: e.proposal,
        proposer: e.proposer,
        filed_by: by(e.actor),
        filed_at: e.at
      },
      on_conflict: :nothing
    )
    |> notice(e)
    |> accepted(e)
  end)

  fold(%Events.MemoryConsentChanged{} = e, _metadata, fn multi ->
    entry = %{
      "actor_id" => e.actor.id,
      "decision" => e.decision,
      "owner" => e.owner,
      "revision" => e.revision,
      "at" => DateTime.to_iso8601(e.at),
      "request" => e.request,
      "body" => e.body,
      "showing_before" => e.showing_before,
      "showing" => e.showing
    }

    Multi.update_all(
      multi,
      :consent,
      from(f in MemoryFiling, where: f.resident_id == ^e.id and f.number == ^e.number),
      push: [consents: entry]
    )
    |> Multi.run(:record_file, fn _, _ ->
      Oneiroi.SimaQian.queue_consent_record(e.id, e.number)
    end)
  end)

  fold(%Events.MemoryEffectMoved{} = e, _metadata, fn multi ->
    Multi.run(multi, :effect, fn repo, _ ->
      row =
        repo.one!(
          from(f in MemoryFiling, where: f.resident_id == ^e.id and f.number == ^e.number)
        )

      repo.update(
        Ecto.Changeset.change(row,
          effect: Annotations.effect_moved(Annotations.effect_of(row), e)
        )
      )
    end)
  end)

  fold(%Events.MemoryCorrectionProposed{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :proposal,
      %MemoryProposal{
        resident_id: e.id,
        number: e.number,
        subject: e.subject,
        record_kind: e.record_kind,
        how: e.how,
        base: e.base,
        old: e.old,
        new: e.new,
        reason: e.reason,
        other: e.other,
        account: e.account,
        proposed_by: by(e.actor),
        proposed_at: e.at,
        state: "open"
      },
      on_conflict: :nothing
    )
  end)

  fold(%Events.MemoryProposalDeclined{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      :declined,
      from(p in MemoryProposal, where: p.resident_id == ^e.id and p.number == ^e.number),
      set: [state: "declined", answer_note: e.note, answered_at: e.at]
    )
  end)

  fold(%Events.MemoryNoticeOpened{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      :opened,
      from(n in MemoryNotice,
        where: n.resident_id == ^e.id and n.id == ^e.notice and is_nil(n.read_at)
      ),
      set: [read_at: e.at]
    )
  end)

  fold(%Events.WitnessWriteNoticed{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :notice,
      %MemoryNotice{
        resident_id: e.id,
        id: "write:#{e.number}",
        kind: "write",
        to: "resident",
        path: e.path,
        subject: e.path,
        hash: e.hash,
        at: e.at
      },
      on_conflict: :nothing
    )
  end)

  defp notice(multi, %{notice_to: to} = e) when is_binary(to),
    do:
      Multi.insert(
        multi,
        :notice,
        %MemoryNotice{
          resident_id: e.id,
          id: "filing:#{e.number}",
          kind: "correction",
          to: to,
          filing: e.number,
          subject: e.subject,
          record_kind: e.record_kind,
          reason: e.reason,
          at: e.at
        },
        on_conflict: :nothing
      )

  defp notice(multi, _e), do: multi

  defp accepted(multi, %{proposal: n} = e) when is_integer(n),
    do:
      Multi.update_all(
        multi,
        :accepted,
        from(p in MemoryProposal, where: p.resident_id == ^e.id and p.number == ^n),
        set: [state: "accepted", filing: e.number, answered_at: e.at]
      )

  defp accepted(multi, _e), do: multi

  defp by(%{kind: kind}), do: to_string(kind)
  defp by(%{"kind" => kind}), do: to_string(kind)
  defp by(_none), do: nil
end

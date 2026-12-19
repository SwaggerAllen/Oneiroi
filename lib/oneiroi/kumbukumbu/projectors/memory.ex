defmodule Oneiroi.Kumbukumbu.Projectors.Memory do
  @moduledoc "Folds the memory streams into bookmarks, proposals, tags and taggings."
  use Oneiroi.Projection, name: "kumbukumbu_memory"

  import Ecto.Query, only: [from: 2]

  alias Ecto.Multi
  alias Oneiroi.Kumbukumbu.Events.Memory, as: Events

  alias Oneiroi.Kumbukumbu.Store.{
    Bookmark,
    BookmarkProposal,
    CoderSlot,
    DerivedLabel,
    HouseLetter,
    RecordProposal,
    Revision,
    Tag,
    Tagging,
    Wake
  }

  fold(%Events.BookmarkAdded{} = e, _metadata, fn multi ->
    multi
    |> Multi.insert(
      :bookmark,
      %Bookmark{
        resident_id: e.id,
        number: e.number,
        session_key: e.session_key,
        anchor_ref: e.anchor_ref,
        anchor_at: e.anchor_at,
        turns_back: e.turns_back,
        line: e.line,
        summary: e.summary,
        register: e.register,
        authored_citations: e.authored_citations,
        added_by_kind: actor_field(e.actor, :kind),
        added_by_id: actor_field(e.actor, :id),
        added_by_model: actor_field(e.actor, :model),
        proposed_by_kind: actor_field(e.proposed_by, :kind),
        proposed_by_id: actor_field(e.proposed_by, :id),
        created_at: e.at
      },
      on_conflict: :nothing,
      conflict_target: [:resident_id, :number]
    )
    |> accept_proposal(e)
  end)

  fold(%Events.BookmarkCitationsChanged{} = e, _metadata, fn multi ->
    set_bookmark(multi, e.id, e.number, authored_citations: e.authored_citations)
  end)

  fold(%Events.BookmarkExtended{} = e, _metadata, fn multi ->
    set_bookmark(multi, e.id, e.number, turns_back: e.turns_back)
  end)

  fold(%Events.BookmarkPinned{} = e, _metadata, fn multi ->
    set_bookmark(multi, e.id, e.number,
      pinned_by_kind: actor_field(e.actor, :kind),
      pinned_by_id: actor_field(e.actor, :id),
      pinned_at: e.at,
      pin_evidences: e.evidences
    )
  end)

  fold(%Events.BookmarkWeighed{} = e, _metadata, fn multi ->
    set_bookmark(multi, e.id, e.number,
      importance: e.importance,
      status: e.status,
      weighed_at: e.at
    )
  end)

  fold(%Events.BookmarkUnpinned{} = e, _metadata, fn multi ->
    set_bookmark(multi, e.id, e.number,
      pinned_by_kind: nil,
      pinned_by_id: nil,
      pinned_at: nil,
      pin_evidences: nil
    )
  end)

  fold(%Events.BookmarkProposed{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :proposal,
      %BookmarkProposal{
        resident_id: e.id,
        ref: e.ref,
        session_key: e.session_key,
        anchor_ref: e.anchor_ref,
        line: e.line,
        note: e.note,
        proposed_by_kind: actor_field(e.actor, :kind),
        proposed_by_id: actor_field(e.actor, :id),
        proposed_at: e.at
      },
      on_conflict: :nothing,
      conflict_target: [:resident_id, :ref]
    )
  end)

  fold(%Events.BookmarkProposalDeclined{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      :declined,
      from(p in BookmarkProposal, where: p.resident_id == ^e.id and p.ref == ^e.ref),
      set: [state: "declined", decided_note: e.note, decided_at: e.at]
    )
  end)

  fold(%Events.RevisionProposed{} = e, _metadata, fn multi ->
    put_revision(multi, e, "proposed")
  end)

  # Applied straight, or applied from a proposal: the row keeps the
  # proposal's reason as `note` and takes the acceptance as the decision.
  fold(%Events.RevisionApplied{} = e, _metadata, fn multi ->
    multi
    |> put_revision(multi_key(e), e, "applied")
    |> Multi.update_all(
      {:accepted, e.number},
      from(r in Revision,
        where: r.resident_id == ^e.id and r.number == ^e.number and r.state == "proposed"
      ),
      set: [state: "applied", decided_at: e.at, decision_note: e.note]
    )
  end)

  fold(%Events.HouseLetterSent{} = e, _metadata, fn multi -> letter_sent(multi, e) end)

  # A derivation replaces the record's derived row, never the copy its
  # own event kept (kumbukumbu#101).
  fold(%Events.LabelsDerived{} = e, _metadata, fn multi ->
    rows =
      for r <- e.records,
          do: %{
            resident_id: e.id,
            kind: r["kind"] || r[:kind],
            record_id: to_string(r["record_id"] || r[:record_id]),
            labels: r["labels"] || r[:labels] || [],
            edges: r["edges"] || r[:edges] || [],
            derived_at: e.at
          }

    # Her classification stands over a derivation (kumbukumbu#110).
    Multi.insert_all(multi, :derived_labels, DerivedLabel, rows,
      on_conflict:
        from(d in DerivedLabel,
          where: d.resident_id == ^e.id and is_nil(d.classified_at),
          update: [
            set: [
              labels: fragment("EXCLUDED.labels"),
              edges: fragment("EXCLUDED.edges"),
              derived_at: fragment("EXCLUDED.derived_at")
            ]
          ]
        ),
      conflict_target: [:resident_id, :kind, :record_id]
    )
  end)

  # His proposal on a record (kumbukumbu#135): the latest waits.
  fold(%Events.RecordClassificationProposed{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :record_proposal,
      %RecordProposal{
        resident_id: e.id,
        kind: e.kind,
        record_id: e.record_id,
        person: e.person,
        domain: e.domain,
        note: e.note,
        proposed_at: e.at
      },
      on_conflict: [set: [person: e.person, domain: e.domain, note: e.note, proposed_at: e.at]],
      conflict_target: [:resident_id, :kind, :record_id]
    )
  end)

  # Her answer settles it; an accept's classification folds on its own.
  fold(%Events.RecordClassificationAnswered{} = e, _metadata, fn multi ->
    Multi.delete_all(
      multi,
      :record_answered,
      from(p in RecordProposal,
        where: p.resident_id == ^e.id and p.kind == ^e.kind and p.record_id == ^e.record_id
      )
    )
  end)

  # Her classification of a record (kumbukumbu#110): its labels from now
  # on, the edges the pass read kept as they were.
  fold(%Events.RecordClassified{} = e, _metadata, fn multi ->
    labels =
      case e.domain do
        nil -> [%{"kind" => "common_room"}]
        domain -> [%{"person" => e.person, "domain" => domain}]
      end

    Multi.insert(
      multi,
      :classified,
      %DerivedLabel{
        resident_id: e.id,
        kind: e.kind,
        record_id: e.record_id,
        labels: labels,
        edges: [],
        derived_at: e.at,
        classified_at: e.at
      },
      on_conflict: [set: [labels: labels, derived_at: e.at, classified_at: e.at]],
      conflict_target: [:resident_id, :kind, :record_id]
    )
  end)

  fold(%Events.HouseLettersRead{} = e, _metadata, fn multi -> letters_read(multi, e) end)

  # A letter for a step routed to its binding's key (kumbukumbu#169): its
  # effective key is the latest routing.
  fold(%Events.LetterRouted{} = e, _metadata, fn multi -> letter_routed(multi, e) end)

  # A wake or continuation issued for a letter, and the turn that
  # answered it (kumbukumbu#169): by the nonce's hash, never the nonce.
  fold(%Events.WakeIssued{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :wake,
      %Wake{
        resident_id: e.id,
        wake_id: e.wake_id,
        session_key: e.session_key,
        nonce_hash: e.nonce_hash,
        letter: e.letter,
        via: e.via,
        issued_at: e.at
      },
      on_conflict: :nothing,
      conflict_target: [:resident_id, :wake_id]
    )
  end)

  fold(%Events.CoderSlotTaken{} = e, metadata, fn multi ->
    Multi.insert(
      multi,
      :coder_slot,
      %CoderSlot{
        resident_id: e.resident_id,
        cause_id: e.cause_id,
        sequence: Map.fetch!(metadata, :stream_version),
        runtime: e.runtime,
        session_key: e.session_key,
        superseded_keys: e.superseded_keys,
        taken_at: e.at
      },
      on_conflict: :nothing,
      conflict_target: [:cause_id]
    )
  end)

  fold(%Events.CoderSweepCompleted{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      :coder_sweep_completed,
      from(s in CoderSlot, where: s.resident_id == ^e.id and s.cause_id == ^e.cause_id),
      set: [completed_at: e.at]
    )
  end)

  fold(%Events.WakeSuperseded{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      :wake_superseded,
      from(w in Wake, where: w.resident_id == ^e.id and w.wake_id == ^e.wake_id),
      set: [superseded_by: e.replacement]
    )
  end)

  fold(%Events.WakeAnswered{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      :wake_answered,
      from(w in Wake,
        where: w.resident_id == ^e.id and w.wake_id == ^e.wake_id and is_nil(w.answered_at)
      ),
      set: [answered_turn_ref: e.turn_ref, answered_session_key: e.session_key, answered_at: e.at]
    )
  end)

  fold(%Events.RevisionDeclined{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      :declined_revision,
      from(r in Revision, where: r.resident_id == ^e.id and r.number == ^e.number),
      set: [state: "declined", decided_at: e.at, decision_note: e.note]
    )
  end)

  fold(%Events.TagProposed{} = e, _metadata, fn multi ->
    put_tag(multi, e, "proposed", e.note)
  end)

  fold(%Events.TagApproved{} = e, _metadata, fn multi ->
    set_tag(multi, e.id, e.slug, state: "active", decided_at: e.at)
  end)

  fold(%Events.TagRejected{} = e, _metadata, fn multi ->
    set_tag(multi, e.id, e.slug, state: "rejected", decided_at: e.at)
  end)

  fold(%Events.TagCreated{} = e, _metadata, fn multi ->
    put_tag(multi, e, "active", nil)
  end)

  fold(%Events.TagRetired{} = e, _metadata, fn multi ->
    set_tag(multi, e.id, e.slug, state: "retired", decided_at: e.at)
  end)

  fold(%Events.TagApplied{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :tagging,
      %Tagging{
        resident_id: e.id,
        tag: e.slug,
        target_kind: e.target_kind,
        target_id: to_string(e.target_id),
        applied_by_kind: actor_field(e.actor, :kind),
        applied_by_id: actor_field(e.actor, :id),
        applied_at: e.at
      },
      on_conflict: :nothing,
      conflict_target: [:resident_id, :tag, :target_kind, :target_id]
    )
  end)

  fold(%Events.TaggingRemoved{} = e, _metadata, fn multi ->
    id = to_string(e.target_id)

    Multi.delete_all(
      multi,
      :untagged,
      from(t in Tagging,
        where:
          t.resident_id == ^e.id and t.tag == ^e.slug and t.target_kind == ^e.target_kind and
            t.target_id == ^id
      )
    )
  end)

  # ---- house letters (kumbukumbu#44), the fold's own steps ----

  @doc "A letter's routing (kumbukumbu#169): its effective key and step, for the fold and `LetterRepair` alike."
  @spec letter_routed(Multi.t(), struct(), term()) :: Multi.t()
  def letter_routed(multi, %Events.LetterRouted{} = e, key \\ :letter_routed) do
    Multi.update_all(
      multi,
      key,
      from(l in HouseLetter, where: l.resident_id == ^e.id and l.number == ^e.number),
      set: [to_session: e.to_session, step: e.step, routed_at: e.at]
    )
  end

  @doc """
  The row a `HouseLetterSent` folds to, added to `multi` under `key`: the
  fold above, and the operator's re-fold of one resident's letters from
  her memory stream (`LetterRepair`, kumbukumbu#130), so the two write
  exactly the same row.
  """
  @spec letter_sent(Multi.t(), struct(), term()) :: Multi.t()
  def letter_sent(multi, %Events.HouseLetterSent{} = e, key \\ :house_letter) do
    Multi.insert(
      multi,
      key,
      %HouseLetter{
        resident_id: e.id,
        number: e.number,
        from_name: e.from,
        from_session: e.from_session,
        to_name: e.to,
        to_session: Map.get(e, :to_session),
        in_reply_to: e.in_reply_to,
        text: e.text,
        keepsake: e.keepsake,
        link: Map.get(e, :link),
        turn_ref: Map.get(e, :turn_ref),
        labels: Map.get(e, :labels),
        sealed: Map.get(e, :sealed) == true,
        parties: Map.get(e, :parties),
        quiet: Map.get(e, :quiet) == true,
        run: Map.get(e, :run),
        meant_for: Map.get(e, :meant_for),
        answer: Map.get(e, :answer),
        notice_of: Map.get(e, :notice_of),
        step: Map.get(e, :step),
        by_kind: actor_field(e.actor, :kind),
        sent_at: e.at
      },
      on_conflict: :nothing,
      conflict_target: [:resident_id, :number]
    )
  end

  @doc """
  A `HouseLettersRead`, added to `multi` under `key`: the reader's name
  appended to each letter's list, and the first instant any conversation
  read it kept. Not idempotent (folded twice, the name is there twice),
  which is why the re-fold leaves to this projector every event it has
  not folded yet (kumbukumbu#130).
  """
  @spec letters_read(Multi.t(), struct(), term()) :: Multi.t()
  def letters_read(multi, %Events.HouseLettersRead{} = e, key \\ :house_letters_read) do
    # A work run's read by key (kumbukumbu#137) is kept by its key too:
    # what marks the letter read for that key alone.
    sessions =
      case Map.get(e, :session) do
        session when is_binary(session) -> [session]
        _by_name -> []
      end

    Multi.update_all(
      multi,
      key,
      from(l in HouseLetter,
        where: l.resident_id == ^e.id and l.number in ^e.numbers,
        update: [
          set: [
            read_by: fragment("array_append(?, ?)", l.read_by, ^e.by),
            read_sessions: fragment("? || ?::text[]", l.read_sessions, ^sessions),
            read_at: fragment("coalesce(?, ?)", l.read_at, ^e.at)
          ]
        ]
      ),
      []
    )
  end

  defp accept_proposal(multi, %{proposal_ref: nil}), do: multi

  defp accept_proposal(multi, e) do
    Multi.update_all(
      multi,
      :accepted,
      from(p in BookmarkProposal, where: p.resident_id == ^e.id and p.ref == ^e.proposal_ref),
      set: [state: "accepted", bookmark_number: e.number, decided_at: e.at]
    )
  end

  defp set_bookmark(multi, resident_id, number, set),
    do:
      Multi.update_all(
        multi,
        :bookmark,
        from(b in Bookmark, where: b.resident_id == ^resident_id and b.number == ^number),
        set: set
      )

  defp set_tag(multi, resident_id, slug, set),
    do:
      Multi.update_all(
        multi,
        :tag,
        from(t in Tag, where: t.resident_id == ^resident_id and t.slug == ^slug),
        set: set
      )

  # A tag re-proposed or re-created after a rejection or retirement
  # takes the row over: one row per slug, in its latest state.
  defp put_tag(multi, e, state, note) do
    Multi.insert(
      multi,
      :tag,
      %Tag{
        resident_id: e.id,
        slug: e.slug,
        state: state,
        proposed_by_kind: actor_field(e.actor, :kind),
        proposed_by_id: actor_field(e.actor, :id),
        note: note,
        created_at: e.at
      },
      on_conflict: [
        set: [
          state: state,
          note: note,
          proposed_by_kind: actor_field(e.actor, :kind),
          proposed_by_id: actor_field(e.actor, :id),
          created_at: e.at,
          decided_at: nil
        ]
      ],
      conflict_target: [:resident_id, :slug]
    )
  end

  # An actor on a replayed event has string keys; one on a fresh event is
  # the struct. Both are one actor.
  defp actor_field(%{} = actor, key) do
    case Map.get(actor, key) || Map.get(actor, Atom.to_string(key)) do
      nil -> nil
      value -> to_string(value)
    end
  end

  defp actor_field(_other, _key), do: nil

  defp put_revision(multi, e, state), do: put_revision(multi, {:revision, e.number}, e, state)

  defp put_revision(multi, key, e, state) do
    Multi.insert(
      multi,
      key,
      %Revision{
        resident_id: e.id,
        number: e.number,
        target_kind: e.target_kind,
        target_id: e.target_id,
        kind: e.kind,
        text: e.text,
        note: e.note,
        state: state,
        by_kind: actor_field(e.actor, :kind),
        by_id: actor_field(e.actor, :id),
        at: e.at
      },
      on_conflict: :nothing,
      conflict_target: [:resident_id, :number]
    )
  end

  defp multi_key(e), do: {:revision, e.number}
end

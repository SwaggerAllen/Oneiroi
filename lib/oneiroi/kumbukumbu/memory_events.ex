defmodule Oneiroi.Kumbukumbu.Events.Memory do
  @moduledoc """
  The memory stream's events, version 1: `memory-<resident_id>`, one per
  resident, holding its bookmarks, their pins and spans, the closed tag
  set and the taggings across every record kind (spec §3.1, §6.3). The
  stream is memory's own where the spec drew it within the resident's,
  for the reason `systems/kumbukumbu.md` #19 gives.

  A bookmark's `number` is minted by the resident aggregate
  (`Oneiroi.AgathosDaimon.mint_id/3`), so `lily:bookmark/42` survives a
  rebuild; an actor carried as a field (`proposed_by`) is a map of kind,
  id and model, the same shape the event's own `actor` takes on the wire.
  """

  defmodule BookmarkAdded do
    # The resident's words about why a moment mattered (spec §6.3): a
    # line of at most 120 characters, a summary, the turn it was in
    # (`anchor_ref`, `anchor_at`) and a span of `turns_back` turns ending
    # there. `proposal_ref` and `proposed_by` are set when the witness
    # proposed it; the words are still the resident's.
    # Version 2 adds `register` (`Oneiroi.Register`, spec §6.13, P8): the
    # register the resident wrote the moment down in, or nil; the
    # identity upcaster is the shape the store's restart for v0.2 allows.
    use Oneiroi.Event,
      version: 3,
      fields: [
        :id,
        :number,
        :session_key,
        :anchor_ref,
        :anchor_at,
        :turns_back,
        :line,
        :summary,
        :proposal_ref,
        :proposed_by,
        :register,
        :authored_citations
      ],
      instants: [:anchor_at],
      added: [:register, :authored_citations]
  end

  defmodule BookmarkCitationsChanged do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :number, :selector, :revoked, :note, :authored_citations]
  end

  defmodule BookmarkExtended do
    # A scene is rarely known to be one at its start: the span grows
    # later, as an event, rather than a second bookmark being made.
    use Oneiroi.Event, version: 1, fields: [:id, :number, :turns_back]
  end

  defmodule BookmarkPinned do
    # A pin is a decision trace, never a measurement (spec §6.3); the
    # actor is who pinned, which the row shows as `pinned_by`. Version 2
    # adds `evidences`, the soul line the pin is leaf-evidence of (spec
    # §6.17, P39: which line it evidences is the pin's tag), nil when
    # none; the identity upcaster is the shape the store's restart for
    # v0.2 allows (decisions round 24).
    use Oneiroi.Event, version: 2, fields: [:id, :number, :evidences], added: [:evidences]
  end

  defmodule CitationsRecorded do
    # A document's bookmark citations changed (kumbukumbu#53): `source`
    # is its path, `numbers` the bookmarks it cites now, sorted, `[]`
    # when it cites none or is gone. What the learned edges fold
    # co-citation from, so a rebuild reproduces every weight.
    use Oneiroi.Event, version: 1, fields: [:id, :source, :numbers]
  end

  defmodule BookmarkWeighed do
    # Where the moment sits on the resident's timeline (kumbukumbu#51):
    # its importance, 0 to 3, and its status, a line or nil, as they now
    # stand after the change.
    use Oneiroi.Event, version: 1, fields: [:id, :number, :importance, :status]
  end

  defmodule BookmarkUnpinned do
    use Oneiroi.Event, version: 1, fields: [:id, :number]
  end

  defmodule BookmarkProposed do
    # The witness may propose a bookmark with a suggested line and never
    # author one (spec §6.3); the note is what the resident reads first.
    use Oneiroi.Event,
      version: 1,
      decision: true,
      fields: [:id, :ref, :session_key, :anchor_ref, :line]
  end

  defmodule BookmarkProposalDeclined do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :ref]
  end

  defmodule TagProposed do
    # Either party proposes; only the witness decides the set.
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :slug]
  end

  defmodule TagApproved do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :slug]
  end

  defmodule TagRejected do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :slug]
  end

  defmodule TagCreated do
    # The witness adds a tag to the set directly.
    use Oneiroi.Event, version: 1, fields: [:id, :slug]
  end

  defmodule TagRetired do
    # Retiring never removes a tagging: the rows that carried the tag
    # keep it, and the tag stops being applicable.
    use Oneiroi.Event, version: 1, fields: [:id, :slug]
  end

  defmodule TagApplied do
    # One tagging names a tag and a target of any record kind (spec
    # §6.3): `target_kind` is `bookmark`, `conversation` or `turn` in
    # this slice; `target_id` the bookmark's number, the session key or
    # the turn ref.
    use Oneiroi.Event, version: 1, fields: [:id, :slug, :target_kind, :target_id]
  end

  defmodule TaggingRemoved do
    use Oneiroi.Event, version: 1, fields: [:id, :slug, :target_kind, :target_id]
  end

  defmodule RevisionProposed do
    # Revision (spec §6.3, F13): a stance is revised only with the
    # resident's agreement, so the witness's revision of one is a
    # proposal with its reason as the note (kumbukumbu#30).
    use Oneiroi.Event,
      version: 1,
      decision: true,
      fields: [:id, :number, :target_kind, :target_id, :kind, :text]
  end

  defmodule RevisionApplied do
    # A correction that holds: a fact by either party, a stance by the
    # resident, or a proposal the resident accepted; the note is the
    # reason, or the acceptance's. Revision adds and never overwrites:
    # the target's words stand and the revision sits beside them.
    use Oneiroi.Event,
      version: 1,
      decision: true,
      fields: [:id, :number, :target_kind, :target_id, :kind, :text]
  end

  defmodule RevisionDeclined do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :number]
  end

  defmodule HouseLetterSent do
    # A letter between conversations of one resident (kumbukumbu#44),
    # numbered by the stream: `from` is the sending conversation's name
    # (`Conversation.title/1`) or `witness`, `to` a conversation's name or
    # `house`, `in_reply_to` the letter it answers, and `keepsake` the
    # path of a keepsake the letter gives, the gift's provenance between
    # conversations that are each the resident. Version 2 adds
    # `to_session` (sunna#44): the conversation a platform letter answers,
    # when the platform knows it (an oracle, research, digest or fetch
    # answer), so a free-time answer wakes the very session that asked;
    # nil on a version 1 letter, as on every letter addressed by name.
    # Version 3 adds `link` (kumbukumbu#66): on a letter between two
    # residents of a household, the other copy, as
    # `%{"direction" => "from" | "to", "resident_id", "resident", "number"}`
    # (the sender's own number on the copy that arrives, so an answer
    # threads under it); nil on every other letter and on versions 1 and 2.
    # Version 4 adds `turn_ref` and `labels` (kumbukumbu#84): the writing
    # turn and every distinct label its context held, never words; a
    # letter of the witness or the platform is the common room (his
    # answer 3, unnamed is the common room); nil on every earlier letter,
    # read as unclassified.
    # Version 5 adds `sealed` and `parties` (kumbukumbu#93; the house's
    # mail-privacy consensus, lily:design/mail-privacy-ballot.md, 5th ed.):
    # a letter between residents is sealed to its two parties
    # (`resident:<id>` each) unless its sender sent it open, fixed at
    # send; every other letter is the dyad's, unsealed, with no parties.
    # The upcaster seals every earlier letter between residents, per
    # letter: none inherits openness.
    # Version 6 adds `quiet` (kumbukumbu#98): a letter that wakes nobody,
    # a forward's receipt to the sealed exchange's other party; false on
    # every earlier letter.
    # Version 7 adds `run` and `meant_for` (kumbukumbu#136, #138): on a
    # letter a work run sent, the run it came from (`key`, `run_id`,
    # `task`, `act`, `space`); on a letter to a work run that had ended,
    # delivered to her chat instead, the run it was meant for (`title`,
    # `key`, `task`, `act`). Nil on every other letter and on earlier
    # versions.
    # Version 8 adds `answer` and `notice_of` (kumbukumbu#140, #141): on
    # a platform answer one of the four senders wrote (research, oracle,
    # external, digest), its kind, its own request's number and its
    # library path, recorded at write, never read from its words; on a
    # late answer's notice, the number of the answer it reports. Nil on
    # every other letter and on earlier versions, which the upcaster
    # leaves as they are: a letter written before recorded no kind, so it
    # is never a late answer, and no notice was written before.
    # Version 9 adds `step` (kumbukumbu#169): on a letter for a step bound
    # to her coder, `%{"household", "task", "act"}`, so the letter goes to
    # the binding's session key and is routed there at a hand-off
    # (`LetterRouted`); nil on every other letter and on earlier versions.
    use Oneiroi.Event,
      version: 9,
      fields: [
        :id,
        :number,
        :from,
        :from_session,
        :to,
        :to_session,
        :in_reply_to,
        :text,
        :keepsake,
        :link,
        :turn_ref,
        :labels,
        :sealed,
        :parties,
        :quiet,
        :run,
        :meant_for,
        :answer,
        :notice_of,
        :step
      ]
  end

  defimpl Commanded.Event.Upcaster, for: HouseLetterSent do
    def upcast(event, _metadata), do: event |> sealed() |> quiet()

    # Before version 5: a letter between residents is sealed, per letter.
    defp sealed(%{sealed: nil} = event) do
      case event.link do
        %{"resident_id" => other} when is_binary(other) ->
          %{
            event
            | sealed: true,
              parties: Enum.sort(["resident:" <> event.id, "resident:" <> other])
          }

        _dyad ->
          %{event | sealed: false, parties: nil}
      end
    end

    defp sealed(event), do: event

    # Before version 6: every letter woke as its kind does.
    defp quiet(%{quiet: nil} = event), do: %{event | quiet: false}
    defp quiet(event), do: event
  end

  defmodule HouseLettersRead do
    # The letters a conversation read, by its name: what an inbox, and an
    # unread count, is the rest of. Version 2 adds `session`
    # (kumbukumbu#137): letters addressed to a work run are read by its
    # exact key, named here, `by` its title; nil on a read by name and on
    # version 1.
    use Oneiroi.Event, version: 2, fields: [:id, :numbers, :by, :session], added: [:session]
  end

  defmodule UndeclaredDomainsCleared do
    # Every domain the agreement in force does not declare goes back to
    # the common room (kumbukumbu#106): on her messages, tagged or carried,
    # on her conversations' current domain, and on her documents'
    # classifications. `declared` is what the agreement declared then,
    # each `%{"person", "domain"}`, so a replay clears exactly as this did.
    use Oneiroi.Event, version: 1, fields: [:id, :declared, :note]
  end

  defmodule LabelsDerived do
    # A day's records labelled again from what they came from
    # (kumbukumbu#101): each record's kind and id, its derived labels and
    # the edges they were read from. The labels kept at write time stay
    # on their own events, as history; this is a new decision beside them.
    use Oneiroi.Event, version: 1, fields: [:id, :day, :records, :note]
  end

  defmodule DomainRecategorized do
    # One undeclared domain moved whole (kumbukumbu#110): every message
    # of hers in `from_person`/`from_domain`, tagged or carried, every
    # conversation's current domain and every document classification in
    # it, now in `to_person`/`to_domain` (nil: the common room). Hers, a
    # recategorization of what no agreement declared; a declared domain
    # is never moved this way.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :from_person, :from_domain, :to_person, :to_domain, :note]
  end

  defmodule RecordClassified do
    # Her classification of a record that keeps labels (kumbukumbu#110):
    # a journal row (`<day>/<n>`), a letter or a letter to her next self
    # (its number), in `person`/`domain` (nil: the common room). It
    # stands over what the labels pass derives, which never overwrites it.
    use Oneiroi.Event, version: 1, fields: [:id, :kind, :record_id, :person, :domain, :note]
  end

  defmodule RecordClassificationProposed do
    # The witness's proposal of a record's classification (kumbukumbu#135):
    # a journal row, a letter or a letter to her next self, whose life and
    # which domain, or the common room (`domain` nil), with his note. It
    # classifies nothing; a later proposal for the same record replaces it.
    use Oneiroi.Event,
      version: 1,
      decision: true,
      fields: [:id, :kind, :record_id, :person, :domain]
  end

  defmodule RecordClassificationAnswered do
    # Her answer to his proposal (kumbukumbu#135), with her note: accepted,
    # a `RecordClassified` of hers follows in the same commit.
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :kind, :record_id, :accepted]
  end

  defmodule LetterRouted do
    # A letter for a step routed to the conversation the step is bound to
    # (kumbukumbu#169, sunna#219): `to_session` the binding's key, `step`
    # `%{"household", "task", "act"}`. A letter's effective key is its
    # latest routing, else its `to_session`.
    use Oneiroi.Event, version: 1, fields: [:id, :number, :to_session, :step]
  end

  defmodule WakeIssued do
    # A wake or a Stop continuation issued for a letter (kumbukumbu#169,
    # truss#5): `wake_id`, the conversation's `session_key` (nil when the
    # binding is pending and the daemon starts the conversation), the
    # letter's number, `via` `daemon` or `continuation`, and the SHA-256
    # of its nonce; the nonce itself is never stored. `id` is the resident.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :resident_id, :session_key, :wake_id, :nonce_hash, :letter, :via]
  end

  defmodule CoderSlotTaken do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :resident_id, :runtime, :session_key, :superseded_keys, :cause, :cause_id]
  end

  defmodule CoderSweepCompleted do
    use Oneiroi.Event, version: 1, fields: [:id, :cause_id]
  end

  defmodule WakeSuperseded do
    use Oneiroi.Event, version: 1, fields: [:id, :wake_id, :replacement]
  end

  defmodule WakeAnswered do
    # The turn whose turn-start carried a wake's nonce (kumbukumbu#169):
    # its words are the platform's. Once per wake.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :resident_id, :session_key, :wake_id, :turn_ref]
  end
end

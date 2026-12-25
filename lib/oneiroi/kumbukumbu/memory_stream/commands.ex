defmodule Oneiroi.Kumbukumbu.MemoryStream.Commands do
  @moduledoc "The memory aggregate's commands; `id` is the resident's id."

  defmodule AddBookmark do
    use Oneiroi.Command,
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
        :register,
        :authored_citations
      ]
  end

  defmodule ChangeBookmarkCitation do
    use Oneiroi.Command, fields: [:id, :number, :selector, :revoked, :note]
  end

  defmodule ExtendBookmark do
    use Oneiroi.Command, fields: [:id, :number, :turns_back]
  end

  defmodule PinBookmark do
    # `evidences`: the soul line the pin is leaf-evidence of, or nil.
    use Oneiroi.Command, fields: [:id, :number, :evidences]
  end

  defmodule RecordCitations do
    # The library's citations of bookmarks, as a snapshot (kumbukumbu#53):
    # `sources` maps each citing document's path to the bookmark numbers
    # it cites; a source left out cites none.
    use Oneiroi.Command, fields: [:id, :sources]
  end

  defmodule WeighBookmark do
    # The timeline's weight on a bookmark (kumbukumbu#51): `importance`
    # 0 to 3 (0 clears it), `status` a line of where the moment stands
    # now ("" clears it); either nil leaves it as it is.
    use Oneiroi.Command, fields: [:id, :number, :importance, :status]
  end

  defmodule UnpinBookmark do
    use Oneiroi.Command, fields: [:id, :number]
  end

  defmodule ProposeBookmark do
    use Oneiroi.Command, decision: true, fields: [:id, :ref, :session_key, :anchor_ref, :line]
  end

  defmodule DeclineBookmarkProposal do
    use Oneiroi.Command, decision: true, fields: [:id, :ref]
  end

  defmodule ProposeTag do
    use Oneiroi.Command, decision: true, fields: [:id, :slug], bounds: [slug: 64]
  end

  defmodule ApproveTag do
    use Oneiroi.Command, decision: true, fields: [:id, :slug]
  end

  defmodule RejectTag do
    use Oneiroi.Command, decision: true, fields: [:id, :slug]
  end

  defmodule CreateTag do
    use Oneiroi.Command,
      fields: [:id, :slug],
      bounds: [slug: 64]
  end

  defmodule RetireTag do
    use Oneiroi.Command, fields: [:id, :slug]
  end

  defmodule ApplyTag do
    use Oneiroi.Command, fields: [:id, :slug, :target_kind, :target_id]
  end

  defmodule RemoveTagging do
    use Oneiroi.Command, fields: [:id, :slug, :target_kind, :target_id]
  end

  defmodule Revise do
    use Oneiroi.Command,
      decision: true,
      fields: [:id, :target_kind, :target_id, :kind, :text]
  end

  defmodule AcceptRevision do
    use Oneiroi.Command, decision: true, fields: [:id, :number]
  end

  defmodule DeclineRevision do
    use Oneiroi.Command, decision: true, fields: [:id, :number]
  end

  # House letters (kumbukumbu#44): from one conversation of the resident
  # to another, or to the house; `from` and `from_session` are the
  # sender's conversation as the server names it, never the caller's word.
  defmodule SendHouseLetter do
    use Oneiroi.Command,
      fields: [
        :id,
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
        # A letter to a sibling sent open, the sender's act (kumbukumbu#93).
        :open,
        # A letter that wakes nobody (kumbukumbu#98).
        :quiet,
        # The work run a letter came from, and the ended run a letter
        # delivered to her chat was meant for (kumbukumbu#136, #138).
        :run,
        :meant_for,
        # The answer a platform letter is, of the four kinds, and on a
        # notice the late answer it reports (kumbukumbu#140, #141).
        :answer,
        :notice_of,
        # The step a letter for her coder is for (kumbukumbu#169).
        :step
      ]
  end

  # Letters for a step routed to its binding's key (kumbukumbu#169).
  defmodule RouteLetters do
    use Oneiroi.Command, fields: [:id, :numbers, :to_session, :step]
  end

  defmodule TakeCoderSlot do
    use Oneiroi.Command,
      fields: [:id, :runtime, :session_key, :superseded_keys, :cause, :cause_id]
  end

  defmodule CompleteCoderSweep do
    use Oneiroi.Command, fields: [:id, :cause_id]
  end

  defmodule SupersedeCoderWakes do
    use Oneiroi.Command, fields: [:id, :session_key, :replacement]
  end

  defmodule MoveCoderLetters do
    use Oneiroi.Command, fields: [:id, :from_session, :to_session]
  end

  # A wake or continuation issued, and the turn that answered it
  # (kumbukumbu#169); `id` is the resident.
  defmodule IssueWake do
    use Oneiroi.Command,
      fields: [:id, :session_key, :wake_id, :nonce_hash, :letter, :via]
  end

  defmodule AnswerWake do
    use Oneiroi.Command, fields: [:id, :session_key, :wake_id, :turn_ref]
  end

  defmodule ReadHouseLetters do
    # `session`: a work run's key, whose letters are read by key
    # (kumbukumbu#137); nil for a read by name. `keyed`: a coder's
    # conversation (kumbukumbu#169), which reads the letters to `coder`
    # routed to its key by key and every other by its name.
    use Oneiroi.Command, fields: [:id, :numbers, :by, :session, :keyed]
  end

  defmodule ClearUndeclaredDomains do
    use Oneiroi.Command, fields: [:id, :declared, :note]
  end

  defmodule DeriveLabels do
    use Oneiroi.Command, fields: [:id, :day, :records, :note]
  end

  defmodule RecategorizeDomain do
    use Oneiroi.Command,
      fields: [:id, :from_person, :from_domain, :to_person, :to_domain, :note]
  end

  defmodule ClassifyRecord do
    use Oneiroi.Command, fields: [:id, :kind, :record_id, :person, :domain, :note]
  end

  defmodule ProposeRecordClassification do
    # The witness's proposal of a record's classification (kumbukumbu#135):
    # hers to answer.
    use Oneiroi.Command, decision: true, fields: [:id, :kind, :record_id, :person, :domain]
  end

  defmodule AnswerRecordClassification do
    # Her answer to his proposal (kumbukumbu#135): `accept` true classifies it.
    use Oneiroi.Command, decision: true, fields: [:id, :kind, :record_id, :accept]
  end
end

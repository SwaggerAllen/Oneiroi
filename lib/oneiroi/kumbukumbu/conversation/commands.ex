defmodule Oneiroi.Kumbukumbu.Conversation.Commands do
  @moduledoc "The conversation aggregate's commands."

  defmodule OpenSession do
    # `domain` (spec §6.3, P23): the room the session is in, a slug or
    # nil for the common room; retrieval respects it. `label` and
    # `runtime` name an adapter's conversation (kumbukumbu#40).
    use Oneiroi.Command,
      fields: [
        :id,
        :resident_id,
        :session_key,
        :kind,
        :adapter,
        :participants,
        :private,
        :domain,
        :label,
        :runtime,
        :coder_slot,
        # A work run's task, activity and queue space (kumbukumbu#136).
        :work
      ]
  end

  defmodule StartTurn do
    # A coder's turn (kumbukumbu#169, #170) adds what its runtime
    # reported, who spoke, the wake it answered and the lease's hash.
    use Oneiroi.Command,
      fields: [
        :id,
        :resident_id,
        :session_key,
        :turn_ref,
        :runtime_turn_id,
        :model,
        :speaker,
        :wake_id,
        :lease_id,
        :surface_kind
      ]
  end

  defmodule OpenTurnSurface do
    use Oneiroi.Command, fields: [:id, :resident_id, :session_key, :turn_ref, :kind, :additions]
  end

  defmodule CaptureTurn do
    # A coder's capture (kumbukumbu#169) adds the runtime's turn id, how
    # the turn ended, whether its reply was unavailable and the safe word,
    # and the model its runtime reported with the capture.
    use Oneiroi.Command,
      fields: [
        :id,
        :resident_id,
        :session_key,
        :turn_ref,
        :started_at,
        :messages,
        :sealed,
        :runtime_turn_id,
        :ending,
        :reply_unavailable,
        :stopped,
        :coder,
        :dropped_call,
        :presentations,
        :model,
        :surface_kind
      ]
  end

  # How a started turn ended (kumbukumbu#170, #171).
  defmodule CloseTurn do
    use Oneiroi.Command, fields: [:id, :resident_id, :session_key, :turn_ref, :how]
  end

  # A coder's conversation ended or resumed by its runtime (kumbukumbu#169).
  defmodule EndSession do
    use Oneiroi.Command, fields: [:id, :resident_id, :session_key, :reason]
  end

  defmodule ResumeSession do
    use Oneiroi.Command, fields: [:id, :resident_id, :session_key, :coder_slot]
  end

  # A secondary run registered and ended (kumbukumbu#170), on the
  # primary conversation's stream.
  defmodule StartDelegation do
    use Oneiroi.Command,
      fields: [
        :id,
        :resident_id,
        :session_key,
        :delegation_id,
        :turn_ref,
        :lease_id,
        :household,
        :task,
        :act,
        :runtime,
        :worktree
      ]
  end

  defmodule EndDelegation do
    use Oneiroi.Command,
      fields: [
        :id,
        :resident_id,
        :session_key,
        :delegation_id,
        :model,
        :started,
        :ended,
        :outcome,
        :reason,
        :reset,
        :brief,
        :final_message,
        :worker_session_id,
        :worker_turn_id
      ]
  end

  # A coder's permission prompt recorded on the conversation its turn is
  # in (truss#6, kumbukumbu#170): `stage` is `asked`, `answered` or
  # `settled`, `record` the key that makes a redelivery record nothing
  # twice; the rest are the stage's facts as the truss stream holds them.
  defmodule RecordPermission do
    use Oneiroi.Command,
      fields: [
        :id,
        :resident_id,
        :session_key,
        :request_id,
        :record,
        :stage,
        :turn_ref,
        :household,
        :task,
        :act,
        :role,
        :delegation_id,
        :runtime,
        :tool,
        :summary,
        :decision,
        :answered_by,
        :reason,
        :outcome
      ]
  end

  # Attempt lines and a terminal from the local record (kumbukumbu#171).
  # `patterns` are the runtime's recorded limit patterns, read at the
  # command edge from its fixture so the aggregate stays pure:
  # `[{regex, reset_capture}]`.
  defmodule RecordAttempts do
    use Oneiroi.Command,
      fields: [
        :id,
        :resident_id,
        :session_key,
        :runtime_turn_id,
        :lines,
        :terminal,
        :patterns
      ]
  end

  defmodule RecordDisclosureVerdict do
    use Oneiroi.Command,
      decision: true,
      fields: [
        :id,
        :resident_id,
        :session_key,
        :turn_ref,
        :decision,
        :policy_version,
        :audience,
        :verdict,
        :reasons,
        :candidate_sha,
        :fragment_refs,
        :model
      ]
  end

  # A turn's tool calls, each its own record (kumbukumbu#257).
  defmodule RecordToolCalls do
    use Oneiroi.Command,
      fields: [:id, :resident_id, :session_key, :turn_ref, :runtime, :model, :outcome, :calls]
  end

  defmodule RecordContext do
    use Oneiroi.Command,
      fields: [:id, :resident_id, :session_key, :turn_ref, :injections, :reach_evidence]
  end

  # A submitted message's ref claimed before its turn runs (kumbukumbu
  # #47): `stale_before` is the instant a claim older than which, never
  # captured, may be taken again (its turn died with its process).
  defmodule ClaimTurn do
    use Oneiroi.Command, fields: [:id, :resident_id, :session_key, :turn_ref, :stale_before]
  end

  defmodule RecordRetrieval do
    use Oneiroi.Command,
      fields: [
        :id,
        :resident_id,
        :session_key,
        :turn_ref,
        :ref,
        :uses,
        :embedding_model,
        :learning,
        :outputs,
        :feedback,
        :feedback_record,
        :paths,
        :citation_paths,
        :reports
      ]
  end

  defmodule CompactSession do
    use Oneiroi.Command,
      fields: [:id, :resident_id, :session_key, :turn_ref, :through_sequence, :summary]
  end

  defmodule FailCapture do
    use Oneiroi.Command,
      fields: [
        :id,
        :resident_id,
        :session_key,
        :turn_ref,
        :reason,
        :surface_kind,
        :retrieval,
        :sealed
      ]
  end

  defmodule ResolveCaptureFailure do
    use Oneiroi.Command,
      decision: true,
      fields: [:id, :resident_id, :session_key, :turn_ref, :how]
  end

  # A turn's messages named into a domain (kumbukumbu#72).
  defmodule TagDomain do
    use Oneiroi.Command,
      fields: [:id, :resident_id, :session_key, :turn_ref, :person, :domain]
  end

  # A turn's answer posted as a thread reply too (kumbukumbu#146).
  defmodule ThreadMessage do
    use Oneiroi.Command,
      fields: [:id, :resident_id, :session_key, :turn_ref, :thread, :reply]
  end

  defmodule ShareSession do
    use Oneiroi.Command, decision: true, fields: [:id, :resident_id, :session_key]
  end

  # A session opened open, locked once afterwards (sunna/work#3): her work
  # sessions opened before her yes to her witness reading them. The
  # platform's; nothing once it is private or she has shared it.
  defmodule MakeSessionPrivate do
    use Oneiroi.Command, fields: [:id, :resident_id, :session_key]
  end

  # Reacts (kumbukumbu#56), on `reacts-<resident_id>`; `id` is the resident.
  defmodule React do
    # The witness's react on one of her messages: `target` is
    # `%{"kind" => "message", "session_key", "turn_ref"}` or
    # `%{"kind" => "letter", "number"}`.
    use Oneiroi.Command, fields: [:id, :target, :emoji]
  end

  defmodule TellReacts do
    use Oneiroi.Command, fields: [:id, :through, :session_key]
  end

  # A traversal's run (kumbukumbu#151, #155), on `traversal-<resident_id>`;
  # `id` is the resident.
  defmodule RecordTraversal do
    use Oneiroi.Command,
      fields: [
        :id,
        :session_key,
        :turn_ref,
        :origin,
        :expression,
        :refused,
        :continues,
        :record
      ]
  end

  # Her own default expression for the splat (brain/bookmarks#2), or nil
  # to clear it; `id` is the resident.
  defmodule SetSplatDefault do
    use Oneiroi.Command, fields: [:id, :branches]
  end
end

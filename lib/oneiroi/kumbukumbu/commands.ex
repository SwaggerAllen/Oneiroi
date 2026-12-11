defmodule Oneiroi.Kumbukumbu.Commands do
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
        # A work run's task, activity and queue space (kumbukumbu#136).
        :work
      ]
  end

  defmodule StartTurn do
    use Oneiroi.Command, fields: [:id, :resident_id, :session_key, :turn_ref]
  end

  defmodule CaptureTurn do
    use Oneiroi.Command,
      fields: [:id, :resident_id, :session_key, :turn_ref, :started_at, :messages, :sealed]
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

  defmodule RecordContext do
    use Oneiroi.Command, fields: [:id, :resident_id, :session_key, :turn_ref, :injections]
  end

  # A submitted message's ref claimed before its turn runs (kumbukumbu
  # #47): `stale_before` is the instant a claim older than which, never
  # captured, may be taken again (its turn died with its process).
  defmodule ClaimTurn do
    use Oneiroi.Command, fields: [:id, :resident_id, :session_key, :turn_ref, :stale_before]
  end

  defmodule RecordRetrieval do
    use Oneiroi.Command,
      fields: [:id, :resident_id, :session_key, :turn_ref, :ref, :uses, :embedding_model]
  end

  defmodule CompactSession do
    use Oneiroi.Command,
      fields: [:id, :resident_id, :session_key, :turn_ref, :through_sequence, :summary]
  end

  defmodule FailCapture do
    use Oneiroi.Command, fields: [:id, :resident_id, :session_key, :turn_ref, :reason]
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
end

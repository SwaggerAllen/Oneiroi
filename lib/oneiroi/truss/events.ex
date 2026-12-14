defmodule Oneiroi.Truss.Events do
  @moduledoc """
  A permission prompt's record (truss#6), one stream per prompt,
  `truss-permission-<request_id>`: asked, answered, settled. The nonce is
  recorded only as its SHA-256; who answered is the answer's actor and
  its `answered_by`, and an answer given at the machine is a settlement,
  never an answer (`answered_at_machine`).
  """

  defmodule PermissionRequested do
    # The prompt as the daemon forwarded it, placed: the resident whose
    # coder asked, its role, and the turn and step it belongs to (a
    # secondary's through its registration, kumbukumbu#170).
    use Oneiroi.Event,
      version: 1,
      fields: [
        :id,
        :account_id,
        :resident_id,
        :slug,
        :runtime,
        :tool,
        :summary,
        :role,
        :session_key,
        :turn_ref,
        :delegation_id,
        :household,
        :task,
        :act,
        :nonce_hash
      ]
  end

  defmodule PermissionAnswered do
    # `answered_by` is "witness" (his tap) or "platform" (a secondary's
    # subject that does not resolve, denied with its reason). A tap that
    # comes after the prompt settled or was answered is recorded too, with
    # `reason` naming why it acted on nothing.
    use Oneiroi.Event, version: 1, fields: [:id, :decision, :answered_by, :reason]
  end

  defmodule PermissionSettled do
    # applied | expired | no_such_request | nonce_mismatch | abandoned |
    # answered_at_machine | superseded
    use Oneiroi.Event, version: 1, fields: [:id, :outcome]
  end
end

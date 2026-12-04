defmodule OneiroiWeb.KvasirController do
  @moduledoc """
  The investigator's surface (kvasir#37): an investigator on its own
  machine submits, asks a submission's status, releases a granted buffer
  and reads its mailbox. No bearer and no session: every route sits in
  the router's `webhook` pipeline, and the registered Ed25519 key's
  signature is the authentication, checked by Kvasir itself. Each
  refusal is named by its kind and reveals nothing the buffer holds.
  `OneiroiWeb.KvasirJSON`'s shapes are the contract `sdk/investigator/`
  builds against.
  """
  use OneiroiWeb, :controller

  alias Oneiroi.Kvasir
  alias OneiroiWeb.KvasirJSON
  alias OpenApiSpex.Reference

  tags(["custody"])

  operation(:submit,
    summary:
      "Submit one signed request into custody: held with its buffer id, or the validation refusal by name (kvasir#3, #4)",
    request_body:
      {"the signed request", "application/json",
       %Reference{"$ref": "#/components/schemas/KvasirSignedSubmission"}},
    responses: [
      ok:
        {"the submission's state", "application/json",
         %Reference{"$ref": "#/components/schemas/KvasirSubmissionState"}}
    ]
  )

  def submit(conn, _params) do
    case Kvasir.submit(conn.body_params) do
      {:ok, st} -> json(conn, KvasirJSON.submission(st))
      {:error, e} -> refused(conn, e)
    end
  end

  operation(:submit_batch,
    summary:
      "Submit several signed requests, each alone: one answer a request, in order (kvasir#3, T-C10)",
    request_body:
      {"the signed requests", "application/json",
       %Reference{"$ref": "#/components/schemas/KvasirSubmissionBatch"}},
    responses: [
      ok:
        {"one answer each", "application/json",
         %Reference{"$ref": "#/components/schemas/KvasirBatchResult"}}
    ]
  )

  def submit_batch(conn, _params) do
    case conn.body_params do
      %{"submissions" => [_ | _] = signed} ->
        json(conn, %{results: Enum.map(Kvasir.submit_batch(signed), &one/1)})

      _other ->
        problem(
          conn,
          400,
          :kvasir_submission_malformed,
          :web_kvasir_batch_malformed,
          "a batch is {submissions: [signed submission, ...]}, at least one"
        )
    end
  end

  operation(:status,
    summary:
      "A submission's recorded state and consent progress, on a signed `status` call from the credential that sent it (kvasir#37)",
    request_body:
      {"the signed call", "application/json",
       %Reference{"$ref": "#/components/schemas/KvasirSignedCall"}},
    responses: [
      ok:
        {"the status", "application/json",
         %Reference{"$ref": "#/components/schemas/KvasirStatus"}}
    ]
  )

  def status(conn, _params) do
    case Kvasir.call_status(conn.body_params) do
      {:ok, st} -> json(conn, KvasirJSON.status(st))
      {:error, e} -> refused(conn, e)
    end
  end

  operation(:release,
    summary:
      "Release a granted buffer into its mailbox, on a signed `release` call from the credential whose submission it holds; refused by name while consent is pending, refused, revoked or expired, or the buffer still filling (kvasir#22, #23, #37)",
    parameters: [buffer_id: [in: :path, type: :string]],
    request_body:
      {"the signed call", "application/json",
       %Reference{"$ref": "#/components/schemas/KvasirSignedCall"}},
    responses: [
      ok:
        {"the mailbox", "application/json",
         %Reference{"$ref": "#/components/schemas/KvasirReleased"}}
    ]
  )

  def release(conn, %{"buffer_id" => buffer}) do
    case Kvasir.call_release(conn.body_params, buffer) do
      {:ok, mb} -> json(conn, %{buffer_id: buffer, mailbox: mb})
      {:error, e} -> refused(conn, e)
    end
  end

  operation(:read,
    summary:
      "Read a mailbox: a signed `mailbox.read` call and the grant's credential's signature over `kvasir-mailbox:<mailbox>` (kvasir#23, #37)",
    request_body:
      {"the signed call", "application/json",
       %Reference{"$ref": "#/components/schemas/KvasirSignedCall"}},
    responses: [
      ok:
        {"the released content", "application/json",
         %Reference{"$ref": "#/components/schemas/KvasirMailboxContent"}}
    ]
  )

  def read(conn, _params) do
    case Kvasir.call_read(conn.body_params) do
      {:ok, content} ->
        json(conn, %{mailbox: conn.body_params["call"]["mailbox"], content: content})

      {:error, e} ->
        refused(conn, e)
    end
  end

  defp one({:ok, st}), do: %{ok: KvasirJSON.submission(st)}
  defp one({:error, e}), do: %{error: described(e)}

  # One status a kind: the shape, the key, the clock, the state of the
  # consent, the request's own rule, and the store.
  @statuses %{
    kvasir_submission_malformed: 400,
    kvasir_call_malformed: 400,
    kvasir_credential_unknown: 401,
    kvasir_signature_invalid: 401,
    kvasir_call_stale: 401,
    kvasir_mailbox_denied: 403,
    kvasir_submission_unknown: 404,
    kvasir_buffer_unknown: 404,
    kvasir_no_grant: 404,
    kvasir_nonce_replayed: 409,
    kvasir_submission_reused: 409,
    kvasir_consent_pending: 409,
    kvasir_buffer_pending: 409,
    kvasir_consent_refused: 410,
    kvasir_revoked: 410,
    kvasir_expired: 410,
    kvasir_receipt_unwritten: 503,
    kvasir_reader_absent: 503,
    kvasir_mint_refused: 503,
    kvasir_store_failed: 503,
    kvasir_acceptance_unwritten: 503
  }

  defp refused(conn, e),
    do: conn |> put_status(Map.get(@statuses, e.kind, 422)) |> json(%{error: described(e)})

  # The error body every route carries, with the request's field named
  # when the rule that fired names one (a field's name, never a value).
  defp described(e) do
    error = %{
      kind: Atom.to_string(e.kind),
      site: Atom.to_string(e.site),
      meaning: e.meaning,
      remedy: e.remedy,
      request_id: Keyword.get(Logger.metadata(), :request_id, "unknown")
    }

    case Keyword.get(e.details || [], :field) do
      nil -> error
      field -> Map.put(error, :field, field)
    end
  end
end

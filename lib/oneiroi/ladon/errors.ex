defmodule Oneiroi.Ladon.Errors do
  @moduledoc """
  The system's error kinds (conventions §8): each kind, its meaning and
  its remedy, as `Oneiroi.Ladon.errors/0` registers them. A validation
  refusal names the rule that fired and never the data (db-access-consent
  §4.1, §5.8); every kind here may also be a receipt's reason (ladon#12).
  """

  @doc "Every error kind this system builds, with its meaning and remedy."
  @spec all() :: [tuple()]
  def all do
    [
      {:ladon_submission_malformed,
       "a submission is {request, credential, signature}: the request a JSON object of the closed request language, the signature base64url over its canonical bytes",
       remedy: "send the three fields, the request canonical (Oneiroi.Ladon.Canonical)"},
      {:ladon_credential_unknown,
       "the credential is not registered, or is retired (db-access-consent §3)",
       remedy: "an operator registers the investigator's public key first"},
      {:ladon_signature_invalid,
       "the signature does not verify against the registered credential over the request's canonical bytes (db-access-consent §3)",
       remedy: "sign the canonical bytes of exactly this request with the registered key"},
      {:ladon_field_unknown,
       "the request carries a field the closed request language does not have (db-access-consent §4.1, T-V2)",
       remedy:
         "send only submission, operation, scope, selector, projection, order, limit, form, justification, provider, purpose, disposition, expiry and incident"},
      {:ladon_field_missing, "the request lacks a field the closed request language requires",
       remedy: "send every field; none has a default"},
      {:ladon_operation_unknown,
       "the operation is not in the reviewed registry (db-access-consent §4.1, T-V2)",
       remedy: "name a registered operation; a new need is a new operation, reviewed"},
      {:ladon_value_invalid,
       "a value is outside its field's type or the operation's closed enums: no raw predicate, SQL fragment, function or expression is a value (T-V2)",
       remedy: "send typed values from the operation's own enums"},
      {:ladon_projection_disallowed,
       "a projected column is outside the operation's safe list (db-access-consent §4.1, T-V2)",
       remedy: "project from the operation's safe list"},
      {:ladon_limit_invalid,
       "the row bound is missing or above the operation's own limit (db-access-consent §4.1, T-V3)",
       remedy: "send an explicit limit within the operation's bound"},
      {:ladon_scope_invalid,
       "the scope is exactly one resident's one conversation and a bounded window (db-access-consent §4.1, §5.4)",
       remedy: "name one resident, one session and a window inside the operation's bound"},
      {:ladon_form_unbuilt,
       "only the full form is built; the boolean and span rungs wait on what they answer for each operation (ladon#14)",
       remedy: "ask for full, or wait for the rung to be built"},
      {:ladon_expiry_invalid,
       "the ask's expiry is a future instant, at most 14 days out (db-access-consent §5.6)",
       remedy: "send an ISO 8601 instant in that window"},
      {:ladon_submission_reused,
       "this credential already submitted a different request under that submission id; a changed request is a new submission (T-C9)",
       remedy: "send a new submission id"},
      {:ladon_receipt_unwritten,
       "the receipt could not be written first, so the act did not run: receipts are write-ahead and fail closed (db-access-consent §7, T-P1)",
       remedy: "nothing ran; send the same submission again once the receipts feed writes"},
      {:ladon_receipt_content,
       "a receipt write carried a field or value outside the content-free schema and was refused (db-access-consent §7, T-C6)",
       remedy: "receipts carry ids, digests, enums and instants only"},
      {:ladon_reader_absent,
       "the executor's read-only role, ladon_reader, is not available to the application (ladon#5)",
       remedy: "an operator creates it (systems/ladon.md, the ops steps)"},
      {:ladon_mint_refused,
       "the mint authority would not mint for this submission (db-access-consent §5.2)",
       remedy: "nothing was held; send the same submission again"},
      {:ladon_evaluation_failed,
       "the operation failed inside custody; the failure is content and is held in the buffer, never said before a grant (db-access-consent §5.7)",
       remedy: "nothing to do: the ask goes out as for any other result"},
      {:ladon_store_failed, "the buffer could not be stored, so nothing is held",
       remedy: "send the same submission again; a repeat is a fault to report"}
    ]
  end
end

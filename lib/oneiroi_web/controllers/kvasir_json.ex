defmodule OneiroiWeb.KvasirJSON do
  @moduledoc """
  The investigator's contract with Kvasir (kvasir#37): the signed
  submission, the signed call every later route takes, and what each
  answers. The investigator tool (`sdk/investigator/`) builds against
  these names; the client's types are generated from them.
  """

  alias OpenApiSpex.Schema

  @states ~w(held refused)
  @consents ~w(none pending granted refused revoked expired)

  @doc "The named schemas this module's shapes are, for the document's `components`."
  @spec schemas() :: %{String.t() => Schema.t()}
  def schemas,
    do: %{
      "KvasirSignedSubmission" => signed_submission(),
      "KvasirSubmissionBatch" => batch(),
      "KvasirSubmissionState" => submission_state(),
      "KvasirBatchResult" => batch_result(),
      "KvasirSignedCall" => signed_call(),
      "KvasirStatus" => status(),
      "KvasirReleased" => released(),
      "KvasirMailboxContent" => mailbox_content()
    }

  @doc "What a submission answers: its state, never its evaluation (kvasir#3)."
  @spec submission(map()) :: map()
  def submission(st), do: %{submission: st.submission, state: st.state, buffer_id: st.buffer}

  @doc "A submission's status (kvasir#37)."
  @spec status(map()) :: map()
  def status(st),
    do: %{
      submission: st.submission,
      state: st.state,
      rule: st.rule,
      buffer_id: st.buffer,
      consent: st.consent,
      released: st.released
    }

  defp string(description), do: %Schema{type: :string, description: description}

  defp signature,
    do:
      string(
        "Ed25519 by the registered key, base64url without padding; what it is over is said per shape"
      )

  defp signed_submission do
    %Schema{
      title: "KvasirSignedSubmission",
      description:
        "A request in the closed request language (kvasir#4), signed by the investigator's registered key over its canonical bytes (Kvasir.Canonical: keys sorted, no whitespace, integers only, strings NFC). Idempotent by credential and the request's `submission` id (kvasir#8): no nonce.",
      type: :object,
      additionalProperties: false,
      required: ~w(request credential signature)a,
      properties: %{
        request: %Schema{
          type: :object,
          description:
            "the fourteen fields: submission, operation, scope, selector, projection, order, limit, form, justification, provider, purpose, disposition, expiry, incident"
        },
        credential: string("the credential id the Settings card shows for the key"),
        signature: signature()
      }
    }
  end

  defp batch do
    %Schema{
      title: "KvasirSubmissionBatch",
      description:
        "Several signed submissions, each taken alone: its own submission, buffer, ask and receipts. The batch is packaging, never consent (T-C10).",
      type: :object,
      additionalProperties: false,
      required: ~w(submissions)a,
      properties: %{
        submissions: %Schema{
          type: :array,
          items: %OpenApiSpex.Reference{"$ref": "#/components/schemas/KvasirSignedSubmission"}
        }
      }
    }
  end

  defp submission_state do
    %Schema{
      title: "KvasirSubmissionState",
      description:
        "What custody answers a submission with: the same whatever the evaluation holds (kvasir#3).",
      type: :object,
      additionalProperties: false,
      required: ~w(submission state buffer_id)a,
      properties: %{
        submission: string("the request's own submission id"),
        state: %Schema{type: :string, enum: ["held"]},
        buffer_id: string("the minted buffer id the ask, the release and the mailbox name")
      }
    }
  end

  defp batch_result do
    %Schema{
      title: "KvasirBatchResult",
      description: "One answer a submission, in the batch's order: its state, or its refusal.",
      type: :object,
      additionalProperties: false,
      required: ~w(results)a,
      properties: %{
        results: %Schema{
          type: :array,
          items: %Schema{
            type: :object,
            additionalProperties: false,
            properties: %{
              ok: %OpenApiSpex.Reference{"$ref": "#/components/schemas/KvasirSubmissionState"},
              error: %Schema{
                type: :object,
                description: "the refusal, by its kind, as any route's error body carries it"
              }
            }
          }
        }
      }
    }
  end

  defp signed_call do
    %Schema{
      title: "KvasirSignedCall",
      description:
        "A signed call (kvasir#37): status, release or a mailbox's read. The signature is over the bytes `kvasir-call:` followed by the call's canonical bytes; `at` within KVASIR_CALL_SKEW_SECONDS of the platform's clock, the nonce accepted once a credential.",
      type: :object,
      additionalProperties: false,
      required: ~w(credential signature call)a,
      properties: %{
        credential: string("the credential id the Settings card shows for the key"),
        signature: signature(),
        mailbox_signature:
          string(
            "mailbox.read only: Ed25519 over `kvasir-mailbox:<mailbox>`, base64url, as the mailbox checks it (kvasir#23)"
          ),
        call: %Schema{
          type: :object,
          additionalProperties: false,
          required: ~w(action resident at nonce)a,
          properties: %{
            action: %Schema{type: :string, enum: ~w(status release mailbox.read)},
            resident: string("the resident the submission's scope named"),
            at: %Schema{type: :integer, description: "Unix seconds when signed"},
            nonce: string("16 to 128 of A-Z, a-z, 0-9, _ and -; never sent twice"),
            submission: string("status: the request's submission id"),
            buffer: string("release: the buffer id, the path's"),
            mailbox: string("mailbox.read: the mailbox id the release answered")
          }
        }
      }
    }
  end

  defp status do
    %Schema{
      title: "KvasirStatus",
      description:
        "A submission's recorded state and its consent's progress (kvasir#37): never anything the buffer holds.",
      type: :object,
      additionalProperties: false,
      required: ~w(submission state buffer_id consent released)a,
      properties: %{
        submission: string("the request's submission id"),
        state: %Schema{type: :string, enum: @states},
        rule: %Schema{
          type: :string,
          nullable: true,
          description: "refused: the validation rule's kind"
        },
        buffer_id: %Schema{type: :string, nullable: true},
        consent: %Schema{
          type: :string,
          enum: @consents,
          nullable: true,
          description:
            "none: no ask went out; pending; granted; refused or revoked by a party; expired unanswered"
        },
        released: %Schema{type: :boolean, description: "the mailbox accepted its release"}
      }
    }
  end

  defp released do
    %Schema{
      title: "KvasirReleased",
      description: "A release accepted by the mailbox (kvasir#23): read it from there.",
      type: :object,
      additionalProperties: false,
      required: ~w(buffer_id mailbox)a,
      properties: %{buffer_id: string("the buffer released"), mailbox: string("its mailbox id")}
    }
  end

  defp mailbox_content do
    %Schema{
      title: "KvasirMailboxContent",
      description:
        "The released content, in the form granted (kvasir#36): a status and the rows, a span's pointers or a boolean's bit.",
      type: :object,
      additionalProperties: false,
      required: ~w(mailbox content)a,
      properties: %{
        mailbox: string("the mailbox read"),
        content: %Schema{type: :object, description: "the buffer's payload as granted"}
      }
    }
  end
end

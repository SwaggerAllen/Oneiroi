defmodule Oneiroi.Ladon.Custody do
  @moduledoc """
  The custody service's submission path (db-access-consent §4.2, §12
  steps 1–3, ladon#3): verify, receipt, validate, mint, execute into an
  encrypted buffer, each act behind its receipt.

  1. The signature over the request's canonical bytes is verified
     against the credential registry; one that does not verify is
     refused before anything is held or receipted under a resident.
  2. The same credential and submission id again: the same bytes return
     the state recorded, with nothing re-run (T-C9); different bytes are
     refused (`ladon_submission_reused`).
  3. The request receipt's intent lands first; then validation, the
     signed submission recorded with its outcome, and the outcome
     receipt. A refusal names its rule and stops there (T-V2).
  4. On a pass: the reader's role checked, the mint asked for the
     buffer id (custody never authors it, ladon#7), the prefetch
     intent receipted, the operation run read-only (ladon#5), its
     outcome (rows, or the named evaluation failure) encrypted into the
     write-once buffer, and the prefetch outcome receipted.

  What the investigator is told is the submission's state, which is the
  same whatever the evaluation held: populated, empty and failed runs
  answer alike (§5.7, T-E1). A receipt that cannot be written first
  stops the act behind it (T-P1). The ask, the consent set and the
  release are the next phase's.
  """

  import Ecto.Query, only: [from: 2]

  require Logger

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Ladon.Buffers
  alias Oneiroi.Ladon.Canonical
  alias Oneiroi.Ladon.Credentials
  alias Oneiroi.Ladon.Error
  alias Oneiroi.Ladon.Executor
  alias Oneiroi.Ladon.MintAuthority
  alias Oneiroi.Ladon.Receipts
  alias Oneiroi.Ladon.Request
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @typedoc "What the investigator is told: the submission's state, never the buffer's."
  @type state :: %{submission: String.t(), state: String.t(), buffer: String.t() | nil}

  @doc """
  Takes a signed submission, `%{"request" => map, "credential" => id,
  "signature" => base64url}`. `opts[:receipts]` is the receipts writer
  (a test's unwritable one, T-P1).
  """
  @spec submit(map(), keyword()) :: {:ok, state()} | {:error, Error.t()}
  def submit(signed, opts \\ []) do
    receipts = Keyword.get(opts, :receipts, Receipts)

    with {:ok, s} <- decode(signed),
         :ok <- Credentials.verify(s.credential, s.canonical, s.signature),
         {:ok, resident} <- resident(s.request) do
      case recorded(resident, s) do
        :none -> fresh(resident, s, receipts)
        found -> found
      end
    end
  end

  @doc "Submits each request of a batch alone: the batch is packaging, never consent (§5.5, T-C10)."
  @spec submit_batch([map()], keyword()) :: [{:ok, state()} | {:error, Error.t()}]
  def submit_batch(signed, opts \\ []) when is_list(signed),
    do: Enum.map(signed, &submit(&1, opts))

  @doc "Destroys a buffer for `cause`, behind its receipt (§5.6): the key first, then the record."
  @spec destroy(String.t(), String.t(), String.t(), String.t(), module()) ::
          :ok | {:error, Error.t()}
  def destroy(resident, submission_id, buffer_id, cause, receipts \\ Receipts) do
    base = %{
      submission_id: submission_id,
      buffer_id: buffer_id,
      kind: "destruction",
      actor: "custody"
    }

    with {:ok, intent} <-
           receipts.write(resident, Map.merge(base, %{phase: "intent", cause: cause})) do
      :ok = Buffers.destroy(resident, buffer_id)

      _ =
        receipts.write(
          resident,
          Map.merge(base, %{
            phase: "outcome",
            outcome: "completed",
            cause: cause,
            intent_id: intent
          })
        )

      :ok
    end
  end

  defp fresh(resident, s, receipts) do
    id = Ecto.UUID.generate()
    base = %{submission_id: id, kind: "request", actor: "custody"}

    with {:ok, intent} <- receipts.write(resident, Map.put(base, :phase, "intent")) do
      case Request.validate(s.request) do
        {:ok, req} ->
          digest = Request.validation_digest(s.canonical, req.version)
          held(resident, id, intent, s, req, digest, receipts)

        {:error, error} ->
          :ok =
            record(resident, id, s, %{state: "refused", rule_kind: Atom.to_string(error.kind)})

          _ =
            receipts.write(
              resident,
              Map.merge(base, %{
                phase: "outcome",
                outcome: "refused",
                reason: error.kind,
                intent_id: intent
              })
            )

          {:error, error}
      end
    end
  end

  defp held(resident, id, intent, s, req, digest, receipts) do
    base = %{submission_id: id, actor: "custody"}

    with :ok <- reader(),
         {:ok, buffer} <-
           MintAuthority.mint(
             %{
               canonical: s.canonical,
               signature: s.signature,
               credential: s.credential,
               digest: digest
             },
             id
           ),
         :ok <-
           record(resident, id, s, %{
             state: "held",
             operation_version: req.version,
             validation_digest: digest,
             buffer_id: buffer
           }),
         {:ok, _} <-
           receipts.write(
             resident,
             Map.merge(base, %{
               kind: "request",
               phase: "outcome",
               outcome: "validated",
               intent_id: intent
             })
           ),
         {:ok, pre} <-
           receipts.write(
             resident,
             Map.merge(base, %{
               kind: "prefetch",
               phase: "intent",
               buffer_id: buffer,
               form: req.form
             })
           ) do
      outcome = Executor.run(req.op, req.run)

      payload =
        case outcome do
          {:ok, rows} -> %{"status" => "ok", "form" => req.form, "rows" => rows}
          {:failed, why} -> %{"status" => "failed", "failure" => why}
        end

      stored =
        Buffers.store(resident, %{
          buffer_id: buffer,
          submission_id: id,
          expires_at: req.expiry,
          payload: payload,
          at: Clock.now()
        })

      done = if stored == :ok, do: "completed", else: "failed"

      _ =
        receipts.write(
          resident,
          Map.merge(base, %{
            kind: "prefetch",
            phase: "outcome",
            outcome: done,
            buffer_id: buffer,
            form: req.form,
            intent_id: pre
          })
        )

      if stored == :ok,
        do: {:ok, %{submission: s.request["submission"], state: "held", buffer: buffer}},
        else: {:error, Error.new(:ladon_store_failed, :ladon_custody_store)}
    else
      {:error, error} ->
        _ =
          receipts.write(
            resident,
            Map.merge(base, %{
              kind: "request",
              phase: "outcome",
              outcome: "failed",
              reason: error.kind,
              intent_id: intent
            })
          )

        {:error, error}
    end
  end

  defp reader do
    if Executor.reader?(),
      do: :ok,
      else: {:error, Error.new(:ladon_reader_absent, :ladon_custody_reader)}
  end

  # The signed submission, recorded once with its outcome (the table
  # refuses an UPDATE): the bytes the receipts render from.
  defp record(resident, id, s, fields) do
    Scope.resident(resident, fn ->
      Repo.insert_all("ladon_submission", [
        Map.merge(
          %{
            id: dump(id),
            resident_id: dump(resident),
            credential_id: s.credential,
            submission_ref: s.request["submission"],
            canonical: s.canonical,
            signature: s.signature,
            submitted_at: Clock.now()
          },
          fields
        )
      ])
    end)

    :ok
  end

  # The same credential and submission id seen before (T-C9).
  defp recorded(resident, s) do
    ref = s.request["submission"]

    found =
      Scope.resident(resident, fn ->
        Repo.one(
          from(x in "ladon_submission",
            where: x.credential_id == ^s.credential and x.submission_ref == ^ref,
            select: %{
              canonical: x.canonical,
              state: x.state,
              rule: x.rule_kind,
              buffer: x.buffer_id
            }
          )
        )
      end)

    cond do
      is_nil(found) ->
        :none

      found.canonical != s.canonical ->
        {:error, Error.new(:ladon_submission_reused, :ladon_custody_recorded)}

      found.state == "refused" ->
        {:error, Error.new(String.to_existing_atom(found.rule), :ladon_custody_recorded_2)}

      true ->
        {:ok, %{submission: ref, state: found.state, buffer: found.buffer}}
    end
  end

  defp decode(%{"request" => req, "credential" => cred, "signature" => sig})
       when is_map(req) and is_binary(cred) and is_binary(sig) do
    with {:ok, canonical} <- Canonical.encode(req),
         {:ok, signature} <- Base.url_decode64(sig, padding: false) do
      {:ok, %{request: req, credential: cred, canonical: canonical, signature: signature}}
    else
      _ -> {:error, Error.new(:ladon_submission_malformed, :ladon_custody_decode)}
    end
  end

  defp decode(_other),
    do: {:error, Error.new(:ladon_submission_malformed, :ladon_custody_decode_2)}

  # The resident the receipts belong to, read from the signed scope; a
  # scope too malformed to name one is refused before any receipt.
  defp resident(%{"scope" => %{"resident" => r}}) when is_binary(r) do
    case Ecto.UUID.cast(r) do
      {:ok, ^r} -> {:ok, r}
      _ -> {:error, Error.new(:ladon_scope_invalid, :ladon_custody_resident)}
    end
  end

  defp resident(_other), do: {:error, Error.new(:ladon_scope_invalid, :ladon_custody_resident_2)}

  defp dump(id) do
    {:ok, bin} = Ecto.UUID.dump(id)
    bin
  end
end

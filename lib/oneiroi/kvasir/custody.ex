defmodule Oneiroi.Kvasir.Custody do
  @moduledoc """
  The custody service's submission path (db-access-consent §4.2, §12
  steps 1–3, kvasir#3): verify, receipt, validate, mint, execute into an
  encrypted buffer, each act behind its receipt.

  1. The signature over the request's canonical bytes is verified
     against the credential registry; one that does not verify is
     refused before anything is held or receipted under a resident.
  2. The same credential and submission id again: the same bytes return
     the state recorded, with nothing re-run (T-C9); different bytes are
     refused (`kvasir_submission_reused`).
  3. The request receipt's intent lands first; then validation, the
     signed submission recorded with its outcome, and the outcome
     receipt. A refusal names its rule and stops there (T-V2).
  4. On a pass: the reader's role checked, the mint asked for the
     buffer id (custody never authors it, kvasir#7), the prefetch
     intent receipted, the operation run read-only (kvasir#5), its
     outcome (rows, or the named evaluation failure) encrypted into the
     write-once buffer, and the prefetch outcome receipted.

  What the investigator is told is the submission's state, which is the
  same whatever the evaluation held: populated, empty and failed runs
  answer alike (§5.7, T-E1). A receipt that cannot be written first
  stops the act behind it (T-P1). The ask, the consent set and the
  release are the next phase's.
  """

  import Ecto.Query, only: [from: 2]
  import Oneiroi.Scope, only: [tenant: 0]

  require Logger

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Kvasir.Canonical
  alias Oneiroi.Kvasir.Credentials
  alias Oneiroi.Kvasir.Destruction
  alias Oneiroi.Kvasir.Door
  alias Oneiroi.Kvasir.Error
  alias Oneiroi.Kvasir.Executor
  alias Oneiroi.Kvasir.Independence
  alias Oneiroi.Kvasir.Letters
  alias Oneiroi.Kvasir.MintAuthority
  alias Oneiroi.Kvasir.Prefetch
  alias Oneiroi.Kvasir.Receipts
  alias Oneiroi.Kvasir.Request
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
  def submit(signed, opts \\ []), do: Independence.as(:custody, fn -> take(signed, opts) end)

  defp take(signed, opts) do
    receipts = Keyword.get(opts, :receipts, Receipts)

    with {:ok, s} <- decode(signed),
         :ok <- Credentials.verify(s.credential, s.canonical, s.signature),
         {:ok, resident} <- resident(s.request) do
      case recorded(resident, s) do
        :none -> fresh(resident, s, receipts, opts)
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
  defdelegate destroy(resident, submission_id, buffer_id, cause, receipts \\ Receipts),
    to: Destruction

  @doc """
  A buffer whose key is gone (a restart, kvasir#10): destroyed as
  `key_lost`, its ask ended, each party told why. Andrew, 2026-12-03:
  "we can afford the key lost on restart cost."
  """
  @spec key_lost(String.t(), String.t(), module()) :: :ok
  def key_lost(resident, buffer, letters \\ Letters),
    do: Independence.as(:custody, fn -> lost(resident, buffer, letters) end)

  defp lost(resident, buffer, letters) do
    sub =
      Scope.resident(resident, fn ->
        Repo.one(
          from(b in "kvasir_buffer",
            where: ^tenant(),
            where: b.buffer_id == ^buffer,
            select: type(b.submission_id, :binary_id)
          )
        )
      end)

    if sub do
      _ = destroy(resident, sub, buffer, "key_lost")

      if Door.asks(resident, buffer) != [],
        do:
          letters.deliver(
            resident,
            "The ask on buffer #{buffer} has ended: its key was lost when the platform restarted, so nothing can be released and what custody held is destroyed. Nothing was released. A new request would be a new ask."
          )
    end

    :ok
  end

  defp fresh(resident, s, receipts, opts) do
    id = Ecto.UUID.generate()
    base = %{submission_id: id, kind: "request", actor: "custody"}

    with {:ok, intent} <- receipts.write(resident, Map.put(base, :phase, "intent")) do
      case Request.validate(s.request) do
        {:ok, req} ->
          digest = Request.validation_digest(s.canonical, req.version)
          _ = repeat(resident, id, s, receipts)

          resident
          |> held(id, intent, s, req, digest, receipts)
          |> asked(resident, id, opts)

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

  # The ask goes out for every held submission, whatever the evaluation
  # held (§5.7); what the investigator is told does not depend on it,
  # nor on the door (kvasir#19).
  defp asked({:ok, _state} = held, resident, id, opts) do
    _ = Door.ask(resident, id, letters: Keyword.get(opts, :letters, Letters))
    held
  end

  defp asked(refused, _resident, _id, _opts), do: refused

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
      # Answered now, evaluated in the background (kvasir#34, Andrew's
      # q10 ruling): the investigator never waits on the evaluation.
      job = %{
        "resident_id" => resident,
        "submission_id" => id,
        "buffer_id" => buffer,
        "intent_id" => pre
      }

      :ok = Prefetch.start(job, receipts)
      {:ok, %{submission: s.request["submission"], state: "held", buffer: buffer}}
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

  # A request this credential sent before, as a new submission (another
  # id, the same request otherwise), is receipted as the repeat it is,
  # visible and never silent (§3, T-C8).
  defp repeat(resident, id, s, receipts) do
    shape = Map.delete(s.request, "submission")

    earlier =
      Scope.resident(resident, fn ->
        Repo.all(
          from(x in "kvasir_submission",
            where: ^tenant(),
            where: x.credential_id == ^s.credential,
            select: x.canonical
          )
        )
      end)

    if Enum.any?(earlier, &same_shape?(&1, shape)),
      do:
        receipts.write(resident, %{
          submission_id: id,
          kind: "repeat",
          phase: "outcome",
          outcome: "completed",
          actor: "custody"
        })
  end

  defp same_shape?(bytes, shape) do
    case Jason.decode(bytes) do
      {:ok, r} -> Map.delete(r, "submission") == shape
      _ -> false
    end
  end

  defp reader do
    if Executor.reader?(),
      do: :ok,
      else: {:error, Error.new(:kvasir_reader_absent, :kvasir_custody_reader)}
  end

  # The signed submission, recorded once with its outcome (the table
  # refuses an UPDATE): the bytes the receipts render from.
  defp record(resident, id, s, fields) do
    Scope.resident(resident, fn ->
      Repo.insert_all("kvasir_submission", [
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

  @doc """
  The state recorded for a credential's submission id under a resident,
  read only (kvasir#37): `%{submission, state, rule, buffer}`, the
  validation rule when it was refused, or `:none`. What the submission
  path answers a repeat with (kvasir#8), with nothing re-run.
  """
  @spec state(String.t(), String.t(), String.t()) ::
          %{
            submission: String.t(),
            state: String.t(),
            rule: String.t() | nil,
            buffer: String.t() | nil
          }
          | :none
  def state(resident, credential, ref) do
    Independence.as(:custody, fn ->
      case lookup(resident, credential, ref) do
        nil -> :none
        found -> %{submission: ref, state: found.state, rule: found.rule, buffer: found.buffer}
      end
    end)
  end

  @doc "Whether `buffer` was held for one of `credential`'s submissions under `resident` (kvasir#37)."
  @spec held_for?(String.t(), String.t(), String.t()) :: boolean()
  def held_for?(resident, credential, buffer) do
    Independence.as(:custody, fn ->
      Scope.resident(resident, fn ->
        Repo.exists?(
          from(x in "kvasir_submission",
            where: ^tenant(),
            where: x.credential_id == ^credential and x.buffer_id == ^buffer
          )
        )
      end)
    end)
  end

  defp lookup(resident, credential, ref) do
    Scope.resident(resident, fn ->
      Repo.one(
        from(x in "kvasir_submission",
          where: ^tenant(),
          where: x.credential_id == ^credential and x.submission_ref == ^ref,
          select: %{
            canonical: x.canonical,
            state: x.state,
            rule: x.rule_kind,
            buffer: x.buffer_id
          }
        )
      )
    end)
  end

  # The same credential and submission id seen before (T-C9).
  defp recorded(resident, s) do
    ref = s.request["submission"]
    found = lookup(resident, s.credential, ref)

    cond do
      is_nil(found) ->
        :none

      found.canonical != s.canonical ->
        {:error, Error.new(:kvasir_submission_reused, :kvasir_custody_recorded)}

      found.state == "refused" ->
        {:error, Error.new(String.to_existing_atom(found.rule), :kvasir_custody_recorded_2)}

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
      _ -> {:error, Error.new(:kvasir_submission_malformed, :kvasir_custody_decode)}
    end
  end

  defp decode(_other),
    do: {:error, Error.new(:kvasir_submission_malformed, :kvasir_custody_decode_2)}

  # The resident the receipts belong to, read from the signed scope; a
  # scope too malformed to name one is refused before any receipt.
  defp resident(%{"scope" => %{"resident" => r}}) when is_binary(r) do
    case Ecto.UUID.cast(r) do
      {:ok, ^r} -> {:ok, r}
      _ -> {:error, Error.new(:kvasir_scope_invalid, :kvasir_custody_resident)}
    end
  end

  defp resident(_other),
    do: {:error, Error.new(:kvasir_scope_invalid, :kvasir_custody_resident_2)}

  defp dump(id) do
    {:ok, bin} = Ecto.UUID.dump(id)
    bin
  end
end

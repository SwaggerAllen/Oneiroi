defmodule Oneiroi.Kvasir.Calls do
  @moduledoc """
  The investigator's signed calls after submission (kvasir#37): the
  status of a submission, the release of a buffer and the read of a
  mailbox, each reached over HTTP by an investigator with no bearer and
  no session. The registered Ed25519 key is the authentication.

  A call is `%{"credential" => id, "signature" => base64url, "call" =>
  map}`. The call names its `action`, the `resident` the submission's
  scope named, `at` (Unix seconds, an integer) and a `nonce`, with the
  action's own fields. The signature is over `kvasir-call:` followed by
  the call's canonical bytes (`Kvasir.Canonical`): the prefix keeps a
  call's signature from ever verifying as a request's, or as a
  mailbox's (`kvasir-mailbox:`).

  Checked in this order, each refusal named:
  1. the shape (`kvasir_call_malformed`);
  2. the signature against the registry (`kvasir_credential_unknown`,
     `kvasir_signature_invalid`);
  3. `at` within `KVASIR_CALL_SKEW_SECONDS` of the clock
     (`kvasir_call_stale`);
  4. the nonce never seen for this credential (`kvasir_nonce_replayed`),
     recorded in `kvasir_nonce` by the registry, which drops this
     credential's nonces older than twice the skew as it goes.

  Submission itself signs no nonce: it is idempotent by credential and
  submission id already (kvasir#8).

  What each call answers reveals no content (kvasir#3): the status is
  the submission's recorded state and the consent's progress, never the
  evaluation's outcome; a buffer or submission that is not this
  credential's answers as one that does not exist.
  """

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Kvasir.Attestation
  alias Oneiroi.Kvasir.Canonical
  alias Oneiroi.Kvasir.Credentials
  alias Oneiroi.Kvasir.Custody
  alias Oneiroi.Kvasir.Door
  alias Oneiroi.Kvasir.Error
  alias Oneiroi.Kvasir.Grants
  alias Oneiroi.Kvasir.Independence
  alias Oneiroi.Kvasir.Mailbox
  alias Oneiroi.Kvasir.Release
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @prefix "kvasir-call:"
  @actions %{
    "status" => ~w(submission),
    "release" => ~w(buffer),
    "mailbox.read" => ~w(mailbox)
  }
  @common ~w(action resident at nonce)

  @typedoc "A submission's status: its recorded state and the consent's progress, never content."
  @type status :: %{
          submission: String.t(),
          state: String.t(),
          rule: String.t() | nil,
          buffer: String.t() | nil,
          consent: String.t() | nil,
          released: boolean()
        }

  @doc "The bytes a call's signature is over: the prefix, then the call's canonical bytes."
  @spec signed_bytes(map()) :: {:ok, binary()} | :error
  def signed_bytes(call) do
    with {:ok, bytes} <- Canonical.encode(call), do: {:ok, @prefix <> bytes}
  end

  @doc "A submission's status, for the credential that sent it."
  @spec status(map()) :: {:ok, status()} | {:error, Error.t()}
  def status(envelope) do
    with {:ok, c} <- verified(envelope, "status") do
      case Custody.state(c.resident, c.credential, c.call["submission"]) do
        :none ->
          {:error, Error.new(:kvasir_submission_unknown, :kvasir_calls_status)}

        st ->
          {:ok, Map.merge(st, progress(c.resident, st.buffer))}
      end
    end
  end

  @doc "Releases a buffer this credential's submission was held under: the mailbox id, or the named refusal."
  @spec release(map(), String.t() | nil) :: {:ok, String.t()} | {:error, Error.t()}
  def release(envelope, buffer \\ nil) do
    with {:ok, c} <- verified(envelope, "release"),
         :ok <- same(buffer, c.call["buffer"]),
         :ok <- owned(c) do
      case Release.release(c.resident, c.call["buffer"]) do
        {:ok, mb} -> {:ok, mb}
        {:error, %{kind: :kvasir_no_grant} = e} -> {:error, why(c.resident, c.call["buffer"], e)}
        {:error, e} -> {:error, e}
      end
    end
  end

  @doc """
  Reads a mailbox: the call signed as any other, and the mailbox's own
  signature over `kvasir-mailbox:<mailbox>` as `Mailbox.read/4` checks
  it (kvasir#23). The content decoded: the mailbox holds the buffer's
  canonical JSON.
  """
  @spec read(map()) :: {:ok, map()} | {:error, Error.t()}
  def read(envelope) do
    with {:ok, c} <- verified(envelope, "mailbox.read"),
         {:ok, sig} <- decode_sig(envelope["mailbox_signature"]) do
      with {:ok, bytes} <- Mailbox.read(c.resident, c.call["mailbox"], c.credential, sig),
           do: {:ok, Jason.decode!(bytes)}
    end
  end

  # ---- the check every call passes ----

  defp verified(envelope, action) do
    with {:ok, c} <- shape(envelope, action),
         :ok <- Credentials.verify(c.credential, c.bytes, c.signature),
         :ok <- fresh(c.call["at"]),
         :ok <- once(c.credential, c.call["nonce"]) do
      {:ok, c}
    end
  end

  defp shape(%{"credential" => cred, "signature" => sig, "call" => %{} = call}, action)
       when is_binary(cred) do
    fields = Map.fetch!(@actions, action)

    with true <- call["action"] == action,
         true <- Enum.sort(Map.keys(call)) == Enum.sort(@common ++ fields),
         true <- is_integer(call["at"]),
         true <- nonce?(call["nonce"]),
         {:ok, resident} <- resident(call["resident"]),
         true <- Enum.all?(fields, &id?(call[&1])),
         {:ok, signature} <- decode_sig(sig),
         {:ok, bytes} <- signed_bytes(call) do
      {:ok,
       %{credential: cred, signature: signature, call: call, bytes: bytes, resident: resident}}
    else
      _ -> {:error, Error.new(:kvasir_call_malformed, :kvasir_calls_shape)}
    end
  end

  defp shape(_other, _action),
    do: {:error, Error.new(:kvasir_call_malformed, :kvasir_calls_shape_2)}

  defp nonce?(n), do: is_binary(n) and Regex.match?(~r/\A[A-Za-z0-9_-]{16,128}\z/, n)
  defp id?(v), do: is_binary(v) and Regex.match?(~r/\A[A-Za-z0-9_.:-]{1,128}\z/, v)

  defp resident(r) when is_binary(r) do
    case Ecto.UUID.cast(r) do
      {:ok, ^r} -> {:ok, r}
      _ -> :error
    end
  end

  defp resident(_other), do: :error

  defp decode_sig(sig) when is_binary(sig) do
    case Base.url_decode64(sig, padding: false) do
      {:ok, bytes} -> {:ok, bytes}
      :error -> {:error, Error.new(:kvasir_call_malformed, :kvasir_calls_signature)}
    end
  end

  defp decode_sig(_other),
    do: {:error, Error.new(:kvasir_call_malformed, :kvasir_calls_signature_2)}

  defp skew, do: Oneiroi.Config.fetch!(:kvasir, :call_skew)

  defp fresh(at) do
    if abs(DateTime.to_unix(Clock.now()) - at) <= skew(),
      do: :ok,
      else: {:error, Error.new(:kvasir_call_stale, :kvasir_calls_stale)}
  end

  # The nonce recorded once a credential, by the registry (kvasir#37):
  # this credential's nonces past twice the skew dropped first, since a
  # call that old is refused as stale before its nonce is looked at.
  defp once(credential, nonce) do
    now = Clock.now()
    horizon = DateTime.add(now, -2 * skew())

    {n, _} =
      Independence.as(:registry, fn ->
        Scope.platform(fn ->
          Repo.delete_all(
            from(x in "kvasir_nonce",
              where: x.credential_id == ^credential and x.seen_at < ^horizon
            )
          )

          Repo.insert_all(
            "kvasir_nonce",
            [%{credential_id: credential, nonce: nonce, seen_at: now}],
            on_conflict: :nothing
          )
        end)
      end)

    if n == 1, do: :ok, else: {:error, Error.new(:kvasir_nonce_replayed, :kvasir_calls_nonce)}
  end

  # ---- what the answers carry ----

  defp same(nil, _signed), do: :ok
  defp same(path, path), do: :ok
  defp same(_path, _signed), do: {:error, Error.new(:kvasir_call_malformed, :kvasir_calls_buffer)}

  defp owned(c) do
    if Custody.held_for?(c.resident, c.credential, c.call["buffer"]),
      do: :ok,
      else: {:error, Error.new(:kvasir_buffer_unknown, :kvasir_calls_owned)}
  end

  # No grant: why, by the consent's progress, never by anything the
  # buffer holds. A buffer with no ask at all stays `kvasir_no_grant`.
  defp why(resident, buffer, no_grant) do
    case progress(resident, buffer).consent do
      "pending" -> Error.new(:kvasir_consent_pending, :kvasir_calls_pending)
      "refused" -> Error.new(:kvasir_consent_refused, :kvasir_calls_refused)
      "expired" -> Error.new(:kvasir_expired, :kvasir_calls_expired)
      "revoked" -> Error.new(:kvasir_revoked, :kvasir_calls_revoked)
      _other -> no_grant
    end
  end

  # The consent's progress on a buffer: none (no ask went out), pending,
  # granted, refused, revoked or expired; and whether the mailbox
  # accepted its release. Read as custody and the mailbox, each its own.
  defp progress(_resident, nil), do: %{consent: nil, released: false}

  defp progress(resident, buffer) do
    Independence.as(:custody, fn ->
      asks = Door.asks(resident, buffer)
      kinds = MapSet.new(Attestation.of(resident, buffer), & &1.kind)
      granted = match?({:ok, _}, Grants.fetch(resident, buffer))

      consent =
        cond do
          asks == [] -> "none"
          MapSet.member?(kinds, "revocation") -> "revoked"
          MapSet.member?(kinds, "refusal") -> "refused"
          granted -> "granted"
          Enum.any?(asks, &(DateTime.compare(&1.expires_at, Clock.now()) != :gt)) -> "expired"
          true -> "pending"
        end

      %{consent: consent, released: Mailbox.accepted?(resident, buffer)}
    end)
  end
end

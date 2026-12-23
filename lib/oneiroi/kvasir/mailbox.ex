defmodule Oneiroi.Kvasir.Mailbox do
  @moduledoc """
  The mailbox system (db-access-consent §4.4, §5.9–5.11, kvasir#23–#24):
  the only acceptor of releases, and acceptance is the single
  linearization point. A release completes here and nowhere earlier.

  Acceptance runs under a per-buffer advisory lock, so a race with a
  revocation is decided by order, never by a tie. Its steps:
  1. Validate the token against the gate's live ledger.
  2. Check that no revocation has landed.
  3. Read the buffer's binding through the verification interface.
  4. Check the delivered bytes against its digest.
  5. Write its acceptance receipt and its own evidence record
     (`kvasir_acceptance`), both before the release completes.
  6. Store the release in a per-grant mailbox and end the token.

  Any failure kills the token and is receipted:
  - `kvasir_token_invalid`
  - `kvasir_revoked`, receipted as revoked-in-flight
  - `kvasir_digest_mismatch`
  - `kvasir_acceptance_unwritten`: an acceptance that cannot write its
    record does not complete (T-P1).

  The mailbox is per grant and per incident:
  - Its items are encrypted under a key of their own in `KeyStore`.
  - The investigator reads one by signing for it with the grant's
    credential.
  - `purge/2` at incident close deletes them and their keys.
  - Nothing it holds is embedded, ranked or fed to any other subsystem
    (§5.11a, T-C7).
  """

  import Ecto.Query, only: [from: 2]
  import Oneiroi.Scope, only: [tenant: 0]

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Kvasir.Buffers
  alias Oneiroi.Kvasir.Canonical
  alias Oneiroi.Kvasir.Credentials
  alias Oneiroi.Kvasir.Error
  alias Oneiroi.Kvasir.Gate
  alias Oneiroi.Kvasir.Grants
  alias Oneiroi.Kvasir.Independence
  alias Oneiroi.Kvasir.KeyStore
  alias Oneiroi.Kvasir.Receipts
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @aad "kvasir-mailbox-v1"

  @doc "Accepts one delivery: `:ok` once complete, or the refusal (the token dead, the attempt receipted)."
  @spec accept(String.t(), map(), keyword()) :: :ok | {:error, Error.t()}
  def accept(
        resident,
        %{token: token, mailbox: mb, buffer: buffer, bytes: bytes, grant: g},
        opts \\ []
      ) do
    receipts = Keyword.get(opts, :receipts, Receipts)
    base = %{submission_id: g.submission_id, buffer_id: buffer, actor: "mailbox"}

    Independence.as(:mailbox, fn ->
      Repo.checkout(fn ->
        Repo.query!("SELECT pg_advisory_lock(hashtext($1))", ["kvasir:" <> buffer])

        try do
          with :ok <- token(resident, token, buffer, mb),
               :ok <- unrevoked(resident, buffer, receipts, base),
               :ok <- digest(resident, buffer, bytes),
               :ok <-
                 record(
                   resident,
                   %{base: base, token: token, mb: mb, bytes: bytes, g: g},
                   receipts
                 ) do
            Gate.close(resident, token, buffer, mb, "consumed")
          else
            {:error, error} ->
              :ok = Gate.close(resident, token, buffer, mb, "refused")

              if error.kind != :kvasir_revoked,
                do:
                  receipts.write(
                    resident,
                    Map.merge(base, %{
                      kind: "denied",
                      phase: "outcome",
                      outcome: "refused",
                      reason: error.kind
                    })
                  )

              {:error, error}
          end
        after
          Repo.query!("SELECT pg_advisory_unlock(hashtext($1))", ["kvasir:" <> buffer])
        end
      end)
    end)
  end

  defp token(resident, token, buffer, mb) do
    if Gate.live?(resident, token, buffer, mb),
      do: :ok,
      else: {:error, Error.new(:kvasir_token_invalid, :kvasir_mailbox_token)}
  end

  defp unrevoked(resident, buffer, receipts, base) do
    if Grants.revoked?(resident, buffer) do
      _ =
        receipts.write(
          resident,
          Map.merge(base, %{kind: "revocation", phase: "outcome", outcome: "revoked_in_flight"})
        )

      {:error, Error.new(:kvasir_revoked, :kvasir_mailbox_revoked)}
    else
      :ok
    end
  end

  defp digest(resident, buffer, bytes) do
    case Buffers.binding(resident, buffer) do
      {:ok, %{digest: d}} ->
        if Canonical.digest(bytes) == d,
          do: :ok,
          else: {:error, Error.new(:kvasir_digest_mismatch, :kvasir_mailbox_digest)}

      :none ->
        {:error, Error.new(:kvasir_digest_mismatch, :kvasir_mailbox_no_binding)}
    end
  end

  # The acceptance record, write-ahead: to the receipts feed and to the
  # mailbox's own evidence store, both before the release completes.
  defp record(resident, %{base: base, token: token, mb: mb, bytes: bytes, g: g}, receipts) do
    with {:ok, intent} <-
           receipts.write(resident, Map.merge(base, %{kind: "acceptance", phase: "intent"})),
         :ok <- evidence(resident, g.buffer_id, mb, Gate.hash(token), Canonical.digest(bytes)),
         :ok <- store(resident, mb, g, bytes),
         {:ok, _} <-
           receipts.write(
             resident,
             Map.merge(base, %{
               kind: "acceptance",
               phase: "outcome",
               outcome: "completed",
               intent_id: intent
             })
           ) do
      :ok
    else
      _ -> {:error, Error.new(:kvasir_acceptance_unwritten, :kvasir_mailbox_record)}
    end
  end

  defp evidence(resident, buffer, mb, token_hash, digest) do
    boxed(resident, fn ->
      Repo.insert_all("kvasir_acceptance", [
        %{
          id: dump(Ecto.UUID.generate()),
          resident_id: dump(resident),
          buffer_id: buffer,
          mailbox_id: mb,
          token_hash: token_hash,
          content_digest: digest,
          accepted_at: Clock.now()
        }
      ])
    end)

    :ok
  rescue
    error -> {:error, Error.caught(:kvasir_acceptance_unwritten, :kvasir_mailbox_evidence, error)}
  end

  defp store(resident, mb, g, bytes) do
    {:ok, key} = KeyStore.put_new("mailbox:" <> mb)
    iv = :crypto.strong_rand_bytes(12)
    {cipher, tag} = :crypto.crypto_one_time_aead(:aes_256_gcm, key, iv, bytes, @aad, true)

    boxed(resident, fn ->
      Repo.insert_all("kvasir_mailbox_item", [
        %{
          mailbox_id: mb,
          resident_id: dump(resident),
          buffer_id: g.buffer_id,
          credential_id: g.credential_id,
          incident: g.incident,
          ciphertext: cipher,
          iv: iv,
          tag: tag,
          delivered_at: Clock.now()
        }
      ])
    end)

    :ok
  end

  @doc "Whether a buffer's release was accepted: the mailbox's evidence store, read."
  @spec accepted?(String.t(), String.t()) :: boolean()
  def accepted?(resident, buffer) do
    boxed(resident, fn ->
      Repo.exists?(
        from(a in "kvasir_acceptance", where: ^tenant(), where: a.buffer_id == ^buffer)
      )
    end)
  end

  @doc """
  The investigator reads a mailbox: its signature over
  `kvasir-mailbox:<mailbox>`, by the grant's own credential.
  """
  @spec read(String.t(), String.t(), String.t(), binary()) ::
          {:ok, binary()} | {:error, Error.t()}
  def read(resident, mb, credential, signature) do
    item =
      boxed(resident, fn ->
        Repo.one(
          from(i in "kvasir_mailbox_item",
            where: ^tenant(),
            where: i.mailbox_id == ^mb,
            select: %{
              credential_id: i.credential_id,
              ciphertext: i.ciphertext,
              iv: i.iv,
              tag: i.tag
            }
          )
        )
      end)

    with %{credential_id: ^credential} <- item,
         :ok <- Credentials.verify(credential, "kvasir-mailbox:" <> mb, signature),
         {:ok, key} <- KeyStore.fetch("mailbox:" <> mb),
         plain when is_binary(plain) <-
           :crypto.crypto_one_time_aead(
             :aes_256_gcm,
             key,
             item.iv,
             item.ciphertext,
             @aad,
             item.tag,
             false
           ) do
      {:ok, plain}
    else
      _ -> {:error, Error.new(:kvasir_mailbox_denied, :kvasir_mailbox_read)}
    end
  end

  @doc "Purges an incident's mailboxes at its close: the items and their keys (§5.11a)."
  @spec purge(String.t(), String.t()) :: non_neg_integer()
  def purge(resident, incident) do
    boxed(resident, fn ->
      ids =
        Repo.all(
          from(i in "kvasir_mailbox_item",
            where: ^tenant(),
            where: i.incident == ^incident,
            select: i.mailbox_id
          )
        )

      Enum.each(ids, &KeyStore.destroy("mailbox:" <> &1))

      {n, _} =
        Repo.delete_all(
          from(i in "kvasir_mailbox_item", where: ^tenant(), where: i.incident == ^incident)
        )

      n
    end)
  end

  defp dump(id) do
    {:ok, bin} = Ecto.UUID.dump(id)
    bin
  end

  # The mailbox system's own role and pool (kvasir#17).
  defp boxed(resident, fun),
    do: Independence.as(:mailbox, fn -> Scope.resident(resident, fun) end)
end

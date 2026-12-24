defmodule Oneiroi.Kvasir.Buffers do
  @moduledoc """
  The buffer store (db-access-consent §5.1–5.3, kvasir#9): one buffer per
  request, its evaluated outcome encrypted under a per-buffer key
  (AES-256-GCM, the key in `KeyStore`, never here), and the write-once
  record of buffer id, content digest and ciphertext as one binding: the
  table refuses every UPDATE, so no metadata rewrite and no re-pointing
  (T-C13).

  Its reach is custody's. The one exception is `binding/2`, the
  verification interface: the record's id and content digest and
  nothing else, no enumeration, no ciphertext, no write (§5.3, T-C1),
  for the mailbox system's token check when it is built.
  """

  import Ecto.Query, only: [from: 2]
  import Oneiroi.Scope, only: [tenant: 0]

  alias Oneiroi.Kvasir.Canonical
  alias Oneiroi.Kvasir.Error
  alias Oneiroi.Kvasir.Independence
  alias Oneiroi.Kvasir.KeyStore
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @aad "kvasir-buffer-v1"

  @doc "Encrypts `payload` (its canonical bytes) into a new buffer under `buffer_id`."
  @spec store(String.t(), map()) :: :ok | {:error, term()}
  def store(resident_id, %{
        buffer_id: id,
        submission_id: sub,
        expires_at: exp,
        payload: payload,
        at: at
      }) do
    {:ok, plain} = Canonical.encode(payload)
    {:ok, key} = KeyStore.put_new(id)
    iv = :crypto.strong_rand_bytes(12)
    {cipher, tag} = :crypto.crypto_one_time_aead(:aes_256_gcm, key, iv, plain, @aad, true)

    Scope.resident(resident_id, fn ->
      Repo.insert_all("kvasir_buffer", [
        %{
          buffer_id: id,
          submission_id: dump(sub),
          resident_id: dump(resident_id),
          content_digest: Canonical.digest(plain),
          ciphertext: cipher,
          iv: iv,
          tag: tag,
          created_at: at,
          expires_at: exp
        }
      ])
    end)

    :ok
  rescue
    error ->
      _ = KeyStore.destroy(id)
      {:error, Error.caught(:kvasir_store_failed, :kvasir_buffers_store, error)}
  end

  @doc """
  The verification interface (§5.3): the write-once record's binding,
  buffer id and content digest, for one named buffer; nothing else.
  """
  @spec binding(String.t(), String.t()) ::
          {:ok, %{buffer_id: String.t(), digest: String.t()}} | :none
  def binding(resident_id, buffer_id),
    do: Independence.within(:custody, fn -> do_binding(resident_id, buffer_id) end)

  defp do_binding(resident_id, buffer_id) do
    case Scope.resident(resident_id, fn ->
           Repo.one(
             from(b in "kvasir_buffer",
               where: ^tenant(),
               where: b.buffer_id == ^buffer_id,
               select: b.content_digest
             )
           )
         end) do
      nil -> :none
      digest -> {:ok, %{buffer_id: buffer_id, digest: digest}}
    end
  end

  @doc "Decrypts a buffer: custody's alone, for release (phase 2) and tests; `:none` once its key is gone."
  @spec open(String.t(), String.t()) :: {:ok, binary()} | :none
  def open(resident_id, buffer_id),
    do: Independence.within(:custody, fn -> do_open(resident_id, buffer_id) end)

  defp do_open(resident_id, buffer_id) do
    with {:ok, key} <- KeyStore.fetch(buffer_id),
         %{} = b <- record(resident_id, buffer_id),
         plain when is_binary(plain) <-
           :crypto.crypto_one_time_aead(:aes_256_gcm, key, b.iv, b.ciphertext, @aad, b.tag, false) do
      {:ok, plain}
    else
      _ -> :none
    end
  end

  @doc "The stored record (ciphertext and all): custody's, and a test's backup copy (T-C2)."
  @spec record(String.t(), String.t()) :: map() | nil
  def record(resident_id, buffer_id),
    do: Independence.within(:custody, fn -> do_record(resident_id, buffer_id) end)

  defp do_record(resident_id, buffer_id) do
    Scope.resident(resident_id, fn ->
      Repo.one(
        from(b in "kvasir_buffer",
          where: ^tenant(),
          where: b.buffer_id == ^buffer_id,
          select: %{ciphertext: b.ciphertext, iv: b.iv, tag: b.tag, digest: b.content_digest}
        )
      )
    end)
  end

  @doc "Destroys a buffer: its key first, then its record."
  @spec destroy(String.t(), String.t()) :: :ok
  def destroy(resident_id, buffer_id),
    do: Independence.within(:custody, fn -> do_destroy(resident_id, buffer_id) end)

  defp do_destroy(resident_id, buffer_id) do
    :ok = KeyStore.destroy(buffer_id)

    Scope.resident(resident_id, fn ->
      Repo.delete_all(
        from(b in "kvasir_buffer", where: ^tenant(), where: b.buffer_id == ^buffer_id)
      )
    end)

    :ok
  end

  @doc "Buffers past their expiry, each `{resident_id, buffer_id}`: the reaper's read."
  @spec expired(DateTime.t()) :: [{String.t(), String.t()}]
  def expired(now), do: Independence.within(:custody, fn -> do_expired(now) end)

  defp do_expired(now) do
    Scope.platform(fn ->
      Repo.all(
        # oneiroi:allow tenant_predicate: the reaper's sweep over every resident's buffers
        from(b in "kvasir_buffer",
          where: b.expires_at <= ^now,
          select: {type(b.resident_id, :binary_id), b.buffer_id},
          limit: 500
        )
      )
    end)
  end

  @doc """
  Buffers whose key this node no longer holds (kvasir#10, Andrew's q3
  ruling): lost on a restart. They can never be opened, so the sweep
  destroys them, receipted as `key_lost`, rather than leave them held.
  """
  @spec keyless() :: [{String.t(), String.t()}]
  def keyless do
    Scope.platform(fn ->
      Repo.all(
        # oneiroi:allow tenant_predicate: the reaper's sweep over every resident's buffers
        from(b in "kvasir_buffer",
          select: {type(b.resident_id, :binary_id), b.buffer_id},
          limit: 5_000
        )
      )
    end)
    |> Enum.filter(fn {_r, id} -> KeyStore.fetch(id) == :none end)
  end

  defp dump(id) do
    {:ok, bin} = Ecto.UUID.dump(id)
    bin
  end
end

defmodule Oneiroi.Kvasir.MintAuthority do
  @moduledoc """
  The mint authority (db-access-consent §5.2, kvasir#7): the buffer id is
  minted here, never by custody, blind and keyed to what custody cannot
  vary.

  A mint request carries the signed submission. The mint verifies the
  investigator's signature against the credential registry itself,
  derives the submission identity itself (SHA-256 over the canonical
  bytes and the signature: the whole of the signed submission), and
  returns one fixed-format id from its own random source, its record
  written first: content-free, append-only, at most one per identity
  (a unique index), the caller's reference kept as correlation only.
  The same signed submission always gets the same id, whatever
  reference it comes under; a second mint for it does not exist to
  choose among (T-C14). It reads no buffer, no ciphertext and no
  execution state, and none reaches it.

  In one application this is a module with its own table, not a
  separate credential (kvasir#7 says how far that independence goes).
  """

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Kvasir.Canonical
  alias Oneiroi.Kvasir.Credentials
  alias Oneiroi.Kvasir.Error
  alias Oneiroi.Kvasir.Independence
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @alphabet ~c"0123456789ABCDEFGHJKMNPQRSTVWXYZ"

  @doc """
  Mints (or returns) the buffer id for a signed submission: its canonical
  bytes, its signature, the credential that signed it, and the
  validation digest it carries; `correlation` is the caller's own
  reference, recorded and never keyed on.
  """
  @spec mint(map(), String.t() | nil) :: {:ok, String.t()} | {:error, Error.t()}
  def mint(
        %{canonical: canonical, signature: signature, credential: credential, digest: digest},
        correlation \\ nil
      ) do
    case Credentials.verify(credential, canonical, signature) do
      :ok ->
        minted(fn -> mint_once(identity(canonical, signature), digest, correlation) end)

      {:error, _} = refused ->
        refused
    end
  end

  # The record first (on conflict, the one already there), then the id
  # the record holds: one id an identity, whoever asks.
  defp mint_once(identity, digest, correlation) do
    Repo.insert_all(
      "kvasir_mint",
      [
        %{
          buffer_id: fresh(),
          submission_hash: identity,
          validation_digest: digest,
          correlation_ref: correlation,
          minted_at: Clock.now()
        }
      ],
      on_conflict: :nothing,
      conflict_target: [:submission_hash]
    )

    case record(identity) do
      %{validation_digest: ^digest, buffer_id: id} -> {:ok, id}
      _other -> {:error, Error.new(:kvasir_mint_refused, :kvasir_mint_digest)}
    end
  end

  @doc "The submission identity of a signed submission: SHA-256 over its canonical bytes and signature."
  @spec identity(binary(), binary()) :: String.t()
  def identity(canonical, signature), do: Canonical.digest([canonical, signature])

  @doc "The mint record for a buffer id: what the ask door reads (§3)."
  @spec lookup(String.t()) :: %{submission_hash: String.t(), validation_digest: String.t()} | nil
  def lookup(buffer_id) do
    minted(fn ->
      Repo.one(
        from(m in "kvasir_mint",
          where: m.buffer_id == ^buffer_id,
          select: %{submission_hash: m.submission_hash, validation_digest: m.validation_digest}
        )
      )
    end)
  end

  @doc "How many mint records an identity has: one at most, by construction."
  @spec count(String.t()) :: non_neg_integer()
  def count(identity) do
    minted(fn ->
      Repo.one(from(m in "kvasir_mint", where: m.submission_hash == ^identity, select: count()))
    end)
  end

  defp record(identity) do
    Repo.one(
      from(m in "kvasir_mint",
        where: m.submission_hash == ^identity,
        select: %{buffer_id: m.buffer_id, validation_digest: m.validation_digest}
      )
    )
  end

  # 128 random bits as 26 characters of Crockford base32, the last
  # carrying two zero bits: one fixed format for every id.
  defp fresh do
    <<n::130>> = <<:crypto.strong_rand_bytes(16)::binary, 0::2>>

    for i <- 25..0//-1, into: "" do
      <<Enum.at(@alphabet, n |> Bitwise.bsr(i * 5) |> Bitwise.band(31))>>
    end
  end

  # The mint authority's own role and pool (kvasir#17).
  defp minted(fun), do: Independence.as(:mint, fn -> Scope.platform(fun) end)
end

defmodule Oneiroi.Apsu.ServerKey do
  @moduledoc """
  The server's identity (apsu#64): a key it generates once, when it is
  first set up, and its identifier, the key's fingerprint. A server with
  no key generates one at the identity rebuild (seshat#149), before the
  migration (seshat#150); nothing generates a second. Its spelling, a
  domain, is `APSU_SERVER_NAME`'s and no part of this.

  An Ed25519 key pair, OTP's own `:crypto`. The private half is kept at
  rest under the vault (`Oneiroi.Apsu.Vault`, apsu#17, `APSU_VAULT_KEY`),
  as every secret the platform keeps is; the public half and the
  fingerprint are not secret. The fingerprint is `SHA256:` and the
  unpadded base64 of the public key's SHA-256, the form an SSH key's is
  read in. One row, `apsu_server_key`, the platform's own.
  """
  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Vault
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @id "server"
  @algorithm "ed25519"

  @doc "The server's fingerprint, or nil while it has no key."
  @spec fingerprint() :: String.t() | nil
  def fingerprint do
    case row() do
      %{fingerprint: f} -> f
      nil -> nil
    end
  end

  @doc "The server's public key and fingerprint, `%{algorithm, public_key, fingerprint, created_at}`, or nil while it has none."
  @spec public() :: map() | nil
  def public, do: row()

  @doc """
  The server's key, generated now if it has none: `{:ok, fingerprint}`.
  Run twice, or by two at once, the first key stands.
  """
  @spec ensure() :: {:ok, String.t()}
  def ensure do
    case fingerprint() do
      nil ->
        {public, private} = :crypto.generate_key(:eddsa, :ed25519)

        Scope.platform(fn ->
          Repo.insert_all(
            "apsu_server_key",
            [
              %{
                id: @id,
                algorithm: @algorithm,
                public_key: public,
                private_key: Vault.encrypt(private),
                fingerprint: fingerprint_of(public),
                created_at: Clock.now()
              }
            ],
            on_conflict: :nothing,
            conflict_target: [:id]
          )
        end)

        {:ok, fingerprint()}

      f ->
        {:ok, f}
    end
  end

  @doc "A public key's fingerprint: `SHA256:` and its digest in unpadded base64."
  @spec fingerprint_of(binary()) :: String.t()
  def fingerprint_of(public) when is_binary(public),
    do: "SHA256:" <> Base.encode64(:crypto.hash(:sha256, public), padding: false)

  defp row do
    Scope.platform(fn ->
      Repo.one(
        from(k in "apsu_server_key",
          where: k.id == @id,
          select: %{
            algorithm: k.algorithm,
            public_key: k.public_key,
            fingerprint: k.fingerprint,
            created_at: k.created_at
          }
        )
      )
    end)
  end
end

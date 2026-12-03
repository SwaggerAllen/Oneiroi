defmodule Oneiroi.Ladon.Credentials do
  @moduledoc """
  The investigators' credential registry (db-access-consent §3, ladon#4):
  each investigator's Ed25519 public key, by credential id. Custody and
  the mint read it to verify a submission's signature; neither writes
  it. `register/3` and `retire/1` are the platform operators', run by
  hand (`bin/oneiroi eval`), never reached from a custody path.
  """

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Ladon.Error
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @doc "Registers an investigator's public key (32 raw bytes) under `id`."
  @spec register(String.t(), String.t(), binary()) :: :ok | {:error, Error.t()}
  def register(id, investigator, public_key)
      when is_binary(id) and is_binary(investigator) and byte_size(public_key) == 32 do
    Scope.platform(fn ->
      Repo.insert_all(
        "ladon_credential",
        [
          %{
            id: id,
            investigator: investigator,
            public_key: public_key,
            active: true,
            registered_at: Clock.now()
          }
        ],
        on_conflict: :nothing
      )
    end)

    :ok
  end

  def register(_id, _investigator, _key),
    do: {:error, Error.new(:ladon_credential_unknown, :ladon_credential_register)}

  @doc "Retires a credential: its signatures no longer verify."
  @spec retire(String.t()) :: :ok
  def retire(id) do
    Scope.platform(fn ->
      Repo.update_all(from(c in "ladon_credential", where: c.id == ^id), set: [active: false])
    end)

    :ok
  end

  @doc "Whether `signature` is the active credential `id`'s over `bytes`."
  @spec verify(String.t(), binary(), binary()) :: :ok | {:error, Error.t()}
  def verify(id, bytes, signature) do
    case key(id) do
      nil ->
        {:error, Error.new(:ladon_credential_unknown, :ladon_credential_verify)}

      key ->
        if :crypto.verify(:eddsa, :none, bytes, signature, [key, :ed25519]),
          do: :ok,
          else: {:error, Error.new(:ladon_signature_invalid, :ladon_credential_verify_2)}
    end
  rescue
    ErlangError -> {:error, Error.new(:ladon_signature_invalid, :ladon_credential_verify_3)}
  end

  defp key(id) when is_binary(id) do
    Scope.platform(fn ->
      Repo.one(
        from(c in "ladon_credential", where: c.id == ^id and c.active, select: c.public_key)
      )
    end)
  end

  defp key(_other), do: nil
end

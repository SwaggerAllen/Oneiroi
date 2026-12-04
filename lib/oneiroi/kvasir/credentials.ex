defmodule Oneiroi.Kvasir.Credentials do
  @moduledoc """
  The credential registry (db-access-consent §3, §8, kvasir#6, #27): each
  investigator's Ed25519 public key, by credential id, with its role.
  An investigator's credential opens the investigator path alone; an
  emergency credential the emergency path alone, separately credentialed
  as §8 asks. Custody, the mint and the machinery's door read it to
  verify signatures; none writes it. `register/4` and `retire/1` are the
  platform operators', run by hand (`bin/oneiroi eval`), never reached
  from a custody path.

  An investigator's key is registered by the resident's witness from
  Settings (kvasir#25, Andrew's q8 ruling), one a machine for claude-code.
  An emergency credential is registered by hand.
  """

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Kvasir.Error
  alias Oneiroi.Kvasir.Independence
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @roles ["investigator", "emergency"]

  @doc "Registers a public key (32 raw bytes) under `id`, for `role`."
  @spec register(String.t(), String.t(), binary(), String.t()) :: :ok | {:error, Error.t()}
  def register(id, investigator, public_key, role \\ "investigator")

  def register(id, investigator, public_key, role)
      when is_binary(id) and is_binary(investigator) and byte_size(public_key) == 32 and
             role in @roles do
    reg(fn ->
      Repo.insert_all(
        "kvasir_credential",
        [
          %{
            id: id,
            investigator: investigator,
            public_key: public_key,
            active: true,
            role: role,
            registered_at: Clock.now()
          }
        ],
        on_conflict: :nothing
      )
    end)

    :ok
  end

  def register(_id, _investigator, _key, _role),
    do: {:error, Error.new(:kvasir_credential_unknown, :kvasir_credential_register)}

  @doc "Retires a credential: its signatures no longer verify."
  @spec retire(String.t()) :: :ok
  def retire(id) do
    reg(fn ->
      Repo.update_all(from(c in "kvasir_credential", where: c.id == ^id), set: [active: false])
    end)

    :ok
  end

  @doc "Whether `signature` is the active `role` credential `id`'s over `bytes`."
  @spec verify(String.t(), binary(), binary(), String.t()) :: :ok | {:error, Error.t()}
  def verify(id, bytes, signature, role \\ "investigator") do
    case key(id, role) do
      nil ->
        {:error, Error.new(:kvasir_credential_unknown, :kvasir_credential_verify)}

      key ->
        if :crypto.verify(:eddsa, :none, bytes, signature, [key, :ed25519]),
          do: :ok,
          else: {:error, Error.new(:kvasir_signature_invalid, :kvasir_credential_verify_2)}
    end
  rescue
    ErlangError -> {:error, Error.new(:kvasir_signature_invalid, :kvasir_credential_verify_3)}
  end

  @doc """
  A witness registers an investigator's key from Settings (kvasir#25,
  Andrew's q8 ruling: from Settings, where the adapter tokens live;
  claude-code's key one a machine, kept as the reader keeps its
  token). The public key is 32 raw bytes, base64; the id is minted
  here.
  """
  @spec register_by_witness(String.t(), String.t(), String.t()) ::
          {:ok, map()} | {:error, Error.t()}
  def register_by_witness(account_id, label, public_key_b64) do
    with true <- is_binary(label) and String.trim(label) != "" and String.length(label) <= 120,
         {:ok, key} when byte_size(key) == 32 <- Base.decode64(to_string(public_key_b64)) do
      id = "key-" <> Base.url_encode64(:crypto.strong_rand_bytes(9), padding: false)

      reg(fn ->
        Repo.insert_all("kvasir_credential", [
          %{
            id: id,
            investigator: String.trim(label),
            public_key: key,
            active: true,
            role: "investigator",
            registered_by: dump(account_id),
            registered_at: Clock.now()
          }
        ])
      end)

      {:ok, %{id: id, label: String.trim(label)}}
    else
      _ -> {:error, Error.new(:kvasir_key_invalid, :kvasir_credential_witness_register)}
    end
  end

  @doc "The investigator keys a witness registered, newest first: never the key itself."
  @spec listed_by(String.t()) :: [map()]
  def listed_by(account_id) do
    acct = dump(account_id)

    reg(fn ->
      Repo.all(
        from(c in "kvasir_credential",
          where: c.registered_by == ^acct,
          order_by: [desc: c.registered_at],
          select: %{
            id: c.id,
            label: c.investigator,
            active: c.active,
            registered_at: type(c.registered_at, :utc_datetime_usec)
          }
        )
      )
    end)
  end

  @doc "A witness retires a key they registered."
  @spec retire_by_witness(String.t(), String.t()) :: :ok | {:error, Error.t()}
  def retire_by_witness(account_id, id) do
    if Enum.any?(listed_by(account_id), &(&1.id == id)),
      do: retire(id),
      else: {:error, Error.new(:kvasir_credential_unknown, :kvasir_credential_witness_retire)}
  end

  defp dump(id) do
    {:ok, bin} = Ecto.UUID.dump(id)
    bin
  end

  @doc "The name a credential was registered under, for the ask (§3)."
  @spec name(String.t()) :: String.t() | nil
  def name(id) do
    reg(fn ->
      Repo.one(from(c in "kvasir_credential", where: c.id == ^id, select: c.investigator))
    end)
  end

  defp key(id, role) when is_binary(id) do
    reg(fn ->
      Repo.one(
        from(c in "kvasir_credential",
          where: c.id == ^id and c.active and c.role == ^role,
          select: c.public_key
        )
      )
    end)
  end

  defp key(_other, _role), do: nil

  # The registry's own role and pool (kvasir#17).
  defp reg(fun), do: Independence.as(:registry, fn -> Scope.platform(fun) end)
end

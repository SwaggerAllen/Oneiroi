defmodule Oneiroi.Truss.Daemons do
  @moduledoc """
  The registry of truss daemons (truss#3): a daemon's credential is a
  Gaia API token with scope `truss`, labelled with the machine it was
  registered for, registered and revoked by the witness. Its row here
  holds the machine, the daemon id its first hello pinned and whether it
  holds the socket now, since when. A revoke revokes the token, tells a
  connected daemon to stop and forgets the row; every other credential
  keeps working.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.PubSub
  alias Oneiroi.Gaia
  alias Oneiroi.Scope
  alias Oneiroi.Truss.Error
  alias Oneiroi.Truss.Store
  alias Oneiroi.Truss.Store.Daemon

  @doc "Registers a daemon for `machine`: `{:ok, raw_token, registration}`; the token is shown once."
  def register(account_id, machine, %Actor{} = actor) do
    with {:ok, machine} <- machine(machine),
         {:ok, raw, hash} <- issued(Gaia.issue_token(account_id, machine, actor, scope: "truss")) do
      row =
        Scope.account(account_id, fn ->
          Store.insert_daemon!(%Daemon{
            token_hash: hash,
            account_id: account_id,
            machine: machine,
            online: false,
            since: Clock.now()
          })
        end)

      {:ok, raw, view(row)}
    end
  end

  # A token recorded with its read copy behind (`Oneiroi.Gaia.issue_token/4`)
  # is shown once all the same; the daemon's first hello comes after.
  defp issued({:ok, raw, hash, :not_ready_yet}), do: {:ok, raw, hash}
  defp issued(result), do: result

  @doc "The account's registered daemons, by machine."
  def list(account_id),
    do: Scope.account(account_id, fn -> Enum.map(Store.daemons(account_id), &view/1) end)

  @doc "Revokes a daemon: its token, its socket (told `revoke`) and its row."
  def revoke(account_id, token_hash, %Actor{} = actor) do
    case Scope.account(account_id, fn -> Store.daemon(token_hash) end) do
      %Daemon{account_id: ^account_id} ->
        with :ok <- Gaia.revoke_token(account_id, token_hash, actor),
             do: forget(account_id, token_hash)

      _other ->
        {:error,
         Error.new(:truss_no_such_daemon, :truss_daemons_revoke_absent, refusal: "no_such_daemon")}
    end
  end

  # Its socket is told `revoke` and closed; its row goes.
  defp forget(account_id, token_hash) do
    PubSub.broadcast(:truss, :daemons, {:revoke, token_hash})
    Scope.account(account_id, fn -> Store.delete_daemon(token_hash) end)
    :ok
  end

  @doc "A registration as the routes show it."
  @spec view(Daemon.t()) :: map()
  def view(%Daemon{} = d) do
    %{
      token_hash: d.token_hash,
      machine: d.machine,
      daemon_id: d.daemon_id,
      online: d.online,
      since: d.since,
      version: d.version
    }
  end

  defp machine(name) when is_binary(name) do
    name = String.trim(name)

    if name != "" and byte_size(name) <= 255 and String.printable?(name),
      do: {:ok, name},
      else: refuse_machine()
  end

  defp machine(_name), do: refuse_machine()

  defp refuse_machine,
    do:
      {:error,
       Error.new(:truss_machine_invalid, :truss_daemons_register_machine,
         refusal: "machine_invalid"
       )}
end

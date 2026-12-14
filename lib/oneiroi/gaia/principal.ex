defmodule Oneiroi.Gaia.Principal do
  @moduledoc """
  Who a request is: an account, reached through a session (the client)
  or a token (a script). The web layer assigns one, the actor on every
  command is built from it, and the contract tests assert exactly which
  routes each kind may call (spec §7).
  """

  @enforce_keys [:account_id, :via]
  defstruct [:account_id, :email, :via, :scope]

  # `scope` (gaia#40): nil, the account's whole reach; "ops", a token that
  # reads the operator's ops routes and nothing else (apsu#30); "truss", a
  # truss daemon's token, which holds the truss socket and opens no route,
  # no client socket and no MCP tool (truss#3).
  @type t :: %__MODULE__{
          account_id: String.t(),
          email: String.t() | nil,
          via: :session | :token,
          scope: nil | String.t()
        }

  @doc "The actor a principal acts as: the witness, by account id."
  @spec actor(t()) :: Oneiroi.Actor.t()
  def actor(%__MODULE__{account_id: id}), do: Oneiroi.Actor.new(:witness, id)
end

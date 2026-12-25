defmodule Oneiroi.Sunna.Queue.Space do
  @moduledoc """
  Whose queue a key is (sunna#135): the house queue keyed on a workspace.

  A queue's key is a workspace's id. The house's workspace's id is its
  household's id (seshat#113), so every house queue is keyed exactly as
  it always was: `queue-<household_id>`, `task-<household_id>-<n>`, and
  the `sunna_queue_*` rows' `household_id`. A succession's workspace
  (gaia#61) keys its own by its registry id: `queue-<workspace_id>`,
  `task-<workspace_id>-<n>`, the same column holding it. The column keeps
  its name; it holds the workspace's id, which for the house is the
  household's. No row moves and no stream is renamed.

  Who acts on a queue is its workspace's membership: a household's
  members for the house, a succession workspace's Gaia roster for its
  own. The house is asked first, so the house's queue reads its members
  exactly as before; a key no household has is looked up in the
  workspace registry, and a succession workspace removed at a dry run's
  end has nobody on it.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Gaia

  @doc """
  The queue's members as Gaia names them (`kind`, `id`, `name`): the
  household's, else the succession workspace's roster, else none.
  """
  @spec members(String.t()) :: [map()]
  def members(key) when is_binary(key) do
    case Gaia.household_members(key) do
      [] -> roster(key)
      members -> members
    end
  end

  def members(_key), do: []

  @doc "Whether the actor is a witness or a resident of the queue's workspace."
  @spec member?(String.t(), Actor.t()) :: boolean()
  def member?(key, %Actor{kind: kind, id: id} = actor)
      when is_binary(key) and kind in [:witness, :resident] do
    Gaia.household_member?(key, actor) or
      Enum.any?(roster(key), &(&1.kind == Atom.to_string(kind) and &1.id == id))
  end

  def member?(_key, _actor), do: false

  @doc "Whether the key is a succession workspace's (any state but removed), not a household's."
  @spec workspace?(String.t()) :: boolean()
  def workspace?(key), do: is_map(workspace(key))

  defp roster(key) do
    case workspace(key) do
      %{id: id} -> Gaia.workspace_members(id)
      nil -> []
    end
  end

  defp workspace(key) when is_binary(key) do
    with {:ok, _uuid} <- Ecto.UUID.cast(key),
         %{state: state} = row when state != "removed" <- Gaia.workspace(key) do
      row
    else
      _none -> nil
    end
  end

  defp workspace(_key), do: nil
end

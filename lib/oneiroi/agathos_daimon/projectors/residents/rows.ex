defmodule Oneiroi.AgathosDaimon.Projectors.Residents.Rows do
  @moduledoc """
  What every part of the residents projection
  (`Oneiroi.AgathosDaimon.Projectors.Residents`, agathos-daimon#66)
  shares: the registry row's update, which keeps a fork's state its own,
  a replay's marks, and an actor's fields as the rows store them.
  """

  import Ecto.Query, only: [from: 2]

  alias Ecto.Multi
  alias Oneiroi.AgathosDaimon.Store.Resident

  @doc "Whether the event is a replay's (a rebuild, spec §6.10)."
  @spec imported?(map()) :: boolean()
  def imported?(metadata), do: Map.get(metadata, "imported", false) == true

  @doc "Whether an import kept her slug, free here when imported (agathos-daimon#7 as amended by sima-qian#88)."
  @spec slug_kept?(map()) :: boolean()
  def slug_kept?(metadata), do: Map.get(metadata, "slug_kept", false) == true

  @doc "Whether the replay is a succession's cutover (sima-qian#68)."
  @spec cutover?(map()) :: boolean()
  def cutover?(metadata), do: Map.get(metadata, "cutover", false) == true

  @doc """
  The registry row's fields set. A fork copy's state is "fork" whatever
  its replayed history says (agathos-daimon#63): a state its source lived
  through is not one the copy enters.
  """
  @spec set(Multi.t(), String.t(), keyword()) :: Multi.t()
  def set(multi, id, fields) do
    {state, rest} = Keyword.split(fields, [:state, :admission])

    multi
    |> update({:set, id, Keyword.keys(fields)}, from(r in Resident, where: r.id == ^id), rest)
    |> update(
      {:set_state, id, Keyword.keys(fields)},
      from(r in Resident, where: r.id == ^id and is_nil(r.fork_of)),
      state
    )
  end

  defp update(multi, _name, _query, []), do: multi
  defp update(multi, name, query, fields), do: Multi.update_all(multi, name, query, set: fields)

  @doc "An actor's field as a string, whichever way the actor arrived, or nil."
  @spec actor_field(term(), atom()) :: String.t() | nil
  def actor_field(%{} = actor, key) do
    case Map.get(actor, key) || Map.get(actor, Atom.to_string(key)) do
      nil -> nil
      value -> to_string(value)
    end
  end

  def actor_field(_other, _key), do: nil

  @doc "An actor's kind as a string, `unknown` when it has none."
  @spec actor_kind(term()) :: String.t()
  def actor_kind(%{kind: kind}), do: to_string(kind)
  def actor_kind(_actor), do: "unknown"

  @doc "An actor's id as a string, or nil."
  @spec actor_id(term()) :: String.t() | nil
  def actor_id(%{id: id}) when not is_nil(id), do: to_string(id)
  def actor_id(_actor), do: nil
end

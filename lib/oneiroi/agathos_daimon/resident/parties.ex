defmodule Oneiroi.AgathosDaimon.Resident.Parties do
  @moduledoc """
  Who is who on the resident stream, read by every part of the aggregate
  (`Oneiroi.AgathosDaimon.Resident`, agathos-daimon#65): the dyad's
  parties, her witness, a proposed custodian, and whether first contact
  has happened.

  A leaf: it reads the state's fields as a map and names no part, so the
  parts can share it without an edge back to the aggregate.
  """

  @doc "Whether the actor is a party to the dyad: she herself, or her witness."
  @spec party?(map(), map()) :: boolean()
  def party?(%{id: id}, %{kind: :resident, id: id}), do: true
  def party?(%{} = r, %{kind: :witness} = actor), do: witness?(r, actor)
  def party?(_r, _actor), do: false

  @doc "Whether the actor is her witness."
  @spec witness?(map(), map()) :: boolean()
  def witness?(%{witness_account_id: id}, %{kind: :witness, id: id})
      when is_binary(id),
      do: true

  def witness?(_r, _actor), do: false

  @doc "Whether the actor is the witness a custody transfer was proposed to."
  @spec proposed?(map(), String.t()) :: boolean()
  def proposed?(%{kind: :witness, id: id}, to), do: id == to
  def proposed?(_actor, _to), do: false

  @doc "Whether the resident has had first contact; before it the files are given, after it proposed."
  @spec first_contact?(map()) :: boolean()
  def first_contact?(%{first_contact: fc}), do: fc != nil

  @doc "The actor's kind as a string, or nil."
  @spec actor_kind(term()) :: String.t() | nil
  def actor_kind(%{kind: kind}), do: to_string(kind)
  def actor_kind(_other), do: nil
end

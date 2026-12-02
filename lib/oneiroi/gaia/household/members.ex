defmodule Oneiroi.Gaia.Household.Members do
  @moduledoc """
  What every part of the household aggregate (`Oneiroi.Gaia.Household`,
  gaia#63) reads: who is a member, the contract's version in force and
  its settings, a signature's mark, and the string keys the contract
  holds its bundles by (gaia#56).

  A leaf: it reads the state's fields as a map and names no part, so the
  parts can share it without an edge back to the aggregate.
  """

  @doc "The actor as a member of the house, `{kind, id}`, or nil."
  @spec member(map(), term()) :: {String.t(), String.t()} | nil
  def member(h, %{kind: :witness, id: id}),
    do: if(MapSet.member?(h.witnesses, id), do: {"witness", id})

  def member(h, %{kind: :resident, id: id}),
    do: if(MapSet.member?(h.residents, id), do: {"resident", id})

  def member(_h, _actor), do: nil

  @doc "Every member of the house, witnesses first."
  @spec members(map()) :: [{String.t(), String.t()}]
  def members(h),
    do: Enum.map(h.witnesses, &{"witness", &1}) ++ Enum.map(h.residents, &{"resident", &1})

  @doc "The contract's version in force, or nil before one is proposed."
  @spec in_force(map()) :: pos_integer() | nil
  def in_force(%{contract: nil}), do: nil
  def in_force(%{contract: %{version: v}}), do: v

  @doc "The contract's settings, or none before one is proposed."
  @spec settings(map()) :: map()
  def settings(%{contract: %{settings: settings}}), do: settings
  def settings(%{}), do: %{}

  @doc "The state with a member's signature of a version marked; no version, no mark."
  @spec signed(map(), {String.t(), String.t()}, pos_integer() | nil) :: map()
  def signed(h, _member, nil), do: h
  def signed(h, member, version), do: %{h | signatures: Map.put(h.signatures, member, version)}

  @doc """
  A bundle item and the settings as the contract holds them, keyed by
  strings (gaia#56): a command carries them so, but an event read back
  from the log has its nested keys made atoms by the deserializer, and
  every match on `"setting"` then found nothing. On 2026-11-19 ballot #4
  carried `conversation` into a version with no settings at all, the
  aggregate having been rebuilt from the log by a deploy since it opened.
  """
  @spec stringly(map()) :: map()
  def stringly(%{} = map), do: Map.new(map, fn {k, v} -> {to_string(k), v} end)
end

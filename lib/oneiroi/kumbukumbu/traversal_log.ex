defmodule Oneiroi.Kumbukumbu.TraversalLog do
  @moduledoc """
  The traversal runs (kumbukumbu#151, #155), on `traversal-<resident_id>`:
  each run, refused or not, numbered in the order it was recorded, so a
  continuation names the run it picks up and readback names a run.
  """

  alias Oneiroi.Kumbukumbu.Conversation.Commands
  alias Oneiroi.Kumbukumbu.Events

  # Its snapshot is the next number alone (kumbukumbu#172).
  @derive Jason.Encoder
  defstruct next: 1

  def execute(%__MODULE__{next: n}, %Commands.RecordTraversal{} = c),
    do: %Events.TraversalRecorded{
      actor: c.actor,
      at: c.at,
      id: c.id,
      number: n,
      session_key: c.session_key,
      turn_ref: c.turn_ref,
      origin: c.origin,
      expression: c.expression,
      refused: c.refused,
      continues: c.continues,
      record: c.record
    }

  def execute(%__MODULE__{}, %Commands.SetSplatDefault{} = c),
    do: %Events.SplatDefaultSet{actor: c.actor, at: c.at, id: c.id, branches: c.branches}

  def apply(%__MODULE__{} = s, %Events.TraversalRecorded{number: n}), do: %{s | next: n + 1}
  def apply(%__MODULE__{} = s, %Events.SplatDefaultSet{}), do: s
end

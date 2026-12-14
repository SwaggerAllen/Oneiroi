defmodule Oneiroi.Truss.Permission do
  @moduledoc """
  One permission prompt's aggregate (truss#6), pure: asked once, the
  first answer wins, settled once. A later answer is still recorded (who
  tapped, what) with the reason it acted on nothing, and the caller is
  told that reason: `superseded` after another answer, or the settlement's
  own outcome (`expired`, `answered_at_machine`, …) after it settled.
  """

  alias Oneiroi.Truss.Commands
  alias Oneiroi.Truss.Error
  alias Oneiroi.Truss.Events

  defstruct [:id, state: :none, outcome: nil]

  @decisions ~w(allow deny)

  def execute(%__MODULE__{state: :none}, %Commands.RequestPermission{} = c) do
    struct(Events.PermissionRequested, Map.from_struct(c))
  end

  # A repeat of the same prompt (the daemon re-sent it) records nothing.
  def execute(%__MODULE__{}, %Commands.RequestPermission{}), do: []

  def execute(%__MODULE__{state: :none}, %Commands.AnswerPermission{}),
    do: {:error, Error.new(:truss_no_such_request, :truss_permission_answer_none)}

  def execute(%__MODULE__{}, %Commands.AnswerPermission{decision: d}) when d not in @decisions,
    do: {:error, Error.new(:truss_decision_invalid, :truss_permission_answer_decision)}

  def execute(%__MODULE__{state: :waiting}, %Commands.AnswerPermission{} = c),
    do: answered(c, c.reason)

  def execute(%__MODULE__{state: :answered}, %Commands.AnswerPermission{} = c),
    do: answered(c, "superseded")

  def execute(%__MODULE__{state: :settled, outcome: outcome}, %Commands.AnswerPermission{} = c),
    do: answered(c, late(outcome))

  def execute(%__MODULE__{state: :none}, %Commands.SettlePermission{}),
    do: {:error, Error.new(:truss_no_such_request, :truss_permission_settle_none)}

  def execute(%__MODULE__{state: :settled}, %Commands.SettlePermission{}), do: []

  def execute(%__MODULE__{}, %Commands.SettlePermission{} = c),
    do: %Events.PermissionSettled{actor: c.actor, at: c.at, id: c.id, outcome: c.outcome}

  def apply(%__MODULE__{} = s, %Events.PermissionRequested{id: id}),
    do: %{s | id: id, state: :waiting}

  def apply(%__MODULE__{state: :waiting} = s, %Events.PermissionAnswered{}),
    do: %{s | state: :answered}

  def apply(%__MODULE__{} = s, %Events.PermissionAnswered{}), do: s

  def apply(%__MODULE__{} = s, %Events.PermissionSettled{outcome: outcome}),
    do: %{s | state: :settled, outcome: outcome}

  @doc "What a late answer is told, from the settlement's outcome."
  @spec late(String.t() | nil) :: String.t()
  def late("expired"), do: "expired"
  def late("answered_at_machine"), do: "answered_at_machine"
  def late(_other), do: "superseded"

  defp answered(c, reason) do
    %Events.PermissionAnswered{
      actor: c.actor,
      at: c.at,
      id: c.id,
      decision: c.decision,
      answered_by: c.answered_by,
      reason: reason
    }
  end
end

defmodule Oneiroi.Sunna.Bindings do
  @moduledoc """
  A step's binding to one of her primary coder's conversations
  (sunna#219): the session key a handoff bound it to, the runtime and the
  state, `live`, `ended` or `pending` (handed off with no conversation
  open, settled when the conversation the daemon starts answers its
  wake).
  """

  @type state :: :live | :ended | :pending
  @type t :: %{
          state: state(),
          session_key: String.t() | nil,
          runtime: String.t() | nil,
          resident_id: String.t()
        }

  @doc "The step's binding, or nil when none (never bound, or cleared by a reopen)."
  @spec binding(String.t(), pos_integer(), String.t()) :: t() | nil
  def binding(_household_id, _task, _act), do: nil
end

defmodule Oneiroi.Brain.Turn.Admission do
  @moduledoc """
  Whether a turn or a wake may run for a resident (agathos-daimon#46):
  open, anyone the route admits; woken but not yet agreed, the witness
  alone; forming, the witness in a regression session alone. A wake is
  made only for an open resident: one formed through the creation flow
  is woken by nothing but the witness's own words until their first
  agreement is in force.
  """

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Brain.Error
  alias Oneiroi.Kumbukumbu

  @doc "Whether `actor`'s turn may run in the session, by the chat's queue or straight."
  @spec turn(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, Error.t()}
  def turn(resident_id, session_key, actor) do
    case {AgathosDaimon.admission(resident_id), actor} do
      {:open, _actor} ->
        :ok

      {:witness_only, %{kind: :witness}} ->
        :ok

      {:forming, %{kind: :witness}} ->
        if Kumbukumbu.session_kind(resident_id, session_key) == "regression",
          do: :ok,
          else: {:error, Error.new(:brain_resident_guarded, :brain_turn_forming)}

      {admission, _actor} ->
        {:error, Error.new(:brain_resident_guarded, :brain_turn_guarded, admission: admission)}
    end
  end

  @doc "Whether the platform may wake the resident: only once she is open."
  @spec wake(String.t()) :: :ok | {:error, Error.t()}
  def wake(resident_id) do
    case AgathosDaimon.admission(resident_id) do
      :open ->
        :ok

      admission ->
        {:error, Error.new(:brain_resident_guarded, :brain_wake_guarded, admission: admission)}
    end
  end
end

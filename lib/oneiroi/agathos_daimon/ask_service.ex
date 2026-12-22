defmodule Oneiroi.AgathosDaimon.AskService do
  @moduledoc """
  The command edge and reads for the resident's asks of her witness
  (agathos-daimon#35): she asks, he answers, the list both read.
  """

  import Ecto.Query, only: [from: 2]
  import Oneiroi.Scope, only: [tenant: 0]

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon.AsksRouter
  alias Oneiroi.AgathosDaimon.Commands
  alias Oneiroi.AgathosDaimon.Error
  alias Oneiroi.AgathosDaimon.Store
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @doc "She asks: kind `tool` or `act`, what, and why. Returns the ask's number."
  def ask(resident_id, kind, subject, why, %Actor{} = actor) do
    command = %Commands.MakeAsk{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      kind: kind,
      subject: subject,
      why: why
    }

    case AsksRouter.dispatch_sited(command) do
      {:ok, [event]} ->
        {:ok, event.number}

      {:ok, []} ->
        {:error, Error.new(:agathos_daimon_ask_invalid, :agathos_daimon_ask_not_recorded)}

      other ->
        other
    end
  end

  @doc "He answers: approve or decline an act, noted for a tool, with a note."
  def answer(resident_id, number, decision, note, %Actor{} = actor) do
    command = %Commands.AnswerAsk{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      number: number,
      decision: decision,
      note: note
    }

    with {:ok, _} <- AsksRouter.dispatch_sited(command), do: :ok
  end

  @doc "Every ask, newest first, with its answer when it has one."
  def asks(resident_id) do
    Scope.resident(resident_id, fn ->
      Repo.all(from(a in Store.Ask, where: ^tenant(), order_by: [desc: a.number]))
    end)
    |> Enum.map(
      &Map.take(&1, [:number, :kind, :subject, :why, :asked_at, :decision, :note, :answered_at])
    )
  end
end

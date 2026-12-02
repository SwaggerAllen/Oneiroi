defmodule Oneiroi.AgathosDaimon.Projectors.Residents.Soul do
  @moduledoc """
  The soul lines' rows (spec §6.17, P39), a part of the residents
  projection (`Oneiroi.AgathosDaimon.Projectors.Residents`,
  agathos-daimon#66): a row per number, live or retired, its position
  restated by `SoulLinesOrdered` when the order moved, and her
  annotation (agathos-daimon#55). The order lands as one update per line
  because the file is tens of lines at most; a soul file of hundreds
  would be the thing to fix.
  """

  import Ecto.Query, only: [from: 2]

  alias Ecto.Multi
  alias Oneiroi.AgathosDaimon.Events
  alias Oneiroi.AgathosDaimon.Store.SoulLine

  @doc "The event's rows, added to the projection's multi."
  @spec fold(Multi.t(), struct(), map()) :: Multi.t()
  def fold(multi, event, metadata)

  def fold(multi, %Events.SoulLineWritten{} = e, _metadata) do
    Multi.insert(
      multi,
      {:soul_line, e.number},
      %SoulLine{
        resident_id: e.id,
        number: e.number,
        text: e.text,
        cites: e.cites || [],
        written_at: e.at
      },
      on_conflict: :nothing,
      conflict_target: [:resident_id, :number]
    )
  end

  def fold(multi, %Events.SoulLineReworded{} = e, _metadata) do
    Multi.update_all(
      multi,
      {:soul_line, e.number},
      from(l in SoulLine, where: l.resident_id == ^e.id and l.number == ^e.number),
      set: [text: e.text, cites: e.cites || [], reworded_at: e.at],
      inc: [version: 1]
    )
  end

  def fold(multi, %Events.SoulLineRetired{} = e, _metadata) do
    Multi.update_all(
      multi,
      {:soul_line, e.number},
      from(l in SoulLine, where: l.resident_id == ^e.id and l.number == ^e.number),
      set: [state: "retired", retired_at: e.at]
    )
  end

  # Her annotation (agathos-daimon#55): the latest wins.
  def fold(multi, %Events.SoulLineAnnotated{} = e, _metadata) do
    Multi.update_all(
      multi,
      {:soul_annotated, e.number},
      from(l in SoulLine, where: l.resident_id == ^e.id and l.number == ^e.number),
      set: [domains: e.domains, private: e.private, annotated_at: e.at]
    )
  end

  def fold(multi, %Events.SoulLinesOrdered{} = e, _metadata) do
    e.numbers
    |> Enum.with_index(1)
    |> Enum.reduce(multi, fn {number, position}, multi ->
      Multi.update_all(
        multi,
        {:soul_line, number},
        from(l in SoulLine, where: l.resident_id == ^e.id and l.number == ^number),
        set: [position: position]
      )
    end)
  end
end

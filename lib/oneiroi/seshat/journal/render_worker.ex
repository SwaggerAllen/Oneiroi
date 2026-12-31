defmodule Oneiroi.Seshat.Journal.RenderWorker do
  @moduledoc """
  A day's file rendered after a row recorded with its read copy late
  (seshat/journal#3): `journal/<day>.md` or `scenes/<day>.md` is
  rendered from the rows once they hold the row recorded, and never from
  rows that lack it. Until they do, the job fails and is retried. A row
  whose number was not had is waited for by the aggregate's count of
  the day.
  """
  use Oneiroi.Worker,
    queue: :seshat_journal,
    unique: [
      period: 300,
      keys: [:resident_id, :file, :day, :number],
      states: [:available, :scheduled]
    ]

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Journal.Journals
  alias Oneiroi.Seshat.Journal.Scenes

  @actor Actor.new(:job, "seshat_journal")

  @doc "Queues a day's render once its rows hold `number` (nil: the day's count as the aggregate holds it)."
  @spec queue(String.t(), String.t(), String.t(), pos_integer() | nil) ::
          :queued | {:error, term()}
  def queue(resident_id, file, day, number) when file in ["journal", "scenes"] do
    args = %{"resident_id" => resident_id, "file" => file, "day" => day, "number" => number}

    case Jobs.enqueue(__MODULE__, args, schedule_in: 2) do
      {:ok, _job} -> :queued
      {:error, _} = refused -> refused
    end
  end

  def run(%{"resident_id" => id, "file" => file, "day" => day} = args) do
    number = args["number"] || counted(file, id, day)

    if held?(file, id, day, number),
      do: render(file, id, day),
      else:
        {:error,
         Error.new(:seshat_day_rows_late, :seshat_journal_render_rows_late,
           day: day,
           number: number
         )}
  end

  defp counted("journal", id, day), do: Journals.recorded_count(id, day)
  defp counted("scenes", id, day), do: Scenes.recorded_count(id, day)

  defp held?(_file, _id, _day, nil), do: true
  defp held?("journal", id, day, n), do: Journals.held?(id, day, n)
  defp held?("scenes", id, day, n), do: Scenes.held?(id, day, n)

  defp render("journal", id, day), do: Journals.rerender(id, day, @actor)
  defp render("scenes", id, day), do: Scenes.rerender(id, day, @actor)
end

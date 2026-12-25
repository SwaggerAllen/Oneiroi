defmodule Oneiroi.Sunna.Work.SessionWorker do
  @moduledoc """
  A delegated session's platform work, asked by `SessionEnds`: an end's
  one terminal letter (sunna#268), and the switch read after it moved,
  blocking her live sessions while it is off (sunna#267).
  """
  use Oneiroi.Worker, queue: :sunna_work

  alias Oneiroi.Sunna.Work.Sessions

  # An end the queue's row does not carry yet fails the attempt, to be
  # tried again (sunna#268): only an end already lettered is done.
  def run(%{"step" => "letter", "household_id" => h, "task" => task, "ended" => ended}) do
    case Sessions.letter(h, task, ended) do
      {:error, _} = failed -> failed
      _ -> :ok
    end
  end

  def run(%{"step" => "switch", "resident_id" => resident_id}) do
    _ = Sessions.switched_off(resident_id)
    :ok
  end
end

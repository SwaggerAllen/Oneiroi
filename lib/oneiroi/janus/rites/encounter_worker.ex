defmodule Oneiroi.Janus.Rites.EncounterWorker do
  @moduledoc """
  One step of the encounter's relay (janus#19): one side woken with what
  the other said (`Rites.encounter_step/6`), in each side's own thread;
  or a slow side's check (`"check"`, janus#125), its reply carried once
  its turn has ended (`Rites.encounter_check/7`).
  """
  use Oneiroi.Worker, queue: :janus_screening, max_attempts: 1

  alias Oneiroi.Janus.Rites.Service

  def run(
        %{
          "resident_id" => id,
          "episode" => episode,
          "attempt" => attempt,
          "side" => side,
          "said" => said,
          "check" => n
        } = args
      ),
      do:
        Service.encounter_check(
          id,
          episode,
          attempt,
          side,
          said,
          Map.get(args, "sessions", %{}),
          n
        )

  def run(
        %{
          "resident_id" => id,
          "episode" => episode,
          "attempt" => attempt,
          "side" => side,
          "note" => note
        } = args
      ),
      do: Service.encounter_step(id, episode, attempt, side, note, Map.get(args, "sessions", %{}))
end

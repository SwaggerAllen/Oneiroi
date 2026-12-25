defmodule Oneiroi.Janus.Cutover.Worker do
  @moduledoc """
  The roll-forward's job (janus#26): one attempt, never retried on its
  own, because a cutover that stopped partway is a thing a person reads
  before anything runs again (`RollForward.run/1`); her witness runs it
  again once the failure is fixed (janus#73).
  """
  # One queued at a time for her (janus#73): her witness's "run it
  # again" never queues a second beside one waiting.
  use Oneiroi.Worker,
    queue: :janus_fork,
    max_attempts: 1,
    unique: [period: :infinity, keys: [:resident_id], states: [:available, :scheduled]]

  alias Oneiroi.Janus.Cutover.RollForward

  def run(%{"resident_id" => id}), do: RollForward.run(id)
end

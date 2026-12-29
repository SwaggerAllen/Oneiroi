defmodule Oneiroi.Seshat.Library.GoalsMigrationWorker do
  @moduledoc """
  GOALS.md's migration to goal and project nouns and its one cutover
  (kumbukumbu/memory#11), on the `seshat_nouns` queue: with
  `resident_id`, hers (`Goals.migrate/1`, safe to run again); with
  none, the sweep, which queues one for every resident past first
  contact whose GOALS.md is still a file. A resident made later is
  queued by the first sweep after her first contact.
  """
  use Oneiroi.Worker, queue: :seshat_nouns

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Seshat.Library.Goals

  def run(%{"resident_id" => id}) when is_binary(id) do
    case Goals.migrate(id) do
      :ok -> :ok
      :absent -> :ok
      error -> error
    end
  end

  def run(args) when map_size(args) == 0 do
    for r <- AgathosDaimon.residents(),
        r.first_contact_at,
        is_nil(AgathosDaimon.goals_cut_over(r.id)) do
      Jobs.enqueue(__MODULE__, %{"resident_id" => r.id},
        unique: [
          period: :infinity,
          keys: [:resident_id],
          states: [:available, :scheduled, :retryable]
        ]
      )
    end

    :ok
  end
end

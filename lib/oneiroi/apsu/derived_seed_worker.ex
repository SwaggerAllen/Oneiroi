defmodule Oneiroi.Apsu.DerivedSeedWorker do
  @moduledoc """
  Seeds one derived model for one resident from the tables (apsu#79):
  `APSU_DERIVED_SEED_BATCH` keys a batch, each batch its own transaction
  under the lock a fold takes, the cursor kept on the head so a pass
  stopped by a deploy resumes where it was. Queued after a fallback, a
  dirty mark, a failed fold or a verifier's drift, one at a time per
  model and resident while one waits or runs; never at boot and never
  on a request.
  """
  use Oneiroi.Worker,
    queue: :apsu_derived,
    unique: [
      period: :infinity,
      keys: [:model, :resident_id],
      states: [:available, :scheduled, :executing, :retryable]
    ],
    max_attempts: 5

  alias Oneiroi.Config
  alias Oneiroi.Derived

  def run(%{"model" => module, "resident_id" => resident}) do
    case Derived.model_named(module) do
      nil -> :ok
      model -> pass(model, resident, Config.fetch!(:apsu, :derived_seed_batch))
    end
  end

  defp pass(model, resident, limit) do
    case Derived.seed_batch(model, resident, limit) do
      :done -> :ok
      :more -> pass(model, resident, limit)
    end
  end
end

defmodule Oneiroi.Apsu.DerivedVerifyWorker do
  @moduledoc """
  The nightly check of derived state (apsu#79): a sample of
  `APSU_DERIVED_VERIFY_SAMPLE` seeded heads, each resident's values
  recomputed from the tables page by page under the fold's lock and
  compared with the rows. A difference is logged and counted by model
  and key count, never values, and the resident is marked dirty and
  reseeded. A head still seeding or already dirty is left to its seed.
  """
  use Oneiroi.Worker, queue: :apsu_derived, max_attempts: 1

  import Ecto.Query, only: [from: 2]

  require Logger

  alias Oneiroi.Config
  alias Oneiroi.Derived
  alias Oneiroi.Derived.Head
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  def run(_args) do
    sample = Config.fetch!(:apsu, :derived_verify_sample)
    limit = Config.fetch!(:apsu, :derived_seed_batch)

    heads =
      Scope.platform(fn ->
        Repo.all(
          # oneiroi:allow tenant_predicate: the nightly verifier samples every resident's seeded heads
          from(h in Head,
            where: not is_nil(h.seeded_at) and is_nil(h.seed_started_at) and is_nil(h.dirty_at),
            order_by: fragment("random()"),
            limit: ^sample,
            select: {h.module, h.resident_id}
          )
        )
      end)

    for {module, resident} <- heads, model = Derived.model_named(module), model != nil do
      check(model, resident, nil, limit)
    end

    :ok
  end

  defp check(model, resident, cursor, limit) do
    case Derived.verify_page(model, resident, cursor, limit) do
      {:ok, :done} ->
        :ok

      {:ok, next} ->
        check(model, resident, next, limit)

      {:drift, keys} ->
        Logger.warning(
          "derived model #{model.name()} drifted from its tables on #{length(keys)} key(s); " <>
            "the resident is marked dirty and reseeded",
          component: :apsu
        )

        :telemetry.execute([:oneiroi, :derived, :drift], %{keys: length(keys)}, %{
          model: model.name()
        })

        Derived.dirty(model, resident)
    end
  end
end

defmodule Oneiroi.Seshat.HouseIndexWorker do
  @moduledoc """
  The house's passage vectors kept current and backfilled, off the turn
  (seshat#199): every ten minutes a pass is queued for each house an
  active resident is in, and a classification act or a turn that found
  a unit waiting queues one at once. A pass embeds the house's eligible
  units with no vectors at their stamp, bounded by
  `SESHAT_HOUSE_INDEX_PARTS` (`Oneiroi.Seshat.Household.PassageIndex`),
  and one that leaves units waiting queues the next pass for the same
  house. The queue runs one pass at a time, so no two embed the same
  words and no lock is held.

  The house's first resident, in the order the house lists its members,
  pays and is the actor that reads the house: a house is embedded once,
  never once per resident.

  A pass stops at its first failed call and is tried again ten minutes
  and then twenty later, never back to back; the tick queues no house
  that still has a pass waiting, running or due a retry. A cross-tenant
  job; never run at boot.
  """
  use Oneiroi.Worker,
    queue: :seshat_house_index,
    unique: [period: 540, keys: [:house, :pass]],
    max_attempts: 3

  require Logger

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Gaia
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Household.Core
  alias Oneiroi.Seshat.Household.PassageIndex

  @live ~w(available scheduled executing retryable)

  @impl Oban.Worker
  def backoff(%Oban.Job{attempt: attempt}), do: 600 * attempt

  @doc """
  After a classification act by `actor`: a pass for the actor's house,
  so the unit it made eligible is embedded soon, off the turn. Answers
  `result` unchanged.
  """
  def after_classify({:ok, _} = result, actor) do
    with {:ok, w} <- Core.participate(actor), do: queue_house(w)
    result
  end

  def after_classify(result, _actor), do: result

  @doc "A pass for the household `w`, paid by its first resident, unless one already waits."
  def queue_house(w) do
    case for(m <- w.members, m.kind == "resident", do: m.id) do
      [payer | _] -> queue(w.id, payer)
      [] -> :ok
    end
  end

  @doc "A pass for `house`, paid by `resident_id`, unless one already waits."
  def queue(house, resident_id) do
    if pending?(house), do: :ok, else: enqueue(house, resident_id, 0)
  end

  def run(%{"house" => house, "resident_id" => id, "pass" => pass})
      when is_binary(house) and is_binary(id) and is_integer(pass) do
    case PassageIndex.pass(id) do
      {:ok, %{house: ^house, more: true}} ->
        enqueue(house, id, pass + 1)

      {:ok, _figures} ->
        :ok

      {:error, %{site: :seshat_house_index_pass}} = failed ->
        Logger.warning(
          "seshat: house passages not embedded for a house; its last good index stands"
        )

        failed

      # She left the house, or it can no longer be read: nothing to index.
      _gone ->
        :ok
    end
  end

  def run(_tick) do
    AgathosDaimon.active_residents()
    |> Enum.flat_map(&house_of/1)
    |> Enum.uniq_by(&elem(&1, 0))
    |> Enum.reject(fn {house, _} -> pending?(house) end)
    |> Enum.reduce_while(:ok, fn {house, payer}, :ok ->
      case enqueue(house, payer, 0) do
        :ok -> {:cont, :ok}
        failed -> {:halt, failed}
      end
    end)
  end

  defp house_of(%{id: id}) do
    with %{id: house, members: members} <- Gaia.resident_household(id),
         [payer | _] <- for(m <- members, m.kind == "resident", do: m.id) do
      [{house, payer}]
    else
      _ -> []
    end
  end

  defp enqueue(house, id, pass) do
    case Jobs.enqueue(__MODULE__, %{"house" => house, "resident_id" => id, "pass" => pass}) do
      {:ok, _job} -> :ok
      failed -> failed
    end
  end

  defp pending?(house) do
    states = Scope.platform(fn -> Jobs.states(__MODULE__, %{"house" => house}) end)
    Enum.any?(states, &(&1 in @live))
  end
end

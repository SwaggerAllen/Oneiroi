defmodule Oneiroi.Seshat.Household.HouseIndexWorker do
  @moduledoc """
  The house's passage vectors kept current and backfilled, off the turn
  (seshat/household#4): every ten minutes a pass is queued for each house
  an active resident is in, and a classification act or a turn that found
  a unit waiting queues one at once. A pass embeds the house's current
  units, classified or not, with no vectors at their stamp, bounded by
  `SESHAT_HOUSE_INDEX_PARTS` (`Oneiroi.Seshat.Household.PassageIndex`),
  and one that leaves units waiting queues the next pass for the same
  house. The queue runs one pass at a time, so no two embed the same
  words and no lock is held.

  The house's first resident who is not held, in the order the house
  lists its members, pays and is the actor that reads the house: a house
  is embedded once, never once per resident. A house with no such
  resident is logged and waits; a payer held or gone by the time her
  pass runs is logged too, and the next tick chooses the next payer.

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
  alias Oneiroi.Seshat.Household.PassageIndex
  alias Oneiroi.Seshat.Workspace

  @live ~w(available scheduled executing retryable)

  @impl Oban.Worker
  def backoff(%Oban.Job{attempt: attempt}), do: 600 * attempt

  @doc """
  After a classification act by `actor`: a pass for the actor's house,
  so the unit it made eligible is embedded soon, off the turn. Answers
  `result` unchanged.
  """
  def after_classify({:ok, _} = result, actor) do
    with {:ok, w} <- Workspace.core_participate(actor), do: queue_house(w)
    result
  end

  def after_classify(result, _actor), do: result

  @doc "A pass for the household `w`, paid by its first resident not held, unless one already waits."
  def queue_house(w) do
    case payer(w.members) do
      nil -> unpaid()
      id -> queue(w.id, id)
    end
  end

  @doc """
  The resident who pays for a house's indexing (seshat/household#4): its first
  resident member, in the order the house lists them, who is not held;
  nil when none can pay.
  """
  def payer(members) do
    Enum.find_value(members, fn
      %{kind: "resident", id: id} -> if not AgathosDaimon.held?(id), do: id
      _ -> nil
    end)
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

      # She left the house or is held, or it can no longer be read: the
      # next tick chooses the next payer.
      _gone ->
        Logger.warning(
          "seshat: a house index pass's payer can no longer read the house; the next tick chooses another"
        )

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

  defp house_of(%{id: id}), do: paid(Gaia.resident_household(id))

  defp paid(nil), do: []

  defp paid(%{id: house, members: members}) do
    case payer(members) do
      nil ->
        unpaid()
        []

      payer ->
        [{house, payer}]
    end
  end

  defp unpaid do
    Logger.warning("seshat: no resident of a house can pay its index pass; it waits")
    :ok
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

defmodule Oneiroi.Brain.Queue.MergePassRetryWorker do
  @moduledoc """
  The delayed retry of one pull request whose mergeability GitHub has not
  computed yet (sunna#201): that pull request alone, with backoff, a
  short first delay doubling under a ceiling; after the last try it is
  held, `mergeability_unresolved`, until a later trigger. Never the dirty
  flag, so no refusal spins a pass. It waits while a pass runs, the
  pass's marker its turn too, so one runs at a time.

  The delays and the tries are the build's, bounded (sunna#201): 15
  seconds first, doubling, at most 4 minutes, 6 tries.
  """
  use Oneiroi.Worker, queue: :brain_merge_pass, unique: [period: 30]

  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Brain.Queue.MergePass
  alias Oneiroi.Sunna

  @first 15
  @ceiling 240
  @tries 6

  @doc "The delay before try `n` (1-based), in seconds."
  @spec delay(pos_integer()) :: pos_integer()
  def delay(n), do: min(@first * Integer.pow(2, n - 1), @ceiling)

  @doc "The number of tries before mergeability is held unresolved."
  @spec tries() :: pos_integer()
  def tries, do: @tries

  @doc "Schedules the first retry of a candidate the pass found uncomputed."
  @spec first(map()) :: :ok
  def first(c), do: schedule(c, 1)

  defp schedule(c, n) do
    _ =
      Jobs.enqueue(
        __MODULE__,
        %{"household_id" => c.household, "task" => c.task, "act" => c.act, "try" => n},
        schedule_in: delay(n),
        unique: [
          period: :infinity,
          keys: [:household_id, :task],
          states: [:available, :scheduled]
        ]
      )

    :ok
  end

  def run(%{"household_id" => h, "task" => task, "act" => act, "try" => n}) do
    _ = retry(h, task, act, n)
    :ok
  end

  @doc "Try `n` of the pull request: read again alone, under the pass's marker."
  @spec retry(String.t(), pos_integer(), String.t(), pos_integer()) :: term()
  def retry(h, task, act, n) do
    with %{} = c <-
           Enum.find(Sunna.queue_merge_pass_eligible(h), &(&1.task == task and &1.act == act)),
         :ok <- Sunna.queue_merge_pass_claim(h) do
      try do
        MergePass.check(c, retry: fn c -> next(c, n) end)
      after
        # A trigger during the retry left the dirty flag set; the auto-merge
        # tick's recovery runs the pass for a flag set with no pass running
        # (sunna#199), so the retry asks for none itself.
        _ = Sunna.queue_merge_pass_finish(h)
      end
    else
      nil -> :none
      :busy -> schedule(%{household: h, task: task, act: act}, n)
    end
  end

  defp next(c, n) when n < @tries, do: schedule(c, n + 1)

  defp next(c, _n) do
    Sunna.queue_hold_merge_pass(
      c.household,
      c.task,
      c.act,
      %{
        reason: "mergeability_unresolved",
        head: nil,
        failed_base: nil,
        words:
          "GitHub has not said whether it can merge after #{@tries} reads; it waits for a later trigger (sunna#201)."
      },
      MergePass.actor()
    )
  end
end

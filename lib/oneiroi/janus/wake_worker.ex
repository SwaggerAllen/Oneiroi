defmodule Oneiroi.Janus.WakeWorker do
  @moduledoc """
  A succession's wake of one resident (janus#13): her runs to judge, the
  deliberation's rounds, the farewell's wakes, each a turn in her main
  conversation through the brain port (`succession_wake/2`).
  """
  # Once (janus#56): a wake is her turn, and a retry, or Lifeline's rescue
  # of a job orphaned mid-run, runs the whole turn again, its letters
  # with it. A turn that outlasts the wait is still running, never failed.
  use Oneiroi.Worker, queue: :janus_screening, max_attempts: 1

  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Config
  alias Oneiroi.Janus.Successions

  # A wake sent for a step (janus#56): run only while her succession
  # still stands where it was sent for.
  def run(%{"for" => for, "of" => owner} = args) do
    if Successions.still?(owner, for),
      do: run(Map.drop(args, ["for", "of"])),
      else: :ok
  end

  # A wake in a session named (her sealed packet thread, janus#44), or
  # in her main conversation.
  def run(%{"resident_id" => resident_id, "note" => note, "session" => key})
      when is_binary(key) do
    ran(Config.fetch!(:janus, :brain).succession_wake(resident_id, note, key))
  end

  def run(%{"resident_id" => resident_id, "note" => note}) do
    ran(Config.fetch!(:janus, :brain).succession_wake(resident_id, note))
  end

  defp ran({:ok, _answer}), do: :ok
  defp ran({:error, %{kind: :brain_wake_outlasted}}), do: :ok
  defp ran({:error, _} = failed), do: failed

  @doc "Enqueues a wake of `resident_id` with `note`, now or at `at`."
  @spec enqueue(String.t(), String.t(), DateTime.t() | nil) :: :ok | {:error, term()}
  def enqueue(resident_id, note, at \\ nil) do
    args = %{"resident_id" => resident_id, "note" => note}
    opts = if at, do: [scheduled_at: at], else: []

    case Jobs.enqueue(__MODULE__, args, opts) do
      {:ok, _job} -> :ok
      {:error, refused} -> {:error, refused}
    end
  end
end

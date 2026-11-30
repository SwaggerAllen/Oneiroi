defmodule Oneiroi.Janus.WakeWorker do
  @moduledoc """
  A succession's wake of one resident (janus#13): her units to judge, the
  deliberation's rounds, the farewell's wakes, each a turn in her main
  conversation through the brain port (`succession_wake/2`).
  """
  # Once (janus#56): a wake is her turn, and a retry, or Lifeline's rescue
  # of a job orphaned mid-run, runs the whole turn again, its letters
  # with it. A turn that outlasts the wait is still running, never failed.
  use Oneiroi.Worker, queue: :janus_screening, max_attempts: 1

  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Config
  alias Oneiroi.Janus.Rites
  alias Oneiroi.Janus.Successions

  # A wake sent for a step (janus#56): run only while her succession
  # still stands where it was sent for. A judging turn that ended (not
  # one still running past the wait) hands back what it left unjudged
  # (janus#59).
  def run(%{"for" => for, "of" => owner} = args) do
    if Successions.still?(owner, for) do
      args |> Map.drop(["for", "of"]) |> turn() |> ended(for, owner, args)
    else
      :ok
    end
  end

  def run(args), do: args |> turn() |> done()

  # A wake in a session named (her sealed packet or judging thread,
  # janus#44, #59), or in her main conversation.
  defp turn(%{"resident_id" => resident_id, "note" => note, "session" => key})
       when is_binary(key),
       do: ran(Config.fetch!(:janus, :brain).succession_wake(resident_id, note, key))

  defp turn(%{"resident_id" => resident_id, "note" => note}),
    do: ran(Config.fetch!(:janus, :brain).succession_wake(resident_id, note))

  defp ran({:ok, _answer}), do: :ended
  defp ran({:error, %{kind: :brain_wake_outlasted}}), do: :running
  defp ran({:error, _} = failed), do: failed

  defp ended(:ended, "judge:resident:" <> judge, owner, args) do
    Successions.judge_turn_ended(owner, judge, args["questions"] || [], args["nudge"] || 0)
  end

  # A room turn whose wake ended unspent ends with it (janus#63).
  defp ended(:ended, "room_turn:" <> n, owner, _args),
    do: Rites.end_room_turn(owner, String.to_integer(n), "empty")

  defp ended(result, _for, _owner, _args), do: done(result)

  defp done(:ended), do: :ok
  defp done(:running), do: :ok
  defp done({:error, _} = failed), do: failed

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

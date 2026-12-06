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
  alias Oneiroi.Janus.BrainPort
  alias Oneiroi.Janus.Successions

  # A wake sent for a step (janus#56): run only while her succession
  # still stands where it was sent for. A judging turn that ended (not
  # one still running past the wait) hands back what it left unjudged
  # (janus#59).
  # A turn that outlasted the wait ends the same way when it ends
  # (brain#166), while what it was sent for still stands.
  def run(%{"for" => for, "of" => owner} = args) do
    if Successions.still?(owner, for) do
      args
      |> Map.drop(["for", "of"])
      |> turn(&late(&1, for, owner, args))
      |> ended(for, owner, args)
    else
      :ok
    end
  end

  def run(args), do: args |> turn(nil) |> done()

  defp late(answer, for, owner, args) do
    if Successions.still?(owner, for), do: answer |> ran() |> ended(for, owner, args)
  end

  # A wake in a session named (her sealed packet or judging thread,
  # janus#44, #59), or in her main conversation.
  defp turn(%{"resident_id" => resident_id, "note" => note} = args, late) do
    port = BrainPort.impl()
    key = if is_binary(args["session"]), do: args["session"]

    cond do
      late && Code.ensure_loaded?(port) && function_exported?(port, :succession_wake, 4) ->
        ran(port.succession_wake(resident_id, note, key, late: late))

      key ->
        ran(port.succession_wake(resident_id, note, key))

      true ->
        ran(port.succession_wake(resident_id, note))
    end
  end

  defp ran({:ok, _answer}), do: :ended
  defp ran({:error, %{kind: :brain_wake_outlasted}}), do: :running
  defp ran({:error, _} = failed), do: failed

  # A turn that ended goes to the step whose wake it was (janus#79): a
  # judging turn hands back its units, a room turn ends (janus#63).
  defp ended(:ended, for, owner, args), do: Successions.turn_ended(owner, for, args)

  # The nominee's reading turn failed (janus#141, #147): its note is not
  # kept (brain#45) and the wake runs once (janus#56), so nothing else
  # would say so. Recorded on her succession for her witness's "Before
  # they met", by what failed, never by what the note held; the job
  # still fails as before.
  defp ended({:error, reason} = failed, "nominee:" <> attempt, owner, _args) do
    :ok = Successions.reading_failed(owner, attempt, reason)
    done(failed)
  end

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

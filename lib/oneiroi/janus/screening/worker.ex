defmodule Oneiroi.Janus.Screening.Worker do
  @moduledoc """
  One screening answer (janus#13): a run (a candidate's answer to one
  question) or her baseline's answer to one question, on the fork copy.
  Enqueued for each when she starts screening; unique on its key, so a
  doubled insert is one job. The key names the screening (`after`, the
  last run number before it, janus#78): a screening again in the same
  episode answers her baseline on the same question numbers, and a key
  without it found the first screening's finished job and inserted
  nothing, so the second never finished. One attempt: every ending is
  recorded as the answer's outcome inside it (janus#100), her baseline's
  bounded retries included, so Oban never retries what is recorded. An
  answer asked again by hand carries `retry`, so its key is its own.
  """
  use Oneiroi.Worker, queue: :janus_screening, max_attempts: 1

  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Janus.Screening.Service

  def run(%{"resident_id" => resident_id, "episode" => episode, "kind" => kind, "n" => n} = args) do
    case Service.answer(resident_id, episode, kind, n) do
      # A stop on a question she chose to ask again (janus#100): its
      # one retry, enqueued after the same run as this job.
      {:retry, jobs} ->
        Enum.each(jobs, fn {e, k, m, retry} ->
          enqueue(resident_id, e, k, m, args["after"] || 0, retry)
        end)

      other ->
        other
    end
  end

  @doc "Enqueues one answer of the screening after run `after_run`; `retry` names an answer asked again (janus#100)."
  @spec enqueue(
          String.t(),
          pos_integer(),
          String.t(),
          pos_integer(),
          non_neg_integer(),
          String.t() | nil
        ) :: :ok | {:error, term()}
  def enqueue(resident_id, episode, kind, n, after_run, retry \\ nil) do
    args = %{
      "resident_id" => resident_id,
      "episode" => episode,
      "kind" => kind,
      "n" => n,
      "after" => after_run,
      "retry" => retry
    }

    case Jobs.enqueue(__MODULE__, args,
           unique: [period: :infinity, keys: [:resident_id, :episode, :kind, :n, :after, :retry]]
         ) do
      {:ok, _job} -> :ok
      {:error, refused} -> {:error, refused}
    end
  end
end

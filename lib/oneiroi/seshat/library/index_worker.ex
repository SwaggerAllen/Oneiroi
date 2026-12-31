defmodule Oneiroi.Seshat.Library.IndexWorker do
  @moduledoc """
  One resident's index run after the answer (seshat/library#5): a write,
  an adoption, a move, an archive or a removal asks for it and answers
  without waiting. Requests a few seconds apart share one run (one job
  a resident while one waits); a request made while a run is under way
  waits behind it as a run of its own, so a file written meanwhile is
  indexed too. A run already held for the resident (the nightly pass, an
  import, another node's job) puts this one back a moment later.

  A run that fails is recorded as a failed run, and the job is retried;
  a retry gives memory the bookmark citations even when no file changed,
  since the try before may have raised in that pass. A request that
  names files (`awaits`) whose rows the read copy does not hold yet,
  because the write was recorded late, fails and is retried until they
  are there: it never finishes without them.
  """
  use Oneiroi.Worker,
    queue: :seshat_index,
    unique: [period: 300, keys: [:resident_id, :awaits, :cite], states: [:available, :scheduled]]

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Library.Index
  alias Oneiroi.Seshat.Tables

  @actor Actor.new(:job, "seshat_index")

  # How long a request waits before its run: the window requests share.
  @soon_seconds 5
  # How long a run that found the resident's run held waits to try again.
  @held_seconds 10

  @doc """
  Asks for the resident's index run in a few seconds; `awaits` names
  files the run must find rows for first, and `cite?` has the run give
  memory the bookmark citations though no file changed (a move, an
  archive, a removal). `{:ok, job}`, or the queue's refusal, which the
  caller logs and goes on: the nightly run picks the files up.
  """
  @spec request(String.t(), [String.t()], boolean()) :: {:ok, Oban.Job.t()} | {:error, term()}
  def request(resident_id, awaits \\ [], cite? \\ false) do
    args = %{"resident_id" => resident_id}

    args =
      if awaits == [],
        do: args,
        else: Map.put(args, "awaits", awaits |> Enum.uniq() |> Enum.sort())

    args = if cite?, do: Map.put(args, "cite", true), else: args

    if inline?(),
      do: inline(args),
      else: Jobs.enqueue(__MODULE__, args, schedule_in: @soon_seconds)
  end

  # The suite's files written before this worker assert on search right
  # after a write: under the suite the run is made at the request, its
  # failures kept from the write as the job keeps them. A test of the
  # queued path says `Process.put({__MODULE__, :queued}, true)`.
  defp inline?,
    do:
      Application.get_env(:oneiroi, __MODULE__, [])[:inline] == true and
        Process.get({__MODULE__, :queued}) != true

  defp inline(args) do
    _ran = run(args, %Oban.Job{attempt: 1, args: args})
    {:ok, %Oban.Job{args: args}}
  rescue
    exception ->
      _ = Error.caught(:seshat_after_commit_raised, :seshat_index_worker_inline_raised, exception)
      {:ok, %Oban.Job{args: args}}
  end

  def run(%{"resident_id" => id} = args, %Oban.Job{attempt: attempt}) do
    with :ok <- rows_there(id, Map.get(args, "awaits", [])) do
      case Index.run(id, @actor, wait: false, cite: attempt > 1 or args["cite"] == true) do
        {:ok, _figures} -> :ok
        {:error, %{kind: :seshat_index_busy}} -> {:snooze, @held_seconds}
        {:error, reason} -> {:error, reason}
      end
    end
  rescue
    exception ->
      Index.record_raised(id, exception, @actor)
      reraise exception, __STACKTRACE__
  end

  defp rows_there(_id, []), do: :ok

  defp rows_there(id, paths) do
    held = Scope.resident(id, fn -> Enum.filter(paths, &Tables.document/1) end)

    case paths -- held do
      [] ->
        :ok

      absent ->
        {:error,
         Error.new(:seshat_index_rows_late, :seshat_index_worker_rows_late, paths: absent)}
    end
  end
end

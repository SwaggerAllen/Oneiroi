defmodule Oneiroi.Apsu.Jobs do
  @moduledoc """
  The one door to Oban's insert surface (conventions §7, §10): an enqueue
  carries the current trace id into the job's args so the worker's log
  lines join the request's, and nothing outside this module calls
  `Oban.insert/1`, which the boundary declarations hold. It is the one
  reader of a job's state too (`states/2`), so no system names Oban's
  table.
  """
  require Logger

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Apsu.Error
  alias Oneiroi.Apsu.Queue

  # Under the suite only (conventions §17, apsu#47): no retry of the
  # insert's transaction. Oban retries one that failed on its
  # connection, after a sleep; under the sandbox every transaction nests
  # in its test's, and that failure is the test's owner exiting under a
  # subscription still folding its event. The retry found the next sync
  # test's shared connection and wrote the ended test's job into it
  # (`QuestionsObjectTest`, 2026-12-11). Oban's own guidance for a
  # transaction nested in another is no retry. Production keeps Oban's.
  @insert_opts if Application.compile_env(:oneiroi, :sandbox_callers, false),
                 do: [retry: false],
                 else: []

  @doc "Enqueues `worker` with `args`, carrying the trace id; Oban's refusal is wrapped here, once."
  @spec enqueue(module(), map(), keyword()) :: {:ok, Oban.Job.t()} | {:error, Error.t()}
  def enqueue(worker, args, opts \\ []) when is_atom(worker) and is_map(args) do
    inserted =
      args
      |> Map.put("trace_id", Keyword.get(Logger.metadata(), :trace_id))
      |> worker.new(opts)
      |> Oban.insert(@insert_opts)

    case inserted do
      {:ok, job} ->
        {:ok, job}

      {:error, reason} ->
        {:error, Error.caught(:apsu_enqueue_failed, :apsu_jobs_insert_refused, reason)}
    end
  end

  @doc """
  Whether a job about to run may run, or is discarded first (apsu#75).
  Lifeline puts a job its node left `executing` back to `available`
  without an error (apsu#20), and each fetch counts an attempt, while
  every attempt that ended on its own records an error, a snooze giving
  its attempt back: so the attempts before this one that left no error
  are the times the job died with its node. A job rescued
  `APSU_LIFELINE_RESCUES_MAX` times is discarded before it runs, with a
  warning naming its worker, queue and attempts, and an operator item
  (apsu#31) keyed by the worker, single while it is open. Its reason is
  the job's last error, which the ops read of discarded jobs shows
  (apsu#23).
  """
  @spec orphaned(Oban.Job.t()) :: :run | {:discard, String.t()}
  def orphaned(%Oban.Job{} = job) do
    rescues = rescues(job)

    if rescues > 0 and rescues >= Oneiroi.Config.fetch!(:apsu, :lifeline_rescues_max),
      do: discard(job, rescues),
      else: :run
  end

  @doc "How many times Lifeline rescued `job`: its attempts before this one that left no error."
  @spec rescues(Oban.Job.t()) :: non_neg_integer()
  def rescues(%Oban.Job{attempt: attempt, errors: errors}),
    do: max(attempt - 1 - length(errors || []), 0)

  defp discard(%Oban.Job{} = job, rescues) do
    worker = job.worker || "unknown"
    queue = job.queue || "unknown"

    said =
      "orphaned by its node #{rescues} times; discarded at attempt #{job.attempt} of #{job.max_attempts} before running again (apsu#75)"

    e = Error.new(:apsu_job_orphaned, :apsu_jobs_orphan_discarded, said)

    Logger.warning(
      "apsu: job #{job.id} (#{worker}, queue #{queue}) was #{said}",
      Keyword.merge(Oneiroi.Error.metadata(e), worker: worker, queue: queue)
    )

    _ =
      Queue.add(
        %{
          what:
            "A job died with its node #{rescues} times and was discarded: #{worker} on #{queue}",
          why:
            "Oban's Lifeline rescued job ##{job.id} from executing #{rescues} times, each time left running by a node that stopped mid-run (a deploy, or a kill such as running out of memory), so it was discarded at attempt #{job.attempt} of #{job.max_attempts} rather than run again (apsu#75). Its work waits for the worker's next scheduled run or a new enqueue. Look at the node's memory around its runs before retrying it.",
          key: "apsu-job-orphaned-#{worker}"
        },
        "platform"
      )

    {:discard, said}
  end

  @doc """
  The states of `worker`'s jobs whose args contain `args` (Postgres
  `@>`), newest first; `[]` when there is none, which includes a job the
  archive pass has moved out of Oban's table (apsu#103). Called under the caller's scope; Oban's table has
  no tenant column, so any scope reads it.
  """
  @spec states(module(), map()) :: [String.t()]
  def states(worker, args) when is_atom(worker) and is_map(args) do
    name = worker |> Module.split() |> Enum.join(".")

    Oneiroi.Repo.all(
      from(j in Oban.Job,
        where: j.worker == ^name and fragment("? @> ?", j.args, ^args),
        order_by: [desc: j.id],
        select: j.state
      )
    )
  end

  @doc """
  The state of each of `worker`'s jobs whose args contain `args`, with
  when it was last attempted (nil for one never run), newest first: an
  `executing` job is told from one its node died under by how long ago
  it started (sunna#100).
  """
  @spec attempts(module(), map()) :: [{String.t(), DateTime.t() | nil}]
  def attempts(worker, args) when is_atom(worker) and is_map(args) do
    name = worker |> Module.split() |> Enum.join(".")

    Oneiroi.Repo.all(
      from(j in Oban.Job,
        where: j.worker == ^name and fragment("? @> ?", j.args, ^args),
        order_by: [desc: j.id],
        select: {j.state, j.attempted_at}
      )
    )
  end

  @doc """
  Moves `worker`'s scheduled jobs whose args contain `args` to `at`: the
  same jobs, never a new insert, so a job put off (a snooze) runs once,
  as soon as Oban's stager finds it due (sunna#177). Only a job still
  scheduled is moved, in the same statement, so one that started
  meanwhile is never run twice. Returns how many moved. Called under the
  caller's scope.
  """
  @spec wake_scheduled(module(), map(), DateTime.t()) :: non_neg_integer()
  def wake_scheduled(worker, args, %DateTime{} = at) when is_atom(worker) and is_map(args) do
    name = worker |> Module.split() |> Enum.join(".")

    {moved, _} =
      Oneiroi.Repo.update_all(
        from(j in Oban.Job,
          where:
            j.worker == ^name and j.state == "scheduled" and fragment("? @> ?", j.args, ^args)
        ),
        set: [scheduled_at: at]
      )

    moved
  end

  @doc """
  Each of `worker`'s jobs whose args contain `args`, newest first, with
  its state, its args, when it was enqueued and when last attempted: a
  succession's judging wakes, read for what each handed a judge and how
  it stands (janus#59). Called under the caller's scope.
  """
  @spec recent(module(), map()) :: [map()]
  def recent(worker, args) when is_atom(worker) and is_map(args) do
    name = worker |> Module.split() |> Enum.join(".")

    Oneiroi.Repo.all(
      from(j in Oban.Job,
        where: j.worker == ^name and fragment("? @> ?", j.args, ^args),
        order_by: [desc: j.id],
        select: %{
          state: j.state,
          args: j.args,
          inserted_at: j.inserted_at,
          attempted_at: j.attempted_at
        }
      )
    )
  end
end

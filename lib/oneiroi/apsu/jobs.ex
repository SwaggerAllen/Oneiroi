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
  The states of `worker`'s jobs whose args contain `args` (Postgres
  `@>`), newest first; `[]` when there is none, which includes a job the
  archive pass has moved out of Oban's table (apsu#74). Called under the caller's scope; Oban's table has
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

defmodule Oneiroi.Sunna.Queue.TriageSort do
  @moduledoc """
  The release's one sort (sunna/queue#14): every live task of a house
  queue that triage covers is sorted once. A started task, or an
  unstarted one in a live batch, stays in the backlog, recorded as
  accepted with why; an unstarted task in no batch goes to triage,
  unattached. A schedule's task, a delegated session's task and a
  succession workspace's queue are left exactly as they are. `plan/1`
  reads what it would do, task by task, writing nothing; `run/1` does
  it through each task's stream, and a repeat leaves what it sorted.
  Runs at boot, once a release; `mix oneiroi.triage.preview` prints
  the plan.
  """
  use Oneiroi.Worker, queue: :sunna_work
  import Ecto.Query

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Queue.Moves
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Queue.Space
  alias Oneiroi.Sunna.Queue.TriageDesk
  alias Oneiroi.Sunna.Store.Queue, as: S

  # What starts a task: a step ever taken, finished, skipped or decided,
  # read off its history, so a reset since does not unstart it.
  @started ~w(taken done skipped decided waived)
  @live_acts ~w(active done skipped)

  @doc false
  def run(_args) do
    # Each boot also completes what a triage transition left partway
    # (sunna/queue#7, #9); a repeat finds nothing left to do.
    for h <- houses() do
      sort(h)
      TriageDesk.reconcile(h)
    end

    :ok
  end

  @doc "Sorts one house queue; `{:ok, plan}`, each entry as `plan/1` gives it."
  @spec sort(String.t()) :: {:ok, [map()]}
  def sort(h) do
    plan = plan(h)

    for p <- plan do
      Moves.locked(h, fn ->
        Moves.dispatch_move(%C.SortTask{
          id: h,
          task: p.task,
          into: p.into,
          why: p.why,
          actor: Actor.platform(),
          at: Clock.now()
        })
      end)
    end

    spin_waits(h)
    {:ok, plan}
  end

  # A source already waiting on its own spin-off has a spin-off wait from
  # the sort on (sunna/queue#14): the kind read from the relation, as any
  # wait's is (sunna/queue#11); an ordinary wait stays ordinary, and a
  # repeat finds nothing to change.
  defp spin_waits(h) do
    rows =
      Scope.platform(fn ->
        Repo.all(
          from(w in S.TaskWait,
            join: on in S.Task,
            on: on.household_id == w.household_id and on.number == w.waits_on,
            where: w.household_id == ^h and w.spin_off == false and on.source_task == w.task,
            select: {w.task, w.waits_on, w.reason}
          )
        )
      end)

    for {task, on, reason} <- rows do
      Moves.locked(h, fn ->
        Moves.dispatch_move(%C.SetTaskWait{
          id: h,
          task: task,
          on: on,
          reason: reason,
          spin_off: true,
          by: "platform",
          waits: Reads.waits(h),
          actor: Actor.platform(),
          at: Clock.now()
        })
      end)
    end
  end

  @doc "Every house queue's plan, `{household, plan}`, writing nothing."
  @spec preview() :: [{String.t(), [map()]}]
  def preview, do: for(h <- houses(), do: {h, plan(h)})

  @doc """
  What the sort would do to one house queue, writing nothing: each task
  not yet sorted, `%{task, title, into, why, labels, batch}`, `into`
  triage or accepted.
  """
  @spec plan(String.t()) :: [map()]
  def plan(h) do
    if Space.workspace?(h), do: [], else: Scope.platform(fn -> plan_rows(h) end)
  end

  defp plan_rows(h) do
    tasks =
      Repo.all(
        from(t in S.Task,
          where:
            t.household_id == ^h and t.status == "open" and is_nil(t.archived_at) and
              is_nil(t.triage) and is_nil(t.checkin) and is_nil(t.session),
          order_by: t.number
        )
      )

    started = started(h, Enum.map(tasks, & &1.number))

    for t <- tasks do
      {into, why} = sorted_into(MapSet.member?(started, t.number), t.batch)
      %{task: t.number, title: t.title, into: into, why: why, labels: t.labels, batch: t.batch}
    end
  end

  defp sorted_into(true, _batch), do: {"accepted", "started before triage"}
  defp sorted_into(false, b) when is_integer(b), do: {"accepted", "in batch #{b} at the release"}
  defp sorted_into(false, _none), do: {"triage", "unstarted and in no batch at the release"}

  defp started(_h, []), do: MapSet.new()

  defp started(h, numbers) do
    moved =
      Repo.all(
        from(x in S.History,
          where: x.household_id == ^h and x.task in ^numbers and x.what in ^@started,
          distinct: true,
          select: x.task
        )
      )

    live =
      Repo.all(
        from(a in S.Activity,
          where: a.household_id == ^h and a.task in ^numbers and a.status in ^@live_acts,
          distinct: true,
          select: a.task
        )
      )

    MapSet.new(moved ++ live)
  end

  defp houses do
    Scope.platform(fn ->
      Repo.all(from(t in S.Task, distinct: true, select: t.household_id))
    end)
    |> Enum.reject(&Space.workspace?/1)
  end
end

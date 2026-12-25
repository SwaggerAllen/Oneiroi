defmodule Oneiroi.Sunna.Queue.Restream do
  @moduledoc """
  A household's queue moved to a stream per task (sunna#126): the events
  each task had on the household's stream before the split (#124),
  copied, in order, to the task's own stream, and the release manager's
  starting state (#125) written from them. Nothing on the household's
  stream is changed or removed: every event stays where it was written,
  which is what the projections were folded from and what a replay folds
  again. The copies are `Oneiroi.Sunna.Events.Restream.Copied`, the
  original whole inside each, which the task's aggregate folds and
  nothing else reads.

  `run/2`, for one household, in order:

  1. `RestreamQueue` on the household's stream (`QueueRestreamed`, once,
     naming the tasks opened there): a node still running the code from
     before the split cannot read that event, so it can write nothing
     more to the stream after it, and what is copied next is all there
     is;
  2. each task's events copied to `task-<household_id>-<number>`, a
     stream that must not exist yet; one that does is compared, copy by
     copy, with the household's events, and left alone when they agree;
  3. the release manager's state for the household, folded from the
     same events, written where the manager reads it on start, unless it
     has one already. Written last, it is what says the move is whole.

  Idempotent: a household moved already writes nothing again, and a
  move cut short is finished by the next run. `dry_run: true` writes
  nothing and says what a run would do. `verify/1` reads the streams and
  says whether every copy is its original and the state is written.

  The queue's service runs it for a household the first time a task is
  touched after the deploy (`ensure/1`), so no move waits for an
  operator; `all/1` runs it over every household that has a queue, for
  an operator who would rather move them all at once and see the report
  (systems/sunna/queue.md, sunna#126).
  """

  alias Commanded.Event.Upcaster
  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Event.Types
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Events.Restream
  alias Oneiroi.Sunna.Queue.Household
  alias Oneiroi.Sunna.Queue.Release
  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Commands.QueueRouter
  alias Oneiroi.Sunna.Store.Queue, as: S

  import Ecto.Query, only: [from: 2]

  @doc """
  Moves a household's queue unless it is moved already: the one check
  every move on a task makes first, a single read when it is.
  """
  @spec ensure(String.t()) :: :ok | {:error, struct()}
  def ensure(household_id) do
    if seeded?(household_id) do
      :ok
    else
      with {:ok, _report} <- run(household_id), do: :ok
    end
  end

  @doc """
  Moves one household's queue (see the moduledoc), or with `dry_run:
  true` only says what it would do. Answers a report: the tasks, each
  with its events and what became of its stream (`:copied`, `:kept` when
  its copies were there and agree, `:to_copy` on a dry run), whether the
  household's stream is marked and whether the manager's state is
  written.
  """
  @spec run(String.t(), keyword()) :: {:ok, map()} | {:error, struct()}
  def run(household_id, opts \\ []) do
    if Keyword.get(opts, :dry_run, false),
      do: {:ok, report(household_id, plan(household_id, :to_copy))},
      else: move(household_id)
  end

  # One move of a household at a time across the cluster: two first
  # moves on its tasks at once would otherwise both write its manager's
  # state, the second over what the manager had already written.
  defp move(household_id),
    do: :global.trans({{__MODULE__, household_id}, self()}, fn -> moved(household_id) end)

  defp moved(household_id) do
    with :ok <- mark(household_id),
         plan = plan(household_id, :to_copy),
         {:ok, plan} <- copy(household_id, plan),
         :ok <- seed(household_id, plan) do
      {:ok, report(household_id, plan)}
    end
  end

  @doc """
  Whether a household's move is whole: its stream marked, every task's
  copies there and each the event it copies, in order, and the manager's
  state written. `{:ok, report}`, or `{:error, report}` naming what is not.
  """
  @spec verify(String.t()) :: {:ok, map()} | {:error, map()}
  def verify(household_id) do
    report = report(household_id, plan(household_id, :absent))

    whole? =
      report.marked and report.seeded and
        Enum.all?(report.tasks, &(&1.stream == :kept))

    if whole?, do: {:ok, report}, else: {:error, report}
  end

  @doc "Every household with a house queue: the ones a move would touch."
  @spec households() :: [String.t()]
  def households do
    Scope.platform(fn ->
      [S.Project, S.Template, S.Task, S.Batch, S.State]
      |> Enum.flat_map(&Repo.all(from(r in &1, distinct: true, select: r.household_id)))
      |> Enum.uniq()
      |> Enum.sort()
    end)
  end

  @doc "`run/2` over every household with a queue, each one's answer by its id."
  @spec all(keyword()) :: [{String.t(), {:ok, map()} | {:error, struct()}}]
  def all(opts \\ []), do: for(h <- households(), do: {h, run(h, opts)})

  @doc "`verify/1` over every household with a queue."
  @spec verify_all() :: [{String.t(), {:ok, map()} | {:error, map()}}]
  def verify_all, do: for(h <- households(), do: {h, verify(h)})

  # ---- the steps ----

  defp mark(household_id) do
    command = %C.RestreamQueue{actor: actor(), at: Clock.now(), id: household_id}

    case QueueRouter.dispatch_sited(command) do
      {:ok, _events} -> :ok
      {:error, _e} = refused -> refused
    end
  end

  # Each task opened on the household's stream, with its events there in
  # order and what its own stream holds.
  defp plan(household_id, missing) do
    old = old_events(household_id)

    opened =
      for %{data: %E.TaskOpened{number: n}} <- old, do: n

    by_task = Enum.group_by(Enum.filter(old, &task_event?/1), &task_of(&1.data))

    tasks =
      for n <- Enum.uniq(opened) do
        events = Map.get(by_task, n, [])
        %{task: n, events: events, stream: stream_state(household_id, n, events, missing)}
      end

    %{old: old, tasks: tasks}
  end

  defp copy(household_id, plan) do
    Enum.reduce_while(plan.tasks, {:ok, []}, fn task, {:ok, done} ->
      case copy_task(household_id, task) do
        {:ok, task} -> {:cont, {:ok, [task | done]}}
        {:error, _e} = failed -> {:halt, failed}
      end
    end)
    |> case do
      {:ok, done} -> {:ok, %{plan | tasks: Enum.reverse(done)}}
      failed -> failed
    end
  end

  defp copy_task(_household_id, %{stream: :kept} = task), do: {:ok, task}

  defp copy_task(household_id, %{stream: :to_copy, task: n, events: events} = task) do
    data =
      for r <- events do
        %EventStore.EventData{
          event_type: Types.type(Restream.Copied),
          data: Restream.copy(r.data, r.stream_version),
          metadata: %{"restreamed" => true, "source_event_id" => r.event_id}
        }
      end

    case Oneiroi.EventStore.append_to_stream(stream(household_id, n), 0, data) do
      :ok ->
        {:ok, %{task | stream: :copied}}

      # Another run copied it a moment ago: held to the originals as any
      # stream already there is.
      {:error, :wrong_expected_version} ->
        case stream_state(household_id, n, events, :absent) do
          :kept -> {:ok, %{task | stream: :kept}}
          other -> {:error, differs(n, other)}
        end

      {:error, reason} ->
        {:error,
         Error.caught(:sunna_queue_dispatch_failed, :sunna_queue_restream_append, reason, task: n)}
    end
  end

  defp copy_task(_household_id, %{task: n, stream: other}), do: {:error, differs(n, other)}

  defp differs(n, state),
    do:
      Error.new(:sunna_queue_dispatch_failed, :sunna_queue_restream_differs,
        task: n,
        stream: state
      )

  # The manager's starting state, from the household's stream as it was
  # before the split. It reads task streams alone, and none of this
  # household's has an event the manager follows until the move is whole
  # (its copies it does not follow), so it starts from the first event it
  # is given: seen through 0.
  defp seed(household_id, plan) do
    if seeded?(household_id) do
      :ok
    else
      state = Enum.reduce(plan.old, %Release{}, &Release.apply(&2, &1.data))

      Oneiroi.EventStore.record_snapshot(%EventStore.Snapshots.SnapshotData{
        source_uuid: Release.state_uuid(household_id),
        source_version: 0,
        source_type: Atom.to_string(Release),
        data: state,
        metadata: %{"restreamed" => true}
      })
    end
  end

  # ---- reads ----

  defp report(household_id, plan) do
    %{
      household: household_id,
      marked: marked?(plan.old),
      seeded: seeded?(household_id),
      tasks: for(t <- plan.tasks, do: %{task: t.task, events: length(t.events), stream: t.stream})
    }
  end

  defp old_events(household_id) do
    case Oneiroi.EventStore.stream_forward("queue-" <> household_id) do
      {:error, :stream_not_found} -> []
      stream -> Enum.to_list(stream)
    end
  end

  defp marked?(old), do: Enum.any?(old, &match?(%{data: %E.QueueRestreamed{}}, &1))

  defp seeded?(household_id) do
    match?({:ok, _}, Oneiroi.EventStore.read_snapshot(Release.state_uuid(household_id)))
  end

  # A task's own stream against the household's events for it: absent
  # (`missing`), `:kept` when it opens with a copy of each of them in
  # order, `:differs` otherwise.
  defp stream_state(household_id, n, events, missing) do
    case Oneiroi.EventStore.read_stream_forward(stream(household_id, n), 0, length(events)) do
      {:error, :stream_not_found} ->
        missing

      {:ok, copies} ->
        if copies?(copies, events), do: :kept, else: :differs
    end
  end

  defp copies?(copies, events),
    do:
      length(copies) == length(events) and
        Enum.all?(Enum.zip(copies, events), fn {c, o} -> copy_of?(c.data, o) end)

  defp copy_of?(%Restream.Copied{position: position} = copied, original),
    do:
      position == original.stream_version and
        Restream.original(copied) == Upcaster.upcast(original.data, %{})

  defp copy_of?(_other, _original), do: false

  defp task_event?(%{data: %mod{}}), do: mod in Household.task_events()
  defp task_event?(_other), do: false

  defp task_of(%E.TaskOpened{number: n}), do: n
  defp task_of(event), do: Map.get(event, :task)

  defp stream(household_id, n), do: "task-#{household_id}-#{n}"

  defp actor, do: Actor.platform()
end

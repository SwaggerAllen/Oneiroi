defmodule Oneiroi.Sunna.Queue.BatchMigration do
  @moduledoc "At deploy, retire the former Finished groups once per household, through its stream."
  use Oneiroi.Worker, queue: :sunna_work
  import Ecto.Query
  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Events.Queue.BacklogArranged
  alias Oneiroi.Sunna.Commands.Queue.MigrateBatches
  alias Oneiroi.Sunna.Commands.QueueRouter
  alias Oneiroi.Sunna.Store.Queue, as: S
  alias Oneiroi.Sunna.Queue.Moves

  def run(_) do
    houses =
      Scope.platform(fn ->
        Repo.all(
          from(b in S.Batch, where: b.legacy_order, distinct: true, select: b.household_id)
        )
      end)

    Enum.reduce_while(houses, :ok, fn h, _ ->
      case migrate(h) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  def migrate(h), do: Moves.locked(h, fn -> migrate_locked(h) end)

  defp migrate_locked(h) do
    command =
      Scope.platform(fn ->
        state = Repo.get(S.State, h) || %S.State{}

        batches =
          Repo.all(
            from(b in S.Batch,
              where: b.household_id == ^h and b.legacy_order,
              order_by: b.number,
              select: b.number
            )
          )

        members =
          Repo.all(
            from(t in S.Task,
              where: t.household_id == ^h and t.batch in ^batches,
              select: map(t, [:batch, :status, :completed_at, :archived_at])
            )
          )

        groups = Enum.group_by(members, & &1.batch)
        finished = Enum.filter(batches, &finished?(groups[&1] || []))
        empty = batches -- Enum.uniq(Map.keys(groups) ++ previously_held(h))

        %MigrateBatches{
          id: h,
          actor: Actor.platform(),
          at: Clock.now(),
          finished: finished,
          empty: empty,
          revision: Ecto.UUID.generate(),
          expected_revision: state.backlog_revision
        }
      end)

    with {:ok, _} <- QueueRouter.dispatch_sited(command), do: :ok
  end

  defp finished?(members) do
    live = Enum.reject(members, & &1.archived_at)

    live != [] and
      Enum.all?(live, &(&1.status in ["complete", "dropped"] and not is_nil(&1.completed_at)))
  end

  defp previously_held(h) do
    for %{data: %BacklogArranged{entries: entries}} <-
          Oneiroi.EventStore.stream_forward("queue-" <> h),
        entry <- entries,
        (entry[:tasks] || entry["tasks"] || []) != [],
        do: entry[:batch] || entry["batch"]
  end
end

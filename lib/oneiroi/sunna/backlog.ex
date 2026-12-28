defmodule Oneiroi.Sunna.Backlog do
  @moduledoc """
  The backlog (systems/sunna/backlog.md): the house queue's one order, batches by hand or rule, and the dependency sort.
  """
  use Boundary,
    deps: [
      Oneiroi.Sunna.Error,
      Oneiroi.Sunna.Store,
      Oneiroi.Sunna.Events,
      Oneiroi.Sunna.Rules
    ],
    exports: []

  use Oneiroi.Subsystem, system: :sunna, slug: :backlog

  alias Oneiroi.Sunna.Backlog.BatchOrder
  alias Oneiroi.Sunna.Backlog.BatchRule
  alias Oneiroi.Sunna.Backlog.Board
  alias Oneiroi.Sunna.Backlog.BoardDecisions
  alias Oneiroi.Sunna.Backlog.BoardProjection
  alias Oneiroi.Sunna.Backlog.DependencySort
  alias Oneiroi.Sunna.Backlog.Errors

  @doc false
  # The kinds this subsystem builds, gathered by `Oneiroi.Sunna.errors/0` (apsu#93).
  def errors, do: Errors.all()
  # ---- the facade (apsu#93): what the other subsystems and the system call ----

  @doc "See `BatchOrder.changed/2`."
  defexport(batch_order_changed(batch, act), span: false, do: BatchOrder.changed(batch, act))

  @doc "See `BatchOrder.decide/2`."
  defexport(batch_order_decide(s, c), span: false, do: BatchOrder.decide(s, c))

  @doc "See `BatchOrder.fold/2`."
  defexport(batch_order_fold(s, e), span: false, do: BatchOrder.fold(s, e))

  @doc "See `BatchRule.name/1`."
  defexport(batch_rule_name(value), span: false, do: BatchRule.name(value))

  @doc "See `Board.classified/2`."
  defexport(board_classified(task, labels), do: Board.classified(task, labels))

  @doc "The batch a task would join on a board (sunna/backlog#3): `{n, rule}` or `{nil, nil}`."
  defexport(board_claim_on(board, task), do: Board.claim_on(board, task))

  @doc "See `Board.entries/1`."
  defexport(board_entries(board), do: Board.entries(board))

  @doc "See `Board.finished/1`."
  defexport(board_finished(board), do: Board.finished(board))

  @doc "See `Board.labels/1`."
  defexport(board_labels(state), do: Board.labels(state))

  @doc "See `Board.load/2`."
  defexport(board_load(repo, h), do: Board.load(repo, h))

  @doc "See `Board.load/3`."
  defexport(board_load(repo, h, mode), do: Board.load(repo, h, mode))

  @doc "See `Board.preview/3`."
  defexport(board_preview(board, args, projects), do: Board.preview(board, args, projects))

  @doc "See `Board.revisions/1`."
  defexport(board_revisions(board), do: Board.revisions(board))

  @doc "See `Board.summary/1`."
  defexport(board_summary(task), do: Board.summary(task))

  @doc "See `BoardDecisions.execute/2`."
  defexport(board_decisions_execute(s, c), span: false, do: BoardDecisions.execute(s, c))

  @doc "See `BoardDecisions.fold/2`."
  defexport(board_decisions_fold(s, e), span: false, do: BoardDecisions.fold(s, e))

  @doc "See `BoardDecisions.migrate/2`."
  defexport(board_decisions_migrate(s, c), span: false, do: BoardDecisions.migrate(s, c))

  @doc "See `BoardDecisions.placement/2`."
  defexport(board_decisions_placement(s, spec),
    span: false,
    do: BoardDecisions.placement(s, spec)
  )

  @doc "See `BoardDecisions.refuse/2`."
  defexport(board_decisions_refuse(check, msg),
    span: false,
    do: BoardDecisions.refuse(check, msg)
  )

  @doc "See `BoardProjection.advance/3`."
  defexport(board_projection_advance(multi, h, input),
    do: BoardProjection.advance(multi, h, input)
  )

  @doc "See `BoardProjection.arranged/2`."
  defexport(board_projection_arranged(multi, e), do: BoardProjection.arranged(multi, e))

  @doc "See `BoardProjection.before_arrangement/2`."
  defexport(board_projection_before_arrangement(multi, h),
    do: BoardProjection.before_arrangement(multi, h)
  )

  @doc "See `BoardProjection.change/2`."
  defexport(board_projection_change(multi, e), do: BoardProjection.change(multi, e))

  @doc "See `BoardProjection.refresh/3`."
  defexport(board_projection_refresh(multi, e, cause),
    do: BoardProjection.refresh(multi, e, cause)
  )

  @doc "See `BoardProjection.sorted/3`."
  defexport(board_projection_sorted(multi, e, record),
    do: BoardProjection.sorted(multi, e, record)
  )

  @doc "See `DependencySort.preview/3`."
  defexport(dependency_sort_preview(members, edges, statuses),
    span: false,
    do: DependencySort.preview(members, edges, statuses)
  )
end

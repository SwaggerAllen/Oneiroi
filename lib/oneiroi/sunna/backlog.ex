defmodule Oneiroi.Sunna.Backlog do
  @moduledoc """
  The backlog (systems/sunna/backlog.md): the house queue's one order, batches by hand or rule, and the dependency sort.
  """
  use Boundary,
    deps: [
      Oneiroi.Sunna
    ],
    exports: [BatchOrder, BatchRule, Board, BoardDecisions, BoardProjection, DependencySort]
end

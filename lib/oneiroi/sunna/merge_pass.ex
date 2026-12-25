defmodule Oneiroi.Sunna.MergePass do
  @moduledoc """
  Merging a task's pull request into staging (systems/sunna/merge_pass.md): the merge review, the auto-merge gate and the merge pass.
  """
  use Boundary,
    deps: [
      Oneiroi.Sunna,
      Oneiroi.Sunna.Queue
    ],
    exports: [AutoMerge, Pass]
end

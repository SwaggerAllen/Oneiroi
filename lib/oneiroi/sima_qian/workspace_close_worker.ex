defmodule Oneiroi.SimaQian.WorkspaceCloseWorker do
  @moduledoc """
  A workspace's repository at its close (sima-qian#77): a real
  succession's archived, kept whole and read as it was, every roster
  witness's read on Gitea taken back first (sima-qian#76); a dry run's
  kept as it stands (sima-qian#77 as seshat#162 amends it), every roster
  witness's read taken back so nobody's outlives it, its read model's
  rows dropped by Seshat on the same close. Its events stay either way.
  A cross-tenant job, retried by Oban while the repository's host does
  not answer; running twice is harmless.
  """
  use Oneiroi.Worker, queue: :sima_qian_gitea

  alias Oneiroi.SimaQian.Gitea
  alias Oneiroi.SimaQian.Repos

  def run(%{"workspace_id" => id, "outcome" => "archive"}) do
    repo = {:workspace, id}
    with :ok <- Gitea.revoke_roster(repo), do: Repos.archive(repo)
  end

  def run(%{"workspace_id" => id, "outcome" => "remove"}),
    do: Gitea.revoke_roster({:workspace, id})
end

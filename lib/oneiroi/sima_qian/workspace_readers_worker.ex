defmodule Oneiroi.SimaQian.WorkspaceReadersWorker do
  @moduledoc """
  Takes a witness's read on a workspace's repository back on Gitea
  (sima-qian#76): one witness who left its roster (`account_id`), or
  every witness on it at its close (`roster`). For a household, grants
  or revokes according to effective read (seshat#172). A cross-tenant job, as
  every worker is; retried by Oban while Gitea does not answer.
  """
  use Oneiroi.Worker, queue: :sima_qian_gitea

  alias Oneiroi.SimaQian.Gitea

  def run(%{"household_id" => id}), do: Gitea.reconcile_household(id)

  def run(%{"workspace_id" => id, "account_id" => account_id}),
    do: Gitea.revoke({:workspace, id}, account_id)

  def run(%{"workspace_id" => id, "roster" => true}), do: Gitea.revoke_roster({:workspace, id})
end

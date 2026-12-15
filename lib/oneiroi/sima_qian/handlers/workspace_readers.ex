defmodule Oneiroi.SimaQian.Handlers.WorkspaceReaders do
  @moduledoc """
  A workspace's readers on Gitea follow its roster (sima-qian#76): a
  witness who leaves loses read on the workspace's repository, and at
  the workspace's close every witness still on it does, and the
  repository is archived or removed (sima-qian#77). Read is granted
  when the repository is made (sima-qian#75); this takes it back.

  The handler only asks: each revoke is a job
  (`Oneiroi.SimaQian.WorkspaceReadersWorker`), so a Gitea that does not
  answer is retried there and never holds up the roster's command.
  Nothing is queued while Gitea is not set up here.
  """
  use Oneiroi.Handler,
    application: Oneiroi.Commanded,
    name: "sima_qian_workspace_readers",
    # Eventual (conventions §16, apsu#39): new to a long log, it must not
    # hold strong dispatches while it replays. Caught up in production and
    # locked in priv/subscriptions.lock; its start is left as it is.
    consistency: :eventual

  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Gaia.Events.{MemberLeft, WorkspaceClosed}
  alias Oneiroi.SimaQian.GiteaQueue
  alias Oneiroi.SimaQian.WorkspaceCloseWorker
  alias Oneiroi.SimaQian.WorkspaceReadersWorker

  @impl Commanded.Event.Handler
  def init(config) do
    Oneiroi.Scope.put(:platform)
    {:ok, config}
  end

  @impl Commanded.Event.Handler
  def handle(%MemberLeft{role: "witness"} = e, _metadata),
    do: revoke(%{"workspace_id" => e.id, "account_id" => e.member_id})

  # Its close archives or removes the repository, the archive taking
  # every roster witness's read back first (sima-qian#77): one job, so
  # no revoke is left asking a repository already removed.
  def handle(%WorkspaceClosed{} = e, _metadata) do
    with {:ok, _job} <-
           Jobs.enqueue(WorkspaceCloseWorker, %{"workspace_id" => e.id, "outcome" => e.outcome}),
         do: :ok
  end

  def handle(_event, _metadata), do: :ok

  defp revoke(args) do
    if GiteaQueue.configured?() do
      with {:ok, _job} <- Jobs.enqueue(WorkspaceReadersWorker, args), do: :ok
    else
      :ok
    end
  end
end

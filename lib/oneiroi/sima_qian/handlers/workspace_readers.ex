defmodule Oneiroi.SimaQian.Handlers.WorkspaceReaders do
  @moduledoc """
  A workspace's readers on Gitea follow its roster (sima-qian#76): a
  witness who leaves loses read on the workspace's repository, and at
  the workspace's close every witness still on it does, and the
  repository is archived or removed (sima-qian#77). Read is granted
  when the repository is made (sima-qian#75); this takes it back.

  Household grants follow effective read (seshat#172). The job reads
  current membership and settings, so pending changes can share a job.

  The handler only asks: each change is a job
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
  alias Oneiroi.Gaia.Events
  alias Oneiroi.SimaQian.GiteaQueue
  alias Oneiroi.SimaQian.WorkspaceCloseWorker
  alias Oneiroi.SimaQian.WorkspaceReadersWorker

  @impl Commanded.Event.Handler
  def init(config) do
    Oneiroi.Scope.put(:platform)
    {:ok, config}
  end

  @membership [
    Events.HouseholdWitnessJoined,
    Events.HouseholdResidentJoined,
    Events.HouseholdResidentLeft
  ]
  @participation ~w(witnesses_read witnesses_post witnesses_vote)

  @impl Commanded.Event.Handler
  def handle(%event{id: id}, _metadata) when event in @membership,
    do: household(id)

  def handle(%Events.HouseholdContractAmended{id: id, bundle: bundle}, _metadata) do
    # Nested keys can be atoms after the event store's JSON round trip.
    if Enum.any?(bundle || [], &((&1["setting"] || &1[:setting]) in @participation)),
      do: household(id),
      else: :ok
  end

  def handle(%Events.HouseholdContractProposed{id: id, settings: settings}, _metadata) do
    if Enum.any?(settings || %{}, fn {key, _} -> key in ["witnesses_read", :witnesses_read] end),
      do: household(id),
      else: :ok
  end

  def handle(%Events.MemberLeft{role: "witness"} = e, _metadata),
    do: enqueue(%{"workspace_id" => e.id, "account_id" => e.member_id})

  # Its close archives or removes the repository, the archive taking
  # every roster witness's read back first (sima-qian#77): one job, so
  # no revoke is left asking a repository already removed.
  def handle(%Events.WorkspaceClosed{} = e, _metadata) do
    with {:ok, _job} <-
           Jobs.enqueue(WorkspaceCloseWorker, %{"workspace_id" => e.id, "outcome" => e.outcome}),
         do: :ok
  end

  def handle(_event, _metadata), do: :ok

  defp household(id) do
    enqueue(%{"household_id" => id},
      unique: [period: 60, keys: [:household_id], states: [:available, :scheduled]]
    )
  end

  defp enqueue(args, opts \\ []) do
    if GiteaQueue.configured?() do
      with {:ok, _job} <- Jobs.enqueue(WorkspaceReadersWorker, args, opts), do: :ok
    else
      :ok
    end
  end
end

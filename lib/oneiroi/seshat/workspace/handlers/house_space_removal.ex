defmodule Oneiroi.Seshat.Workspace.Handlers.HouseSpaceRemoval do
  @moduledoc """
  A succession workspace removed at its dry run's end (gaia#61,
  sima-qian#77 as seshat#162 amends it) has its read model's rows
  dropped: `RemoveHouseSpace` on its files' stream, which the projection
  folds. Its repository is kept, by Sima Qian's close job. A real
  succession's archived workspace keeps its rows, read as it was.

  Eventual and from the log's current end (conventions §16, apsu#39): a
  workspace removed before it was deployed has no rows to drop. A
  repeated removal records nothing.
  """
  use Oneiroi.Handler,
    application: Oneiroi.Commanded,
    name: "seshat_house_space_removal",
    consistency: :eventual,
    start_from: :current

  require Logger

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Gaia.Events.WorkspaceClosed
  alias Oneiroi.Seshat.Commands
  alias Oneiroi.Seshat.Workspace.HouseFilesRouter

  @impl Commanded.Event.Handler
  def init(config) do
    Oneiroi.Scope.put(:platform)
    {:ok, config}
  end

  @impl Commanded.Event.Handler
  def handle(%WorkspaceClosed{outcome: "remove", id: id}, _metadata) do
    %Commands.RemoveHouseSpace{
      actor: Actor.platform(),
      at: Clock.now(),
      id: "workspace-" <> id,
      space_kind: "workspace",
      space_id: id
    }
    |> HouseFilesRouter.dispatch_sited()
    |> case do
      {:ok, _events} ->
        :ok

      # Recorded, its read copy late: the rows are dropped as it catches
      # up (seshat/workspace#2).
      {:error, %{cause: :consistency_timeout}} ->
        :ok

      # Never stops the subscription: the rows left are a removed
      # workspace's, which no read reaches (seshat#114's removed refusal).
      {:error, e} ->
        Logger.error(
          "seshat: a removed workspace's read model rows were not dropped",
          Oneiroi.Error.metadata(e)
        )

        :ok
    end
  end

  def handle(_event, _metadata), do: :ok
end

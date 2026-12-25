defmodule Oneiroi.Seshat.Workspace.Handlers.HouseRenders do
  @moduledoc """
  The house's root renders follow their inputs (seshat#165): a
  household's `CONTRACT.md` when its membership, its contract or a
  signature changes, and a succession workspace's `WORKSPACE.md` when its
  roster changes, so a read never has to render them (seshat#58's
  render-on-read, retired).

  Each such Gaia event asks `Oneiroi.Seshat.Workspace.HouseRenderWorker` for the
  space's render a moment later, by which time Gaia's rows have the
  change (`gaia_workspace` is eventual); a burst of joins is one render.
  The render runs under the house's lock and through `Files.commit/4`, so
  its commit is recorded as any other (seshat#162), and it writes nothing
  when the file already says what the rows say.

  Eventual and from the log's current end (conventions §16, apsu#39):
  never a replay of the log. A space changed before it was deployed is
  rendered by its next write or its next such event.
  """
  use Oneiroi.Handler,
    application: Oneiroi.Commanded,
    name: "seshat_house_renders",
    consistency: :eventual,
    start_from: :current

  require Logger

  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Gaia.Events
  alias Oneiroi.Seshat.Workspace.HouseRenderWorker

  @household [
    Events.HouseholdWitnessJoined,
    Events.HouseholdResidentJoined,
    Events.HouseholdResidentLeft,
    Events.HouseholdContractProposed,
    Events.HouseholdContractSigned,
    Events.HouseholdContractAmended
  ]

  @roster [Events.WorkspaceOpened, Events.MemberAdmitted, Events.MemberLeft]

  @impl Commanded.Event.Handler
  def init(config) do
    Oneiroi.Scope.put(:platform)
    {:ok, config}
  end

  @impl Commanded.Event.Handler
  def handle(%module{id: id}, _metadata) when module in @household and is_binary(id),
    do: render("household", id)

  def handle(%module{id: id}, _metadata) when module in @roster and is_binary(id),
    do: render("workspace", id)

  def handle(_event, _metadata), do: :ok

  defp render(space_kind, id) do
    case Jobs.enqueue(
           HouseRenderWorker,
           %{"space_kind" => space_kind, "space_id" => id},
           schedule_in: 2,
           unique: [period: 60, keys: [:space_kind, :space_id], states: [:available, :scheduled]]
         ) do
      {:ok, _job} ->
        :ok

      # Never stops the subscription: the file is rendered again by the
      # space's next write or its next such event.
      {:error, e} ->
        Logger.error("seshat: a house render was not queued", Oneiroi.Error.metadata(e))
        :ok
    end
  end
end

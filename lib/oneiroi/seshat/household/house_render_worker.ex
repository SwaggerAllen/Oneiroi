defmodule Oneiroi.Seshat.HouseRenderWorker do
  @moduledoc """
  Renders one space's root files (seshat#165, `Oneiroi.Seshat.Handlers.HouseRenders`):
  a household's descriptor and `CONTRACT.md`, or an open succession
  workspace's descriptor and `WORKSPACE.md`, each written only when it
  differs. A workspace removed, archived or unknown is passed over.
  """
  use Oneiroi.Worker, queue: :seshat_household

  alias Oneiroi.Seshat.Household.Core
  alias Oneiroi.Seshat.Workspace

  def run(%{"space_kind" => "household", "space_id" => id}), do: rendered(id)

  def run(%{"space_kind" => "workspace", "space_id" => id}) do
    case Workspace.succession(id) do
      %Workspace{state: "open"} = w -> rendered(w)
      _closed_or_gone -> :ok
    end
  end

  defp rendered(space) do
    with {:ok, _view} <- Core.provision_for_write(space), do: :ok
  end
end

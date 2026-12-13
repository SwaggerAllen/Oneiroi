defmodule Oneiroi.Seshat.HouseCommitWorker do
  @moduledoc """
  Records again a house commit whose events failed to record after it
  landed (seshat#162), with the changes it was queued with, under the
  house's lock. The aggregate takes a sha once, so a record that did land
  (a dispatch that timed out waiting on the projection) is settled, never
  doubled. Its args: `space_kind`, `space_id`, `sha`, `message`, the
  writer's `actor`, and `changes`, as `Household.HouseCommits.record/5`
  wrote them.
  """
  use Oneiroi.Worker, queue: :seshat_household

  alias Oneiroi.Seshat.Household.Files
  alias Oneiroi.Seshat.Household.HouseCommits
  alias Oneiroi.Seshat.Workspace

  def run(%{"space_kind" => kind, "space_id" => id} = args) do
    case workspace(kind, id) do
      nil -> {:cancel, :no_such_space}
      w -> Files.locked(w, fn view -> HouseCommits.redispatch(args, view.files) end)
    end
  end

  defp workspace("household", id), do: Workspace.house(id)
  defp workspace("workspace", id), do: Workspace.succession(id)
end

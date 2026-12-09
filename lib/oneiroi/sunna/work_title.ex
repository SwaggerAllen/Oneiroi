defmodule Oneiroi.Sunna.WorkTitle do
  @moduledoc """
  What a work run's conversation is opened with, so its title names its
  task (kumbukumbu#136): the task, the activity and the queue space, and
  for a succession workspace's queue the workspace's name, which the
  title carries (D2's bound).
  """

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Gaia
  alias Oneiroi.Sunna.QueueSpace

  @doc """
  What a work run's conversation is opened with (kumbukumbu#136): its
  task, activity and queue space, and for a succession workspace's queue
  the workspace's name, which its title carries. A house task's has none,
  so its title is `Work · #<task>`.
  """
  @spec session_work(map()) :: map()
  def session_work(%{task: task, act: act, household: space}),
    do: %{task: task, act: act, space: space, space_name: space_name(space)}

  @doc """
  A work run's title for people (kumbukumbu#136), as its conversation is
  titled: `Work · #<task>`, a succession workspace's task carrying the
  workspace's name. Display, never an address.
  """
  @spec title(String.t() | nil, pos_integer() | nil) :: String.t()
  def title(space, task) do
    case space_name(space) do
      name when is_binary(name) -> "Work · #{name} · ##{task}"
      nil -> "Work · ##{task}"
    end
  end

  # A succession workspace's name for a title (D2's bound, kumbukumbu
  # #136): her slug and the episode, as the workspace's citations name
  # it, and the start of its id, so two workspaces of one name (a dry
  # run and its real succession, say) are told apart too, and two
  # workspaces' tasks of one number do not share a title.
  defp space_name(space) when is_binary(space) do
    with true <- QueueSpace.workspace?(space),
         %{resident_id: resident, episode: episode} = w <- Gaia.workspace(space) do
      slug =
        case AgathosDaimon.fetch(resident) do
          {:ok, %{slug: slug}} when is_binary(slug) -> "#{slug}-#{episode}"
          _gone -> "episode #{episode}"
        end

      dry = if Map.get(w, :dry_run) == true, do: ", dry run", else: ""
      "succession #{slug} (#{String.slice(space, 0, 6)}#{dry})"
    else
      _house -> nil
    end
  end

  defp space_name(_none), do: nil
end

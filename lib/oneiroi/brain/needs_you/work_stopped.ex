defmodule Oneiroi.Brain.NeedsYou.WorkStopped do
  @moduledoc """
  Her work line rested by a stopped run (sunna#109): the activity the
  stop ended, its task, who stopped it (the witness's Stop, or her safe
  word: said here, on his bell, never on the house's record of the
  activity), and the conversation the run ran in. It stands until one of
  them resumes the line.

  One entry for every stop while the line rests (brain#167): it lists
  every run the stops paused (`runs`), each by its title and activity,
  and every run they failed (`stopped`); its one Resume takes them all
  up. A later stop joins the entry under a new ref, the stopped run's
  id, so the push sends it once in its own right (brain#77).
  """
  @behaviour Oneiroi.Brain.NeedsYou.Source

  alias Oneiroi.Brain.NeedsYou.Entry
  alias Oneiroi.Sunna

  @doc "The entry kind."
  @spec kind() :: String.t()
  def kind, do: "work_stopped"

  @impl true
  def stages, do: [%{kind: kind(), screen: "queue"}]

  @impl true
  def entries(resident_id) do
    case Sunna.work_stopped(resident_id) do
      %{} = s ->
        [
          %Entry{
            kind: kind(),
            ref: ref(s),
            since: s.at,
            screen: "queue",
            about: %{
              task: s.task,
              household: s.household,
              act: s.act,
              session_key: s.session_key,
              by: s.by,
              words: words(s.by),
              runs: Enum.map(s.paused, &%{task: &1.task, act: &1.act, title: &1.title}),
              stopped:
                Enum.map(s.stops, &%{task: &1.task, act: &1.act, title: &1.title, by: &1.by})
            }
          }
        ]

      nil ->
        []
    end
  end

  # The latest stop's run: a later stop is a new ref, pushed once.
  defp ref(%{stops: [_ | _] = stops} = s) do
    case List.last(stops) do
      %{run_id: id} when is_binary(id) -> id
      _unknown -> s.act || "line"
    end
  end

  defp ref(s), do: s.act || "line"

  defp words("witness"), do: "Her work line rests: you stopped its run"
  defp words("safe_word"), do: "Her work line rests: she stopped its run with her safe word"
  defp words(_unknown), do: "Her work line rests after a stopped run"
end

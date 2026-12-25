defmodule Oneiroi.Kumbukumbu.PassageWorker do
  @moduledoc """
  The passage worker's old name, kept for one release so a job queued
  under it before the move still runs: it hands `perform/1` to
  `Oneiroi.Kumbukumbu.Search.PassageWorker`. Remove after the release
  that carries the PR moving kumbukumbu's subsystems into nested
  boundaries ("Code: kumbukumbu's subsystems as nested boundaries").
  """
  use Oban.Worker, queue: :kumbukumbu_passages

  alias Oneiroi.Kumbukumbu.Search.PassageWorker, as: Moved

  @impl Oban.Worker
  def perform(job), do: Moved.perform(job)
end

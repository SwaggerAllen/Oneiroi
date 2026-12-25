defmodule Oneiroi.Brain.Queue.AutoMergeTickWorker do
  @moduledoc """
  The slow tick of the platform's merge into staging (brain#169, #170):
  every `SUNNA_AUTO_MERGE_CHECK_SECONDS`, rounded up to whole minutes, it
  asks for every live merge's review into staging to be evaluated again
  (CI's end among what they wait on), and opens the release pull request
  for every household with a release step on any task, waiting or not,
  when staging is ahead of main and none is open: a merge into staging
  by hand, or with no task behind it, still gets one. And the merge
  pass's watch and recovery (sunna#199): each household whose eligible
  pull requests or staging's tip changed since the last read is
  triggered, and one whose pass's flag is set with none running, or
  whose marker a dead pass left, runs again.

  A poll, with its reason (CLAUDE.md, "pages are pushed to"): GitHub
  calls no webhook here, so the platform learns that CI finished only by
  asking. Carried on the minute's cron and run only on the minutes the
  setting names, so the setting moves without a deploy of the crontab.
  Off with `SUNNA_AUTO_MERGE_STAGING`.
  """
  use Oneiroi.Worker, queue: :brain_auto_merge_tick, unique: [period: 30]

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Queue.AutoMerge
  alias Oneiroi.Brain.Queue.AutoMergeWorker
  alias Oneiroi.Brain.Queue.MergePass
  alias Oneiroi.Brain.Queue.MergePassWorker
  alias Oneiroi.Sunna

  def run(args) do
    if Sunna.queue_auto_merge?() and (args["force"] == true or due?()), do: tick()
    :ok
  end

  @doc "Asks every live merge's review into staging again, and the release pull requests (brain#169, #170)."
  def tick do
    Sunna.queue_auto_merge_candidates()
    |> Enum.uniq_by(&{&1.household, &1.task})
    |> Enum.each(&AutoMergeWorker.ask(&1.household, &1.task))

    Sunna.queue_release_households()
    |> Enum.each(&AutoMerge.release_pr/1)

    merge_pass()
  end

  # The merge pass's watch and recovery (sunna#199): a household whose
  # pull requests or staging changed since the last read is triggered;
  # one whose flag is set with no pass running, or whose marker a dead
  # pass left, runs again.
  defp merge_pass do
    for h <- Sunna.queue_merge_pass_households(),
        MergePass.watch(h) == :triggered,
        do: MergePassWorker.trigger(h)

    Enum.each(Sunna.queue_merge_pass_recover(), &MergePassWorker.ask/1)
  end

  # The minutes the setting names: every n-th, n its seconds in whole
  # minutes, at least one.
  defp due? do
    every = max(div(Sunna.queue_auto_merge_check_seconds() + 59, 60), 1)
    minute = Clock.now() |> DateTime.to_unix() |> div(60)
    rem(minute, every) == 0
  end
end

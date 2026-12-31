defmodule Oneiroi.Brain.NeedsYou do
  @moduledoc """
  `needs_you` (spec §5, brain#65, brain#72; `systems/brain/needs_you.md`):
  everything waiting on the witness's decision, the bell that pushes it,
  what waits on her, and the failed turns run again. This module is the
  subsystem's facade; the list is `Oneiroi.Brain.NeedsYou.Listing`.
  """
  use Boundary,
    deps: [
      Oneiroi.Brain.Error,
      Oneiroi.Brain.Live,
      Oneiroi.Brain.Bookmarks,
      Oneiroi.Brain.Runner,
      Oneiroi.Brain.Tools,
      Oneiroi.AgathosDaimon,
      Oneiroi.Gaia,
      Oneiroi.Janus,
      Oneiroi.Kumbukumbu,
      Oneiroi.Seshat,
      Oneiroi.Sunna,
      Oneiroi.Truss,
      Oneiroi.Xenia
    ],
    exports: [
      # oneiroi:allow unwrapped_export a legacy Oban shim (lib/oneiroi/brain/legacy_workers.ex) runs it under its old name until the release after PR #436
      NeedsYouPushWorker
    ]

  use Oneiroi.Subsystem, system: :brain, slug: :needs_you

  # What this subsystem declares to the system's registries (apsu#93),
  # gathered by Oneiroi.Brain's own callbacks.

  @doc false
  def errors,
    do: [
      {:brain_no_such_failure, "no unsettled failed turn has that ref (brain#89)",
       remedy: "read the capture failures; one already run again or dismissed is settled"},
      {:brain_failure_retried,
       "that failed turn was already run again, from the chat or the bell, and runs once (brain#143)",
       remedy: "nothing to do: its turn is on its way, or already in the chat"},
      {:brain_failure_dismissed,
       "that failed turn was dismissed, from the chat or the bell, so nothing runs (brain#143)",
       remedy: "to have her answer now, send her a message"}
    ]

  @doc false
  def processes, do: [{:brain_needs_you_watchers, :local}, {:brain_needs_you_live, :local}]

  @doc false
  def children,
    do: [
      # The bell pushed (brain#94): who watches it, and the process that
      # computes it once a burst of notices for them.
      {Registry, keys: :duplicate, name: :brain_needs_you_watchers},
      Oneiroi.Brain.NeedsYou.Live
    ]

  @doc false
  def oban_queues,
    do: [
      # The needs-you push (brain#77): each minute, as the schedule's tick is.
      {:brain_needs_you, cron: [{"* * * * *", Oneiroi.Brain.NeedsYou.NeedsYouPushWorker}]}
    ]

  @doc false
  def pubsub_topics, do: [:needs_you]

  alias Oneiroi.Brain.NeedsYou.Listing
  alias Oneiroi.Brain.NeedsYou.Live
  alias Oneiroi.Brain.NeedsYou.Notifications
  alias Oneiroi.Brain.NeedsYou.Queue
  alias Oneiroi.Brain.NeedsYou.Retry
  alias Oneiroi.Brain.NeedsYou.WaitingOnHer

  @doc "Every entry waiting on the witness, oldest first."
  defexport(list(resident_id), do: Listing.list(resident_id))

  @doc "Runs one failed turn again: settled as retried, then started; `{:ok, label}`."
  defexport(retry_failure(resident_id, turn_ref, actor),
    do: Retry.one(resident_id, turn_ref, actor)
  )

  @doc "Runs every turn the provider refused for credit again, each purpose once; `{:ok, labels}`."
  defexport(retry_credit_failures(resident_id, actor), do: Retry.credits(resident_id, actor))

  @doc "Registers the calling process as watching `resident_id`'s bell, until it exits."
  defexport(watch(resident_id), do: Live.watch(resident_id))

  @doc "Everything waiting on the resident, oldest first."
  defexport(waiting_on_her(resident_id), do: WaitingOnHer.list(resident_id))

  @doc "See `Oneiroi.Brain.NeedsYou.WaitingOnHer.untold/2`."
  defexport(untold_waiting(resident_id, told_through),
    do: WaitingOnHer.untold(resident_id, told_through)
  )

  @doc "See `Oneiroi.Brain.NeedsYou.Notifications.kind/0`."
  defexport(notifications_kind(), do: Notifications.kind())

  @doc "Whether an entry rings this resident's bell (brain#112): every entry but a house entry (a backlog step, a task's notice, brain#174, or a house check-in's miss, sunna/checkins#22) another resident's bell rings for."
  defexport(queue_rings?(arg1), do: Queue.rings?(arg1))
end

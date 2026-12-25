defmodule Oneiroi.Brain.NeedsYou do
  @moduledoc """
  `needs_you` (spec §5, brain#65, brain#72): everything waiting on the
  witness's decision across the systems, one list, oldest first, each
  entry naming the screen its decision is made on; then the house queue's
  backlog section in the queue's own order (brain#161).

  One projection over registered sources (brain#72, the queue
  abstraction, design/queue-abstraction.md): each source declares the
  stages of its flow the witness holds and returns its entries in the
  common contract (`NeedsYou.Entry`); this module keeps only what is the
  queue's own: the registration, the check that every entry is of a
  stage its source declared, the order and the long mark. Which document
  kinds wait on him is the kind registry's declaration, read by the one
  documents adapter, so a new kind needs no change here; a new source is
  a module and one line below.

  It only shows. Nothing here decides, sends or approves, on a timeout
  or otherwise: an entry past `long_hours/0` is marked `long`, and the
  mark is all that happens (Lily's rule for it: the queue shows, the
  click is his, always).
  """
  use Boundary,
    deps: [
      Oneiroi.Brain.Error,
      Oneiroi.Brain.Live,
      Oneiroi.Brain,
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
      Entry,
      Live,
      NeedsYouPushWorker,
      Notifications,
      Queue,
      Retry,
      WaitingOnHer,
      WaitingOnHer.Entry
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

  require Logger

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.NeedsYou.Entry

  # The sources, registered once: replies (Xenia), asks and plugin
  # proposals (AgathosDaimon), documents and kind gate proposals
  # (Seshat), work (Sunna), theme proposals (Seshat, brain#80), and the
  # notifications question (Gaia's answer, brain#76), and the turns that
  # failed (Kumbukumbu's capture failures, brain#88).
  @sources [
    Oneiroi.Brain.NeedsYou.Replies,
    Oneiroi.Brain.NeedsYou.Asks,
    Oneiroi.Brain.NeedsYou.Documents,
    Oneiroi.Brain.NeedsYou.Plugins,
    Oneiroi.Brain.NeedsYou.Kinds,
    Oneiroi.Brain.NeedsYou.Theme,
    Oneiroi.Brain.NeedsYou.Notifications,
    Oneiroi.Brain.NeedsYou.Failures,
    # A version of the agreement she proposed (2026-11-16).
    Oneiroi.Brain.NeedsYou.Contracts,
    Oneiroi.Brain.NeedsYou.Remote,
    # The house queue's activities waiting on him (sunna#80).
    Oneiroi.Brain.NeedsYou.Queue,
    # A post or platform line on a task he can act on now (sunna#189,
    # #190): pushed, never counted (brain#174).
    Oneiroi.Brain.NeedsYou.TaskPosts,
    # Her work line rested by a stopped run (sunna#109).
    Oneiroi.Brain.NeedsYou.WorkStopped,
    # Her runner away, at its limit, or unable to run her model (brain#158).
    Oneiroi.Brain.NeedsYou.Runner,
    # A correction's notice to him (seshat#139), until he opens it.
    Oneiroi.Brain.NeedsYou.MemoryNotices,
    # A succession's parts waiting on him (janus#29), first in the list.
    Oneiroi.Brain.NeedsYou.Succession,
    # Her coder's limits, bindings and late delegations (sunna#218,
    # #219): the queue's source.
    Oneiroi.Brain.NeedsYou.Coder,
    # Truss daemon status and failed starts.
    Oneiroi.Brain.NeedsYou.Truss
  ]

  # Past this an entry is marked as having waited long. A mark only.
  @long_hours 48

  @doc "The hours past which an entry is marked long."
  @spec long_hours() :: pos_integer()
  def long_hours, do: @long_hours

  @doc "The registered sources."
  @spec sources() :: [module()]
  def sources, do: @sources

  # A read past this is logged with each source's share (brain#94), so a
  # slow bell names its slow source from production.
  @slow_ms 250

  @doc "Every entry waiting on the witness, oldest first."
  @spec list(String.t()) :: [map()]
  def list(resident_id) do
    now = Clock.now()
    started = System.monotonic_time(:millisecond)

    timed =
      Enum.map(@sources, fn source ->
        t = System.monotonic_time(:millisecond)
        entries = from(source, resident_id)
        {source, System.monotonic_time(:millisecond) - t, entries}
      end)

    slow(System.monotonic_time(:millisecond) - started, timed)

    # The house queue's backlog keeps its own order, after the rest
    # (brain#161); the rest are oldest first.
    {backlog, timely} = timed |> Enum.flat_map(&elem(&1, 2)) |> Enum.split_with(& &1.section)

    timely
    |> Enum.sort_by(& &1.since, DateTime)
    # A succession's alerts go to the top (the witness, 2026-11-26), in
    # their own order; the rest stay oldest first.
    |> Enum.sort_by(&if(String.starts_with?(&1.kind, "succession_"), do: 0, else: 1))
    |> Kernel.++(backlog)
    |> Enum.map(
      &(&1
        |> Map.from_struct()
        |> Map.put(:long, DateTime.diff(now, &1.since, :hour) >= @long_hours))
    )
  end

  defp slow(total, timed) when total >= @slow_ms do
    shares =
      timed
      |> Enum.sort_by(&elem(&1, 1), :desc)
      |> Enum.map_join(", ", fn {source, ms, _} ->
        "#{source |> Module.split() |> List.last()} #{ms}ms"
      end)

    Logger.info("brain: needs_you took #{total}ms: #{shares}", component: "brain")
  end

  defp slow(_total, _timed), do: :ok

  # A source's entries, each of a stage it declared: one that is not is
  # a broken adapter, said at once rather than shown wrong.
  defp from(source, resident_id) do
    declared = MapSet.new(source.stages(), &{&1.kind, &1.screen})

    for %Entry{} = e <- source.entries(resident_id) do
      if MapSet.member?(declared, {e.kind, e.screen}),
        do: e,
        else: raise(ArgumentError, "#{inspect(source)} returned an undeclared stage #{e.kind}")
    end
  end
end

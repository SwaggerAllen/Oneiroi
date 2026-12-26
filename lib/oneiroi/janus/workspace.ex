defmodule Oneiroi.Janus.Workspace do
  @moduledoc """
  A succession's workspace (janus#49, #54, #102 to #104, #120, #126,
  #129 to #131): its overview and step threads, who reads each place of
  a succession (`Readers`), its roster pushed to Gaia, and what the
  succession contributes to the house's rounds on its threads.

  The subsystem's facade (apsu#93): its siblings and the system call it
  here. Its projections and handlers are declared to the system's
  children (`children/0`).
  """
  use Oneiroi.Subsystem, system: :janus, slug: :workspace

  use Boundary,
    deps: [
      Oneiroi.Janus.Commands,
      Oneiroi.Janus.Error,
      Oneiroi.Janus.Events,
      Oneiroi.Janus.Steps,
      Oneiroi.Janus.Store,
      Oneiroi.AgathosDaimon,
      Oneiroi.Gaia,
      Oneiroi.Seshat
    ],
    exports: []

  alias Oneiroi.Janus.Workspace.Errors
  alias Oneiroi.Janus.Workspace.Readers
  alias Oneiroi.Janus.Workspace.Roster
  alias Oneiroi.Janus.Workspace.Service
  alias Oneiroi.Janus.Workspace.ThreadPort
  alias Oneiroi.Janus.Workspace.Threads

  @doc false
  # The kinds this subsystem builds, gathered by `Oneiroi.Janus.errors/0` (apsu#93).
  def errors, do: Errors.all()

  @doc "The processes this subsystem runs under the system (apsu#93): its threads' projection (janus#54), its roster pushed to Gaia (janus#102) and the step threads written into it (janus#104)."
  @spec children() :: [module()]
  def children,
    do: [
      Oneiroi.Janus.Workspace.Projectors.Threads,
      Oneiroi.Janus.Workspace.Roster,
      Oneiroi.Janus.Workspace.StepThreads
    ]

  @doc "Her succession's workspace's id for `episode` (janus#102)."
  @spec workspace_id(String.t(), pos_integer()) :: String.t()
  defexport(workspace_id(resident_id, episode), do: Roster.workspace_id(resident_id, episode))

  @doc "The workspace threads' fold (janus#54), as the aggregate replays it: pure, on every event."
  @spec apply(map(), struct()) :: map()
  defexport(apply(current, event), span: false, do: Threads.apply(current, event))

  @doc "Who reads `place` of a succession, by role, for a tool's description (janus#120)."
  @spec readers_rule(String.t()) :: String.t()
  defexport(readers_rule(place), do: Readers.rule(place))

  @doc "The places of a succession `Readers` rules on (janus#120)."
  @spec reader_places() :: [String.t()]
  defexport(reader_places(), do: Readers.places())

  @doc "The parties who read `place` of her succession (janus#120)."
  @spec reader_parties(String.t(), String.t(), keyword()) :: [%{party: String.t(), role: atom()}]
  defexport(reader_parties(resident_id, place, opts \\ []),
    do: Readers.parties(resident_id, place, opts)
  )

  @doc "Whether `party` reads `place` of her succession (janus#120)."
  @spec reads?(String.t(), String.t(), String.t(), keyword()) :: boolean()
  defexport(reads?(resident_id, place, party, opts \\ []),
    do: Readers.reads?(resident_id, place, party, opts)
  )

  @doc "Who reads `place` of her succession, in words for `viewer` (janus#120)."
  @spec reader_line(String.t(), String.t(), String.t() | nil, keyword()) :: String.t()
  defexport(reader_line(resident_id, place, viewer, opts \\ []),
    do: Readers.line(resident_id, place, viewer, opts)
  )

  @doc "A post's answer (janus#120): \"Posted to <where>; read by: …\", by name."
  @spec posted(String.t(), String.t(), String.t() | nil, keyword()) :: String.t()
  defexport(posted(resident_id, place, viewer, opts \\ []),
    do: Readers.posted(resident_id, place, viewer, opts)
  )

  @doc "Who reads `place` of her succession, for a wake's note to `viewer` (janus#120)."
  @spec who_reads(String.t(), String.t(), String.t() | nil, keyword()) :: String.t()
  defexport(who_reads(resident_id, place, viewer, opts \\ []),
    do: Readers.who_reads(resident_id, place, viewer, opts)
  )

  @doc "Who reads `place` of her succession, for `viewer` (janus#120): its readers by name and role, and the line saying so."
  @spec readers_view(String.t(), String.t(), String.t() | nil, keyword()) :: map()
  defexport(readers_view(resident_id, place, viewer, opts \\ []),
    do: Readers.view(resident_id, place, viewer, opts)
  )

  @doc "Who takes turns on a step's thread of her workspace, in order (janus#126, seshat#123)."
  @spec thread_order(String.t(), String.t(), String.t() | nil) :: [String.t()]
  defexport(thread_order(workspace_id, thread, author),
    do: ThreadPort.order(workspace_id, thread, author)
  )

  @doc "Whom a message on a step's thread may be sent to (janus#126, seshat#124)."
  @spec thread_recipients(String.t(), String.t()) :: [map()]
  defexport(thread_recipients(workspace_id, thread),
    do: ThreadPort.recipients(workspace_id, thread)
  )

  @doc "Whether a thread of her workspace takes messages (janus#140)."
  @spec thread_open?(String.t(), String.t()) :: boolean()
  defexport(thread_open?(workspace_id, thread), do: ThreadPort.open?(workspace_id, thread))

  @doc "How long a turn on a step's thread is hers, in seconds (janus#126)."
  @spec thread_window(String.t()) :: pos_integer()
  defexport(thread_window(workspace_id), do: ThreadPort.window(workspace_id))

  @doc "Who reads a step's thread, in her note (janus#120, #126)."
  @spec thread_note(String.t(), String.t(), String.t()) :: String.t() | nil
  defexport(thread_note(workspace_id, thread, resident_id),
    do: ThreadPort.note(workspace_id, thread, resident_id)
  )

  @doc "The steps a workspace has a thread for (janus#138)."
  defexport(steps(), do: Service.steps())

  @doc "Why a step has no thread, in plain words (janus#139), or nil for one that has one or is no step."
  @spec no_thread(String.t()) :: String.t() | nil
  defexport(no_thread(step), do: Service.no_thread(step))

  @doc "Where a succession stands, as a key and its words: the steps' one reading (janus#84)."
  @spec stage(map()) :: {String.t(), String.t()}
  defexport(stage(row), do: Service.stage(row))

  @doc "The step a succession event belongs to, or nil for one no feed carries (the packet's above all)."
  @spec step_of(
          struct(),
          map() | nil
        ) :: String.t() | nil
  defexport(step_of(arg1, row), do: Service.step_of(arg1, row))

  @doc ~S"""
  An event's entry in its step's feed (janus#49): what happened, who did
  it, at what version, in words every reader of the house's feed may
  read; never an artifact's words. Nil for an event no feed carries.
  """
  @spec line(
          struct(),
          (String.t() -> String.t())
        ) :: String.t() | nil
  defexport(line(e, name), do: Service.line(e, name))

  @doc ~S"""
  One thread of her workspace as `viewer` may read it (janus#54): `step`
  pool, questions, C0, or "deliberation" (the room, the judges-only
  thread). Read by her, her panel and her witness; the room by its judges
  and her witness, never by her. Each entry with its kind, who, when and
  its words, every party named, `seq` its place in the thread
  (janus#129).
  """
  @spec thread(String.t(), String.t(), Oneiroi.Actor.t()) :: {:ok, [map()]} | {:error, term()}
  defexport(thread(resident_id, step, viewer), do: Service.thread(resident_id, step, viewer))

  @doc ~S"""
  A thread with what may be done there now (janus#129): `entries`;
  `recipients`, whom a message may be sent to (her first, then her
  resident judges; empty when it takes none); `round`, its rounds
  (`open`, and the live `turn`: whose, by name, since when); `open`,
  whether it takes messages now (janus#131, #140); `thread`, true. The
  room's takes none here: its acts are its own. A step with no thread
  (judging, the encounter, janus#139) answers `%{thread: false, why}` to
  anyone who reads her succession's overview.
  """
  @spec thread_view(String.t(), String.t(), Oneiroi.Actor.t()) :: {:ok, map()} | {:error, term()}
  defexport(thread_view(resident_id, step, viewer),
    do: Service.thread_view(resident_id, step, viewer)
  )

  @doc ~S"""
  Where a message in a step's thread goes, once its checks pass
  (janus#130; the witness, 2026-12-03: "the drop down is 'send to' ...
  A named resident just goes to that resident, 'all' starts a round robin
  round"): `%{space, thread, text, to}`, `to` nil for all or a resident's
  id. Its writer is the caller, through the house's own reply (seshat#124):
  Janus, which holds every sealed record, never writes through the
  house's code (seshat#115). Refused by the check that fired: not a step
  with a thread, not a reader, no words, words past 4,000 characters, no
  open workspace.
  """
  @spec message(String.t(), String.t(), term(), term(), Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(message(resident_id, step, text, to, actor),
    do: Service.message(resident_id, step, text, to, actor)
  )

  @doc "A step thread's entry by its reply's number, as `viewer` reads the thread (janus#129), or nil."
  @spec entry(String.t(), String.t(), integer(), Oneiroi.Actor.t()) ::
          {:ok, map() | nil} | {:error, term()}
  defexport(entry(resident_id, step, number, viewer),
    do: Service.entry(resident_id, step, number, viewer)
  )

  @doc "Who reads one thread of her workspace, for `viewer` (janus#120): its readers by name and the line saying so."
  @spec readers(String.t(), String.t(), Oneiroi.Actor.t()) :: {:ok, map()} | {:error, term()}
  defexport(readers(resident_id, step, viewer), do: Service.readers(resident_id, step, viewer))

  @doc ~S"""
  The overview as `viewer` may read it (janus#49, the design's
  per-audience projections): the stage, whose move, both gates seat by
  seat with their marks, the fork as a recorded event, the steps' rows
  (the envelope's explicitly unneeded, the pool's prerequisite), the
  feeds' threads, and `excluded`: what this viewer cannot read here,
  each named (sealed, judges only, blind). Never an artifact's words and
  never a judgment, count or ranking.
  """
  @spec overview(String.t(), Oneiroi.Actor.t()) :: {:ok, map()} | {:error, term()}
  defexport(overview(resident_id, viewer), do: Service.overview(resident_id, viewer))

  @doc false
  defexport(party_names(resident_id), do: Service.party_names(resident_id))
end

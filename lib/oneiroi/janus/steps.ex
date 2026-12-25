defmodule Oneiroi.Janus.Steps do
  @moduledoc """
  The succession's steps (janus#75, #80): the engine that reads their
  declarations (`Engine`), the declarations' shape (`Step`), the
  transport through which what they send goes out (`Transport`), the
  timers and wakes as jobs, and a wake's turn (`Turns`).

  Each step is declared by the subsystem whose rules it follows, to the
  steps registry (`own_steps/0` on its facade, apsu#93); the engine
  finds them there, in the walk's order, so it names no subsystem above
  it. What every dispatch's events bring with them beyond the steps is
  the followers registry's (`followers/0`).

  The subsystem's facade (apsu#93): its siblings and the system call it
  here.
  """
  use Oneiroi.Subsystem, system: :janus, slug: :steps

  use Boundary,
    deps: [
      Oneiroi.Janus.BrainPort,
      Oneiroi.Janus.Commands,
      Oneiroi.Janus.Error,
      Oneiroi.Janus.Events,
      Oneiroi.Janus.Store,
      Oneiroi.AgathosDaimon,
      Oneiroi.Kumbukumbu
    ],
    # oneiroi:allow unwrapped_export the step behaviour and the structs every step module builds
    exports: [Step, Step.Bell, Step.Timer, Step.Wake]

  alias Oneiroi.Janus.Steps.Engine
  alias Oneiroi.Janus.Steps.Transport
  alias Oneiroi.Janus.Steps.Turns

  @doc "A command dispatched with its events followed through the declared steps and the system's followers (janus#80)."
  @spec act(String.t(), struct()) :: :ok | {:error, term()}
  defexport(act(resident_id, command), do: Transport.act(resident_id, command))

  @doc "A command dispatched with its events followed (janus#80); answers the events."
  @spec run(String.t(), struct()) :: {:ok, [struct()]} | {:error, term()}
  defexport(run(resident_id, command), do: Transport.run(resident_id, command))

  @doc "A service call's dispatch (janus#48): the judges whose marks it lapsed asked again. Answers the events."
  @spec dispatch(struct()) :: {:ok, [struct()]} | {:error, term()}
  defexport(dispatch(command), do: Transport.dispatch(command))

  @doc "What `events` bring with them (janus#80): their declared steps' wakes, timers and handlers, then the system's followers."
  @spec follow(String.t(), [struct()]) :: :ok
  defexport(follow(resident_id, events), do: Transport.follow_all(resident_id, events))

  @doc "The system's followers alone over `events` (janus#119): her consents filed."
  @spec followers(String.t(), [struct()]) :: :ok
  defexport(followers(resident_id, events), do: Transport.followers_after(resident_id, events))

  @doc "A declared step's wake, sent by the transport (janus#75, #80)."
  @spec wake(map()) :: :ok | {:error, term()}
  defexport(wake(wake), do: Transport.step_wake(wake))

  @doc "What a service call brings with it once it succeeds, by its hook (janus#76), sent by the transport."
  @spec after_act(String.t(), atom(), map()) :: term()
  defexport(after_act(resident_id, hook, extra \\ %{}),
    do: Engine.after_act(resident_id, hook, extra, Transport.opts())
  )

  @doc "A timer's unit (janus#16, #20, #80), its epoch the schedule it belongs to (janus#83)."
  @spec timer(String.t(), pos_integer(), String.t(), integer(), String.t() | nil) :: term()
  defexport(timer(resident_id, episode, kind, attempt, epoch \\ nil),
    do: Engine.timer(resident_id, episode, kind, attempt, epoch, Transport.opts())
  )

  @doc "A message a service call hands a declared step's `handle/2` (janus#79), through the transport."
  @spec handle(String.t(), atom(), term()) :: term()
  defexport(handle(resident_id, key, message),
    do: Engine.handle(resident_id, key, message, Transport.opts())
  )

  @doc ~S"""
  Every step's key and its declaring module, in the walk's order: the
  steps registry (apsu#93), each subsystem's facade declaring its own
  under `own_steps/0`. Read once and kept, the facades being the
  release's. A key the walk names that no facade declares, or one
  declared the walk does not name, or twice, raises, naming it.
  """
  @spec steps() :: [{Oneiroi.Janus.Steps.Step.key(), module()}]
  defexport(steps(), do: Engine.steps())

  @doc false
  @spec declared_steps([{module(), {Oneiroi.Janus.Steps.Step.key(), module()}}]) :: [
          {Oneiroi.Janus.Steps.Step.key(), module()}
        ]
  defexport(declared_steps(entries), do: Engine.declared_steps(entries))

  @doc "The events no step follows, on purpose (janus#80)."
  @spec ignored() :: [module()]
  defexport(ignored(), do: Engine.ignored())

  @doc "The declared steps, in order."
  @spec declared() :: [Oneiroi.Janus.Steps.Step.t()]
  defexport(declared(), do: Engine.declared())

  @doc "Whether a declared step reacts to events of `type`, or it is ignored on purpose (janus#80)."
  @spec claimed?(module()) :: boolean()
  defexport(claimed?(type), do: Engine.claimed?(type))

  @doc "The declared steps that react to `event`: a wake or timer on it, or their `handle/2`."
  @spec of_event(struct()) :: [Oneiroi.Janus.Steps.Step.t()]
  defexport(of_event(struct), do: Engine.of_event(struct))

  @doc ~S"""
  What `event` brings with it: the declared steps' wakes, timers and
  `handle/2`, in the walk's order (an event two steps answer,
  `NextChosen`'s stop and screen, is each step's own). An event no step
  reacts to and not ignored on purpose is logged (janus#80). `opts` is
  the transport: `wake`, `schedule`, `act` and `dispatch`.
  """
  @spec follow(String.t(), struct(), keyword()) :: :ok
  defexport(follow(id, event, opts), do: Engine.follow(id, event, opts))

  @doc ~S"""
  A timer fired (janus#80; `TimerWorker`, through the facade's `timer/5`): the
  declared timer of `kind` acts, if her succession is still the episode
  it was set in and its guard holds over her row now and what fired
  (`%{attempt, epoch}`, janus#83); else nothing. `opts` is the transport.
  """
  @spec timer(String.t(), pos_integer(), String.t(), integer(), String.t() | nil, keyword()) ::
          term()
  defexport(timer(id, episode, kind, attempt, epoch, opts),
    do: Engine.timer(id, episode, kind, attempt, epoch, opts)
  )

  @doc ~S"""
  A message a service call hands a declared step's `handle/2` (janus#79:
  a judge's turn given by hand), with `opts[:wake]` its transport; its
  answer is the step's.
  """
  @spec handle(String.t(), Oneiroi.Janus.Steps.Step.key(), term(), keyword()) :: term()
  defexport(handle(id, key, message, opts), do: Engine.handle(id, key, message, opts))

  @doc ~S"""
  The end of a turn a wake tagged `for` gave (janus#59, #79): the
  declared step whose wake names it takes `{:turn_ended, for, args}`
  in its `handle/2` (a room turn's, janus#63, #80, ends with it); a tag
  no such step names brings nothing.
  """
  @spec turn_ended(String.t(), String.t(), map(), keyword()) :: term()
  defexport(turn_ended(id, for, args, opts), do: Engine.turn_ended(id, for, args, opts))

  @doc ~S"""
  What a service call brings with it once it succeeds, by its hook
  (`ask_ready`, `step_finished`, …): the declared wakes `{:after, hook}`,
  in the walk's order; nothing when none is. `extra` joins the context
  (the step, the judges, …).
  """
  @spec after_act(String.t(), atom(), map(), keyword()) :: term()
  defexport(after_act(id, hook, extra, opts), do: Engine.after_act(id, hook, extra, opts))

  @doc ~S"""
  Whether a wake sent for `for` still stands (janus#56): the declared
  wake whose tag names it decides, over her succession's row; a tag no
  declared wake names goes to `fallback` (`fn id, for`), the caller's
  clauses.
  """
  @spec still?(String.t(), String.t(), (String.t(), String.t() -> boolean())) :: boolean()
  defexport(still?(id, for, fallback), do: Engine.still?(id, for, fallback))

  @doc ~S"""
  The witness's bell (janus#29, #84): every declared step's entries for
  `party`, in the walk's order, each made by `entry` (`fn bell, row`),
  its words read, and its `since` and `ref` an item's for a bell that
  rings once for each.
  """
  @spec bell(map(), String.t(), (map(), map() -> term())) :: [term()]
  defexport(bell(row, party, entry), do: Engine.bell(row, party, entry))

  @doc ~S"""
  Where a succession stands, as a key and its words (janus#49, #84, #88):
  the key the first declared step, in the walk's order, whose `stage`
  says it is at it; the words the screens' (`progress/3`'s), her name
  the house's and, while screening, its counts read now. The one
  reader, and one wording (janus#88, superseding #86's words): the
  overview, the invitation's briefing, whose move it is and the
  residents' tools say where it stands here, as the screens do.
  """
  @spec stage(map()) :: {String.t(), String.t()}
  defexport(stage(row), do: Engine.stage(row))

  @doc ~S"""
  Where a succession stands (janus#88), `name` her name and `prep` the
  preparation (screening's counts): its key and the screens' words.
  """
  @spec stage(map(), String.t(), map() | nil) :: {String.t(), String.t()}
  defexport(stage(row, name, prep), do: Engine.stage(row, name, prep))

  @doc ~S"""
  Whose move it is (janus#49, #84): the current step's `whose_move`,
  `name` giving each party the name the house uses, or where it stands
  in the screens' words (janus#88).
  """
  @spec whose_move(map(), (String.t() -> String.t())) :: String.t()
  defexport(whose_move(row, name), do: Engine.whose_move(row, name))

  @doc ~S"""
  The gate standing (janus#48, #84): the first gated step, in the walk's
  order, that still `holds?`: her set's close until it closes, then her
  freeze. With no succession, none holds: the last.
  """
  @spec gate(map() | nil) :: String.t()
  defexport(gate(row), do: Engine.gate(row))

  @doc ~S"""
  The windows standing open to her judges (janus#55, #84): each gated
  step's gate whose `window` holds over the row.
  """
  @spec open_windows(map() | nil) :: [String.t()]
  defexport(open_windows(row), do: Engine.open_windows(row))

  @doc "Each declared step's row in the workspace overview (janus#49, #84), in the walk's order."
  @spec rows(map(), (String.t() -> String.t())) :: [map()]
  defexport(rows(row, name), do: Engine.rows(row, name))

  @doc ~S"""
  The succession's steps as the screens' overview shows them, and where
  it stands in the screens' words (janus#87): each declared step's
  overview row, in the overview's order, with its kind now. Underway,
  the rows the succession is at are `now`, those before them `done`,
  those after `waits` (a state no row is at is the last row's, the
  outcome); ended (its stage `ended`), every row up to the last it
  reached and the outcome are `done`, the rest `stopped`. The words are
  the first row's in that order that has them, `name` her name, `prep`
  the preparation (screening's counts); a state no row words is said
  as it is.
  """
  @spec progress(map(), String.t(), map() | nil) :: %{steps: [map()], words: String.t()}
  defexport(progress(row, name, prep), do: Engine.progress(row, name, prep))

  @doc "Her succession's progress (janus#87), her name the house's."
  @spec progress(map(), map() | nil) :: %{steps: [map()], words: String.t()}
  defexport(progress(row, prep), do: Engine.progress(row, prep))

  @doc ~S"""
  Whether a wake sent for `for` still stands (janus#56), read when the
  wake runs: her preparation still underway, and the step it was sent
  for still open. A wake that names nothing always stands.
  """
  @spec still?(String.t(), String.t()) :: boolean()
  defexport(still?(resident_id, for), do: Turns.still?(resident_id, for))

  @doc ~S"""
  The nominee's reading wake failed (janus#141, #147): logged, and
  recorded on her succession (`NomineeReadingFailed`) by what failed,
  its kind, never the note, and never read from the copy's session. The
  succession's read carries it to her witness's "Before they met" until
  the nominee answers or is given a turn.
  """
  @spec reading_failed(String.t(), String.t(), term()) :: :ok
  defexport(reading_failed(resident_id, attempt, reason),
    do: Turns.reading_failed(resident_id, attempt, reason)
  )

  @doc ~S"""
  A wake's turn ended (janus#59, #63): the step whose wake it was takes
  what the turn left (a judging turn's units not judged whole, janus#79),
  or, for a room turn, the turn ends with it.
  """
  @spec turn_ended(String.t(), String.t(), map()) :: term()
  defexport(turn_ended(resident_id, for, args), do: Turns.turn_ended(resident_id, for, args))
end

defmodule Oneiroi.Janus.Steps.Step do
  @moduledoc """
  A succession step, declared (janus#75): its window over the succession's
  row, its readiness gate and workspace thread, the wakes it sends, the
  timers it sets, its bell entries, its stage key and its row in the
  overview, whose words say where it stands (janus#87, #88). One module a step under `lib/oneiroi/janus/steps/`,
  each listed in `Oneiroi.Janus.Steps`, whose engine reads the
  declaration; what is not declarative (the encounter's relay, the
  room's round robin, judging's batches, the farewell's cadence) is the
  step's `handle/2`, called for each event its `handles` lists.

  The keys, in the walk's order: `:proposal`, `:pool`, `:invitation`, `:questions`,
  `:c0`, `:tags`, `:packet`, `:panel`, `:screening`, `:judging`, `:results`,
  `:room`, `:deciding`, `:encounter`, `:consent`, `:farewell`, `:next`,
  `:cutover`.
  """

  defmodule Wake do
    @moduledoc """
    A wake a step sends (janus#75): on an event the aggregate recorded
    (`{:event, module}`), after a service call succeeds (`{:after,
    hook}`), or when the step's own `handle/2` or a timer's action sends
    it (`:handle`, janus#79: judging's batches); to whom (`to`, a function of the
    context to resident ids); in which session, and which thread of it
    (`session_key`, nil for a new one); tagged `tag` (the `for` tag as
    the worker reads it, a prefix when it ends in `:`), its exact text
    from `for`; its note; what else its job carries (`args`); and while
    it stands (`stands`, over the row and the tag, read when the wake
    runs, janus#56). `marked` sets the dry run's mark on its note
    (janus#27): every wake's but her witness's proposal, which says
    itself what is proposed. A whole tag (not a prefix) is its `for`
    unless `for` says otherwise. `to`'s each resident is the context's
    `to` for `note`, `for`, `session_key` and `args`.

    Its session (janus#80): `:main` her main conversation, `:packet` her
    sealed packet thread, `:judging` a judge's sealed judging thread,
    all queued; `:thread` queued in the thread `session_key` names, her
    main conversation when it names none (janus#148: the consent asks, in
    each side's encounter thread); `:encounter` a side's encounter thread
    and `:now` her main conversation, each run in the calling job and
    answered (the encounter's relay, the farewell's last ask).
    """
    @enforce_keys [:name, :on, :to, :note]
    defstruct [
      :name,
      :on,
      :to,
      :note,
      :tag,
      :for,
      :stands,
      :session_key,
      :args,
      session: :main,
      marked: true
    ]

    @type t :: %__MODULE__{
            name: atom(),
            on: {:event, module()} | {:after, atom()} | :handle,
            to: (map() -> [String.t()]),
            session: :main | :packet | :judging | :thread | :encounter | :now,
            session_key: (map() -> String.t() | nil) | nil,
            tag: String.t() | nil,
            for: (map() -> String.t() | nil) | nil,
            note: (map() -> String.t()),
            args: (map() -> map()) | nil,
            stands: (map(), String.t() -> boolean()) | nil,
            marked: boolean()
          }
  end

  defmodule Timer do
    @moduledoc """
    A timer a step sets (janus#75, #80): its kind, the event that sets
    it and whether that event does (`when`, over the context), how long
    after (seconds, or a function of the context), the attempt it
    carries (the event's, or `attempt` over the context), what it is
    guarded by when it fires (`guard`, over the row then and what fired:
    `%{attempt, epoch}`, its epoch the schedule it belongs to, janus#83), and what it does then (`action`, over the
    context: the row, `fired`, and the handler's `send`, `act`,
    `dispatch` and `schedule`). A timer a step's own action sets again
    is set by `schedule`, under its kind.
    """
    @enforce_keys [:kind, :on, :after]
    defstruct [:kind, :on, :after, :when, :attempt, :guard, :action]

    @type t :: %__MODULE__{
            kind: String.t(),
            on: {:event, module()},
            when: (map() -> boolean()) | nil,
            after: non_neg_integer() | (map() -> non_neg_integer()),
            attempt: (map() -> integer()) | nil,
            guard: (map(), map() -> boolean()) | nil,
            action: (map() -> term()) | nil
          }
  end

  defmodule Bell do
    @moduledoc """
    A bell entry a step raises for the witness (janus#29, #75): its kind,
    whether it rings for a party over the row, the page it opens, its
    words (fixed, over the row, or over the row and the party: his count
    of questions to judge, janus#79), its reference and since when. A
    bell that rings once for each of several things (her questions to
    the panel, janus#84) says so in `each`, over the row and the party:
    one entry for each item, its `since` and `ref` the item's.
    """
    @enforce_keys [:kind, :rings?, :page, :words]
    defstruct [:kind, :rings?, :page, :words, :ref, :since, :each]

    @type t :: %__MODULE__{
            kind: String.t(),
            rings?: (map(), String.t() -> boolean()),
            page: String.t(),
            words: String.t() | (map() -> String.t()) | (map(), String.t() -> String.t()),
            ref: (map() -> term()) | nil,
            since: (map() -> DateTime.t() | nil) | nil,
            each: (map(), String.t() -> [%{since: DateTime.t() | nil, ref: term()}]) | nil
          }
  end

  @enforce_keys [:key]
  defstruct [
    :key,
    :open?,
    :gate,
    :window,
    :holds?,
    :thread,
    :stage,
    :overview,
    wakes: [],
    timers: [],
    bell: [],
    handles: []
  ]

  @type key ::
          :proposal
          | :pool
          | :invitation
          | :questions
          | :c0
          | :tags
          | :packet
          | :panel
          | :screening
          | :judging
          | :results
          | :room
          | :deciding
          | :encounter
          | :consent
          | :farewell
          | :next
          | :cutover

  @type t :: %__MODULE__{
          key: key(),
          open?: (map() -> boolean()) | nil,
          gate: String.t() | nil,
          window: (map() -> boolean()) | nil,
          holds?: (map() -> boolean()) | nil,
          thread: String.t() | nil,
          wakes: [Wake.t()],
          timers: [Timer.t()],
          bell: [Bell.t()],
          handles: [module()],
          stage:
            %{
              optional(:key) => (map() -> String.t() | nil),
              optional(:whose_move) => (map(), (String.t() -> String.t()) -> String.t()),
              optional(:row) => (map(), (String.t() -> String.t()) -> map())
            }
            | nil,
          overview: overview() | nil
        }

  @typedoc """
  A step's row in the succession's overview, the screens' steps
  (janus#87): its place among the thirteen (`n`), its name and page
  (nil for a step with none), whether the succession is at it now
  (`now?`, over the row), whether an ended succession reached it, from
  what it recorded (`reached?`), and where it stands in the screens'
  words while it is this row's to say (`words`, over the row, her name
  and the preparation; nil when another row's).
  """
  @type overview :: %{
          required(:n) => non_neg_integer(),
          required(:name) => String.t(),
          required(:page) => String.t() | nil,
          optional(:now?) => (map() -> boolean()),
          optional(:reached?) => (map() -> boolean()),
          optional(:words) => (map(), String.t(), map() | nil -> String.t() | nil)
        }

  @doc """
  A stage after the room (janus#49, #84): `"after"` while the
  succession's state is one of `states`, else nil.
  """
  @spec after_room([String.t()]) :: (map() -> String.t() | nil)
  def after_room(states),
    do: fn row -> if row.state in states, do: "after" end

  @doc """
  A stage ended (janus#49, #84): `"ended"` while the succession's
  state is one of `states`, else nil.
  """
  @spec ended([String.t()]) :: (map() -> String.t() | nil)
  def ended(states),
    do: fn row -> if row.state in states, do: "ended" end

  @doc "The step's declaration."
  @callback step() :: t()

  @doc """
  What a step does that is not declarative: the escape hatch. Called
  for each event its `handles` lists, for a message a service call
  hands it (`Oneiroi.Janus.Steps.handle/4`), and for the end of a turn
  one of its wakes gave (`{:turn_ended, for, args}`). The context's
  `send` (`fn name, extra`) sends one of the step's own declared wakes,
  `extra` joining the context; its `act` (`fn command`) dispatches a
  command and follows its events, its `dispatch` only dispatches it
  (`{:ok, events}`), and its `schedule` (`fn kind, attempt, seconds,
  epoch`, the epoch nil for none, janus#83) sets a timer (janus#80),
  each the caller's transport.
  """
  @callback handle(event :: struct() | tuple(), ctx :: map()) :: term()

  @optional_callbacks handle: 2

  @doc """
  A witness's turn given to a wake (janus#144, #145): the context's
  `given`, a number of its own, so the ask sent again is a job of its
  own rather than one the unique window folds into the first.
  """
  @spec give() :: %{given: pos_integer()}
  def give, do: %{given: System.unique_integer([:positive, :monotonic])}

  @doc "What a wake's job carries for a turn given (`give/0`): nothing for the first ask."
  @spec given(map()) :: map()
  def given(%{given: n}), do: %{"given" => n}
  def given(_ctx), do: %{}
end

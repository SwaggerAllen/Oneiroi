defmodule Oneiroi.Janus.Steps do
  @moduledoc """
  The succession's steps, in one registry, and the engine that reads
  their declarations (janus#75): what an event wakes and sets, what a
  service call wakes after it succeeds, whether a wake still stands when
  it runs, the witness's bell and where a succession stands.

  Each entry is a step's key and the module declaring it (`Oneiroi.Janus.Step`),
  or nil while the step is not yet declared: for an undeclared step the
  caller's own code runs, handed in as the fallback, so the steps move
  over one at a time and each move changes nothing a resident is woken
  with (the golden wakes, `test/oneiroi/janus/golden_wakes_test.exs`).

  The engine calls nothing that calls it: the wake and timer transport
  and the fallbacks are the caller's, passed in, since `Rites` and
  `Successions` call here and an alias back would be the cycle `mix xref
  graph --format cycles` refuses.
  """

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Janus.Stage
  alias Oneiroi.Janus.Step
  alias Oneiroi.Janus.Store
  alias Oneiroi.Scope

  # The walk's order; a module once a step is declared.
  @steps [
    proposal: Oneiroi.Janus.Steps.Proposal,
    pool: Oneiroi.Janus.Steps.Pool,
    questions: Oneiroi.Janus.Steps.Questions,
    c0: Oneiroi.Janus.Steps.C0,
    packet: Oneiroi.Janus.Steps.Packet,
    panel: Oneiroi.Janus.Steps.Panel,
    screening: Oneiroi.Janus.Steps.Screening,
    judging: nil,
    results: nil,
    room: nil,
    deciding: nil,
    encounter: nil,
    consent: nil,
    farewell: nil,
    cutover: nil
  ]

  @typedoc """
  A wake's transport: whose succession it is (`owner`), to whom, its
  note, its `for` tag (or nil), its session, and whether the dry run's
  mark is set on it (`marked`).
  """
  @type send_wake :: (%{
                        owner: String.t(),
                        to: String.t(),
                        note: String.t(),
                        for: String.t() | nil,
                        session: atom(),
                        marked: boolean()
                      } ->
                        term())

  @typedoc "A timer's transport: id, episode, kind, attempt and seconds from now."
  @type schedule ::
          (String.t(), pos_integer(), String.t(), integer(), non_neg_integer() -> term())

  @doc "Every step's key and its declaring module (nil while undeclared), in the walk's order."
  @spec steps() :: [{Step.key(), module() | nil}]
  def steps, do: @steps

  @doc "The declared steps, in order."
  @spec declared() :: [Step.t()]
  def declared, do: for({_key, mod} <- steps(), mod, do: mod.step())

  @doc "The declared steps that react to `event`: a wake or timer on it, or their `handle/2`."
  @spec of_event(struct()) :: [Step.t()]
  def of_event(%type{}), do: Enum.filter(declared(), &(type in reacts_to(&1)))

  defp reacts_to(%Step{} = step) do
    on = for %{on: {:event, e}} <- step.wakes ++ step.timers, do: e
    on ++ step.handles
  end

  @doc """
  What `event` brings with it: the declared steps' wakes, timers and
  `handle/2`, then `opts[:fallback]` (`fn id, event`), the caller's code
  for the steps not yet declared, which answers an event a declared step
  took over with nothing (an event two steps answer, `NextChosen`'s
  stop and screen, is each step's own). `opts[:wake]` and
  `opts[:schedule]` are the transport.
  """
  @spec follow(String.t(), struct(), keyword()) :: term()
  def follow(id, event, opts) do
    case of_event(event) do
      [] ->
        :ok

      steps ->
        ctx = context(id, %{event: event})
        Enum.each(steps, &react(&1, event, ctx, opts))
    end

    Keyword.fetch!(opts, :fallback).(id, event)
  end

  defp react(step, %type{} = event, ctx, opts) do
    for %{on: {:event, ^type}} = wake <- step.wakes, do: deliver(wake, ctx, opts)
    for %{on: {:event, ^type}} = timer <- step.timers, do: set(timer, ctx, opts)
    if type in step.handles, do: handler(step).handle(event, ctx)
  end

  @doc """
  What a service call brings with it once it succeeds, by its hook
  (`ask_ready`, `step_finished`, …): the declared wakes `{:after, hook}`,
  in the walk's order, or `opts[:fallback]` (no arguments, else nothing),
  the caller's code, while none is declared. `extra` joins the context
  (the step, the judges, …).
  """
  @spec after_act(String.t(), atom(), map(), keyword()) :: term()
  def after_act(id, hook, extra, opts) do
    case for(step <- declared(), %{on: {:after, ^hook}} = w <- step.wakes, do: w) do
      [] ->
        Keyword.get(opts, :fallback, fn -> :ok end).()

      wakes ->
        ctx = context(id, extra)
        Enum.each(wakes, &deliver(&1, ctx, opts))
    end
  end

  @doc """
  Whether a wake sent for `for` still stands (janus#56): the declared
  wake whose tag names it decides, over her succession's row; a tag no
  declared wake names goes to `fallback` (`fn id, for`), the caller's
  clauses.
  """
  @spec still?(String.t(), String.t(), (String.t(), String.t() -> boolean())) :: boolean()
  def still?(id, for, fallback) do
    case Enum.find(declared_wakes(), &names?(&1, for)) do
      nil ->
        fallback.(id, for)

      %{stands: stands} ->
        case row(id) do
          nil -> false
          row -> is_nil(stands) or stands.(row, for)
        end
    end
  end

  defp declared_wakes, do: for(step <- declared(), w <- step.wakes, do: w)

  defp names?(%{tag: nil}, _for), do: false

  defp names?(%{tag: tag}, for) do
    if String.ends_with?(tag, ":"), do: String.starts_with?(for, tag), else: tag == for
  end

  @doc """
  The witness's bell (janus#29): `today`, the entries the caller read
  its own way, less the kinds a declared step rings, and the declared
  steps' entries for `party`, each made by `entry` (`fn bell, row`).
  """
  @spec bell(map(), String.t(), [%{kind: String.t()}], (Step.Bell.t(), map() -> term())) ::
          [term()]
  def bell(row, party, today, entry) do
    bells = for step <- declared(), b <- step.bell, do: b
    owned = MapSet.new(bells, & &1.kind)

    Enum.reject(today, &MapSet.member?(owned, &1.kind)) ++
      for b <- bells, b.rings?.(row, party), do: entry.(b, row)
  end

  @doc "Where a succession stands, as a key and its words (janus#49): a declared step's, or `Stage`'s."
  @spec stage(map()) :: {String.t(), String.t()}
  def stage(row) do
    Enum.find_value(declared(), fn
      %Step{stage: %{words: words}} -> words.(row)
      _undeclared -> nil
    end) || Stage.stage(row)
  end

  # The context a wake's `to`, `for` and `note` read: her id, her
  # succession's row now, her name as the house uses it, and what the
  # event or the call adds.
  defp context(id, extra) do
    Map.merge(%{id: id, row: row(id), name: name_of(id)}, extra)
  end

  defp row(id), do: Scope.resident(id, &Store.succession/0)

  defp name_of(id) do
    case AgathosDaimon.fetch(id) do
      {:ok, row} -> row.name
      :error -> "the resident"
    end
  end

  defp deliver(%Step.Wake{} = wake, ctx, opts) do
    send = Keyword.fetch!(opts, :wake)

    for to <- wake.to.(ctx) do
      send.(%{
        owner: ctx.id,
        to: to,
        note: wake.note.(Map.put(ctx, :to, to)),
        for: for_of(wake, ctx),
        session: wake.session,
        marked: wake.marked
      })
    end
  end

  # Its tag, when the tag is whole; a prefix's from its `for`.
  defp for_of(%{for: for}, ctx) when is_function(for), do: for.(ctx)
  defp for_of(%{tag: nil}, _ctx), do: nil

  defp for_of(%{tag: tag}, _ctx),
    do: if(String.ends_with?(tag, ":"), do: nil, else: tag)

  defp set(%Step.Timer{} = timer, ctx, opts) do
    seconds = if is_function(timer.after), do: timer.after.(ctx), else: timer.after
    attempt = Map.get(ctx.event, :attempt) || 0

    Keyword.fetch!(opts, :schedule).(ctx.id, ctx.row.episode, timer.kind, attempt, seconds)
  end

  defp handler(%Step{key: key}), do: Keyword.fetch!(steps(), key)
end

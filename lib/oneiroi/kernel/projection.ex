defmodule Oneiroi.Projection do
  @moduledoc """
  What a system's Ecto projector adopts (conventions §6, §12):

      defmodule Oneiroi.AgathosDaimon.Projectors.Resident do
        use Oneiroi.Projection, name: "agathos_daimon_resident"

        fold %ResidentCreated{} = e, _metadata, fn multi ->
          Ecto.Multi.insert(multi, :row, %Row{...})
        end
      end

  A projector is a cross-tenant job by nature: it folds every resident's
  events into rows, so it runs under the platform scope, taken on the
  process at start and set on the connection inside every projection
  transaction by `fold/3`, which is the library's `project/3` with that
  one step prepended. That is the one place the platform scope is taken
  by machinery rather than by a named call; every other cross-tenant read
  is a `Oneiroi.Scope.platform/1` a reviewer can see.
  """

  defmacro __using__(opts) do
    name = Keyword.fetch!(opts, :name)
    # Strong unless the projection says otherwise. A projection added to a
    # long-lived log replays it from the origin; while it does, a strong
    # one holds every strong dispatch on the platform (sign-in included),
    # as the workspace roster did on 2026-12-02 (conventions §16, apsu#39).
    consistency = Keyword.get(opts, :consistency, :strong)
    # From the log's first event unless the projection says otherwise. A
    # projection new to a long log starts at `:current`, eventual, and is
    # seeded once from the tables that already hold its state
    # (conventions §16): replaying the whole log is a cost that grows
    # without bound.
    start_from = Keyword.get(opts, :start_from, :origin)
    # A deliberate rebuild's knobs (kumbukumbu#129): the event store's
    # read and checkpoint batching, a pause after each event folded (the
    # milliseconds a `{module, function}` answers), and whether clients are
    # told of each fold, which a replay of old events must not do.
    subscription_opts = Keyword.get(opts, :subscription_opts, [])
    pace = Keyword.get(opts, :pace)
    notices = Keyword.get(opts, :notices, true)
    # The derived models this projection hosts (apsu#79): each folds its
    # inputs inside this projection's transaction, after its own fold.
    derives = Keyword.get(opts, :derives, [])

    after_update =
      if notices do
        quote do
          # Once the fold has committed, the resident's client is told what
          # changed (apsu#24); never the data, and never in a way that can
          # stop the projector.
          @impl Commanded.Projections.Ecto
          def after_update(event, metadata, changes) do
            alias Oneiroi.Apsu.Notices
            # Derived state's memory layer, once its rows have committed
            # with the fold's (apsu#79).
            Oneiroi.Derived.committed(changes)
            Notices.projected(unquote(name), event, metadata, changes)
            Oneiroi.Projection.pace(unquote(pace))
          end
        end
      else
        quote do
          @impl Commanded.Projections.Ecto
          def after_update(_event, _metadata, changes) do
            Oneiroi.Derived.committed(changes)
            Oneiroi.Projection.pace(unquote(pace))
          end
        end
      end

    quote do
      # How often the subscription writes its checkpoint to the event
      # store, through the store's own pool: the library's own, after every
      # event, unless configured. The suite's build batches it (apsu#50):
      # every subscription committing a row for every event, about fifty
      # commits an event, held the pool, and every strong dispatch waited
      # in the queue behind them.
      @oneiroi_subscription_opts Application.compile_env(:oneiroi, :subscription_opts, [])

      # Atoms rather than aliases, for the reason `Oneiroi.Router` gives:
      # both are read when the projector runs, and a literal alias here
      # would put every projector on the compile-connected graph.
      # oneiroi:allow subscriptions: the macro forwards its caller's options; each caller is read
      use Commanded.Projections.Ecto,
        application: Module.concat([Oneiroi, Commanded]),
        repo: Module.concat([Oneiroi, Repo]),
        name: unquote(name),
        consistency: unquote(consistency),
        start_from: unquote(start_from),
        # The build's default (apsu#50), a projection's own on top (kumbukumbu#129).
        subscription_opts: Keyword.merge(@oneiroi_subscription_opts, unquote(subscription_opts))

      import Oneiroi.Projection, only: [fold: 3]

      @oneiroi_derives unquote(derives)
      @oneiroi_projection_awaited unquote(consistency != :strong)
      @oneiroi_projection_name unquote(name)
      @oneiroi_sandboxed Application.compile_env(:oneiroi, :sandbox_callers, false)
      @before_compile Oneiroi.Projection

      @impl Commanded.Event.Handler
      def init(config) do
        Oneiroi.Scope.put(:platform)
        {:ok, config}
      end

      unquote(after_update)

      # One event a projector cannot fold never stops the app (2026-11-03,
      # the outage this is the lesson of): see `Oneiroi.Projection.failed/4`.
      @impl Commanded.Event.Handler
      def error(error, event, context),
        do: Oneiroi.Projection.failed(unquote(name), error, event, context, @oneiroi_derives)
    end
  end

  # An eventual projection says it has folded each event, after the fold
  # commits, so one dispatch can wait on it by name (`Oneiroi.Awaited`,
  # apsu#41): the library's `handle/2` returns once the transaction has.
  @doc false
  defmacro __before_compile__(env) do
    awaited = Module.get_attribute(env.module, :oneiroi_projection_awaited)
    sandboxed = Module.get_attribute(env.module, :oneiroi_sandboxed) == true

    result =
      if awaited,
        do: quote(do: Oneiroi.Awaited.handled(super(event, metadata), metadata)),
        else: quote(do: super(event, metadata))

    cond do
      sandboxed ->
        kind = if awaited, do: :eventual, else: :strong
        sandboxed(kind, Module.get_attribute(env.module, :oneiroi_projection_name), result)

      awaited ->
        quote do
          defoverridable handle: 2

          @impl Commanded.Event.Handler
          def handle(event, metadata), do: unquote(result)
        end

      true ->
        nil
    end
  end

  # Under the suite only (`Oneiroi.SandboxCallers`, conventions §17,
  # apsu#47): the fold runs on its test's sandbox, and the projection's
  # own process passes over an event the dispatch that wrote it folds
  # inline (a strong projection's, for an async test; an eventual one's,
  # when that dispatch awaited it).
  defp sandboxed(kind, name, result) do
    quote do
      defoverridable handle: 2

      @impl Commanded.Event.Handler
      def handle(event, metadata) do
        if Oneiroi.SandboxCallers.elsewhere?(unquote(kind), metadata),
          do: :ok,
          else: Oneiroi.SandboxCallers.run(metadata, fn -> unquote(result) end)
      end

      @doc false
      def __oneiroi_subscription__, do: {unquote(kind), unquote(name)}
    end
  end

  require Logger

  alias Commanded.Event.FailureContext

  # A transient failure is retried this many times, waiting this long
  # times the attempt between them: bounds, guesses, not measured.
  @retries 3
  @backoff_ms 500

  # The database's own transient refusals, by Postgres code: what a retry
  # can cure. Anything else is the event or the code, and a retry would
  # meet it again.
  @transient ~w(serialization_failure deadlock_detected lock_not_available query_canceled
                admin_shutdown crash_shutdown cannot_connect_now too_many_connections)a

  @doc """
  What a projector does with an event it could not fold (2026-11-03): a
  transient failure (the connection, a deadlock, a serialization
  conflict) is retried #{@retries} times with backoff; anything else, and a
  transient one past its retries, is set aside: logged at error with the
  projector, the event's number, type and stream, and the reason, and
  told as `[:oneiroi, :projection, :parked]` telemetry, the hook an alert
  takes when there is alerting. The event itself is never lost: it stays
  in the store, and the projector can be replayed over it once the fold
  is fixed.

  Stopping instead, the library's default, restarted the projector onto
  the same event until the supervisor gave up and the app went down with
  it: one row too long for its column took every resident offline for an
  hour. One projection a row behind is a bug; the platform down is
  everybody's day.
  """
  @spec failed(String.t(), term(), struct() | nil, FailureContext.t(), [module()]) ::
          :skip | {:retry, non_neg_integer(), FailureContext.t()}
  def failed(name, error, event, %FailureContext{} = failure, derives \\ []) do
    reason = reason(error)
    context = failure.context || %{}
    attempts = Map.get(context, :attempts, 0) + 1

    if transient?(reason) and attempts <= @retries do
      {:retry, @backoff_ms * attempts,
       %{failure | context: Map.put(context, :attempts, attempts)}}
    else
      park(name, reason, event, failure.metadata || %{}, attempts)
      # The models it derives may be missing the event as its rows are:
      # their resident reads as stale until reseeded (apsu#79). Named by
      # a string, for the reason the macro names its application so: a
      # module named here would connect every projector at compile time.
      Module.concat(["Oneiroi.Derived"]).parked(derives, event)
      :skip
    end
  end

  defp reason({:error, reason}), do: reason
  defp reason({:error, reason, _stacktrace}), do: reason
  defp reason(other), do: other

  defp transient?(%Postgrex.Error{postgres: %{code: code}}), do: code in @transient

  # A lost connection is DBConnection's, which is not on this boundary's
  # list of dependencies; named at the call rather than referenced.
  defp transient?(%{__struct__: module}),
    do: module == Module.concat([DBConnection, ConnectionError])

  defp transient?(_reason), do: false

  # The event's identity and the failure's kind, never the event's data:
  # a transcript's words are not the log's to keep.
  defp park(name, reason, event, metadata, attempts) do
    facts = %{
      projector: name,
      event_type: event_type(event),
      event_number: Map.get(metadata, :event_number),
      stream_id: Map.get(metadata, :stream_id),
      attempts: attempts,
      reason: describe(reason)
    }

    Logger.error(
      "projection parked an event it could not fold: #{facts.projector} at event " <>
        "#{facts.event_number} (#{facts.event_type}, stream #{facts.stream_id}) after " <>
        "#{attempts} attempt(s): #{facts.reason}; the event is kept in the store, and the " <>
        "projection is one event behind until it is replayed",
      component: :projection,
      error_kind: :projection_parked,
      error_site: name,
      error_cause: facts.reason
    )

    :telemetry.execute([:oneiroi, :projection, :parked], %{count: 1}, facts)
  end

  defp event_type(%{__struct__: module}), do: inspect(module)
  defp event_type(_event), do: "unknown"

  # The kind of failure, without the values that caused it: a Postgres
  # error says its code and message, which name the column's limit and
  # not the row's words.
  defp describe(%Postgrex.Error{postgres: %{code: code, message: message}}),
    do: "postgres #{code}: #{message}"

  defp describe(%{__exception__: true} = exception), do: inspect(exception.__struct__)
  defp describe(reason) when is_atom(reason), do: inspect(reason)
  defp describe(%{__struct__: module}), do: inspect(module)
  defp describe(_reason), do: "an error term"

  @doc """
  The pause after an event folded, when the projection names a function
  answering it (`pace: {module, function}`, milliseconds; kumbukumbu#129):
  a replay from the origin folds one event after another as fast as the
  database answers, and a pause spreads that load out. It runs after the
  fold's transaction has committed, so no connection is held through it.
  """
  @spec pace({module(), atom()} | nil) :: :ok
  def pace(nil), do: :ok

  def pace({module, function}) do
    case apply(module, function, []) do
      ms when is_integer(ms) and ms > 0 -> Process.sleep(ms)
      _none -> :ok
    end

    :ok
  end

  @doc """
  The library's `project/3`, with the platform scope set on the
  connection first and the derived models the projection hosts folded
  after it (`derives:`, apsu#79).
  """
  defmacro fold(event, metadata, lambda) do
    quote do
      project(unquote(event) = oneiroi_event, unquote(metadata) = oneiroi_metadata, fn multi ->
        # The multi runs in the handler's process, so the process scope
        # is taken here as well as on the connection: `init/1` runs in a
        # different process than `handle/2` in the library's own startup.
        multi =
          Ecto.Multi.run(multi, :oneiroi_scope, fn repo, _changes ->
            Oneiroi.Scope.put(:platform)
            Oneiroi.Scope.set_on_connection(repo, :platform)
          end)

        multi = unquote(lambda).(multi)
        Oneiroi.Derived.steps(multi, @oneiroi_derives, oneiroi_event, oneiroi_metadata)
      end)
    end
  end
end

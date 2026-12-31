defmodule Oneiroi.Router do
  @moduledoc """
  What a system's command router adopts:

      defmodule Oneiroi.AgathosDaimon.Router do
        use Oneiroi.Router,
          aggregate: "Oneiroi.AgathosDaimon.Resident",
          prefix: "resident-",
          commands: "Oneiroi.AgathosDaimon.Commands",
          dispatching: ~w(CreateResident MintId ...)
      end

  It names `Oneiroi.Commanded` and installs the actor middleware, so the
  validator cannot be forgotten on a router. Strong consistency by
  default: a dispatch returns once the projections have applied the
  events, which is what lets a request read its own write and lets a test
  assert on a projection without sleeping. Dispatch returns the events it
  wrote, which is what a caller that needs an allocated id reads.

  A command listed in `consistency_of: [{"Name", ["handler"]}]` waits
  on those handlers alone rather than on every strong one: a process
  manager's command, which must not wait on the process manager that is
  dispatching it (`Oneiroi.Sunna.Queue.Release`, sunna#125).

  A command listed in `awaiting: [{"Name", ["handler"]}]` is dispatched
  by `dispatch_sited/1` through `Oneiroi.Awaited`: strong as every
  command is, and besides that it returns once those eventual handlers
  have handled its events. Strong per call site, by handler name, never
  per handler (conventions §16, apsu#41): Commanded's own
  `consistency: [names]` waits on nothing for a handler that is
  eventual, and a handler made strong taxes every dispatch on the
  platform.

  A stream is named by the command's `id`; `by: :identity` names it by
  the router's own `identity/1` instead (a house queue task's
  `<household_id>-<number>`, sunna#124).

  The aggregate and the commands are named as strings and the
  application and the middleware built with `Module.concat/1`, never
  written as aliases: Commanded's `identify`, `dispatch` and `middleware`
  are macros, and the compiler treats a literal alias handed to a macro
  as a compile-time dependency whether or not the expansion needs the
  module compiled first. None of these does. The application and the
  middleware are read at dispatch time, and a command is needed only as
  a struct, which the atom this macro expands to gives as an export
  dependency, the precise one. The ratchet
  (`mix xref graph --label compile-connected --fail-above 0`) is armed
  at 0 and this is what keeps every router off that graph; the first
  version wrote the aliases and put both routers on it.

  ## The sited dispatch

  Every router defines `failed/2` and `late/1` (conventions §8); one
  that lacks either does not compile. It gets `dispatch_sited/1`, the
  one wrapper its service modules call: the events on success; a
  consistency timeout (Commanded's strong wait, or `Oneiroi.Awaited`'s)
  handed to `late(command)`, since the command was recorded and only
  the read copy is behind; the aggregate's refusal, sited already at the
  clause that decided it, passed through; and anything else the command
  bus answers (the actor middleware's refusal, an execution timeout, a
  store failure) handed to `failed(reason, command)`, which builds the
  system's error once:

      defp failed(reason, command),
        do: Error.caught(:seshat_dispatch_failed, :seshat_router_dispatch, reason,
              command: command.__struct__)

      defp late(command),
        do: Error.caught(:seshat_recorded_late, :seshat_router_late, :consistency_timeout,
              command: command.__struct__)

  Late is an error of its own kind, never a success: Commanded hands back
  no events with a timeout, so a caller that needs a number from them has
  none, and one nobody updated stops and says truthfully that the command
  was recorded. A caller that needs only to know the command landed
  matches the kind, or its cause `:consistency_timeout`, and goes on. One
  that goes on and needs the events calls `dispatch_recorded/1`, which
  reads them back from the stream by the command's own id (apsu#99); a
  row it reads next it waits for itself (`Oneiroi.Awaited.readable/2`).
  What reaches `failed/2` may have been recorded (an execution timeout
  leaves the aggregate's process running the command), unless it is a
  refusal, so its words never say that nothing was.

  The kind and the site are written in the router, as literals, rather
  than generated here: the `error_site` audit holds every site to one
  literal line with the system's prefix, and the `declarations` audit
  finds a kind constructed only where a call names it. A router whose
  middleware refusal means something of its own adds a clause for
  `{:refused, problems}` above the catch-all.

  A router also gets `refusal/1`: the same command's refusal decided and
  nothing written, the middleware's and then the aggregate's `execute`
  on the stream's state now, for a caller that must change nothing else
  on a refused move (sunna/queue#42).

  Plain `dispatch/1,2` stays Commanded's. Code in `lib` calls it only
  where conventions §8 lists, each handling the timeout itself; a test
  holds the list.
  """

  defmacro __using__(opts) do
    # The options arrive as AST (a `~w` sigil is a macro call), so each is
    # evaluated here, where the module names become atoms.
    opts = Enum.map(opts, fn {key, ast} -> {key, ast |> Code.eval_quoted() |> elem(0)} end)
    aggregate = Module.concat([Keyword.fetch!(opts, :aggregate)])
    prefix = Keyword.fetch!(opts, :prefix)
    by = identity(Keyword.get(opts, :by, :id))
    namespace = Keyword.fetch!(opts, :commands)
    commands = Enum.map(Keyword.fetch!(opts, :dispatching), &Module.concat([namespace, &1]))

    waiting =
      for {name, handlers} <- Keyword.get(opts, :consistency_of, []),
          do: {Module.concat([namespace, name]), handlers}

    plain = commands -- Enum.map(waiting, &elem(&1, 0))
    stream = stream_of(Keyword.get(opts, :by, :id))

    awaiting =
      Map.new(
        for {name, handlers} <- Keyword.get(opts, :awaiting, []),
            do: {Module.concat([namespace, name]), handlers}
      )

    timeouts =
      Map.new(
        for {name, ms} <- Keyword.get(opts, :timeouts, []),
            do: {Module.concat([namespace, name]), ms}
      )

    waited =
      for {command, handlers} <- waiting do
        quote do
          dispatch(unquote(command), to: unquote(aggregate), consistency: unquote(handlers))
        end
      end

    quote do
      use Commanded.Commands.Router,
        application: Module.concat([Oneiroi, Commanded]),
        default_consistency: :strong,
        default_dispatch_return: :events

      middleware(Module.concat([Oneiroi, Commanded, Middleware, Actor]))
      identify(unquote(aggregate), by: unquote(by), prefix: unquote(prefix))
      dispatch(unquote(plain), to: unquote(aggregate))
      unquote_splicing(waited)

      # Read by `dispatch_sited/1`: the eventual handlers a command waits
      # on by name (`Oneiroi.Awaited`, apsu#41).
      @oneiroi_router_awaiting unquote(Macro.escape(awaiting))

      # Read by `dispatch_sited/1`: a command given longer than Commanded's
      # five seconds to run on its aggregate (apsu#48), one that loads a
      # whole copied history in a background job (agathos-daimon#67).
      @oneiroi_router_timeouts unquote(Macro.escape(timeouts))

      # Every other command's bound under the test build only (apsu#48):
      # CI's strong subscriptions can lag past Commanded's five seconds
      # behind the async phase's events. Nil, Commanded's own, elsewhere.
      @oneiroi_router_default_timeout Application.compile_env(:oneiroi, :dispatch_timeout)

      # Read by `refusal/1`: the aggregate a command's refusal is decided
      # by, and the stream it names, as the dispatch would name it.
      @oneiroi_router_aggregate unquote(Keyword.fetch!(opts, :aggregate))

      @doc false
      def __stream__(command) do
        case unquote(stream).(command) do
          nil -> nil
          id -> unquote(prefix) <> to_string(id)
        end
      end

      # Read by the records export's test (sima-qian#20): every stream a
      # router writes is either exported or excluded by name, so a new
      # system's stream cannot be left out of a backup without a word.
      @doc false
      def __stream_prefix__, do: unquote(prefix)

      # Read by a succession's cutover (sima-qian#68): the aggregate a
      # replaced stream's process holds, stopped so it reloads.
      @doc false
      def __aggregate__, do: unquote(aggregate)

      @before_compile Oneiroi.Router
    end
  end

  # A stream named by a command's field, `:id` unless the router says;
  # or, with `by: :identity`, by the router's own `identity/1` (a task of
  # the house queue, named by its household and its number, sunna#124).
  # A capture of the router itself puts nothing on the compile graph.
  defp identity(:identity), do: quote(do: &__MODULE__.identity/1)
  defp identity(field) when is_atom(field), do: field

  # The same stream id as a function of the command, for `refusal/1`.
  defp stream_of(:identity), do: quote(do: &__MODULE__.identity/1)
  defp stream_of(field) when is_atom(field), do: quote(do: &Map.get(&1, unquote(field)))

  @doc false
  defmacro __before_compile__(env) do
    defines_failed_and_late!(env)

    quote do
      unquote(sited())
      unquote(recorded())
      unquote(sited_answers())
      unquote(refusal())
    end
  end

  # What `dispatch_sited/1` answers for each outcome of the dispatch: a
  # consistency timeout is the command recorded with its read copy late.
  defp sited_answers do
    quote do
      defp sited_answer({:ok, events}, _command), do: {:ok, events}
      defp sited_answer({:error, :consistency_timeout}, command), do: {:error, late(command)}
      defp sited_answer({:error, %{__struct__: _, site: _}} = refused, _command), do: refused
      defp sited_answer({:error, reason}, command), do: {:error, failed(reason, command)}
    end
  end

  # `dispatch_sited/1` and the routers' test readers of its two answers.
  defp sited do
    quote do
      @doc """
      Dispatches `command` and returns its events, or an error that
      names its site: recorded with the read copy late, as `late/1`
      builds it; the aggregate's refusal as it decided it; or the
      command bus's own failure as `failed/2` builds it (`Oneiroi.Router`).
      """
      @spec dispatch_sited(struct()) :: {:ok, [struct()]} | {:error, struct()}
      def dispatch_sited(command), do: command |> dispatched([]) |> sited_answer(command)

      defp dispatched(command, opts) do
        awaiting = Map.get(@oneiroi_router_awaiting, command.__struct__, [])

        extra =
          case Map.get(@oneiroi_router_timeouts, command.__struct__) ||
                 @oneiroi_router_default_timeout do
            nil -> opts
            ms -> [timeout: ms] ++ opts
          end

        Oneiroi.Awaited.dispatch(&__MODULE__.dispatch(command, &1 ++ extra), awaiting)
      end

      # Read by the routers' test (conventions §8): what this router's
      # catch-all and its late answer build, so the words are checked
      # from the routers themselves rather than from a written list.
      @doc false
      def __failed__(reason, command), do: failed(reason, command)

      @doc false
      def __late__(command), do: late(command)
    end
  end

  # A router without its own answers for a failed dispatch and a late one
  # does not compile (conventions §8).
  defp defines_failed_and_late!(env) do
    missing =
      for {name, arity} <- [failed: 2, late: 1],
          not Module.defines?(env.module, {name, arity}),
          do: "#{name}/#{arity}"

    if missing != [] do
      raise CompileError,
        file: env.file,
        line: 0,
        description:
          "#{inspect(env.module)} uses Oneiroi.Router and does not define " <>
            Enum.join(missing, " or ") <>
            ": every router builds its own error for a failed dispatch and for one " <>
            "recorded with its read copy late (Oneiroi.Router, conventions §8)"
    end
  end

  # `dispatch_recorded/1` (apsu#99), beside `dispatch_sited/1` and built on it.
  defp recorded do
    quote do
      @doc """
      Dispatches `command` as `dispatch_sited/1` does, but recorded with
      its read copy late it answers the events the command recorded, read
      back from its stream by the command's own id (apsu#99): what an
      on-time dispatch hands back, for a caller that goes on as recorded
      and needs a number or an outcome from them. Events that cannot be
      read back leave the late answer as `late/1` builds it.
      """
      @spec dispatch_recorded(struct()) :: {:ok, [struct()]} | {:error, struct()}
      def dispatch_recorded(command) do
        id = Commanded.UUID.uuid4()

        case dispatched(command, command_uuid: id) do
          {:error, :consistency_timeout} = late ->
            case Oneiroi.Awaited.recorded(__stream__(command), id) do
              {:ok, events} -> {:ok, events}
              :error -> sited_answer(late, command)
            end

          other ->
            sited_answer(other, command)
        end
      end
    end
  end

  # `refusal/1` (sunna/queue#42), beside `dispatch_sited/1` and built with it.
  defp refusal do
    quote do
      @doc """
      Whether `command` would be refused, decided as its dispatch
      decides it and writing nothing: the actor middleware's refusal,
      then the aggregate's own, run on the stream's state now. `:ok`
      when both would accept it; a caller that must change nothing on
      a refused move asks this before it acts.
      """
      @spec refusal(struct()) :: :ok | {:error, struct()}
      def refusal(command) do
        case Module.concat([Oneiroi, Commanded, Middleware, Actor]).problems(command) do
          [] -> refusal_on(__stream__(command), command)
          problems -> {:error, failed({:refused, problems}, command)}
        end
      end

      defp refusal_on(nil, _command), do: :ok

      defp refusal_on(stream, command) do
        aggregate = Module.concat([@oneiroi_router_aggregate])

        state =
          Commanded.aggregate_state(Module.concat([Oneiroi, Commanded]), aggregate, stream)

        case aggregate.execute(state, command) do
          {:error, %{__struct__: _, site: _}} = refused -> refused
          {:error, reason} -> {:error, failed(reason, command)}
          _accepted -> :ok
        end
      end
    end
  end
end

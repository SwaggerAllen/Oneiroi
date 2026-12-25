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

  A router that defines `failed/2` gets `dispatch_sited/1`, the one
  wrapper its service modules call: the events on success; the
  aggregate's refusal, sited already at the clause that decided it,
  passed through; and anything else the command bus answers (the actor
  middleware's refusal, a timeout, a store failure) handed to
  `failed(reason, command)`, which builds the system's error once:

      defp failed(reason, command),
        do: Error.caught(:seshat_dispatch_failed, :seshat_router_dispatch, reason,
              command: command.__struct__)

  The kind and the site are written in the router, as literals, rather
  than generated here: the `error_site` audit holds every site to one
  literal line with the system's prefix, and the `declarations` audit
  finds a kind constructed only where a call names it. A router whose
  middleware refusal means something of its own adds a clause for
  `{:refused, problems}` above the catch-all. A router with no
  `failed/2` gets no `dispatch_sited/1`, and its callers dispatch and
  match for themselves.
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

  @doc false
  defmacro __before_compile__(env) do
    if Module.defines?(env.module, {:failed, 2}) do
      quote do
        @doc """
        Dispatches `command` and returns its events, or an error that
        names its site: the aggregate's refusal as it decided it, or the
        command bus's own failure as `failed/2` builds it (`Oneiroi.Router`).
        """
        @spec dispatch_sited(struct()) :: {:ok, [struct()]} | {:error, struct()}
        def dispatch_sited(command) do
          awaiting = Map.get(@oneiroi_router_awaiting, command.__struct__, [])

          extra =
            case Map.get(@oneiroi_router_timeouts, command.__struct__) ||
                   @oneiroi_router_default_timeout do
              nil -> []
              ms -> [timeout: ms]
            end

          case Oneiroi.Awaited.dispatch(&__MODULE__.dispatch(command, &1 ++ extra), awaiting) do
            {:ok, events} -> {:ok, events}
            {:error, %{__struct__: _, site: _}} = refused -> refused
            {:error, reason} -> {:error, failed(reason, command)}
          end
        end
      end
    end
  end
end

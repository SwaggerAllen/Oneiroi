defmodule Oneiroi.Handler do
  @moduledoc """
  What a system's event handler adopts in place of Commanded's own
  (conventions §7): `use Oneiroi.Handler, application: ..., name: ...,
  consistency: ...`, every option Commanded's takes, and one of its own.

  A handler does something (joins a resident to a household, files a
  triage row, queues an index); a projector only folds. When a
  resident's life is moved under another id, byte for byte, its events
  are appended again (`Oneiroi.SimaQian.Transplant`: a succession's fork
  and its cutover), and every handler sees them as new. Projectors must
  fold them; a handler must not act on them, or a fork joins the house
  as a second her, and a cutover does again whatever her history once
  did. So every handler passes over an event whose metadata marks it
  `transplanted`, in front of its own `handle/2`, unless it says
  `replays: true` (sima-qian#69). The guard is written once, here, never
  in each handler; a test holds every handler in `lib/` to this macro.

  An eventual handler also says, once `handle/2` answers `:ok`, that it
  has handled the event (`Oneiroi.Awaited.handled/2`), so one dispatch
  can wait on it by name without making it strong for every dispatch
  (conventions §16, apsu#41).
  """

  defmacro __using__(opts) do
    {replays, opts} = Keyword.pop(opts, :replays, false)
    # An eventual handler says it has handled each event, so one dispatch
    # can wait on it by name (`Oneiroi.Awaited`, apsu#41). Commanded's
    # default for a handler is eventual.
    awaited = Keyword.get(opts, :consistency, :eventual) != :strong
    name = Keyword.get(opts, :name)

    # How often the subscription writes its checkpoint (`Oneiroi.Projection`
    # has the reason); the library's own, every event, unless configured.
    opts = Keyword.put_new(opts, :subscription_opts, quote(do: @oneiroi_subscription_opts))

    quote do
      @oneiroi_subscription_opts Application.compile_env(:oneiroi, :subscription_opts, [])
      # oneiroi:allow subscriptions: the macro forwards its caller's options; each caller is read
      use Commanded.Event.Handler, unquote(opts)
      @oneiroi_handler_replays unquote(replays)
      @oneiroi_handler_awaited unquote(awaited)
      @oneiroi_handler_name unquote(name)
      @oneiroi_sandboxed Application.compile_env(:oneiroi, :sandbox_callers, false)
      @before_compile Oneiroi.Handler
    end
  end

  defmacro __before_compile__(env) do
    replays = Module.get_attribute(env.module, :oneiroi_handler_replays) == true
    awaited = Module.get_attribute(env.module, :oneiroi_handler_awaited)
    sandboxed = Module.get_attribute(env.module, :oneiroi_sandboxed) == true
    body = body(replays, awaited)

    cond do
      sandboxed ->
        kind = if awaited, do: :eventual, else: :strong
        sandboxed(kind, Module.get_attribute(env.module, :oneiroi_handler_name), body, replays)

      replays and not awaited ->
        quote do
          @doc false
          def __replays__, do: true
        end

      true ->
        quote do
          defoverridable handle: 2

          @impl Commanded.Event.Handler
          def handle(event, metadata), do: unquote(body)

          @doc false
          def __replays__, do: unquote(replays)
        end
    end
  end

  # The handler's own `handle/2`, passed over for a transplanted event
  # unless it replays, and said to `Oneiroi.Awaited` when eventual.
  defp body(replays, awaited) do
    run =
      if replays,
        do: quote(do: super(event, metadata)),
        else:
          quote(
            do:
              if(Oneiroi.Handler.transplanted?(metadata),
                do: :ok,
                else: super(event, metadata)
              )
          )

    if awaited,
      do: quote(do: Oneiroi.Awaited.handled(unquote(run), metadata)),
      else: run
  end

  # Under the suite only (`Oneiroi.SandboxCallers`, conventions §17,
  # apsu#47): the event is handled on its test's sandbox, and the
  # handler's own process passes over an event the dispatch that wrote it
  # handles inline (a strong handler's, for an async test; an eventual
  # one's, when that dispatch awaited it).
  defp sandboxed(kind, name, body, replays) do
    quote do
      defoverridable handle: 2

      @impl Commanded.Event.Handler
      def handle(event, metadata) do
        if Oneiroi.SandboxCallers.elsewhere?(unquote(kind), metadata),
          do: :ok,
          else: Oneiroi.SandboxCallers.run(metadata, fn -> unquote(body) end)
      end

      @doc false
      def __replays__, do: unquote(replays)

      @doc false
      def __oneiroi_subscription__, do: {unquote(kind), unquote(name)}
    end
  end

  @doc "Whether an event was appended by a transplant (a fork, a cutover), not by its own command."
  @spec transplanted?(map() | nil) :: boolean()
  def transplanted?(%{"transplanted" => true}), do: true
  def transplanted?(_metadata), do: false
end

defmodule Oneiroi.Component.API do
  @moduledoc """
  The boundary-export macro (conventions §4, §10): `defexport` defines a
  public function wrapped in a telemetry span, so every component gets
  latency/throughput/error-rate at its public surface with zero
  per-ticket work. Permission enforcement rides the same macro when the
  identity component lands — one interception point, both concerns.

  Span events are `[:oneiroi, <slug>, <function>]` with start/stop/
  exception per `:telemetry.span/3`.

  `defexport name(args), span: false do … end` is the same door with
  no span (systems/daedalus.md #15). It is for any export whose span
  would be noise: a pure helper called inside every aggregate apply, a
  hot read, anything else measured too noisy. Only the span goes: the
  Logger floor and the error-site rule (`returned/3`) still apply, so
  noise is never a way round siting an error, and the export trace still
  records it, so it is still the facade's surface.

  `defexport name(args), test: true do … end` is an export for the
  suite alone (systems/daedalus.md #16): compiled only when the host's
  test config sets `config :oneiroi_daedalus, test_exports: true`, and
  absent from every other build, so production code that calls one fails
  to compile. It has no span (giving it `span: true` is refused), keeps
  the Logger floor and the error-site rule, and is traced apart, in
  `__oneiroi_test_exports__/0`, in every build.

  ## What rides the interception point (ORC-21)

  Three things, and the rule that arrives with them matters more than any
  of them: **the metadata channel carries registered vocabulary and
  nothing else**. Never an argument, never a return body. Span and Logger
  metadata are the operational channel (conventions §10) and content
  stays out of it (v5 §2.11) — and the alternative would put
  `Oneiroi.Config.Secret` in the position of defending a second surface.

    * **`component:` in Logger metadata at every export entry**, so ad
      hoc logging inside a component still arrives structured. That fence
      is what makes ad hoc logging legitimate at all: logs are write-only
      and unregistered, nothing parses or alerts on them, so the only
      thing they owe is being attributable.
    * **`trace_id:` when, and only when, there is none.** An export that
      overwrote an inherited trace id would cut every trace at the first
      internal boundary crossing, which is the seam tracing exists to
      cross; generating one where there is none is what makes an export
      the root of its own trace.
    * **A registered error kind on the span's stop metadata**, taken from
      the export's own return — v5 §2.2's error-rate-by-kind, and the
      first thing to put anything in metadata that was empty before.

  The outer `component:` is restored on the way out, because a nested
  export that left its own slug behind would misattribute every later log
  line in its caller — a bug that costs two `Logger.metadata/1` calls to
  not have.

  ## The export trace

  The macro also leaves a trace: each `defexport` accumulates its
  `{name, arity}`, and `__oneiroi_component__/0`'s sibling
  `__oneiroi_exports__/0` is generated from it. Without that, nothing
  in Daedalus could answer "is this function a boundary export" —
  which is the whole of v5 §4.4's thin-wrapper enforcement, and what
  `api_surface/0` validates against. The payoff outruns that registry:
  the audit's every-export-has-a-test check and its exported-mutating-
  function permission check (v5 §2.14) are both blocked on this same
  fact, and neither now has to invent it.
  """

  require Logger

  # Read when Daedalus compiles, under the host's config, as
  # `config_overrides` is (systems/daedalus.md #12): a build either has the
  # test exports or has never heard of them.
  @test_exports Application.compile_env(:oneiroi_daedalus, :test_exports, false)

  defmacro defexport(head, opts, block), do: export(head, opts ++ block)

  defmacro defexport(head, opts), do: export(head, opts)

  defp export(head, opts) do
    {body, span, test} = options!(opts)
    {name, _meta, args} = head
    arity = length(List.wrap(args))

    cond do
      test -> test_only(head, name, arity, body, @test_exports)
      span -> spanned(head, name, arity, body)
      true -> unspanned(head, name, arity, body)
    end
  end

  defp options!(opts) do
    {body, opts} = Keyword.pop(opts, :do)
    given = opts
    {test, opts} = Keyword.pop(opts, :test, false)
    {span, rest} = Keyword.pop(opts, :span, test != true)

    unless body != nil and is_boolean(span) and is_boolean(test) and rest == [] do
      raise ArgumentError,
            "defexport takes a do block, an optional span: true | false and an optional " <>
              "test: true | false, got: " <> inspect(given)
    end

    if test and span do
      raise ArgumentError, "defexport: a test: true export has no span, so span: true is refused"
    end

    {body, span, test}
  end

  @doc false
  # The suite's own door (systems/daedalus.md #16). Public, and given the
  # flag rather than reading it, so Daedalus's suite can compile both
  # builds; the macro is its only other caller.
  @spec test_only(Macro.t(), atom(), arity(), Macro.t(), boolean()) :: Macro.t()
  def test_only(head, name, arity, body, compiled?) do
    trace = quote do: @oneiroi_test_exports({unquote(name), unquote(arity)})

    if compiled? == true do
      quote do
        unquote(trace)
        unquote(unspanned_def(head, name, body))
      end
    else
      # Its @doc would land on the next function; nothing else is left
      # behind, which is why a test export carries no @spec.
      quote do
        unquote(trace)
        Module.delete_attribute(__MODULE__, :doc)
      end
    end
  end

  # The facade's door without its span (systems/daedalus.md #15): an
  # export whose span would be noise stays an export, traced in
  # `__oneiroi_exports__/0` like any other, with its Logger floor and
  # its error-site rule, and emits no telemetry per call.
  defp unspanned(head, name, arity, body) do
    quote do
      @oneiroi_exports {unquote(name), unquote(arity)}
      unquote(unspanned_def(head, name, body))
    end
  end

  defp unspanned_def(head, name, body) do
    quote do
      def unquote(head) do
        unquote(__MODULE__).entering(@oneiroi_slug, fn ->
          unquote(__MODULE__).returned(@oneiroi_slug, unquote(name), unquote(body))
        end)
      end
    end
  end

  defp spanned(head, name, arity, body) do
    quote do
      @oneiroi_exports {unquote(name), unquote(arity)}

      # `unquote(__MODULE__)` rather than the literal alias: generated
      # code cannot rely on an alias in the adopting module's scope, and
      # injecting one there would be this macro leaving a name behind.
      def unquote(head) do
        unquote(__MODULE__).entering(@oneiroi_slug, fn ->
          :telemetry.span([:oneiroi, @oneiroi_slug, unquote(name)], %{}, fn ->
            result = unquote(__MODULE__).returned(@oneiroi_slug, unquote(name), unquote(body))
            {result, unquote(__MODULE__).span_metadata(result)}
          end)
        end)
      end
    end
  end

  @doc """
  Runs `fun` with the export's Logger metadata floor in place.

  A function rather than more quoted code: the rule is one
  implementation, and a macro that inlined it would put four lines into
  every export in every generated project.
  """
  @spec entering(atom(), (-> result)) :: result when result: term()
  def entering(slug, fun) do
    outer = Logger.metadata()
    Logger.metadata(floor(slug, outer))

    try do
      fun.()
    after
      # `nil` deletes the key, so an export called from outside any other
      # restores absence rather than leaving its own slug behind.
      Logger.metadata(component: Keyword.get(outer, :component))
    end
  end

  @doc """
  The span's stop metadata for an export's return value.

  Registered vocabulary only: a declared error kind is a closed set the
  composer validated and an operator can group by, which is what makes
  error-rate-by-kind a metric rather than a cardinality incident.
  Everything else returns nothing at all — including, deliberately, the
  reason inside an `{:error, term}` that is not a registered kind.
  """
  @spec span_metadata(term()) :: map()
  def span_metadata({:error, %{kind: kind} = error}) when is_atom(kind) and not is_nil(kind) do
    # A site is a closed set too: literal atoms the audit holds unique.
    case Map.get(error, :site) do
      site when is_atom(site) and not is_nil(site) -> %{error_kind: kind, error_site: site}
      _none -> %{error_kind: kind}
    end
  end

  def span_metadata(_result), do: %{}

  @doc """
  An export's result, after the boundary's one rule about errors: an
  `{:error, reason}` leaving a component carries a sited component error
  (`Oneiroi.Error`). Anything else (a bare atom, a library's struct, a
  string) is a failure nobody wrapped, and the operator who meets it has
  no line to go to.

  The project chooses how hard: `config :oneiroi_daedalus,
  unsited_errors:` `:raise` names the export and the reason's class in
  an exception (Oneiroi's test suite, so a path a test exercises cannot
  ship one), `:log` warns and passes the result unchanged (Oneiroi
  everywhere else: turning a 422 into a crash in production would be the
  wrong trade for a rule about diagnosis), and the default, `:off`, does
  nothing. The default is off because the substrate ships into the SDK
  that other platforms embed (systems/daedalus.md #8).

  Oneiroi's static half is Apsu's `error_site` policy, which sees
  construction and `rescue`; this sees what neither can, a library's
  `{:error, reason}` passed straight through a `with`.
  """
  @spec returned(atom(), atom(), result) :: result when result: term()
  def returned(slug, name, {:error, reason} = result) do
    unless Oneiroi.Error.sited?(reason) do
      message =
        "#{slug}.#{name} returned an error with no site " <>
          "(#{inspect(Oneiroi.Error.describe(reason))}): build it with new/3 or wrap it with caught/4"

      case Application.get_env(:oneiroi_daedalus, :unsited_errors, :off) do
        :raise -> raise ArgumentError, message
        :log -> Logger.warning(message)
        _off -> :ok
      end
    end

    result
  end

  def returned(_slug, _name, result), do: result

  @doc false
  defmacro __before_compile__(_env) do
    quote do
      @doc false
      # Accumulated attributes read back newest-first; declaration order
      # is what a report should show.
      def __oneiroi_exports__, do: Enum.reverse(@oneiroi_exports)

      @doc false
      # The test-only exports (systems/daedalus.md #16), in every build:
      # where they are compiled out, this still names what is missing.
      def __oneiroi_test_exports__, do: Enum.reverse(@oneiroi_test_exports)
    end
  end

  defp floor(slug, outer) do
    if Keyword.has_key?(outer, :trace_id) do
      [component: slug]
    else
      [component: slug, trace_id: trace_id()]
    end
  end

  # Random rather than derived: a trace id has to be unique across nodes
  # that share nothing, and the only thing every node shares is entropy.
  defp trace_id, do: 8 |> :crypto.strong_rand_bytes() |> Base.encode16(case: :lower)
end

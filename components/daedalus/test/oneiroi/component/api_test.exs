defmodule Oneiroi.Component.APITest do
  use ExUnit.Case, async: true

  alias Oneiroi.Component.API

  defmodule Exporting do
    use Oneiroi.Component, slug: :exporting

    def errors, do: [{:exporting_missing, "no such thing", remedy: "check the id"}]

    defexport get_thing(id) do
      {:ok, id}
    end

    defexport put_thing(id, attrs) do
      {:ok, id, attrs}
    end

    defexport ping do
      :pong
    end

    defexport metadata do
      Logger.metadata()
    end

    defexport fail do
      {:error, __MODULE__.Error.new(:exporting_missing, :exporting_test_fail)}
    end

    defexport fail_bare do
      {:error, :not_found}
    end

    defexport nest do
      {Logger.metadata(), metadata()}
    end

    defexport quiet(x), span: false do
      {Logger.metadata()[:component], x}
    end

    defexport probe(x), test: true do
      {Logger.metadata()[:component], x}
    end

    def internal(x), do: x
  end

  defmodule Exporting.Error do
    @moduledoc false
    use Oneiroi.Error, component: Exporting
  end

  defmodule Nesting do
    use Oneiroi.Component, slug: :nesting

    defexport outer do
      {Logger.metadata(), Exporting.metadata(), Logger.metadata()}
    end
  end

  defmodule NoExports do
    use Oneiroi.Component, slug: :quiet
  end

  defp listen(events) do
    ref = make_ref()
    parent = self()
    name = "#{inspect(ref)}"

    :telemetry.attach_many(
      name,
      events,
      fn event, _measurements, meta, _ -> send(parent, {:telemetry, event, meta}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(name) end)
  end

  test "defexport wraps the function in a telemetry span on the slug spine" do
    listen([
      [:oneiroi, :exporting, :get_thing, :start],
      [:oneiroi, :exporting, :get_thing, :stop]
    ])

    assert {:ok, 42} = Exporting.get_thing(42)
    assert_received {:telemetry, [:oneiroi, :exporting, :get_thing, :start], _meta}
    assert_received {:telemetry, [:oneiroi, :exporting, :get_thing, :stop], _meta}
  end

  test "defexport leaves the export trace api_surface/0 validates against" do
    # In declaration order, and covering only what crossed the macro:
    # `internal/1` is a public function, not a boundary export.
    assert Exporting.__oneiroi_exports__() == [
             {:get_thing, 1},
             {:put_thing, 2},
             {:ping, 0},
             {:metadata, 0},
             {:fail, 0},
             {:fail_bare, 0},
             {:nest, 0},
             {:quiet, 1}
           ]
  end

  test "an unspanned export is in the trace, emits no span and keeps the Logger floor" do
    listen([[:oneiroi, :exporting, :quiet, :start], [:oneiroi, :exporting, :quiet, :stop]])
    Logger.metadata(component: :caller)

    # Only the span is dropped: the export's own component is what it sees,
    # and the caller's is restored on the way out.
    assert Exporting.quiet(7) == {:exporting, 7}
    assert Logger.metadata()[:component] == :caller
    refute_received {:telemetry, _, _}
  end

  describe "a test-only export" do
    test "is compiled where the host's test config says so, traced apart and unspanned" do
      listen([[:oneiroi, :exporting, :probe, :start], [:oneiroi, :exporting, :probe, :stop]])

      assert Exporting.__oneiroi_test_exports__() == [{:probe, 1}]
      refute {:probe, 1} in Exporting.__oneiroi_exports__()
      # The Logger floor still applies; only the span is absent.
      assert Exporting.probe(3) == {:exporting, 3}
      refute_received {:telemetry, _, _}
    end

    test "does not exist in any other build, but the trace still names it" do
      door =
        API.test_only(quote(do: probe(x)), :probe, 1, quote(do: x), false)

      Code.eval_quoted(
        quote do
          defmodule Oneiroi.Component.APITest.Elsewhere do
            use Oneiroi.Component, slug: :elsewhere
            unquote(door)
          end
        end
      )

      module = Oneiroi.Component.APITest.Elsewhere
      refute function_exported?(module, :probe, 1)
      assert module.__oneiroi_test_exports__() == [{:probe, 1}]
      assert module.__oneiroi_exports__() == []
    end

    test "refuses a span and a test option that is not a boolean" do
      assert_raise ArgumentError, ~r/span: true is refused/, fn ->
        Code.eval_string("""
        defmodule Oneiroi.Component.APITest.SpannedTest do
          use Oneiroi.Component, slug: :spanned_test
          defexport x, test: true, span: true, do: :x
        end
        """)
      end

      assert_raise ArgumentError, ~r/test: true \| false/, fn ->
        Code.eval_string("""
        defmodule Oneiroi.Component.APITest.BadTest do
          use Oneiroi.Component, slug: :bad_test
          defexport x, test: :yes, do: :x
        end
        """)
      end
    end
  end

  test "defexport refuses an option it does not know" do
    assert_raise ArgumentError, ~r/span: true \| false/, fn ->
      Code.eval_string("""
      defmodule Oneiroi.Component.APITest.BadOpt do
        use Oneiroi.Component, slug: :bad_opt
        defexport x, spans: false, do: :x
      end
      """)
    end
  end

  test "a component that exports nothing still answers the question" do
    assert NoExports.__oneiroi_exports__() == []
  end

  describe "the Logger metadata floor" do
    test "an export sets component and roots a trace" do
      inside = Exporting.metadata()

      assert inside[:component] == :exporting
      assert is_binary(inside[:trace_id])
    end

    test "the outer component is restored on the way out, the trace is not" do
      Logger.metadata(component: :caller, trace_id: "abc")

      assert Exporting.metadata()[:component] == :exporting
      assert Logger.metadata()[:component] == :caller
      assert Logger.metadata()[:trace_id] == "abc"
    end

    test "an export called from outside any other leaves no component behind" do
      Logger.reset_metadata()

      assert Exporting.metadata()[:component] == :exporting
      refute Keyword.has_key?(Logger.metadata(), :component)
    end

    test "a nested export never overwrites an inherited trace id" do
      Logger.reset_metadata()

      {outer, inner, after_inner} = Nesting.outer()

      assert outer[:component] == :nesting
      assert inner[:component] == :exporting
      # The seam tracing exists to cross: one trace, not two.
      assert inner[:trace_id] == outer[:trace_id]
      assert after_inner[:component] == :nesting
    end
  end

  describe "span metadata" do
    test "a registered error kind rides the stop event" do
      listen([[:oneiroi, :exporting, :fail, :stop]])

      assert {:error, %{kind: :exporting_missing}} = Exporting.fail()

      assert_received {:telemetry, [:oneiroi, :exporting, :fail, :stop],
                       %{error_kind: :exporting_missing, error_site: :exporting_test_fail}}
    end

    test "everything else emits nothing at all" do
      listen([[:oneiroi, :exporting, :get_thing, :stop]])

      Exporting.get_thing(:secret_looking_value)

      assert_received {:telemetry, [:oneiroi, :exporting, :get_thing, :stop], meta}
      refute Map.has_key?(meta, :error_kind)
      # Arguments and return bodies never enter the operational channel.
      refute Enum.any?(Map.values(meta), &(&1 == :secret_looking_value))
    end
  end
end

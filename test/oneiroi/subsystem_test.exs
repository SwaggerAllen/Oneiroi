defmodule Oneiroi.SubsystemTest do
  use ExUnit.Case, async: true

  alias Oneiroi.Kumbukumbu.Errors
  alias Oneiroi.Subsystem
  alias Oneiroi.Subsystem.Registry

  defmodule Facade do
    use Oneiroi.Subsystem, system: :sunna, slug: :facade_test

    defexport(double(n), do: n * 2)

    def entries, do: [:a, :b]
  end

  defmodule Other do
    use Oneiroi.Subsystem, system: :sunna, slug: :other_test

    def entries, do: [:b]
  end

  defmodule Switched do
    use Oneiroi.Subsystem, system: :sunna, slug: :switched_test, dynamic: [:entries]

    def entries, do: [:c]
  end

  test "a facade's slug is its system and subsystem, and splits back" do
    assert Facade.slug() == :"sunna/facade_test"
    assert Facade.__oneiroi_subsystem__() == {:sunna, :facade_test}
    assert Subsystem.split(:"sunna/facade_test") == {:sunna, :facade_test}
    assert Subsystem.split(:sunna) == {:sunna, nil}
    assert Subsystem.facade?(Facade)
    refute Subsystem.facade?(Oneiroi.Sunna)
  end

  test "an export runs in a span named for the subsystem and is traced" do
    ref = make_ref()
    me = self()
    id = {__MODULE__, ref}

    :telemetry.attach(
      id,
      [:oneiroi, :"sunna/facade_test", :double, :stop],
      fn event, _m, _meta, _c ->
        send(me, {ref, event})
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(id) end)

    assert Facade.double(2) == 4
    assert_receive {^ref, [:oneiroi, :"sunna/facade_test", :double, :stop]}
    assert Facade.__oneiroi_exports__() == [{:double, 1}]
  end

  test "a system registry gathers each facade's entries and refuses a collision" do
    assert Registry.collect(Oneiroi.Sunna, [Facade], :entries) == [
             {Facade, :a},
             {Facade, :b}
           ]

    assert Registry.collect(Oneiroi.Sunna, [Facade, Oneiroi.Sunna], :entries) ==
             [
               {Facade, :a},
               {Facade, :b}
             ]

    assert_raise ArgumentError, ~r/:b from .*Facade and .*Other/, fn ->
      Registry.collect(Oneiroi.Sunna, [Facade, Other], :entries)
    end
  end

  test "a gathered registry is kept once and answers what its facades declare" do
    for system <- [Oneiroi.Brain, Oneiroi.Sunna, Oneiroi.Kumbukumbu] do
      gathered =
        Registry.collect(
          system,
          Registry.subsystems(system),
          :errors
        )

      entries = Enum.map(gathered, &elem(&1, 1))
      assert Registry.registry(system, :errors) == gathered
      assert Registry.entries(system, :errors) == entries
      assert Registry.gathered(system, :errors) == entries
      assert :persistent_term.get({Registry, {system, :errors}}) == entries
    end

    assert Oneiroi.Kumbukumbu.errors() ==
             Errors.all() ++
               Registry.gathered(Oneiroi.Kumbukumbu, :errors)
  end

  test "a registry a facade names dynamic is refused by gathered/2 and never kept" do
    assert Switched.__oneiroi_dynamic__() == [:entries]
    assert Facade.__oneiroi_dynamic__() == []
    assert Registry.gather!(Oneiroi.Sunna, [Facade, Other], :errors) == []

    assert_raise ArgumentError, ~r/entries registry reads a setting in .*Switched/, fn ->
      Registry.gather!(Oneiroi.Sunna, [Facade, Switched], :entries)
    end

    # The edges' rebuild and refold children follow a setting (kumbukumbu#129).
    assert_raise ArgumentError, ~r/children registry reads a setting in .*Edges/, fn ->
      Registry.gathered(Oneiroi.Kumbukumbu, :children)
    end

    assert :persistent_term.get({Registry, {Oneiroi.Kumbukumbu, :children}}, :unset) == :unset
    assert Oneiroi.Kumbukumbu.Edges.Projectors.Edges in Oneiroi.Kumbukumbu.children()
  end

  test "a facade's dynamic: takes registry names alone" do
    assert_raise ArgumentError, ~r/dynamic: takes a list of registry names/, fn ->
      Code.compile_string("""
      defmodule Oneiroi.SubsystemTest.BadDynamic do
        use Oneiroi.Subsystem, system: :sunna, slug: :bad_dynamic_test, dynamic: :children
      end
      """)
    end
  end

  test "the systems' subsystem facades are found under their namespace" do
    for system <- Oneiroi.Boot.components(),
        function_exported?(system, :__oneiroi_subsystems__, 0),
        facade <- system.__oneiroi_subsystems__() do
      assert String.starts_with?(Atom.to_string(facade), Atom.to_string(system) <> ".")
    end
  end
end

defmodule Oneiroi.Subsystem do
  @moduledoc """
  What every subsystem's facade adopts (apsu#93): the one module a
  subsystem is called through, by its siblings and by its system's own
  facade.

      defmodule Oneiroi.Sunna.Queue.Household do
        use Oneiroi.Subsystem, system: :sunna, slug: :queue
      end

  It is `Oneiroi.System`'s `defexport` one level down: each export runs
  in a `:telemetry.span` named `[:oneiroi, :"sunna/queue", name]`, with
  `component: :"sunna/queue"` on the Logger metadata, so a call between
  two subsystems is timed and attributed the way a call between two
  systems is. `Oneiroi.Apsu.Spans` reads the slug back into its system
  and subsystem, so the export metric keeps `component` as the system
  and adds `subsystem`.

  A subsystem is not a component: it claims no root resources, so it
  declares none of `Oneiroi.Component`'s registries. What it may declare
  is its own system's registries (`Oneiroi.Subsystem.Registry.registry/2`): the
  things every subsystem contributes and one module consumes, read at
  run time so the consumer depends on no subsystem.

  A facade whose entries under a registry read a setting at run time (a
  child started only while an operator has switched it on) names that
  registry in `dynamic:` (apsu#96):

      use Oneiroi.Subsystem, system: :kumbukumbu, slug: :edges, dynamic: [:children]

  so `Oneiroi.Subsystem.Registry.gathered/2`, which keeps its answer,
  refuses that registry rather than keep an answer the setting would
  outdate.
  """

  @doc "The `system/subsystem` slug a facade's spans carry."
  @spec slug(atom(), atom()) :: atom()
  # Called by the macro at compile time, on a facade's literal atoms: no
  # outside input reaches it.
  # sobelow_skip ["DOS.StringToAtom"]
  def slug(system, subsystem) when is_atom(system) and is_atom(subsystem),
    do: String.to_atom("#{system}/#{subsystem}")

  @doc """
  A slug read back into its system and subsystem: `{:sunna, :queue}` for
  `:"sunna/queue"`, `{slug, nil}` for a system's own.
  """
  @spec split(atom()) :: {atom(), atom() | nil}
  def split(slug) when is_atom(slug) do
    case String.split(Atom.to_string(slug), "/", parts: 2) do
      [system, subsystem] -> {String.to_existing_atom(system), String.to_existing_atom(subsystem)}
      [_system] -> {slug, nil}
    end
  end

  @doc "Whether a module is a subsystem facade built with this macro."
  @spec facade?(module()) :: boolean()
  def facade?(module),
    do: Code.ensure_loaded?(module) and function_exported?(module, :__oneiroi_subsystem__, 0)

  defmacro __using__(opts) do
    system = Keyword.fetch!(opts, :system)
    subsystem = Keyword.fetch!(opts, :slug)
    dynamic = Keyword.get(opts, :dynamic, [])
    slug = slug(system, subsystem)

    unless is_list(dynamic) and Enum.all?(dynamic, &is_atom/1),
      do: raise(ArgumentError, "dynamic: takes a list of registry names, got #{inspect(dynamic)}")

    quote do
      @oneiroi_slug unquote(slug)
      import Oneiroi.Component.API, only: [defexport: 2, defexport: 3]

      Module.register_attribute(__MODULE__, :oneiroi_exports, accumulate: true)
      Module.register_attribute(__MODULE__, :oneiroi_test_exports, accumulate: true)
      @before_compile Oneiroi.Component.API

      @doc false
      def slug, do: @oneiroi_slug

      @doc false
      def __oneiroi_subsystem__, do: {unquote(system), unquote(subsystem)}

      @doc false
      # The registries this facade's entries read a setting for (apsu#96):
      # never kept by `Oneiroi.Subsystem.Registry.gathered/2`.
      def __oneiroi_dynamic__, do: unquote(dynamic)
    end
  end
end

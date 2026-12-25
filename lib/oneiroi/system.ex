defmodule Oneiroi.System do
  @moduledoc """
  What every system of spec §6 adopts (conventions §4):

      defmodule Oneiroi.Memory do
        use Oneiroi.System, slug: :memory
      end

  It is Daedalus's component behaviour under the spec's own word:
  Daedalus says "component" throughout, because it was written for
  a platform whose adopters are components, and renaming it would touch
  every module and test it ships with for a vocabulary gain alone. So
  "component" in a substrate message is a system here, and this macro is
  the one place the two words meet. It is also where the core will hang
  what Daedalus does not know about: the permission check on
  `defexport` when identity lands, and nothing before then.

  The registries a system declares are the behaviour's callbacks:
  `config/0` (settings, with `usage:` and `tag:`), `processes/0`,
  `errors/0`, `externals/0`, `telemetry_events/0`, `events/0`,
  `oban_queues/0`, `pubsub_topics/0`, `policies/0`, `licensing/0`,
  `children/0`, `ready?/0`, `seeds/0`. Every one has an overridable empty
  default, and the composer fails the boot and the audit on a collision.
  `events/0` is the exception: it is derived, every event module under
  the system's `Events` namespace with its declared version, so an event
  is declared once, in its own module.
  """

  # Lexical only: resolved inside the quote, so the generated `events/0`
  # calls the codec at runtime and this macro module stays a leaf.
  alias Oneiroi.Event.Codec
  alias Oneiroi.Subsystem.Registry

  defmacro __using__(opts) do
    quote do
      use Oneiroi.Component, unquote(opts)

      # A system's events are the modules under its `Events` namespace,
      # each at the version its `use Oneiroi.Event` declares: read off
      # them, never listed a second time (`Oneiroi.Event.Codec.declared/1`).
      @impl Oneiroi.Component
      def events, do: Codec.declared(Module.concat(__MODULE__, "Events"))

      defoverridable events: 0

      @doc false
      # The system's subsystem facades (apsu#93), read off the modules
      # under its namespace like `events/0`, never listed.
      def __oneiroi_subsystems__, do: Registry.subsystems(__MODULE__)
    end
  end
end

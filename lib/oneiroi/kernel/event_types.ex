defmodule Oneiroi.Event.Types do
  @moduledoc """
  The event store's type provider (apsu#89): each event is written under
  a stored type string that never changes, and read back to the module
  that string names today. The table is `priv/event_types.lock`, read
  when this module compiles: one row an event, the string the log holds
  and the module it decodes to.

  Every string in the table today is the module's own name, as
  Commanded's default provider wrote it, so the log and every new write
  are what they were. Renaming an event module changes the module side of
  its row and nothing else: the old events decode to the new module, and
  the new ones are written under the old string.

  A struct the table does not name (an aggregate's or a process
  manager's snapshot state, a test's own event) keeps the default: its
  module's name, both ways. `test/oneiroi/kernel/event_types_test.exs`
  fails on an event module the table leaves out and on a row naming no
  event module.

  The rows are read as atoms, never aliases, so this kernel module has no
  dependency on any system's events (the macro modules are leaves).
  """
  @behaviour Commanded.EventStore.TypeProvider

  import Kernel, except: [to_string: 1]

  @lock Path.expand("../../../priv/event_types.lock", __DIR__)
  @external_resource @lock

  rows =
    for line <- File.read!(@lock) |> String.split("\n"),
        line = line |> String.split("#", parts: 2) |> hd() |> String.trim(),
        line != "" do
      case String.split(line) do
        [type, module] ->
          {type, String.to_atom("Elixir." <> module)}

        _other ->
          raise ArgumentError,
                "event_types.lock: a row is a type and a module, got #{inspect(line)}"
      end
    end

  for {label, keys} <- [
        types: Enum.map(rows, &elem(&1, 0)),
        modules: Enum.map(rows, &elem(&1, 1))
      ],
      dup = keys -- Enum.uniq(keys),
      dup != [] do
    raise ArgumentError, "event_types.lock: #{label} listed twice: #{inspect(Enum.uniq(dup))}"
  end

  # Snapshot states stored under a module name that no longer exists
  # (renamed with sunna's subsystems, PR #448): read only, never written.
  # The queue's release process manager keeps its state across the rename,
  # so its old name reads as the new module. A household's and a task's
  # old snapshots were taken at a snapshot version their aggregates have
  # since bumped, so they read as `Outdated`, which Commanded then ignores
  # as outdated and rebuilds from the log. Without these the store raises
  # on the old name and every tick, beat and queue load fails with it.
  @retired_snapshots %{
    "Elixir.Oneiroi.Sunna.QueueRelease" => :"Elixir.Oneiroi.Sunna.Queue.Release",
    "Elixir.Oneiroi.Sunna.QueueTask" => Oneiroi.Event.Types.Outdated,
    "Elixir.Oneiroi.Sunna.Queue" => Oneiroi.Event.Types.Outdated
  }

  @by_type Map.merge(@retired_snapshots, Map.new(rows))
  @by_module Map.new(rows, fn {type, module} -> {module, type} end)

  @doc "The stored type string of an event, as the log writes it."
  @impl Commanded.EventStore.TypeProvider
  @spec to_string(struct()) :: String.t()
  def to_string(%{__struct__: module}), do: type(module)

  @doc "The empty struct of the module a stored type string names."
  @impl Commanded.EventStore.TypeProvider
  @spec to_struct(String.t()) :: struct()
  def to_struct(type), do: type |> module() |> struct()

  @doc "The stored type string of a module: its row's, else its name."
  @spec type(module()) :: String.t()
  def type(module) when is_atom(module), do: Map.get(@by_module, module) || Atom.to_string(module)

  @doc """
  The type as the records export and an event's own copies spell it: the
  stored string without its `Elixir.` prefix.
  """
  @spec wire(module()) :: String.t()
  def wire(module), do: module |> type() |> String.replace_prefix("Elixir.", "")

  @doc "The module a stored type string decodes to: its row's, else the module of that name."
  @spec module(String.t()) :: module()
  def module(type) when is_binary(type),
    do: Map.get(@by_type, type) || String.to_existing_atom(type)

  @doc "The frozen table: each stored event type string and its module."
  @spec table() :: %{String.t() => module()}
  def table, do: Map.drop(@by_type, Map.keys(@retired_snapshots))

  @doc "Snapshot type strings whose module was renamed, and what each reads as."
  @spec retired_snapshots() :: %{String.t() => module()}
  def retired_snapshots, do: @retired_snapshots
end

defmodule Oneiroi.Event.Types.Outdated do
  @moduledoc """
  What an old snapshot under a retired module name reads as: an empty
  state whose snapshot version never matches, so Commanded ignores it
  and rebuilds the aggregate from its events.
  """
  defstruct []
end

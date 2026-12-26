defmodule Oneiroi.Subsystem.Registry do
  @moduledoc """
  The runtime half of `Oneiroi.Subsystem` (apsu#93): a system's facades
  and its registries, apart from the macro modules so they stay leaves
  (`mix xref graph --label compile-connected`).
  """

  @doc """
  A system's subsystem facades (apsu#93): every module under its
  namespace that adopts `Oneiroi.Subsystem`, in module order.
  """
  @spec subsystems(module()) :: [module()]
  def subsystems(system) do
    prefix = Atom.to_string(system) <> "."

    for module <- application_modules(),
        String.starts_with?(Atom.to_string(module), prefix),
        Oneiroi.Subsystem.facade?(module),
        do: module
  end

  @doc """
  One of a system's registries (apsu#93): what each subsystem facade
  declares under `key` (a zero-arity function returning a list), in
  facade order, as `{facade, entry}`.

  The repo's registry idiom one level down (`Oneiroi.Component`): for
  what every subsystem contributes and one module consumes, so the
  consumer reads the entries at run time and depends on no subsystem,
  and no subsystem depends on it. Two facades declaring one entry
  raise, naming both: a collision that warned would ship.
  """
  @spec registry(module(), atom()) :: [{module(), term()}]
  def registry(system, key) when is_atom(key), do: collect(system, subsystems(system), key)

  @doc """
  A registry's entries alone, without the facades that declared them:
  what a system's own callback (`config/0`, `children/0`) answers.
  Walked on every call, so an entry a facade reads from a setting at run
  time (a child switched on or off) is current: the read a registry a
  facade names in `dynamic:` (apsu#96) takes.
  """
  @spec entries(module(), atom()) :: [term()]
  def entries(system, key) when is_atom(key),
    do: for({_facade, entry} <- registry(system, key), do: entry)

  @doc """
  A registry's entries as `entries/2` gives them, gathered once and kept
  in `:persistent_term`: for a registry read on a hot path whose entries
  are fixed once the application is compiled (`errors/0`, read on every
  error built). A registry any facade names in `dynamic:` (apsu#96), its
  entries read from a setting at run time, is refused outright and never
  kept, naming the facades: a kept answer would not see the setting
  change, so it is read with `entries/2`.
  """
  @spec gathered(module(), atom()) :: [term()]
  def gathered(system, key) when is_atom(key),
    do: cached({system, key}, fn -> gather!(system, subsystems(system), key) end)

  @doc false
  # `gathered/2`'s gather over a given facade list, apart as `collect/3`
  # is so a test can hand it facades the application spec does not list.
  @spec gather!(module(), [module()], atom()) :: [term()]
  def gather!(system, facades, key) do
    case Enum.filter(facades, &(key in dynamic(&1))) do
      [] ->
        for {_facade, entry} <- collect(system, facades, key), do: entry

      dynamic ->
        raise ArgumentError,
              "#{inspect(system)}'s #{key} registry reads a setting in " <>
                Enum.map_join(dynamic, " and ", &inspect/1) <>
                " (dynamic:), so it is never kept: read it with entries/2"
    end
  end

  defp dynamic(facade) do
    if function_exported?(facade, :__oneiroi_dynamic__, 0),
      do: facade.__oneiroi_dynamic__(),
      else: []
  end

  @doc false
  # The registry over a given facade list: `registry/2`'s body, apart
  # so a test can hand it facades the application spec does not list.
  @spec collect(module(), [module()], atom()) :: [{module(), term()}]
  def collect(system, facades, key) do
    entries =
      for facade <- facades,
          function_exported?(facade, key, 0),
          entry <- apply(facade, key, []),
          do: {facade, entry}

    entries
    |> Enum.group_by(&elem(&1, 1), &elem(&1, 0))
    |> Enum.find(fn {_entry, facades} -> length(facades) > 1 end)
    |> case do
      nil ->
        entries

      {entry, facades} ->
        raise ArgumentError,
              "#{inspect(system)}'s #{key} registry has #{inspect(entry)} from " <>
                Enum.map_join(facades, " and ", &inspect/1)
    end
  end

  # `gathered/2`'s store. The set of modules is fixed once
  # the application is compiled; while the compiler is still running it
  # is not (a module may not be compiled yet, the spec may be the last
  # build's), so a read from inside the compiler is answered and never
  # kept, and nor is one made before the application's spec is loaded.
  defp cached(key, gather) do
    key = {__MODULE__, key}

    case :persistent_term.get(key, :unset) do
      :unset ->
        found = gather.()
        if settled?(), do: :persistent_term.put(key, found)
        found

      found ->
        found
    end
  end

  defp settled?,
    do: not Code.can_await_module_compilation?() and Application.spec(:oneiroi, :modules) != nil

  # The application's compiled modules, from its spec: loaded first, since
  # a mix task may ask before the application has been.
  defp application_modules do
    _ = Application.load(:oneiroi)
    :oneiroi |> Application.spec(:modules) |> List.wrap() |> Enum.sort()
  end
end

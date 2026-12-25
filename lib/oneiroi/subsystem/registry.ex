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

  # The application's compiled modules, from its spec: loaded first, since
  # a mix task may ask before the application has been.
  defp application_modules do
    _ = Application.load(:oneiroi)
    :oneiroi |> Application.spec(:modules) |> List.wrap() |> Enum.sort()
  end
end

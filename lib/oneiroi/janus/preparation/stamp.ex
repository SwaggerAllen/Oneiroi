defmodule Oneiroi.Janus.Preparation.Stamp do
  @moduledoc """
  The four fields every event a Janus rule decides opens with (janus#94):
  the command's actor, instant and resident id, and the episode it
  belongs to. Written once here rather than at each of the rules'
  events.

  A macro, so the event stays a struct literal its compiler checks key
  by key, and a leaf: it names no module, so a rule that requires it
  gains no edge the compile-connected ratchet counts.
  """

  @doc """
  `stamped(%Events.X{field: value}, c, episode)` is
  `%Events.X{actor: c.actor, at: c.at, id: c.id, episode: episode, field: value}`.
  """
  defmacro stamped({:%, meta, [name, {:%{}, map_meta, fields}]}, command, episode) do
    stamp = [
      actor: quote(do: unquote(command).actor),
      at: quote(do: unquote(command).at),
      id: quote(do: unquote(command).id),
      episode: episode
    ]

    {:%, meta, [name, {:%{}, map_meta, stamp ++ fields}]}
  end
end

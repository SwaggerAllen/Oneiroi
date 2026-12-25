defmodule Oneiroi.Seshat.Turns.SuccessionPort do
  @moduledoc """
  What a succession contributes to the house's rounds on its workspace's
  threads (seshat#123, janus#126): the engine is the house's, and what is
  the succession's own it reads here. Who is a member (her, the judges
  on her panel), the round's order (her first, then her resident judges,
  rotated after the author), whom a message may be sent to, whether a
  thread takes messages now, a turn's window, and who reads it, in the
  words her note carries (janus#120's `Readers`).

  A port rather than a call: Janus depends on this system for the
  workspace's repository, so a direct call back is the cycle Boundary and
  `mix xref graph --format cycles` reject. The implementation is named in
  `SESHAT_SUCCESSION_PORT` and read at the call (`impl/0`), the shape of
  Janus's own brain port (janus#13). The witness never holds a turn: no
  answer here names one.
  """

  @doc "The residents who take turns in the thread's rounds, in the round's order with `author` (a resident id, or nil) going last; [] when the thread takes no messages."
  @callback order(workspace_id :: String.t(), thread :: String.t(), author :: String.t() | nil) ::
              [String.t()]

  @doc "Whom a message there may be sent to (`%{id, name, role}`, role `resident` or `judge`), her first; [] when the thread takes no messages."
  @callback recipients(workspace_id :: String.t(), thread :: String.t()) :: [map()]

  @doc "Whether the thread takes messages now."
  @callback open?(workspace_id :: String.t(), thread :: String.t()) :: boolean()

  @doc "A turn's window on the workspace's threads, in seconds."
  @callback window(workspace_id :: String.t()) :: pos_integer()

  @doc "Her turn's note's own lines: where the thread is, whose succession (for the tools' `resident`), and who reads it."
  @callback note(workspace_id :: String.t(), thread :: String.t(), resident_id :: String.t()) ::
              %{where: String.t(), whose: String.t() | nil, readers: String.t()}

  @doc "The implementation `SESHAT_SUCCESSION_PORT` names."
  @spec impl() :: module()
  def impl, do: Oneiroi.Config.fetch!(:seshat, :succession_port)
end

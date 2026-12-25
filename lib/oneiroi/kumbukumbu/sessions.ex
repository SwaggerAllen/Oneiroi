defmodule Oneiroi.Kumbukumbu.Sessions do
  @moduledoc """
  What a session is called (kumbukumbu#40): its kinds, the kind an
  adapter's session is, its stream, its title where a person reads it,
  and whether the witness may write in it. Pure, and its own subsystem
  because the store, the events' upcaster, the conversation stream and
  every subsystem that names a conversation read it: kept on the
  aggregate, each of those reads closed a cycle through it.
  """
  use Boundary, deps: []
  use Oneiroi.Subsystem, system: :kumbukumbu, slug: :sessions

  # `encounter`: a succession's encounter, each side's own thread
  # (janus#19), private as to its words as free time is. `packet`: her
  # turn to write her sealed handoff packet (janus#44), private too.
  # `judging`: a judge's turns to judge a succession's runs (janus#59),
  # sealed as the packet's are.
  @kinds ~w(main free_time round work housekeeping hands adapter encounter packet judging)
  # The platform's own loop names itself as this adapter (spec §8), and
  # only its sessions may be of kind `main`: the Oneiroi chat is the
  # canonical conversation and every other runtime is secondary to it.
  @platform "brain"
  # The kind of an adapter's session (kumbukumbu#40).
  @adapter "adapter"
  # A session carried from another platform by an import (kumbukumbu
  # #37): accepted here, opened only through `open_imported/4`, never by
  # a client, and read by no nightly pass, because it was judged where
  # it was said.
  @imported "imported"

  # What a runtime is called where a person reads it; a runtime not
  # named here is called by its adapter's name.
  @runtime_names %{"claude-code" => "Claude Code", "codex" => "Codex", "openclaw" => "OpenClaw"}

  @doc "The session kinds a conversation may be; regression sessions are never captured (spec §6.4)."
  @spec kinds() :: [String.t()]
  defexport(kinds, span: false, do: @kinds)

  @doc "The kind of a session an import carried from another platform."
  @spec imported() :: String.t()
  defexport(imported, span: false, do: @imported)

  @doc "The kind of a session another runtime's adapter opened (kumbukumbu#40)."
  @spec adapter() :: String.t()
  defexport(adapter, span: false, do: @adapter)

  @doc "The adapter name the platform's own loop opens its sessions under."
  @spec platform() :: String.t()
  defexport(platform, span: false, do: @platform)

  @doc "The aggregate id of a session's stream: `<resident_id>-<session_key>` under the `conversation-` prefix."
  @spec stream(String.t(), String.t()) :: String.t()
  defexport(stream(resident_id, key), span: false, do: resident_id <> "-" <> key)

  @doc """
  The kind a session opened as `kind` through `adapter` is: `main`
  through any adapter but the platform's own is `adapter`, every other
  pair is itself. The command edge and the upcaster both read it, so a
  session an adapter opened as `main` before the rule, read back from
  the log, is what one opened now is.
  """
  @spec kind_for(String.t() | nil, String.t() | nil) :: String.t() | nil
  defexport(kind_for(kind, adapter), span: false, do: for_adapter(kind, adapter))

  defp for_adapter("main", adapter) when adapter != @platform, do: @adapter
  defp for_adapter(kind, _adapter), do: kind

  @doc "What a runtime is called where it is read: `Claude Code` for `claude-code`, else the adapter's own name."
  @spec runtime_name(String.t() | nil, String.t() | nil) :: String.t() | nil
  defexport(runtime_name(runtime, adapter),
    span: false,
    do: Map.get(@runtime_names, runtime) || adapter
  )

  @doc """
  What a conversation is called where a person, or another conversation,
  reads it (kumbukumbu#40): `Oneiroi chat` for the main session, an
  adapter's by its runtime and folder (`Claude Code · Oneiroi`). One rule
  for the conversation list and for addressing a house letter (#44).
  """
  @spec title(map()) :: String.t()
  defexport(title(session), span: false, do: titled(session))

  defp titled(%{kind: "main"}), do: "Oneiroi chat"
  defp titled(%{kind: "free_time"}), do: "Free time"
  defp titled(%{kind: "round"}), do: "A round"
  # A work run's conversation is titled for its task (kumbukumbu#136),
  # and a succession workspace's task carries its space, so a house #27
  # and two workspaces' #27 are three titles. One opened before runs
  # named their task is `Work`, as it always was.
  defp titled(%{kind: "work", task: task} = s) when is_integer(task) do
    case Map.get(s, :space_name) do
      name when is_binary(name) and name != "" -> "Work · #{name} · ##{task}"
      _house -> "Work · ##{task}"
    end
  end

  defp titled(%{kind: "work"}), do: "Work"
  defp titled(%{kind: "housekeeping"}), do: "Housekeeping"
  defp titled(%{kind: "hands"}), do: "Hands"
  defp titled(%{kind: "encounter"}), do: "The encounter"
  defp titled(%{kind: "packet"}), do: "The handoff packet"
  defp titled(%{kind: "judging"}), do: "Judging a succession"
  defp titled(%{kind: "imported", adapter: adapter}), do: "Imported from #{adapter}"

  defp titled(%{kind: "adapter"} = s) do
    runtime = Map.get(@runtime_names, s.runtime) || s.adapter
    if s.label, do: "#{runtime} · #{s.label}", else: runtime
  end

  defp titled(%{kind: kind}), do: kind

  @doc """
  Whether the witness may write in a session of `kind` (kumbukumbu
  #40): not in an adapter's, whose runtime holds the conversation and
  where the witness replies, nor in an import's, which was said
  elsewhere and is kept as it was.
  """
  @spec writable?(String.t()) :: boolean()
  defexport(writable?(kind), span: false, do: kind not in [@adapter, @imported])
end

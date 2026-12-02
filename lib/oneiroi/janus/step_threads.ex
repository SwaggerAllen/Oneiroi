defmodule Oneiroi.Janus.StepThreads do
  @moduledoc """
  The step threads are threads of the succession's own workspace
  (janus#104; the witness, 2026-12-01, slice 8): each step's event as the
  platform's line, and every remark, pass and turn, written into
  `threads/step-<step>` of its workspace's own repository through the
  library (seshat#119), Janus to Seshat and never the reverse, while that
  workspace is open. The room is not: it stays the succession's own
  thread for good (janus#16, #54), in `janus_thread_entry`.

  Eventual (janus#117): an entry is a git commit, four processes, and a
  strong handler holds every strong dispatch on the platform while it
  commits. A remark, a pass and a turn wait for it by name instead
  (`Oneiroi.Awaited`, the router's `awaiting:`): the round they start
  (`Workspace.next_in_round`) reads the thread from the workspace's
  repository once the dispatch returns, and their author reads their
  own entry back. Each entry is written
  once by its place in the stream: a replayed handler writes nothing
  twice. A line names its parties as the house reads them; a private
  turn's words never enter the repository, which the whole roster reads:
  its entry there says whom it was for, and its words stay in the
  succession's own table for its giver and the one it names.
  """
  use Oneiroi.Handler,
    application: Oneiroi.Commanded,
    name: "janus_step_threads",
    consistency: :eventual

  require Logger

  alias Oneiroi.Gaia
  alias Oneiroi.Janus.Error
  alias Oneiroi.Janus.Projectors.Threads
  alias Oneiroi.Janus.Roster
  alias Oneiroi.Janus.Successions
  alias Oneiroi.Janus.Workspace
  alias Oneiroi.Seshat

  @steps ~w(pool questions c0)

  @impl Commanded.Event.Handler
  def init(config) do
    Oneiroi.Scope.put(:platform)
    {:ok, config}
  end

  @impl Commanded.Event.Handler
  def handle(%{id: id, episode: episode} = e, metadata) when is_binary(id),
    do: written(fn -> entry_for(id, episode, e, metadata) end)

  def handle(_event, _metadata), do: :ok

  defp entry_for(id, episode, e, metadata) do
    with %{step: step} = row <- Threads.row_for(e),
         step when step in @steps <- step(step, e),
         ws = Roster.workspace_id(id, episode),
         %{state: "open"} <- Gaia.workspace(ws) do
      entry = entry(id, row, e, Map.get(metadata, :event_number, 0))
      Seshat.succession_step_write(ws, step, entry)
    else
      _not_a_step -> :ok
    end
  end

  # An entry the repository would not take is said and passed over, never
  # a crash (janus#117): eventual, a raise here would replay the same event
  # for good and stall the subscription; its refusal comes back as an
  # error or, from deeper in the write, raised.
  defp written(write) do
    case write.() do
      :ok -> :ok
      {:error, reason} -> not_written(reason)
    end
  rescue
    exception ->
      not_written(Error.caught(:janus_dispatch_failed, :janus_step_thread_raised, exception))
  catch
    # A connection gone under it (its pool's owner stopped, a checkout
    # timed out) exits rather than raises: the same, passed over.
    :exit, reason ->
      not_written(Error.caught(:janus_dispatch_failed, :janus_step_thread_exited, reason))
  end

  defp not_written(reason) do
    Logger.warning("janus: a step thread's entry not written: #{inspect(reason)}")
    :ok
  end

  defp step("gate", e) do
    case Successions.status(e.id) do
      %{questions_done_at: %DateTime{}} -> "c0"
      _open -> "questions"
    end
  end

  defp step(step, _e), do: step

  defp entry(resident_id, row, e, seq) do
    names = Workspace.party_names(resident_id)
    name = &Map.get(names, &1, &1)

    text =
      case row do
        %{kind: "turn", private: true, to_party: to} ->
          "(a turn for #{name.(to)} alone)"

        %{kind: "event", text: text} ->
          Regex.replace(~r/\{\{([a-z]+:[0-9a-f-]+)\}\}/, text, fn _all, p -> name.(p) end)

        %{text: text} ->
          text
      end

    %{
      seq: seq,
      kind: row.kind,
      event: row.event,
      party: row.party,
      to_party: Map.get(row, :to_party),
      private: Map.get(row, :private, false),
      by: if(row.kind == "event", do: nil, else: row.party && name.(row.party)),
      text: text,
      at: e.at
    }
  end
end

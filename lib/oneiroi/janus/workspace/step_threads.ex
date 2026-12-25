defmodule Oneiroi.Janus.Workspace.StepThreads do
  @moduledoc """
  The step threads are threads of the succession's own workspace
  (janus#104; the witness, 2026-12-01, slice 8): each step's event as the
  platform's line, written into `threads/step-<step>` of its workspace's
  own repository through the library (seshat#119), Janus to Seshat and
  never the reverse, while that workspace is open. What is said there is
  an ordinary reply of the house's, written by the house's own code
  (janus#126); this mirrors no remark, pass or turn any more (janus#127),
  and the ones it wrote stay in the files as they were. The room is not
  here: it stays the succession's own thread for good (janus#16, #54), in
  `janus_thread_entry`.

  Eventual (janus#117): a line is a git commit, four processes, and a
  strong handler holds every strong dispatch on the platform while it
  commits. Each line is written once by its place in the stream: a
  replayed handler writes nothing twice. A line names its parties as the
  house reads them.
  """
  use Oneiroi.Handler,
    application: Oneiroi.Commanded,
    name: "janus_step_threads",
    consistency: :eventual

  require Logger

  alias Oneiroi.Gaia
  alias Oneiroi.Janus.Error
  alias Oneiroi.Janus.Store
  alias Oneiroi.Janus.Workspace.Projectors.Threads
  alias Oneiroi.Janus.Workspace.Roster
  alias Oneiroi.Janus.Workspace.Service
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
    with %{step: step, kind: "event"} = row <- Threads.row_for(e),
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
    case Store.succession_of(e.id) do
      %{questions_done_at: %DateTime{}} -> "c0"
      _open -> "questions"
    end
  end

  defp step(step, _e), do: step

  defp entry(resident_id, row, e, seq) do
    names = Service.party_names(resident_id)
    name = &Map.get(names, &1, &1)

    text = Regex.replace(~r/\{\{([a-z]+:[0-9a-f-]+)\}\}/, row.text, fn _all, p -> name.(p) end)

    %{
      seq: seq,
      kind: row.kind,
      event: row.event,
      party: row.party,
      to_party: Map.get(row, :to_party),
      by: nil,
      text: text,
      at: e.at
    }
  end
end

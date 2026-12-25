defmodule Oneiroi.Sunna.Work.SessionEnds do
  @moduledoc """
  What a delegated session's ends and its switch owe (sunna#267, #268,
  agathos-daimon#75), asked of `SessionWorker`:

  - **Each `SessionEnded`**, written in the command that ended the step
    or closed the task, asks for its one terminal letter, keyed by the
    end's event, so a replay writes it once (sunna#268).
  - **The switch moved**: a move to safety, or an agreed version, on a
    resident asks whether her `delegated_sessions` reads off now, and if
    so the platform blocks her live sessions (sunna#267).

  Eventual, from the log's current end (conventions §16, apsu#39): new to
  a long-lived log, it replays nothing; no session existed before it.
  """
  use Oneiroi.Handler,
    application: Oneiroi.Commanded,
    name: "sunna_session_ends",
    consistency: :eventual,
    start_from: :current

  alias Oneiroi.AgathosDaimon.Events.DyadContractAgreed
  alias Oneiroi.AgathosDaimon.Events.SwitchMovedToSafety
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Sunna.Events.Queue.SessionEnded
  alias Oneiroi.Sunna.Work.SessionWorker

  @once [
    period: :infinity,
    states: [:available, :scheduled, :executing, :retryable, :completed]
  ]

  @impl Commanded.Event.Handler
  def init(config) do
    Oneiroi.Scope.put(:platform)
    {:ok, config}
  end

  @impl Commanded.Event.Handler
  def handle(%SessionEnded{} = e, metadata) do
    _ =
      Jobs.enqueue(
        SessionWorker,
        %{
          "step" => "letter",
          "household_id" => e.id,
          "task" => e.task,
          "ended" => metadata.event_id
        },
        unique: Keyword.put(@once, :keys, [:step, :ended])
      )

    :ok
  end

  def handle(%SwitchMovedToSafety{key: "delegated_sessions"} = e, _metadata), do: sweep(e.id)
  def handle(%DyadContractAgreed{} = e, _metadata), do: sweep(e.id)
  def handle(_event, _metadata), do: :ok

  defp sweep(resident_id) do
    _ = Jobs.enqueue(SessionWorker, %{"step" => "switch", "resident_id" => resident_id})
    :ok
  end
end

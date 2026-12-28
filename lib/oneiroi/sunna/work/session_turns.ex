defmodule Oneiroi.Sunna.Work.SessionTurns do
  @moduledoc """
  A turn ending in a resident's task session (sunna/work#4): whatever
  the turn was (a step run's, a round's, a mention's or her witness's
  message's), its capture records on the session when it ended and the
  task's artifact pins then, which the next turn's summary reads from.

  Eventual, from the log's current end (conventions §16, apsu#39): new to
  a long-lived log, it holds no dispatch and replays nothing; a session
  that has had no turn since reads as having none, and its next turn
  shows the state alone.
  """
  use Oneiroi.Handler,
    application: Oneiroi.Commanded,
    name: "sunna_work_session_turns",
    consistency: :eventual,
    start_from: :current

  alias Oneiroi.Actor
  alias Oneiroi.Kumbukumbu.Events.TurnCaptured
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Queue
  alias Oneiroi.Sunna.Store
  alias Oneiroi.Sunna.Work.Brief

  @impl Commanded.Event.Handler
  def init(config) do
    Oneiroi.Scope.put(:platform)
    {:ok, config}
  end

  @impl Commanded.Event.Handler
  def handle(%TurnCaptured{resident_id: id, session_key: key} = e, _metadata)
      when is_binary(id) and is_binary(key),
      do: ended(id, key, e.at)

  def handle(_event, _metadata), do: :ok

  @doc "Records a turn's end on her task session by its key; nothing for any other conversation."
  def ended(resident_id, key, at) do
    case Scope.resident(resident_id, fn -> Store.work_session_by_key(key) end) do
      %{released_at: nil, space: h, task: task} ->
        pins =
          case Queue.task(h, task) do
            nil -> %{}
            page -> Brief.pins(h, page)
          end

        case Commands.work_dispatch(%Commands.EndWorkSessionTurn{
               actor: Actor.platform(),
               at: at,
               id: resident_id,
               session_key: key,
               space: h,
               task: task,
               pins: pins
             }) do
          {:ok, _} -> :ok
          {:error, _} = failed -> failed
        end

      _none ->
        :ok
    end
  end
end

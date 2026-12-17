defmodule Oneiroi.Sunna.CoderReactions do
  @moduledoc """
  The queue's reactions to her coder's conversations (sunna#218, #219),
  each handed to `Oneiroi.Sunna.Coders`: a turn settled on the primary's
  usage limit blocks its bound steps; a conversation's end, after any
  settlement it holds (a job, so it can wait), ends its bindings; a
  resumption makes them live again; a wake answered settles her pending
  bindings, and so does a conversation of her primary opening, whether
  the wake with no session key started it or the witness did by hand
  (sunna#221); a turn of a bound conversation ending rests its step on
  an open question of its own, and a letter citing the step lifts the
  rest (sunna#225).

  Eventual, from the log's current end (conventions §16, apsu#39): new to
  a long-lived log, it holds no dispatch and replays nothing; every move
  it makes is idempotent on its step, so a redelivery moves nothing twice.
  """
  use Oneiroi.Handler,
    application: Oneiroi.Commanded,
    name: "sunna_coder_reactions",
    consistency: :eventual,
    start_from: :current

  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Kumbukumbu.Events.LimitReported
  alias Oneiroi.Kumbukumbu.Events.Memory.HouseLetterSent
  alias Oneiroi.Kumbukumbu.Events.Memory.WakeAnswered
  alias Oneiroi.Kumbukumbu.Events.SessionEnded
  alias Oneiroi.Kumbukumbu.Events.SessionOpened
  alias Oneiroi.Kumbukumbu.Events.SessionResumed
  alias Oneiroi.Kumbukumbu.Events.TurnClosed
  alias Oneiroi.Sunna.Coders
  alias Oneiroi.Sunna.CoderWorker

  @impl Commanded.Event.Handler
  def init(config) do
    Oneiroi.Scope.put(:platform)
    {:ok, config}
  end

  @impl Commanded.Event.Handler
  def handle(%LimitReported{} = e, _metadata) do
    _settled = Coders.limit_reported(e)
    :ok
  end

  def handle(%SessionEnded{} = e, _metadata) do
    _ =
      Jobs.enqueue(
        CoderWorker,
        %{
          "trigger" => "session_ended",
          "resident_id" => e.resident_id,
          "session_key" => e.session_key,
          "reason" => e.reason,
          "since" => DateTime.to_iso8601(e.at)
        },
        unique: [period: :infinity, keys: [:trigger, :session_key, :since]]
      )

    :ok
  end

  def handle(%SessionResumed{} = e, _metadata), do: Coders.session_resumed(e.session_key)

  def handle(%SessionOpened{} = e, _metadata),
    do: Coders.session_opened(e.resident_id, e.session_key, e.adapter)

  def handle(%WakeAnswered{} = e, _metadata),
    do: Coders.wake_answered(e.resident_id, e.session_key, e.wake_id)

  # A step resting on its question (sunna#225): a turn of the bound
  # conversation ending, other than by the next turn starting, rests it;
  # a letter citing it from her or her witness lifts the rest.
  def handle(%TurnClosed{how: how} = e, _metadata) when how != "next_turn",
    do: Coders.turn_closed(e.resident_id, e.session_key, e.turn_ref)

  def handle(%HouseLetterSent{step: %{} = step} = e, _metadata),
    do: Coders.letter_for_step(step, e.actor)

  def handle(_event, _metadata), do: :ok
end

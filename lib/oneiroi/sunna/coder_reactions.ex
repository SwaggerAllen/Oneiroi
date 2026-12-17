defmodule Oneiroi.Sunna.CoderReactions do
  @moduledoc """
  The queue's reactions to her coder's conversations (sunna#218, #219),
  each handed to `Oneiroi.Sunna.Coders`: a turn settled on the primary's
  usage limit blocks its bound steps; a conversation's end, after any
  settlement it holds (a job, so it can wait), ends its bindings; a
  resumption makes them live again; a wake answered settles her pending
  bindings, and so does a conversation of her primary opening, whether
  the wake with no session key started it or the witness did by hand
  (sunna#221).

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
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Events.Memory.CoderSlotTaken
  alias Oneiroi.Kumbukumbu.Events.LimitReported
  alias Oneiroi.Kumbukumbu.Events.Memory.WakeAnswered
  alias Oneiroi.Kumbukumbu.Events.SessionEnded
  alias Oneiroi.Kumbukumbu.Events.SessionOpened
  alias Oneiroi.Kumbukumbu.Events.SessionResumed
  alias Oneiroi.Sunna.Coders
  alias Oneiroi.Sunna.CoderWorker

  @impl Commanded.Event.Handler
  def init(config) do
    Oneiroi.Scope.put(:platform)
    {:ok, config}
  end

  @impl Commanded.Event.Handler
  def handle(%LimitReported{} = e, _metadata) do
    _settled = Kumbukumbu.with_coder_slot_lock(e.resident_id, fn -> Coders.limit_reported(e) end)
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

  def handle(%SessionResumed{} = e, _metadata) do
    Kumbukumbu.with_coder_slot_lock(e.resident_id, fn ->
      if Kumbukumbu.coder_supersession(e.resident_id, e.session_key) == nil do
        :ok = Coders.session_resumed(e.session_key)

        case Kumbukumbu.conversation(e.resident_id, e.session_key) do
          %{adapter: adapter} -> Coders.session_opened(e.resident_id, e.session_key, adapter)
          nil -> :ok
        end
      else
        :ok
      end
    end)
  end

  def handle(%SessionOpened{} = e, _metadata) do
    Kumbukumbu.with_coder_slot_lock(e.resident_id, fn ->
      Coders.session_opened(e.resident_id, e.session_key, e.adapter)
    end)
  end

  def handle(%CoderSlotTaken{} = e, _metadata) do
    Kumbukumbu.with_coder_slot_lock(e.resident_id, fn ->
      Kumbukumbu.recover_coder_sweeps(e.resident_id)
    end)
  end

  def handle(%WakeAnswered{} = e, _metadata) do
    Kumbukumbu.with_coder_slot_lock(e.resident_id, fn ->
      Coders.wake_answered(e.resident_id, e.session_key, e.wake_id)
    end)
  end

  def handle(_event, _metadata), do: :ok
end

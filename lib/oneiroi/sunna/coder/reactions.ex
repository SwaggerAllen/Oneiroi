defmodule Oneiroi.Sunna.Coder.Reactions do
  @moduledoc """
  The queue's reactions to her coder's conversations (sunna#218, #219),
  each handed to `Oneiroi.Sunna.Coder.Coders`: a turn settled on the primary's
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
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Events.LimitReported
  alias Oneiroi.Kumbukumbu.Events.Memory.CoderSlotTaken
  alias Oneiroi.Kumbukumbu.Events.Memory.HouseLetterSent
  alias Oneiroi.Kumbukumbu.Events.Memory.WakeAnswered
  alias Oneiroi.Kumbukumbu.Events.SessionEnded
  alias Oneiroi.Kumbukumbu.Events.SessionOpened
  alias Oneiroi.Kumbukumbu.Events.SessionResumed
  alias Oneiroi.Kumbukumbu.Events.TurnClosed
  alias Oneiroi.Sunna.Coder.Coders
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

  def handle(%SessionResumed{} = e, metadata) do
    Kumbukumbu.with_coder_slot_lock(e.resident_id, fn ->
      with :ok <- recover_slot(e, "resumed", metadata) do
        restore_live_bindings(e.resident_id, e.session_key)
      end
    end)
  end

  def handle(%SessionOpened{} = e, metadata) do
    Kumbukumbu.with_coder_slot_lock(e.resident_id, fn ->
      with :ok <- recover_slot(e, "opened", metadata) do
        Coders.session_opened(e.resident_id, e.session_key, e.adapter)
      end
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

  # A step resting on its question (sunna#225): a turn of the bound
  # conversation ending, other than by the next turn starting, rests it;
  # a letter citing it from her or her witness lifts the rest.
  def handle(%TurnClosed{how: how} = e, _metadata) when how != "next_turn" do
    Kumbukumbu.with_coder_slot_lock(e.resident_id, fn ->
      case Kumbukumbu.coder_supersession(e.resident_id, e.session_key) do
        nil -> Coders.turn_closed(e.resident_id, e.session_key, e.turn_ref)
        _replacement -> :ok
      end
    end)
  end

  def handle(%HouseLetterSent{step: %{} = step} = e, _metadata),
    do: Coders.letter_for_step(step, e.actor)

  def handle(_event, _metadata), do: :ok

  defp restore_live_bindings(id, key) do
    with nil <- Kumbukumbu.coder_supersession(id, key),
         %{adapter: adapter, ended: false} <- Kumbukumbu.conversation(id, key),
         :ok <- Coders.session_resumed(key) do
      Coders.session_opened(id, key, adapter)
    else
      _ -> :ok
    end
  end

  defp recover_slot(%{coder_slot: true} = e, cause, %{stream_version: version}),
    do: Kumbukumbu.recover_coder_slot(e.resident_id, e.session_key, cause, version)

  defp recover_slot(_event, _cause, _metadata), do: :ok

  # An unfinished sweep stays recoverable without holding this subscription
  # on it indefinitely. A holder's turn or a later opening checks again.
  @impl Commanded.Event.Handler
  def error({:error, _}, %CoderSlotTaken{}, %{context: context}), do: retry_slot(context)

  def error({:error, _}, %{coder_slot: true}, %{context: context}), do: retry_slot(context)

  def error({:error, reason}, _event, _context), do: {:stop, reason}

  defp retry_slot(context) do
    case Map.get(context, :sweep_attempt, 0) do
      attempt when attempt < 3 ->
        {:retry, 100 * (attempt + 1), Map.put(context, :sweep_attempt, attempt + 1)}

      _ ->
        :skip
    end
  end
end

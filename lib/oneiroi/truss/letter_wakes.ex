defmodule Oneiroi.Truss.LetterWakes do
  @moduledoc """
  A letter held for a primary coder's conversation, sent or routed to it
  (kumbukumbu#169, sunna#219), is considered for a wake (truss#5,
  `Oneiroi.Truss.Wakes`). An idle report from the daemon is the other
  trigger, read on the socket. A handoff that binds a step pending, with
  no conversation of her primary open, considers the wake with no
  session key (truss#10); the daemon's hello and the witness's Try again
  are its other two triggers, and an answered wake never is.

  Eventual, from the log's current end (conventions §16, apsu#39): new to
  a long-lived log, it holds no dispatch and replays nothing; a letter
  held from before is considered at the daemon's next idle report.
  """
  use Oneiroi.Handler,
    application: Oneiroi.Commanded,
    name: "truss_letter_wakes",
    consistency: :eventual,
    start_from: :current

  alias Oneiroi.Kumbukumbu.Events.Memory.HouseLetterSent
  alias Oneiroi.Kumbukumbu.Events.Memory.LetterRouted
  alias Oneiroi.Sunna.Events.Queue.StepBound
  alias Oneiroi.Truss.Wakes

  @impl Commanded.Event.Handler
  def init(config) do
    Oneiroi.Scope.put(:platform)
    {:ok, config}
  end

  @impl Commanded.Event.Handler
  def handle(%HouseLetterSent{id: resident_id, to_session: key}, _metadata) when is_binary(key),
    do: consider(resident_id, key)

  def handle(%LetterRouted{id: resident_id, to_session: key}, _metadata) when is_binary(key),
    do: consider(resident_id, key)

  def handle(%StepBound{resident_id: resident_id, session_key: nil}, _metadata)
      when is_binary(resident_id) do
    _ = Wakes.consider_pending(resident_id)
    :ok
  end

  def handle(%StepBound{resident_id: resident_id, session_key: key}, _metadata)
      when is_binary(resident_id) and is_binary(key),
      do: consider(resident_id, key)

  def handle(_event, _metadata), do: :ok

  defp consider(resident_id, key) do
    _ = Wakes.consider(resident_id, key)
    :ok
  end
end

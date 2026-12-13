defmodule Oneiroi.Truss.LetterWakes do
  @moduledoc """
  A letter held for a primary coder's conversation, sent or routed to it
  (kumbukumbu#169, sunna#219), is considered for a wake (truss#5,
  `Oneiroi.Truss.Wakes`). An idle report from the daemon is the other
  trigger, read on the socket.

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

  def handle(_event, _metadata), do: :ok

  defp consider(resident_id, key) do
    _ = Wakes.consider(resident_id, key)
    :ok
  end
end

defmodule Oneiroi.Brain.Turn.Live do
  @moduledoc """
  What a session's topic hears of a turn as it runs: its status and
  its landing, by name, never its words before they land (brain#111).
  """
  alias Oneiroi.Apsu.PubSub
  alias Oneiroi.Brain.Progress

  # What the turn is doing now (brain#45), for the client's status line:
  # `thinking` before each model call, `tool` with its name before each
  # call to one. Streamed words say `writing` by themselves.
  def status(turn, what, detail) do
    # Kept for a view that tells working from hung (brain#119); a trial
    # is no conversation's.
    unless Map.get(turn, :mode) == :trial,
      do: Progress.note(turn.resident_id, turn.session_key, turn.turn_ref, what, detail)

    broadcast(turn.resident_id, turn.session_key, {:status, turn.turn_ref, what, detail})
  end

  def broadcast(resident_id, session_key, payload),
    do: PubSub.broadcast(:brain, :session, {resident_id, session_key, payload})
end

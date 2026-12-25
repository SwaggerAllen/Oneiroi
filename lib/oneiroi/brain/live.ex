defmodule Oneiroi.Brain.Live do
  @moduledoc """
  What a session's topic hears of a turn as it runs: its status and
  its landing, by name, never its words before they land (brain#111),
  and where each running turn is (`systems/brain/live.md`). This
  module is the subsystem's facade.
  """
  use Boundary, deps: [Oneiroi], exports: []
  use Oneiroi.Subsystem, system: :brain, slug: :live

  alias Oneiroi.Apsu.PubSub
  alias Oneiroi.Brain.Live.Progress

  @doc false
  # Where each running turn is (brain#119), receipts only.
  def children, do: [Progress]

  @doc false
  def processes, do: [{:brain_progress, :local}]

  @doc false
  def pubsub_topics, do: [:session]

  @doc """
  What the turn is doing now (brain#45), for the client's status line:
  `thinking` before each model call, `tool` with its name before each
  call to one. Streamed words say `writing` by themselves.
  """
  @spec status(map(), String.t(), map() | nil) :: :ok | {:error, term()}
  defexport status(turn, what, detail) do
    # Kept for a view that tells working from hung (brain#119); a trial
    # is no conversation's.
    unless Map.get(turn, :mode) == :trial,
      do: Progress.note(turn.resident_id, turn.session_key, turn.turn_ref, what, detail)

    PubSub.broadcast(
      :brain,
      :session,
      {turn.resident_id, turn.session_key, {:status, turn.turn_ref, what, detail}}
    )
  end

  @doc "Says `payload` on the session's topic, as `{resident_id, session_key, payload}`."
  @spec broadcast(String.t(), String.t(), term()) :: :ok | {:error, term()}
  defexport(broadcast(resident_id, session_key, payload),
    do: PubSub.broadcast(:brain, :session, {resident_id, session_key, payload})
  )

  @doc "Where a conversation's running turn is (brain#119), or nil when none was seen."
  @spec progress(String.t(), String.t() | nil) :: map() | nil
  defexport(progress(resident_id, session_key), do: Progress.of(resident_id, session_key))
end

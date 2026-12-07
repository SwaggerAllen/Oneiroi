defmodule Oneiroi.Sunna.LateAnswerWakes do
  @moduledoc """
  The two triggers of a late answer's notice (sunna#183), each asked of
  `LateAnswerWorker`: a run's end that names its key, and an answer of
  the four kinds (kumbukumbu#140) written to a conversation. A few
  seconds' wait lets a letter and an end recorded together both be
  folded before either is read; the memory stream keeps the notice to
  one an answer whichever runs first.

  Eventual, from the log's current end (conventions §16, apsu#39): new to
  a long-lived log, it holds no dispatch and replays nothing, so an end
  or an answer from before it writes no notice (no backfill,
  kumbukumbu#140).
  """
  use Oneiroi.Handler,
    application: Oneiroi.Commanded,
    name: "sunna_late_answers",
    consistency: :eventual,
    start_from: :current

  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Kumbukumbu.Events.Memory.HouseLetterSent
  alias Oneiroi.Sunna.Events.ActivityRunEnded
  alias Oneiroi.Sunna.LateAnswerWorker

  @wait 5

  @impl Commanded.Event.Handler
  def init(config) do
    Oneiroi.Scope.put(:platform)
    {:ok, config}
  end

  @impl Commanded.Event.Handler
  def handle(%ActivityRunEnded{session_key: key} = e, _metadata) when is_binary(key),
    do: enqueue(LateAnswerWorker.ended_args(e))

  def handle(%HouseLetterSent{answer: %{}, to_session: key} = e, _metadata)
      when is_binary(key),
      do: enqueue(LateAnswerWorker.landed_args(e))

  def handle(_event, _metadata), do: :ok

  defp enqueue(args) do
    _ =
      Jobs.enqueue(LateAnswerWorker, args,
        schedule_in: @wait,
        unique: [period: :infinity, states: [:available, :scheduled, :executing, :retryable]]
      )

    :ok
  end
end

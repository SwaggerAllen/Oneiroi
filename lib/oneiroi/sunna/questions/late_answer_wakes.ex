defmodule Oneiroi.Sunna.Questions.LateAnswerWakes do
  @moduledoc """
  The triggers of a late answer's notice (sunna#183), each asked of
  `LateAnswerWorker`: a run's end that names its key, an answer of the
  four kinds (kumbukumbu#140) written to a conversation, and a task
  session's release at its task's close (sunna#188). A few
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
  alias Oneiroi.Sunna.Events.WorkSessionReleased
  alias Oneiroi.Sunna.Questions.LateAnswerWorker

  @wait 5

  @impl Commanded.Event.Handler
  def init(config) do
    Oneiroi.Scope.put(:platform)
    {:ok, config}
  end

  @impl Commanded.Event.Handler
  def handle(%ActivityRunEnded{session_key: key} = e, _metadata) when is_binary(key),
    do: enqueue(LateAnswerWorker.ended_args(e))

  # Her task session released at the task's close (sunna#188): its one
  # trigger, the session's answers being keyed to it rather than a run.
  def handle(%WorkSessionReleased{} = e, _metadata),
    do: enqueue(LateAnswerWorker.released_args(e))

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

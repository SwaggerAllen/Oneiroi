defmodule Oneiroi.Sunna.Questions.ListenWakes do
  @moduledoc """
  What a listen's events and a letter's landing owe (sunna#216), each
  asked of `ListenWorker` or `TaskPostWorker`:

  - a step set listening: its deadline's job, at the deadline, unique by
    the listen and its cause;
  - a listen ended by an arrival: the arrival delivered to its holder by
    sunna#189's one destination (`TaskWakes.arrival/5`), once a listen;
  - a listen ended by its deadline: its one timeout notice to her chat;
  - a letter written that could be an arrival or an answer nobody listens
    for (an answer of the four kinds, or a reply): a look a few seconds
    later, so the letter is folded before it is read.

  Eventual, from the log's current end (conventions §16, apsu#39): new to
  a long-lived log, it holds no dispatch and replays nothing, so nothing
  from before it is backfilled; a replay of the work and letter streams
  wakes nothing twice, every job unique by what it is for.
  """
  use Oneiroi.Handler,
    application: Oneiroi.Commanded,
    name: "sunna_listens",
    consistency: :eventual,
    start_from: :current

  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Kumbukumbu.Events.Memory.HouseLetterSent
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Questions.ListenWorker
  alias Oneiroi.Sunna.Rules.QueueRules, as: R
  alias Oneiroi.Sunna.Wakes.TaskWakes

  @wait 5

  @impl Commanded.Event.Handler
  def init(config) do
    Oneiroi.Scope.put(:platform)
    {:ok, config}
  end

  @impl Commanded.Event.Handler
  def handle(%E.ActivityListening{} = e, _metadata),
    do:
      enqueue(%{"trigger" => "deadline", "household_id" => e.id, "listen" => e.listen},
        scheduled_at: e.deadline_at
      )

  def handle(%E.ListenEnded{cause: "arrival"} = e, _metadata) do
    TaskWakes.arrival(e.id, e.task, e.resident, e.listen, %{
      "act" => e.act,
      "letter" => e.letter,
      "what" => "letter ##{e.letter}"
    })
  end

  def handle(%E.ListenEnded{cause: "deadline"} = e, _metadata),
    do: enqueue(%{"trigger" => "timeout", "household_id" => e.id, "listen" => e.listen})

  # An answer of the four kinds, or a letter answering another: an
  # arrival, or the fallback. A notice is neither.
  def handle(%HouseLetterSent{notice_of: nil} = e, _metadata) do
    if R.get(e.answer || %{}, :kind) || e.in_reply_to,
      do:
        enqueue(%{"trigger" => "landed", "resident_id" => e.id, "number" => e.number},
          schedule_in: @wait
        ),
      else: :ok
  end

  def handle(_event, _metadata), do: :ok

  defp enqueue(args, opts) do
    _ =
      Jobs.enqueue(
        ListenWorker,
        args,
        opts ++
          [
            unique: [
              period: :infinity,
              states: [:available, :scheduled, :executing, :retryable, :completed]
            ]
          ]
      )

    :ok
  end

  defp enqueue(args), do: enqueue(args, [])
end

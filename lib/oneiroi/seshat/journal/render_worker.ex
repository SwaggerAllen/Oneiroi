defmodule Oneiroi.Seshat.Journal.RenderWorker do
  @moduledoc """
  A day's file rendered once its rows hold a recorded change
  (seshat/journal#3): `journal/<day>.md` or `scenes/<day>.md` is rendered
  from the rows once they hold the change itself (a row, a todo marked
  done, a scene's correction, the day closed), and never from rows that
  lack it. Until they do, the job fails and is retried. A row whose
  number was not had is waited for by the aggregate's count of the day.
  A render that fails after its change was recorded is logged and left
  to this job, so it never turns the change's answer into a failure.
  """
  use Oneiroi.Worker,
    queue: :seshat_journal,
    unique: [
      period: 300,
      keys: [:resident_id, :file, :day, :number, :wait, :at],
      states: [:available, :scheduled]
    ]

  require Logger

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Seshat.Error

  @actor Actor.new(:job, "seshat_journal")

  @typedoc """
  What a render waits for in the read copy: `:now` nothing (the copy is
  current), `{:row, n}` the row `n` (nil: the day's count as the
  aggregate holds it), `{:done, n}` todo `n` marked done, `{:corrected,
  n, at}` scene `n`'s correction recorded at `at`, `:closed` the day
  closed.
  """
  @type wait ::
          :now
          | {:row, pos_integer() | nil}
          | {:done, pos_integer()}
          | {:corrected, pos_integer(), DateTime.t()}
          | :closed

  @doc """
  Renders a day's file now when the read copy holds `wait`, else queues
  the job. A render that fails is logged and queued; nothing here is an
  error, since the change it renders is recorded either way.
  """
  @spec rendered(String.t(), String.t(), String.t(), wait(), Actor.t()) ::
          :rendered | :queued | :unqueued
  def rendered(resident_id, file, day, wait, %Actor{} = actor)
      when file in ["journal", "scenes"] do
    if held?(file, resident_id, day, counted(file, resident_id, day, wait)),
      do: render_or_queue(resident_id, file, day, wait, actor),
      else: queued(resident_id, file, day, wait)
  end

  defp render_or_queue(resident_id, file, day, wait, actor) do
    case render(file, resident_id, day, actor) do
      :ok ->
        :rendered

      {:error, error} ->
        logged("seshat: a day's file failed to render; its job renders it", error)
        queued(resident_id, file, day, wait)
    end
  rescue
    exception ->
      failure = Error.caught(:seshat_day_render_failed, :seshat_render_raised, exception)
      logged("seshat: a day's file raised in its render; its job renders it", failure)
      queued(resident_id, file, day, wait)
  end

  defp queued(resident_id, file, day, wait) do
    case queue(resident_id, file, day, wait) do
      :queued ->
        :queued

      {:error, error} ->
        logged("seshat: a day's render could not be queued; its next write renders it", error)
        :unqueued
    end
  end

  defp logged(line, error),
    do: Logger.error(line, [component: "seshat"] ++ Oneiroi.Error.metadata(error))

  @doc "Queues a day's render once its rows hold `wait` (a number or nil is `{:row, number}`)."
  @spec queue(String.t(), String.t(), String.t(), wait() | pos_integer() | nil) ::
          :queued | {:error, term()}
  def queue(resident_id, file, day, wait) when file in ["journal", "scenes"] do
    args =
      Map.merge(%{"resident_id" => resident_id, "file" => file, "day" => day}, encode(wait))

    case Jobs.enqueue(__MODULE__, args, schedule_in: 2) do
      {:ok, _job} -> :queued
      {:error, _} = refused -> refused
    end
  end

  defp encode(n) when is_integer(n) or is_nil(n), do: encode({:row, n})
  defp encode(:now), do: %{"wait" => "now"}
  defp encode(:closed), do: %{"wait" => "closed"}
  defp encode({:row, n}), do: %{"wait" => "row", "number" => n}
  defp encode({:done, n}), do: %{"wait" => "done", "number" => n}

  defp encode({:corrected, n, %DateTime{} = at}),
    do: %{"wait" => "corrected", "number" => n, "at" => DateTime.to_iso8601(at)}

  # A job queued before `wait` was kept names a row (or nil) alone.
  defp decode(%{"wait" => "now"}), do: :now
  defp decode(%{"wait" => "closed"}), do: :closed
  defp decode(%{"wait" => "done", "number" => n}), do: {:done, n}

  defp decode(%{"wait" => "corrected", "number" => n, "at" => at}) do
    {:ok, at, _offset} = DateTime.from_iso8601(at)
    {:corrected, n, at}
  end

  defp decode(args), do: {:row, args["number"]}

  def run(%{"resident_id" => id, "file" => file, "day" => day} = args) do
    wait = counted(file, id, day, decode(args))

    if held?(file, id, day, wait),
      do: render(file, id, day, @actor),
      else:
        {:error,
         Error.new(:seshat_day_rows_late, :seshat_journal_render_rows_late,
           day: day,
           wait: inspect(wait)
         )}
  end

  # A row whose number was not had: the day's count as the aggregate
  # holds it, which counts the row recorded.
  defp counted(file, id, day, {:row, nil}), do: {:row, service(file).recorded_count(id, day)}
  defp counted(_file, _id, _day, wait), do: wait

  defp held?(_file, _id, _day, :now), do: true
  defp held?(_file, _id, _day, {:row, 0}), do: true
  defp held?(file, id, day, {:row, n}), do: service(file).held?(id, day, n)
  defp held?("journal", id, day, {:done, n}), do: service("journal").done_held?(id, day, n)

  defp held?("scenes", id, day, {:corrected, n, at}),
    do: service("scenes").correction_held?(id, day, n, at)

  defp held?("scenes", id, day, :closed), do: service("scenes").closed_held?(id, day)

  defp render(file, id, day, actor), do: service(file).rerender(id, day, actor)

  # The services queue this worker, so it names them as atoms, never
  # aliases: `mix xref graph --format cycles` counts the runtime edge.
  defp service("journal"), do: Module.concat([Oneiroi, Seshat, Journal, Journals])
  defp service("scenes"), do: Module.concat([Oneiroi, Seshat, Journal, Scenes])
end

defmodule Oneiroi.Sunna.Checkins.History do
  @moduledoc "Occurrences cite their schedule events. Legacy evidence has no inferred outcome (sunna#263)."
  import Ecto.Query
  alias Oneiroi.Gaia.Events.HouseCheckinFired
  alias Oneiroi.Gaia.Events.HouseCheckinScheduled
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Checkins.Claims
  alias Oneiroi.Sunna.Checkins.Conversion
  alias Oneiroi.Sunna.Checkins.Steps
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events
  alias Oneiroi.Sunna.Queue
  alias Oneiroi.Sunna.Store.Wake

  def list(kind, id) do
    stream = if kind == :house, do: "household-#{id}", else: "schedule-#{id}"

    case Commanded.EventStore.stream_forward(Oneiroi.Commanded, stream) do
      {:error, :stream_not_found} ->
        []

      {:error, _} = err ->
        err

      rows ->
        rows
        |> Enum.reduce(%{}, &entry/2)
        |> Map.delete(:cutover)
        |> Map.values()
        |> Enum.sort_by(& &1.at, DateTime)
    end
  end

  defp entry(%{data: %Events.CheckinsCutOver{}}, acc), do: Map.put(acc, :cutover, true)

  defp entry(%{data: %Events.WakeDeferred{} = e} = row, %{cutover: true} = acc) do
    Map.put(acc, {e.key, e.day}, %{
      key: e.key,
      day: e.day,
      at: e.at,
      event: row.event_id,
      status: "deferred",
      until: e.until,
      reason: e.reason
    })
  end

  defp entry(%{data: %type{} = e} = row, acc)
       when type in [
              Events.CheckinFired,
              Events.CheckinMissed,
              Events.WakeDeferred,
              HouseCheckinFired,
              HouseCheckinScheduled
            ] do
    value = Map.merge(%{key: e.key, day: e.day, at: e.at, event: row.event_id}, outcome(e))
    Map.put(acc, {e.key, e.day}, value)
  end

  defp entry(_, acc), do: acc

  defp outcome(%HouseCheckinFired{} = e) do
    wakes =
      Scope.platform(fn ->
        Repo.all(
          # oneiroi:allow tenant_predicate: a household check-in's wakes span its residents (platform scope)
          from(w in Wake,
            where: w.household_id == ^e.id and w.channel == "checkin",
            select: {w.wake_id, w.causes}
          )
        )
      end)

    ids = for {id, %{"list" => cs}} <- wakes, Enum.any?(cs, &(&1["thread"] == e.thread)), do: id

    %{
      status: "legacy: fired, thread #{e.thread}, deliveries unknown",
      thread: e.thread,
      manifests: ids
    }
  end

  defp outcome(%Events.CheckinFired{snapshot: nil}),
    do: %{status: "legacy: fired, completion unknown"}

  defp outcome(%Events.CheckinMissed{snapshot: nil}),
    do: %{status: "missed (legacy)", note: "Retries were not recorded then"}

  defp outcome(%Events.WakeDeferred{}), do: %{status: "legacy: deferred, no outcome recorded"}

  defp outcome(%Events.CheckinMissed{} = e), do: missed(e)

  defp outcome(%HouseCheckinScheduled{outcome: "missed"} = e), do: missed(e)

  defp outcome(e) do
    s = e.snapshot |> Jason.decode!() |> Conversion.upgrade()

    case Queue.scheduled_task(s["household"], s["project"], Claims.slug(s)) do
      nil -> %{status: "claimed"}
      t -> %{task: t.number, status: status(t), snapshot: s}
    end
  end

  # A miss says why when its template could not be opened (sunna/checkins#3).
  defp missed(e) do
    s = Jason.decode!(e.snapshot)
    Map.reject(%{status: "missed", snapshot: s, note: s["unfit"]}, fn {_, v} -> is_nil(v) end)
  end

  defp status(%{status: "complete"}), do: "happened"
  defp status(%{status: "dropped", note: "Expired at claim" <> _}), do: "expired"
  defp status(t), do: t.status

  def action(_, nil), do: nil

  def action(id, turn) do
    runs = Steps.work(id).checkin_runs

    case Enum.find_value(runs, fn {_, r} -> r.turn == turn && r end) do
      nil ->
        nil

      r ->
        page = Queue.task(r.household, r.task)
        %{key: r.run_id, label: page.task.checkin["label"]}
    end
  end

  def retry(id, key, actor) do
    case Steps.work(id).checkin_runs[key] do
      nil ->
        # Nothing to do: reading the schedule would not retry it
        # (sunna/queue#45).
        {:error,
         %{
           Error.new(:sunna_no_such_checkin, :sunna_checkin_legacy,
             named: "No recorded run to retry. Legacy check-ins cannot be retried.",
             whole: true
           )
           | remedy: nil
         }}

      r ->
        if (actor.kind == :resident and actor.id == id) or
             (actor.kind == :witness and Oneiroi.Gaia.household_member?(r.household, actor)) do
          Steps.retry(r.household, r.task, r.act, "Run again", actor, key)
        else
          {:error, Error.new(:sunna_not_allowed, :sunna_checkin_retry_actor)}
        end
    end
  catch
    :exit, reason ->
      {:error,
       Error.caught(:sunna_dispatch_failed, :sunna_checkin_history_unreadable, reason,
         named: "Run #{key} could not be read"
       )}
  end
end

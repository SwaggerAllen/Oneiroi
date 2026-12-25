defmodule Oneiroi.Sunna.Checkins do
  @moduledoc """
  Daily schedule claims and the platform's two task templates (sunna#259–263).
  The schedule owns the snapshot. The queue's unique project/slug reserves
  the task number even if the process stops before opening its stream.
  """
  use Boundary,
    deps: [
      Oneiroi.Sunna,
      Oneiroi.AgathosDaimon,
      Oneiroi.Gaia,
      Oneiroi.Kumbukumbu,
      Oneiroi.Nisaba,
      Oneiroi.Sunna.FreeTime,
      Oneiroi.Sunna.Queue,
      Oneiroi.Sunna.Work
    ],
    exports: [Backfill, Calendar, Firings, History, Parts, Steps]

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Gaia
  alias Oneiroi.Sunna.Checkins.Steps
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.Queue.TaskNumbered
  alias Oneiroi.Sunna.Queue
  alias Oneiroi.Sunna.Queue.Restream
  alias Oneiroi.Sunna.QueueCommands, as: C
  alias Oneiroi.Sunna.QueueReads
  alias Oneiroi.Sunna.QueueRouter
  alias Oneiroi.Sunna.QueueRules
  alias Oneiroi.Sunna.Router
  alias Oneiroi.Sunna.Schedule
  alias Oneiroi.Sunna.Schedules
  alias Oneiroi.Sunna.TaskMoves
  alias Oneiroi.Sunna.Ticks

  @actor Actor.new(:job, "checkins")
  @project "check-ins"
  @reply %{name: "Check in", type: "checkin-reply"}
  @thread %{name: "Open the check-in thread", type: "checkin-thread"}

  def household(id), do: Gaia.household_of(Actor.new(:resident, id))
  defp schedule(id), do: Commanded.aggregate_state(Oneiroi.Commanded, Schedule, "schedule-#{id}")
  defp queue(h), do: Commanded.aggregate_state(Oneiroi.Commanded, Queue, "queue-#{h}")

  def resident_tick(id) do
    h = household(id)

    if h, do: TaskMoves.locked(h, fn -> recover_resident(h, id) end)
  end

  defp recover_resident(h, id) do
    with :ok <- provision(h),
         {:ok, _} <-
           Router.dispatch_sited(%Commands.CutOverCheckins{
             id: id,
             actor: @actor,
             at: Clock.now()
           }) do
      recover(schedule(id).claimed)
    end
  end

  def house_tick(h, local, checkins), do: TaskMoves.locked(h, fn -> house(h, local, checkins) end)

  defp house(h, local, checkins) do
    with :ok <- provision(h),
         {:ok, _} <- Gaia.schedule_house_checkin(h, nil, nil, nil, "cutover"),
         :ok <- recover(Gaia.house_claims(h)) do
      Enum.each(checkins, &house_due(h, &1, local))
      :ok
    end
  end

  defp recover(claims) do
    Enum.reduce_while(claims, :ok, fn {_, e}, _ ->
      case open(e.snapshot) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp house_due(h, c, local) do
    day = Ticks.local_day(local)
    changed = if c.set_at, do: Ticks.local_day(DateTime.shift_zone!(c.set_at, local.time_zone))

    due =
      Ticks.due(
        Map.put(c, :changed_day, changed),
        local,
        nil,
        if(c.last_day == day, do: :fired),
        900
      )

    if due in [:fire, :miss] do
      s = snapshot("house", h, h, c, local)

      prompts =
        for id <- residents(h),
            do: %{
              id: id,
              parts: Schedules.house_parts(id, c.key),
              prompt: Schedules.house_prompt(id, c.key)
            }

      data = Jason.encode!(Map.put(s, :recipients, prompts))
      outcome = if due == :fire, do: "claimed", else: "missed"

      with {:ok, [_]} <- Gaia.schedule_house_checkin(h, c.key, day, data, outcome),
           :fire <- due,
           do: open(data)
    end
  end

  def resident(id, c, day, actor, action) do
    h = household(id)
    local = Schedules.local_now(id)
    s = snapshot("resident", id, h, c, local)
    data = Jason.encode!(Map.merge(s, %{prompt: c.prompt, parts: c.parts}))
    type = if action == :fire, do: Commands.FireCheckin, else: Commands.MissCheckin

    cmd =
      struct!(type, id: id, key: c.key, day: day, snapshot: data, actor: actor, at: Clock.now())

    TaskMoves.locked(h, fn ->
      case Router.dispatch_sited(cmd) do
        {:ok, []} -> :already
        {:ok, _} when action == :fire -> open(data)
        {:ok, _} -> :ok
        error -> error
      end
    end)
  end

  def snapshot(kind, id, h, c, local) do
    instant =
      local |> Ticks.at_time(c.time) |> DateTime.shift_zone!("Etc/UTC") |> DateTime.to_iso8601()

    %{
      kind: kind,
      scope: id,
      household: h,
      key: c.key,
      day: Ticks.local_day(local),
      time: c.time,
      zone: local.time_zone,
      instant: instant,
      label: c.label
    }
  end

  defp residents(h), do: for(%{kind: "resident", id: id} <- Gaia.household_members(h), do: id)

  defp owner(h),
    do: Enum.find_value(Gaia.household_members(h), &(&1.kind == "witness" && "witness:" <> &1.id))

  # Project and templates are established before either scope cuts over.
  defp provision(h) do
    with :ok <- Restream.ensure(h) do
      q = queue(h)

      with :ok <- available(q, q.projects, "project", @project),
           :ok <- available(q, q.templates, "template", "resident-checkin"),
           :ok <- available(q, q.templates, "template", "house-checkin"),
           :ok <- project(q, h),
           :ok <- template(q, h, "resident-checkin", [[@reply]]),
           do: template(q, h, "house-checkin", [[@thread], [@reply]])
    end
  end

  defp available(q, entries, kind, name) do
    if Map.has_key?(entries, name) and name not in q.checkin_names do
      refusal("Reserved #{kind} name #{name} is already taken outside the check-in schedule")
    else
      :ok
    end
  end

  defp refusal(reason),
    do: {:error, Error.new(:sunna_queue_not_ready, :sunna_checkin_provision, named: reason)}

  defp project(q, h) do
    if q.projects[@project] do
      :ok
    else
      dispatch(%C.OpenProject{
        id: h,
        actor: @actor,
        at: Clock.now(),
        slug: @project,
        name: "Check-ins",
        owner: owner(h)
      })
    end
  end

  defp template(q, h, name, layers) do
    if existing = q.templates[name] do
      case QueueRules.template_layers(layers) do
        {:ok, ^existing} -> :ok
        _ -> refusal("Reserved template #{name} does not match its check-in steps")
      end
    else
      dispatch(%C.DefineTemplate{
        id: h,
        actor: @actor,
        at: Clock.now(),
        name: name,
        title: name,
        layers: layers,
        builders: []
      })
    end
  end

  defp dispatch(c), do: with({:ok, _} <- QueueRouter.dispatch_sited(c), do: :ok)

  def slug(s) do
    identity = Jason.encode!([s["kind"], s["scope"], s["key"], s["day"]])
    Base.encode16(:crypto.hash(:sha256, identity), case: :lower)
  end

  defp open(data) do
    s = Jason.decode!(data)
    h = s["household"]
    slug = slug(s)

    case QueueReads.checkin(h, slug) do
      nil -> create(h, s, slug)
      %{status: "open", number: n} -> Steps.advance(QueueReads.task(h, n))
      _ -> :ok
    end
  end

  defp create(h, s, slug) do
    q = queue(h)
    template = s["kind"] <> "-checkin"

    with {:ok, layers} <- layers(s, q.templates[template]) do
      open_task(q, h, s, slug, template, layers)
    end
  end

  defp open_task(q, h, s, slug, template, layers) do
    cmd = %C.OpenTask{
      id: h,
      at: Clock.now(),
      actor: @actor,
      project: @project,
      slug: slug,
      template: template,
      title: "#{s["label"]} · #{s["day"]}",
      outcome: "Check in at #{s["time"]} #{s["zone"]} on #{s["day"]} (#{s["key"]})",
      owner: owner(h),
      layers: layers,
      checkin: s,
      start_layer: 0,
      builders: []
    }

    with :ok <- expire_previous(h, s),
         {:ok, n} <- number(q, cmd),
         {:ok, _} <- TaskMoves.dispatch_move(%{cmd | task: n}) do
      Steps.advance(QueueReads.task(h, n))
    end
  end

  defp number(q, c) do
    case Enum.find_value(q.tasks, fn {n, t} -> t.project == @project && t.slug == c.slug && n end) do
      nil -> with {:ok, [%TaskNumbered{number: n}]} <- QueueRouter.dispatch_sited(c), do: {:ok, n}
      n -> {:ok, n}
    end
  end

  defp expire_previous(h, s) do
    why = "Expired at claim of #{s["scope"]} #{s["key"]} #{s["day"]}"

    Enum.reduce_while(QueueReads.open_checkins(h, s), :ok, fn t, _ ->
      case Steps.expire(t, why) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  def layers(%{"kind" => "resident", "scope" => id}, [[%{type: "checkin-reply"} = a]]),
    do: {:ok, [[assigned(a, id)]]}

  def layers(%{"kind" => "house", "recipients" => recipients}, [
        [%{type: "checkin-thread"} = thread],
        [%{type: "checkin-reply"} = a]
      ]) do
    replies = Enum.map(recipients, &assigned(a, &1["id"]))
    {:ok, Enum.reject([[thread], replies], &(&1 == []))}
  end

  def layers(s, _), do: refusal("Invalid layers for #{s["kind"]}-checkin")

  defp assigned(a, id), do: Map.put(a, :assignee, "resident:" <> id)
end

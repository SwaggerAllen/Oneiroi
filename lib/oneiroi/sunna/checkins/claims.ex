defmodule Oneiroi.Sunna.Checkins.Claims do
  @moduledoc """
  A schedule's occurrences (sunna/checkins#3 to #6): each claimed once,
  its snapshot freezing the template it names with its layers, its open
  roles' holders and its steps' settings, and its one task opened from
  that snapshot and its steps started (`Steps`). One code for every
  schedule, whatever its template: nothing here names a plugin, a step's
  type, a template or a project.

  The schedule owns the snapshot. The queue's unique project/slug
  reserves the task number even if the process stops before opening its
  stream.
  """
  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Gaia
  alias Oneiroi.Sunna.Checkins.Conversion
  alias Oneiroi.Sunna.Checkins.Steps
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.Queue.TaskNumbered
  alias Oneiroi.Sunna.Queue
  alias Oneiroi.Sunna.Queue.Household
  alias Oneiroi.Sunna.Rules
  alias Oneiroi.Sunna.Schedules
  alias Oneiroi.Sunna.Schedules.Schedule

  @actor Actor.new(:job, "schedule")

  def household(id), do: Gaia.household_of(Actor.new(:resident, id))
  def schedule(id), do: Commanded.aggregate_state(Oneiroi.Commanded, Schedule, "schedule-#{id}")
  defp queue(h), do: Commanded.aggregate_state(Oneiroi.Commanded, Household, "queue-#{h}")

  def resident_tick(id) do
    h = household(id)

    if h, do: Queue.locked(h, fn -> recover_resident(h, id) end)
  end

  defp recover_resident(h, id) do
    with :ok <- Queue.restream_ensure(h),
         :ok <- Conversion.resident(h, id),
         {:ok, _} <-
           Commands.schedule_dispatch_sited(%Commands.CutOverCheckins{
             id: id,
             actor: @actor,
             at: Clock.now()
           }) do
      recover(schedule(id).claimed)
    end
  end

  def house_tick(h, local, checkins), do: Queue.locked(h, fn -> house(h, local, checkins) end)

  defp house(h, local, checkins) do
    with :ok <- Queue.restream_ensure(h),
         :ok <- Conversion.house(h),
         {:ok, _} <- Gaia.schedule_house_checkin(h, nil, nil, nil, "cutover"),
         :ok <- recover(Gaia.house_claims(h)) do
      schedules = Gaia.house_schedules(h)
      Enum.each(checkins, &house_due(h, Map.merge(&1, schedule_of(schedules[&1.key])), local))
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

  # A schedule's own fields as its aggregate holds them (the projection
  # may lag the conversion).
  defp schedule_of(nil), do: %{}
  defp schedule_of(s), do: Map.take(s, [:template, :project, :roles, :holds, :settings])

  defp house_due(h, c, local) do
    day = Oneiroi.Sunna.Clock.local_day(local)

    changed =
      if c.set_at,
        do: Oneiroi.Sunna.Clock.local_day(DateTime.shift_zone!(c.set_at, local.time_zone))

    due =
      Oneiroi.Sunna.Clock.due(
        Map.put(c, :changed_day, changed),
        local,
        nil,
        if(c.last_day == day, do: :fired),
        900
      )

    if due in [:fire, :miss] do
      s = snapshot("house", h, h, c, local)

      recipients =
        for id <- residents(h),
            do: %{
              id: id,
              parts: Schedules.house_parts(id, c.key),
              prompt: Schedules.house_prompt(id, c.key)
            }

      s = Map.put(s, :recipients, recipients)

      # A template that no longer fits leaves the occurrence unclaimed,
      # recorded missed when its window closes, with the reason
      # (sunna/checkins#3).
      case {due, freeze(h, s)} do
        {:fire, {:ok, frozen}} -> claim_house(h, c, day, Jason.encode!(frozen), "claimed")
        {:fire, {:unfit, _}} -> :unfit
        {:miss, frozen} -> claim_house(h, c, day, Jason.encode!(unfit(s, frozen)), "missed")
      end
    end
  end

  defp claim_house(h, c, day, data, outcome) do
    with {:ok, [_]} <- Gaia.schedule_house_checkin(h, c.key, day, data, outcome),
         "claimed" <- outcome,
         do: open(data)
  end

  defp unfit(s, {:ok, frozen}), do: Map.merge(s, frozen)
  defp unfit(s, {:unfit, why}), do: Map.put(s, :unfit, why)

  @doc """
  A resident's occurrence claimed (`:fire`) or recorded missed
  (`:miss`). A claim whose template does not fit is not made: it
  stays unclaimed (`:unfit`) and is recorded missed, with the reason,
  when its window closes.
  """
  def resident(id, c, day, actor, action) do
    h = household(id)
    local = Schedules.local_now(id)
    c = Map.merge(c, schedule_of(schedule(id).checkins[c.key]))
    s = snapshot("resident", id, h, c, local, day)
    s = Map.merge(s, %{prompt: c.prompt, parts: c.parts})

    case {action, freeze(h, s)} do
      {:fire, {:unfit, _}} ->
        :unfit

      {:fire, {:ok, frozen}} ->
        claim_resident(id, h, c, day, actor, Commands.FireCheckin, frozen)

      {:miss, frozen} ->
        claim_resident(id, h, c, day, actor, Commands.MissCheckin, unfit(s, frozen))
    end
  end

  defp claim_resident(id, h, c, day, actor, type, s) do
    data = Jason.encode!(s)

    cmd =
      struct!(type, id: id, key: c.key, day: day, snapshot: data, actor: actor, at: Clock.now())

    Queue.locked(h, fn ->
      case Commands.schedule_dispatch_sited(cmd) do
        {:ok, []} -> :already
        {:ok, _} when type == Commands.FireCheckin -> open(data)
        {:ok, _} -> :ok
        error -> error
      end
    end)
  end

  @doc """
  An occurrence's snapshot (sunna#260, sunna/checkins#4): the scope,
  key, day, time, zone and instant, its label, and the schedule's
  template, project, open roles' holders and the settings it gives. The occurrence's own day
  (sunna#13): one held past midnight is claimed on the next local day
  for the day it was due. `freeze/2` adds the template's layers.
  """
  def snapshot(kind, id, h, c, local, day \\ nil) do
    day = day || Oneiroi.Sunna.Clock.local_day(local)

    instant =
      local
      |> Oneiroi.Sunna.Clock.at_time(day, c.time)
      |> DateTime.shift_zone!("Etc/UTC")
      |> DateTime.to_iso8601()

    %{
      kind: kind,
      scope: id,
      household: h,
      key: c.key,
      day: day,
      time: c.time,
      zone: local.time_zone,
      instant: instant,
      label: c.label,
      template: Map.get(c, :template),
      project: Map.get(c, :project),
      roles: Map.get(c, :roles) || %{},
      settings: Map.get(c, :settings) || %{}
    }
  end

  @doc """
  The snapshot with its template's layers frozen as they stand, its
  recorded drops with them (sunna/checkins#4), once every step resolves
  to a holder with nobody there to choose (`fit/4`); `{:unfit, why}`
  naming the step otherwise.
  """
  def freeze(h, s) do
    with {:ok, layers} <- fit(h, s[:template], s[:roles], recipients(s)),
         do: {:ok, Map.merge(s, %{layers: layers, settings: step_settings(layers, s)})}
  end

  @doc """
  The settings an occurrence gives its template's steps (sunna/queue#36,
  sunna/checkins#4), position to name to value, frozen in its snapshot
  and handed to the task as it opens: the schedule's key and label as
  `name` and `label`, and the words and parts its note carries as
  `words` and `parts` (each resident's own, on a step held by each
  resident), to every step whose plugin declares that setting, and the
  settings the schedule gives over them. Keys may be atoms or strings (a
  snapshot read back); nil values are left out.
  """
  def step_settings(layers, s) do
    g = fn k -> Map.get(s, k, Map.get(s, Atom.to_string(k))) end

    fields =
      present(%{
        "name" => g.(:key),
        "label" => g.(:label),
        "words" => g.(:prompt),
        "parts" => g.(:parts)
      })

    own =
      for r <- g.(:recipients) || [],
          into: %{},
          do:
            {"resident:" <> (r[:id] || r["id"]),
             present(%{"words" => r[:prompt] || r["prompt"], "parts" => r[:parts] || r["parts"]})}

    from_fields =
      for {layer, i} <- Enum.with_index(layers || [], 1),
          {spec, j} <- Enum.with_index(layer, 1),
          names = Enum.map(Rules.plugins_settings(spec), &to_string(&1.name)),
          names != [],
          {position, values} <- [{"#{i}.#{j}", fields} | each(spec, i, j, own)],
          taken = Map.take(values, names),
          taken != %{},
          into: %{},
          do: {position, taken}

    Map.merge(from_fields, stringed(g.(:settings) || %{}), fn _position, base, given ->
      Map.merge(base, given)
    end)
  end

  defp each(spec, i, j, own) do
    if is_nil(Rules.get(spec, :assignee)) and Rules.get(spec, :role) == "each-resident",
      do: for({who, values} <- own, do: {"#{i}.#{j}/#{who}", values}),
      else: []
  end

  defp present(m), do: Map.reject(m, fn {_k, v} -> is_nil(v) end)

  defp stringed(m),
    do:
      Map.new(m, fn {position, values} ->
        {to_string(position), Map.new(values, fn {k, v} -> {to_string(k), v} end)}
      end)

  defp recipients(%{recipients: r}) when is_list(r), do: Enum.map(r, &("resident:" <> &1.id))
  defp recipients(_), do: nil

  @doc """
  Whether a template can be scheduled (sunna/checkins#3): every step
  resolves to a holder with nobody there to choose one, the template
  naming it, the schedule's `roles` filling it, each resident holding
  it, or its plugin running it as the platform. `{:ok, layers}` (the
  template's own), or `{:unfit, why}` naming the first step that does
  not.
  """
  def fit(h, name, roles, residents \\ nil) do
    case is_binary(name) && Queue.template(h, name) do
      t when is_map(t) ->
        layers = t.layers["layers"]

        resolved =
          Queue.templates_resolve(h, layers, owner(h), %{
            roles: roles || %{},
            residents: residents,
            opened_by: %{kind: "schedule"}
          })

        case unresolved(resolved) do
          nil -> {:ok, layers}
          step -> {:unfit, step}
        end

      _ ->
        {:unfit, "the household has no template named #{inspect(name)}"}
    end
  end

  defp unresolved(layers) do
    Enum.find_value(Enum.with_index(layers, 1), fn {layer, i} ->
      Enum.find_value(Enum.with_index(layer, 1), &nobody(&1, i))
    end)
  end

  defp nobody({a, j}, i) do
    if a.assignee == "unknown" and not platform_held?(a),
      do: "step #{i}.#{j} #{a.name} (#{a.type}) would resolve to nobody"
  end

  # Held by the platform: its plugin's run is the platform's, or the
  # platform is its plugin's only holder (a promotion, a release).
  defp platform_held?(a),
    do: Rules.platform_run?(a) or match?(%{holders: [:platform]}, Rules.plugins_resolve(a))

  @doc "A refusal naming why a template can't be scheduled (sunna/checkins#3)."
  def unfit_refusal(why),
    do:
      {:error,
       Error.new(:sunna_schedule_template_unfit, :sunna_schedule_template_unfit, named: why)}

  defp residents(h), do: for(%{kind: "resident", id: id} <- Gaia.household_members(h), do: id)

  defp owner(h),
    do: Enum.find_value(Gaia.household_members(h), &(&1.kind == "witness" && "witness:" <> &1.id))

  def slug(s) do
    identity = Jason.encode!([s["kind"], s["scope"], s["key"], s["day"]])
    Base.encode16(:crypto.hash(:sha256, identity), case: :lower)
  end

  defp open(data) do
    s = data |> Jason.decode!() |> Conversion.upgrade()
    h = s["household"]
    slug = slug(s)

    case Queue.scheduled_task(h, s["project"], slug) do
      nil -> create(h, s, slug)
      %{status: "open", number: n} -> Steps.advance(Queue.task(h, n))
      _ -> :ok
    end
  end

  defp create(h, s, slug) do
    q = queue(h)
    holders = for r <- s["recipients"] || [], do: "resident:" <> r["id"]

    # A snapshot frozen without its layers (written by hand) opens the
    # template as it stands.
    frozen =
      s["layers"] ||
        case fit(h, s["template"], s["roles"]) do
          {:ok, layers} -> layers
          _ -> []
        end

    layers =
      Queue.templates_resolve(h, frozen, owner(h), %{
        roles: s["roles"] || %{},
        residents: if(s["recipients"], do: holders),
        # Its steps' settings as the snapshot froze them (sunna/checkins#4);
        # one claimed before it carried them reads them off its fields.
        settings: s["settings"] || step_settings(frozen, s),
        # Opened by its schedule (sunna/queue#36): a role resolved from the
        # owner resolves to nobody until the schedule names it.
        opened_by: %{kind: "schedule", schedule: s["key"], occurrence: s["day"]}
      })

    open_task(q, h, s, slug, layers)
  end

  defp open_task(q, h, s, slug, layers) do
    # `timing` and `opened_by` are the registry's TaskOpened fields
    # (sunna/queue#36); `struct/2` fills them where the command has them.
    cmd =
      struct(C.OpenTask,
        id: h,
        at: Clock.now(),
        actor: @actor,
        project: s["project"],
        slug: slug,
        template: s["template"],
        title: "#{s["label"]} · #{s["day"]}",
        outcome: "#{s["label"]} at #{s["time"]} #{s["zone"]} on #{s["day"]} (#{s["key"]})",
        owner: owner(h),
        layers: layers,
        checkin: s,
        start_layer: 0,
        builders: [],
        timing: %{scheduled_for: s["instant"], time_zone: s["zone"], closes_at: nil},
        opened_by: %{kind: "schedule", schedule: s["key"], occurrence: s["day"]}
      )

    with :ok <- expire_previous(h, s),
         {:ok, n} <- number(q, cmd),
         {:ok, _} <- Queue.dispatch_move(%{cmd | task: n}) do
      Steps.advance(Queue.task(h, n))
    end
  end

  defp number(q, c) do
    case Enum.find_value(q.tasks, fn {n, t} -> t.project == c.project && t.slug == c.slug && n end) do
      nil -> with {:ok, [%TaskNumbered{number: n}]} <- Commands.queue_dispatch(c), do: {:ok, n}
      n -> {:ok, n}
    end
  end

  # Expiry goes by scope and key (sunna/checkins#4): a schedule pointed at
  # another template still expires the last open task it opened.
  defp expire_previous(h, s) do
    why = "Expired at claim of #{s["scope"]} #{s["key"]} #{s["day"]}"

    Enum.reduce_while(Queue.open_scheduled(h, s), :ok, fn t, _ ->
      case Steps.expire(t, why) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end
end

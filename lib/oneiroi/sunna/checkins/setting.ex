defmodule Oneiroi.Sunna.Checkins.Setting do
  @moduledoc """
  A schedule set (sunna/checkins#3): its key, label and time, and the
  template it names, the project its tasks are filed in, the holder of
  each role the template leaves open and its holds, each change its own
  attributed event. A template that would leave a step with nobody to
  hold it is refused, naming the step. The Rhythm's and the Time tab's
  forms save a check-in as one such schedule, made with what a
  check-in's schedule is made with unless they name otherwise.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Gaia
  alias Oneiroi.Sunna.Checkins.Claims
  alias Oneiroi.Sunna.Checkins.Conversion
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Queue
  alias Oneiroi.Sunna.Rules
  alias Oneiroi.Sunna.Schedules

  @doc "A resident's schedule set: `template:`, `project:`, `roles:`, `holds:` and `settings:` beside `parts:` and `prompt:`."
  def resident(resident_id, key, label, time, %Actor{} = actor, opts \\ []) do
    was = key && Enum.find(Schedules.checkins(resident_id), &(&1.key == key))
    parts = Keyword.get_lazy(opts, :parts, fn -> (was && was.parts) || ["dates"] end)
    defaults = Rules.checkin_resident_schedule(resident_id, parts)
    template = pick(opts, was, defaults, :template)
    # Her roles were named for her template; another one starts from its own.
    roles = pick(opts, if(was && was.template == template, do: was), defaults, :roles)

    h = Claims.household(resident_id)

    sched = %{
      template: template,
      project: pick(opts, was, defaults, :project),
      roles: roles,
      holds: opts[:holds] || holds(template, defaults, was),
      settings: settings(opts, was, template)
    }

    with :ok <- fit(h, template, roles, defaults.template),
         :ok <- settings_ok(h, template, sched.settings, actor) do
      Schedules.set_checkin(
        resident_id,
        key,
        label,
        time,
        actor,
        Keyword.merge(opts, Map.to_list(sched))
      )
    end
  end

  # A check-in the Rhythm saves has the quiet-hours hold on and the digest
  # hold where its parts carry the digest (sunna/checkins#6); a schedule
  # naming any other template keeps the holds the witness set on it.
  defp holds(template, %{template: template} = defaults, _was), do: defaults.holds
  defp holds(_template, _defaults, %{holds: holds}) when is_list(holds), do: holds
  defp holds(_template, _defaults, _was), do: []

  @doc "A house schedule set, on the household's clock: no holds (sunna/checkins#6)."
  def house(h, key, label, time, %Actor{} = actor, opts \\ []) do
    was = Map.get(Gaia.house_schedules(h), key)
    defaults = Rules.checkin_house_schedule()
    sched = Map.new([:template, :project, :roles], &{&1, pick(opts, was, defaults, &1)})
    sched = Map.put(sched, :settings, settings(opts, was, sched.template))

    with :ok <- fit(h, sched.template, sched.roles, defaults.template),
         :ok <- settings_ok(h, sched.template, sched.settings, actor),
         do: Gaia.set_house_checkin(h, key, label, time, actor, Map.to_list(sched))
  end

  # Its steps' settings (sunna/queue#36), position to name to value:
  # given, else what it gave the same template, else none. Settings
  # given for one template are not carried to another.
  defp settings(opts, was, template) do
    case opts[:settings] do
      %{} = given -> stringed(given)
      _none -> if(was && Map.get(was, :template) == template, do: Map.get(was, :settings)) || %{}
    end
  end

  defp stringed(given),
    do:
      Map.new(given, fn {position, values} ->
        {to_string(position),
         if(is_map(values), do: Map.new(values, fn {k, v} -> {to_string(k), v} end), else: values)}
      end)

  # Each one its step's plugin lets a schedule give, a witness's setting
  # only from a witness (sunna/queue#36), at a step the template has.
  defp settings_ok(nil, _template, _settings, _actor), do: :ok

  defp settings_ok(h, template, settings, %Actor{kind: kind}) do
    case Queue.schedule_settings_fault(h, template, settings, kind == :witness) do
      nil ->
        :ok

      why ->
        {:error,
         Error.new(:sunna_queue_setting_refused, :sunna_schedule_setting,
           named: "#{template}: #{why}"
         )}
    end
  end

  # Given, else what the schedule had, else the default.
  defp pick(opts, was, defaults, field),
    do: opts[field] || (was && Map.get(was, field)) || Map.fetch!(defaults, field)

  # The starters are defined where they are missing before their first
  # schedule names them (sunna/checkins#9).
  defp fit(nil, _template, _roles, _starter), do: :ok

  defp fit(h, template, roles, starter) do
    with :ok <- if(template == starter, do: Conversion.provision(h), else: :ok) do
      case Claims.fit(h, template, roles) do
        {:ok, _} -> :ok
        {:unfit, why} -> Claims.unfit_refusal("#{template}: #{why}")
      end
    end
  end
end

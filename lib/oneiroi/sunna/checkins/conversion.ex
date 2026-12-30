defmodule Oneiroi.Sunna.Checkins.Conversion do
  @moduledoc """
  Each check-in made a schedule once (sunna/checkins#9): the household's
  project and the two starter templates defined where they are missing,
  as ordinary household ones, then one recorded platform event per scope
  naming every schedule it converted, each given its template, project,
  role and holds. Key, label, time, words, parts and the day's guard are
  not touched. Run from each scope's tick before it claims anything, so
  the release needs no step of its own; every part can be run again
  safely, so a restart in the middle finishes it. The starter templates
  are provisioned at every tick, before and after a scope's schedules
  are converted, so a template the platform defined in the old fixed
  shape is redefined as its starter even in a household converted before
  that shape was recognised.

  It also reads a snapshot claimed before the conversion as the schedule
  it was (`upgrade/1`), so a claim recovered after the release opens what
  it would have.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Gaia
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Queue
  alias Oneiroi.Sunna.Queue.Household
  alias Oneiroi.Sunna.Rules
  alias Oneiroi.Sunna.Schedules.Schedule

  @actor Actor.new(:job, "schedule")

  # Who defined the starters before the conversion, and the fields a
  # template's steps have gained since it stored them.
  @legacy_definer "job:checkins"
  @gained [:plugin, :settings]

  defp schedule(id), do: Commanded.aggregate_state(Oneiroi.Commanded, Schedule, "schedule-#{id}")
  defp queue(h), do: Commanded.aggregate_state(Oneiroi.Commanded, Household, "queue-#{h}")

  @doc "A resident's check-ins made schedules, once."
  def resident(h, id) do
    s = schedule(id)

    with :ok <- provision(h), do: convert_resident(s, id)
  end

  defp convert_resident(%{converted: true}, _id), do: :ok

  defp convert_resident(s, id) do
    schedules =
      for {key, c} <- s.checkins, is_nil(Map.get(c, :template)) do
        id |> Rules.checkin_resident_schedule(c.parts) |> Map.put(:key, key)
      end

    with {:ok, _} <-
           Commands.schedule_dispatch_sited(%Commands.ConvertCheckins{
             id: id,
             schedules: schedules,
             actor: @actor,
             at: Clock.now()
           }),
         do: :ok
  end

  @doc "A household's check-ins made schedules, once."
  def house(h) do
    schedules =
      for {key, c} <- Gaia.house_schedules(h), is_nil(Map.get(c, :template)) do
        Map.put(Rules.checkin_house_schedule(), :key, key)
      end

    with :ok <- provision(h),
         {:ok, _} <- Gaia.convert_house_checkins(h, schedules),
         do: :ok
  end

  @doc """
  The project and the starter templates a check-in's schedule names,
  defined in the household where they are missing; one that stands,
  whoever defined it and whatever its steps, is the household's and is
  left as it is (sunna/checkins#3, #9).
  """
  def provision(h) do
    q = queue(h)
    {slug, name} = Rules.checkin_project()

    with :ok <- project(q, h, slug, name), do: templates(q, h)
  end

  defp templates(q, h) do
    Enum.reduce_while(Rules.checkin_templates(), :ok, fn {tname, t}, :ok ->
      case template(q, h, tname, t) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp project(q, h, slug, name) do
    if q.projects[slug] do
      :ok
    else
      dispatch(%C.OpenProject{
        id: h,
        actor: @actor,
        at: Clock.now(),
        slug: slug,
        name: name,
        owner: owner(h)
      })
    end
  end

  # A template the platform defined before the conversion, in the fixed
  # shape the old code compared against (the starter's steps with no role
  # and no slot), is redefined as the starter; any other stands.
  defp template(q, h, name, t) do
    existing = q.templates[name]

    if existing && not platform_legacy?(h, name, existing, t.layers) do
      :ok
    else
      dispatch(%C.DefineTemplate{
        id: h,
        actor: @actor,
        at: Clock.now(),
        name: name,
        title: t.title,
        layers: t.layers,
        builders: []
      })
    end
  end

  # Platform-made: its last definition the old check-in job's, which alone
  # could define the two names before the conversion; a person's
  # definition or edit stands. Legacy: the starter's steps as the old code
  # stored them, compared on the fields each stored step carries but the
  # plugin and its settings, which normalization has gained since: a
  # template stored before them lacks them, and one stored after has them
  # resolved from its type.
  defp platform_legacy?(h, name, existing, layers),
    do: legacy_shape?(existing, legacy(layers)) and definer(h, name) == @legacy_definer

  defp definer(h, name) do
    case Queue.template(h, name) do
      %{defined_by: who} -> who
      nil -> nil
    end
  end

  defp legacy_shape?(existing, legacy) when is_list(existing) and is_list(legacy),
    do: same_length?(existing, legacy) and Enum.all?(Enum.zip(existing, legacy), &legacy_layer?/1)

  defp legacy_shape?(_existing, _legacy), do: false

  defp legacy_layer?({stored, old}) when is_list(stored),
    do: same_length?(stored, old) and Enum.all?(Enum.zip(stored, old), &legacy_step?/1)

  defp legacy_layer?(_layer), do: false

  defp legacy_step?({%{name: _, type: _} = stored, old}) do
    keys = Map.keys(stored) -- @gained
    Map.take(stored, keys) == Map.take(old, keys)
  end

  defp legacy_step?(_step), do: false

  defp same_length?(a, b), do: length(a) == length(b)

  defp legacy(layers) do
    stripped = Enum.map(layers, fn l -> Enum.map(l, &Map.drop(&1, [:role, :artifact])) end)

    case Rules.template_layers(stripped) do
      {:ok, normalized} -> normalized
      _ -> :none
    end
  end

  defp dispatch(c), do: with({:ok, _} <- Commands.queue_dispatch(c), do: :ok)

  defp owner(h),
    do: Enum.find_value(Gaia.household_members(h), &(&1.kind == "witness" && "witness:" <> &1.id))

  @doc """
  A snapshot claimed before the conversion read as the schedule it was
  (sunna/checkins#9): its template, project and role filled from what a
  check-in of its scope is made with, its layers from that template's
  starter. A snapshot that names a template is returned as it is.
  """
  def upgrade(%{"template" => t} = s) when is_binary(t), do: s

  def upgrade(%{"kind" => kind} = s) do
    sched =
      case kind do
        "house" -> Rules.checkin_house_schedule()
        _resident -> Rules.checkin_resident_schedule(s["scope"], s["parts"])
      end

    starter = Rules.checkin_templates()[sched.template]

    Map.merge(s, %{
      "template" => sched.template,
      "project" => sched.project,
      "roles" => sched.roles,
      "layers" => s["layers"] || starter.layers
    })
  end

  def upgrade(s), do: s
end

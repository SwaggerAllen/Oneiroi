defmodule Oneiroi.Sunna.Queue.Plugins do
  @moduledoc """
  A household's activity plugins (sunna/queue#43, #34, brain/queue#3):
  each manifest with whether its unit is enabled here or conditional on
  what it still needs, and the witness's enable and disable, read at the
  edge (each unit's preconditions through its plugin's own callback, the
  open tasks holding one of its activities, the schedules naming a
  template) and decided by the household's aggregate.
  """

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Commands
  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Queue.State
  alias Oneiroi.Sunna.Rules
  alias Oneiroi.Sunna.Schedules
  alias Oneiroi.Sunna.Store.Queue, as: S

  @doc """
  The household's activity plugins: each manifest's `key`, `version`,
  `plugin` (its enable unit), a `manifest` summary, `enabled` and
  `conditional`, the words of each requirement still unmet (`[]` when
  none is).
  """
  @spec list(String.t()) :: [map()]
  def list(household_id) do
    units = enabled_units(household_id)
    unmet = Map.new(Rules.plugins_units(), &{&1, unmet(household_id, &1)})

    for m <- Rules.plugins_all() do
      %{
        key: m.key,
        version: m.version,
        plugin: m.plugin,
        manifest: summary(m),
        enabled: m.plugin in units,
        builtin: Rules.plugins_builtin?(m.plugin),
        conditional: if(m.plugin in units, do: [], else: unmet[m.plugin])
      }
    end
  end

  @doc "The enable units enabled in a household: the built-ins, and each it enabled."
  @spec enabled_units(String.t()) :: [String.t()]
  def enabled_units(household_id),
    do: Rules.plugins_builtin_units() ++ Map.keys(State.get(household_id).plugins || %{})

  @doc """
  A unit's preconditions as its plugin reads them now (sunna/queue#34),
  `[%{key, words, met}]`: through the impl's `preconditions/1`; one a
  manifest declares that no impl answers for reads unmet.
  """
  @spec preconditions(String.t(), String.t()) :: [map()]
  def preconditions(household_id, unit) do
    unit
    |> Rules.plugins_of_unit()
    |> Enum.flat_map(&read_preconditions(household_id, &1))
    |> Enum.uniq_by(& &1.key)
  end

  defp read_preconditions(_household_id, %{preconditions: []}), do: []

  defp read_preconditions(household_id, %{impl: impl, preconditions: declared}) do
    answered =
      if is_atom(impl) and not is_nil(impl) and Code.ensure_loaded?(impl) and
           function_exported?(impl, :preconditions, 1),
         do: Map.new(impl.preconditions(household_id), &{&1.key, &1}),
         else: %{}

    for p <- declared do
      %{key: p.key, words: p.words, met: match?(%{met: true}, answered[p.key])}
    end
  end

  defp unmet(household_id, unit),
    do: for(p <- preconditions(household_id, unit), not p.met, do: p.words)

  @doc """
  Enables a unit (sunna/queue#34): a witness's act, recorded on the
  household's queue as `enabled activity plugin <key> v<n>` with what
  its enable asks; it changes nothing else.
  """
  @spec enable(String.t(), String.t(), map(), String.t() | nil, Actor.t()) ::
          :ok | {:error, Error.t()}
  def enable(household_id, key, asks, note, %Actor{} = actor) do
    with :ok <- member(household_id, actor),
         {:ok, version} <- version(key),
         :ok <- bound_member(household_id, key, asks) do
      dispatch(%C.EnablePlugin{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        key: key,
        asks: asks || %{},
        preconditions: preconditions(household_id, key),
        note: note || "enabled activity plugin #{key} v#{version}"
      })
    end
  end

  @doc """
  The residents the household's enabled units bind their tasks to
  (xenia#26): unit → `resident:<id>`, as each enable named her.
  """
  @spec bound(String.t()) :: %{String.t() => String.t()}
  def bound(household_id) do
    for {unit, %{} = entry} <- State.get(household_id).plugins || %{},
        who = Rules.plugins_bound_resident(unit, entry["asks"]),
        is_binary(who),
        into: %{},
        do: {unit, who}
  end

  # The resident an enable binds its tasks to is one of the household's
  # (xenia#26); a missing one is the aggregate's to refuse.
  defp bound_member(household_id, key, asks) do
    with name when is_binary(name) <- Rules.plugins_binding_ask(key),
         who when is_binary(who) <- Rules.plugins_bound_resident(key, asks),
         false <-
           Enum.any?(
             Reads.members(household_id),
             &(to_string(&1.kind) == "resident" and &1.assignee == who)
           ) do
      {:error,
       Error.new(:sunna_queue_plugin_asks, :sunna_queue_plugin_bound_member,
         named: "#{who} is not a resident of this household, so #{key} cannot be bound to her"
       )}
    else
      _fine -> :ok
    end
  end

  @doc """
  Disables a unit (sunna/queue#34), refused while an open task holds one
  of its activities or a schedule names a template holding one; never
  editing a schedule, a template or a task.
  """
  @spec disable(String.t(), String.t(), String.t() | nil, Actor.t()) :: :ok | {:error, Error.t()}
  def disable(household_id, key, note, %Actor{} = actor) do
    with :ok <- member(household_id, actor),
         {:ok, version} <- version(key) do
      dispatch(%C.DisablePlugin{
        actor: actor,
        at: Clock.now(),
        id: household_id,
        key: key,
        holding: holding(household_id, key),
        schedules: Schedules.templates_named(household_id),
        note: note || "disabled activity plugin #{key} v#{version}"
      })
    end
  end

  @doc "The open tasks holding an activity of a unit, by number."
  @spec holding(String.t(), String.t()) :: [pos_integer()]
  def holding(household_id, unit) do
    keys = for m <- Rules.plugins_of_unit(unit), do: m.key

    Scope.platform(fn ->
      Repo.all(
        from(a in S.Activity,
          join: t in S.Task,
          on: t.household_id == a.household_id and t.number == a.task,
          where:
            a.household_id == ^household_id and t.status == "open" and
              fragment("split_part(?, '@', 1)", a.plugin) in ^keys,
          distinct: true,
          select: a.task
        )
      )
    end)
  end

  # A built-in's refusal is the aggregate's, before any version.
  defp version(key) do
    case {Rules.plugins_builtin?(key), Rules.plugins_of_unit(key)} do
      {true, _ms} ->
        {:ok, 1}

      {false, []} ->
        {:error,
         Error.new(:sunna_queue_plugin_refused, :sunna_queue_plugin_none,
           named: "no activity plugin is #{key}"
         )}

      {false, ms} ->
        {:ok, ms |> Enum.map(& &1.version) |> Enum.max()}
    end
  end

  # The household's own member: its witness's act is checked by the
  # aggregate, his membership here.
  defp member(household_id, actor) do
    with {:ok, h} <- Ecto.UUID.cast(household_id),
         true <- Oneiroi.Gaia.household_member?(h, actor) do
      :ok
    else
      _no -> {:error, Error.new(:sunna_queue_not_a_member, :sunna_queue_plugin_not_member)}
    end
  end

  defp dispatch(command) do
    case Commands.queue_dispatch(command) do
      {:ok, _events} -> :ok
      {:error, _} = error -> error
    end
  end

  # What the app and her tools show of a manifest (sunna/queue#43).
  defp summary(m) do
    %{
      verbs: m.verbs,
      artifact: m.artifact,
      holders: m.holders,
      settings:
        for s <- m.settings do
          %{name: s.name, kind: s.kind, set_by: s.set_by, absent: Map.get(s, :absent)}
        end,
      guidance: m.guidance,
      close: m.close,
      external_action: m.external_action,
      returns: m.returns,
      suggested_reviews: m.suggested_reviews,
      preconditions: for(p <- m.preconditions, do: p.words),
      enable: for(e <- m.enable, do: e.words),
      state_files: for(f <- m.state_files, do: Map.get(f, :name)),
      opening: m.opening,
      run_folder: m.run_folder,
      run: m.run,
      nothing_to_do: m.nothing_to_do,
      settlement: m.settlement
    }
  end

  @doc """
  The household's activity plugins by enable unit (sunna/queue#34), as
  the app lists them: each unit's latest version, whether it is built in,
  its state (`enabled`, `conditional` while a requirement is unmet, else
  `available`), its requirements as its plugin reads them now, its
  activities, what its enable asks, and who enabled it.
  """
  @spec units(String.t()) :: [map()]
  def units(household_id) do
    enabled = enabled_units(household_id)
    entries = State.get(household_id).plugins || %{}

    for unit <- Rules.plugins_units() do
      ms = Rules.plugins_of_unit(unit)
      needs = preconditions(household_id, unit)
      on = unit in enabled
      entry = entries[unit]

      %{
        key: unit,
        version: ms |> Enum.map(& &1.version) |> Enum.max(fn -> 1 end),
        builtin: Rules.plugins_builtin?(unit),
        state:
          cond do
            on -> "enabled"
            Enum.any?(needs, &(not &1.met)) -> "conditional"
            true -> "available"
          end,
        needs: needs,
        activities:
          for m <- ms do
            ref = Rules.plugins_ref(m)

            %{
              key: ref,
              verbs: m.verbs,
              holders: Enum.map(m.holders, &to_string/1),
              gated: Rules.plugins_gated?(%{plugin: ref}),
              # What a template or a schedule may give it (sunna/queue#36).
              settings: Enum.map(m.settings, &declared/1)
            }
          end,
        asks:
          ms
          |> Enum.flat_map(& &1.enable)
          |> Enum.uniq_by(& &1.name)
          |> Enum.map(&%{key: to_string(&1.name), label: &1.words, kind: to_string(&1.kind)}),
        enabled:
          if(on and is_map(entry),
            do: %{by: entry["by"], at: entry["at"], note: entry["note"]}
          )
      }
    end
  end

  defp declared(s),
    do: %{
      key: to_string(s.name),
      kind: to_string(s.kind),
      bound: s[:bound],
      witness_only: s.set_by == [:witness]
    }

  @doc """
  What an activity's row shows of its plugin (sunna/queue#27, #29, #36),
  as `viewer` (an assignee) reads it: its plugin ref (by the type table
  for a row from before), the reviews its plugin suggests, as advice, and
  why its reopen is refused, by the reopen's own rule (sunna/queue#33),
  and its settings, each declared one and any other it was given, a value
  only where the viewer reads the step's settings (its holder and the
  witnesses), else only whether it is set.
  """
  @spec activity_view(map(), String.t() | nil) :: map()
  def activity_view(act, viewer) do
    m = Rules.plugins_resolve(act)
    raw = Map.new(Map.get(act, :settings) || %{}, fn {k, v} -> {to_string(k), v} end)
    readable = raw != %{} and Rules.settings_seen(raw, Map.get(act, :assignee), viewer) == raw
    declared = Map.new(manifest_list(m, :settings), &{to_string(&1.name), &1})
    names = Enum.map(manifest_list(m, :settings), &to_string(&1.name))

    %{
      plugin: Map.get(act, :plugin) || (m && Rules.plugins_ref(m)),
      suggested_reviews:
        for s <- manifest_list(m, :suggested_reviews) do
          %{words: "This plugin suggests a review after it: #{Rules.get(s, :name)}."}
        end,
      # Why the reopen refuses it, by its own rule (sunna/queue#33, #35),
      # so the task page offers no Reopen the route refuses.
      reopen_refused: Rules.gates_reopen_refused(act),
      settings:
        for name <- names ++ (Map.keys(raw) -- names) do
          setting_row(name, raw, readable, declared[name])
        end
    }
  end

  defp manifest_list(nil, _field), do: []
  defp manifest_list(m, field), do: Map.get(m, field) || []

  defp setting_row(name, raw, readable, declared) do
    set = Map.has_key?(raw, name)

    %{
      key: name,
      set: set,
      readable: readable,
      value: if(readable and set, do: setting_words(raw[name])),
      witness_only: match?(%{set_by: [:witness]}, declared)
    }
  end

  defp setting_words(v) when is_binary(v), do: v
  defp setting_words(v) when is_number(v) or is_boolean(v) or is_atom(v), do: to_string(v)
  defp setting_words(v), do: Jason.encode!(v)
end

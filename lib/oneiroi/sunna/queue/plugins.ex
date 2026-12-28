defmodule Oneiroi.Sunna.Queue.Plugins do
  @moduledoc """
  A household's activity plugins (sunna/queue#26, #34, brain/queue#3):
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
         {:ok, version} <- version(key) do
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
         Error.new(:sunna_queue_plugin_refused, :sunna_queue_plugin_unknown,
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

  # What the app and her tools show of a manifest (sunna/queue#26).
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
end

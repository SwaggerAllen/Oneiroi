defmodule Oneiroi.Brain.Tools.Selections do
  @moduledoc "Opening kinds, fallback sets and named selections (brain#193)."

  alias Oneiroi.Brain.Tools.SurfaceKind

  @core ~w(journal bookmark state memory library transcript)
  @kinds %{
    chat: [],
    checkin: [],
    letters: ~w(letter research digest correspondence),
    household: ~w(household letter),
    rounds: ~w(household letter),
    free_time: ~w(book writing seed letter household),
    work_run: ~w(queue document source household),
    housekeeping: ~w(seed habit scene bookmark),
    triage: [],
    succession: [],
    oracle: [],
    runner: :all,
    unclassified: []
  }

  @shipped %{"substack" => ~w(presence digest correspondence)}

  def defaults, do: %{core: @core, kinds: @kinds, selections: @shipped}

  def known_kind?(name) when is_binary(name),
    do: Enum.any?(Map.keys(@kinds), &(Atom.to_string(&1) == name))

  def known_kind?(_), do: false

  def core, do: @core
  def kinds, do: @kinds
  def shipped, do: @shipped

  def expanded(:unclassified, turn), do: turn |> Map.get(:surface_state) |> core_selection()

  def expanded(kind, turn) do
    state = Map.get(turn, :surface_state) || %{}
    core = core_selection(state)
    custom = Map.get(state, "selections", %{})
    named = SurfaceKind.additions_of(turn)
    overrides = Map.get(state, "overrides", %{})

    case Map.get(overrides, Atom.to_string(kind), Map.fetch!(@kinds, kind)) do
      :all -> :all
      defaults -> Enum.uniq(core ++ defaults ++ additions(named, custom) ++ wake_families(turn))
    end
  end

  defp wake_families(turn) do
    refs = Map.get(turn, :wake_refs) || %{}

    for {key, family} <- [thread: "household", letter: "letter", task: "queue", act: "queue"],
        refs[key],
        key != :thread or refs[:space] in [nil, "house"],
        do: family
  end

  defp core_selection(%{"core" => core}) when is_list(core), do: core
  defp core_selection(_state), do: @core

  defp additions(names, custom) do
    Enum.flat_map(names, fn name ->
      get_in(custom, [name, "families"]) || Map.get(@shipped, name, [name])
    end)
  end
end

defmodule Oneiroi.Brain.Tools.Selections do
  @moduledoc "Opening kinds, fallback sets and named selections (brain#193)."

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

  alias Oneiroi.Brain.Surface

  def defaults, do: %{core: @core, kinds: @kinds, selections: @shipped}

  def known_kind?(name) when is_binary(name),
    do: Enum.any?(Map.keys(@kinds), &(Atom.to_string(&1) == name))

  def known_kind?(_), do: false

  def core, do: @core
  def kinds, do: @kinds
  def shipped, do: @shipped

  def kind(name) when is_atom(name) and is_map_key(@kinds, name), do: name

  def kind(name) when is_binary(name),
    do: Enum.find(Map.keys(@kinds), :unclassified, &(Atom.to_string(&1) == name))

  def kind(_other), do: :unclassified

  def expanded(kind, turn) do
    state =
      Map.get_lazy(turn, :surface_state, fn ->
        if id = Map.get(turn, :resident_id), do: Surface.settings(id), else: %{}
      end)

    core = state["core"] || @core
    custom = Map.get(state, "selections", %{})
    named = Map.get(turn, :surface_additions, [])
    overrides = Map.get(state, "overrides", %{})

    case Map.get(overrides, Atom.to_string(kind), Map.fetch!(@kinds, kind)) do
      :all -> :all
      defaults -> Enum.uniq(core ++ defaults ++ additions(named, custom))
    end
  end

  defp additions(names, custom) do
    Enum.flat_map(names, fn name ->
      get_in(custom, [name, "families"]) || Map.get(@shipped, name, [name])
    end)
  end
end

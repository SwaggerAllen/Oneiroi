defmodule Oneiroi.Kumbukumbu.MemoryStore.SceneFact do
  @moduledoc """
  One scene's derived facts (kumbukumbu#240): its range's labels, the
  range resolved in its session, and whether its summary restates the
  range; no words. `digest` names the range and summary it was derived
  from, so a reader holding the scene can tell a row derived from
  another version of it.
  """
  use Ecto.Schema

  @primary_key false
  schema "kumbukumbu_scene_facts" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:owner, :string, primary_key: true)
    field(:from_turn, :string)
    field(:to_turn, :string)
    field(:session_key, :string)
    field(:first_seq, :integer)
    field(:last_seq, :integer)
    field(:labels, {:array, :map}, default: [])
    field(:restated, :boolean, default: false)
    field(:digest, :string)
    field(:model_version, :integer)
  end

  @type t :: %__MODULE__{}
end

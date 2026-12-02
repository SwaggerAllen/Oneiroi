# The scenes aggregate's rows (`scenes-<resident_id>`, seshat#52).

defmodule Oneiroi.Seshat.Store.Scene do
  @moduledoc "One row of a day's scenes (seshat#52): a scene, or a correction of one's summary (`kind`, `corrects`)."
  use Ecto.Schema
  @primary_key false
  schema "seshat_scene" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:day, :string, primary_key: true)
    field(:number, :integer, primary_key: true)
    field(:kind, :string)
    field(:corrects, :integer)
    field(:title, :string)
    field(:from_turn, :string)
    field(:to_turn, :string)
    field(:from_time, :utc_datetime_usec)
    field(:to_time, :utc_datetime_usec)
    field(:summary, :string)
    field(:mood, :string)
    field(:mood_was, :string)
    field(:mood_corrected_at, :utc_datetime_usec)
    field(:rounds_ran_out, :boolean, default: false)
    field(:register, :string)
    field(:people, {:array, :string}, default: [])
    field(:at, :utc_datetime_usec)
    field(:actor_kind, :string)
    field(:corrected_at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Seshat.Store.SceneDay do
  @moduledoc "A day that has scenes (seshat#52), and whether the pass closed it."
  use Ecto.Schema
  @primary_key false
  schema "seshat_scene_day" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:day, :string, primary_key: true)
    field(:complete, :boolean, default: false)
    field(:closed_at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

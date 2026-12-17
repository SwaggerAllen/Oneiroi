defmodule Oneiroi.Brain.SurfaceRows.State do
  @moduledoc false
  use Ecto.Schema

  @primary_key {:resident_id, :binary_id, autogenerate: false}
  schema "brain_surface" do
    field(:state, :map)
  end
end

defmodule Oneiroi.Brain.SurfaceRows.Change do
  @moduledoc false
  use Ecto.Schema

  @primary_key false
  schema "brain_surface_event" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:number, :integer, primary_key: true)
    field(:data, :map)
  end
end

defmodule Oneiroi.Brain.SurfaceRows.Week do
  @moduledoc false
  use Ecto.Schema

  @primary_key false
  schema "brain_surface_week" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:week, :date, primary_key: true)
    field(:kind, :string, primary_key: true)
    field(:data, :map)
  end
end

defmodule Oneiroi.Brain.SurfaceRows.Marker do
  @moduledoc false
  use Ecto.Schema

  @primary_key false
  schema "brain_surface_counted" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:marker, :string, primary_key: true)
    field(:week, :date)
  end
end

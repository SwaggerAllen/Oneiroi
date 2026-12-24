defmodule Oneiroi.Derived.Head do
  @moduledoc """
  One derived model's head for one resident (apsu#79): its version,
  moved by every fold and seed batch and compared by every reader; each
  host's last event folded, so a redelivery is passed over; the seed's
  cursor while a seed runs; and the dirty mark that makes every key
  read as stale until a reseed clears it.
  """
  use Ecto.Schema

  @primary_key false
  schema "apsu_derived_head" do
    field(:model, :string, primary_key: true)
    field(:resident_id, :binary_id, primary_key: true)
    field(:module, :string)
    field(:model_version, :integer)
    field(:version, :integer, default: 0)
    field(:positions, :map, default: %{})
    field(:seed_cursor, :string)
    field(:seed_started_at, :utc_datetime_usec)
    field(:seeded_at, :utc_datetime_usec)
    field(:dirty_at, :utc_datetime_usec)
    field(:updated_at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

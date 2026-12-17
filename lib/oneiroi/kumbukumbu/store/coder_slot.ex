defmodule Oneiroi.Kumbukumbu.Store.CoderSlot do
  @moduledoc "A primary coder slot decision, with its sweep completion."
  use Ecto.Schema

  @primary_key false
  schema "kumbukumbu_coder_slot" do
    field(:cause_id, :integer, primary_key: true)
    field(:resident_id, :binary_id)
    field(:runtime, :string)
    field(:session_key, :string)
    field(:superseded_keys, {:array, :string})
    field(:taken_at, :utc_datetime_usec)
    field(:completed_at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

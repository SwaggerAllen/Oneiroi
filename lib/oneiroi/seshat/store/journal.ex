# The journal aggregate's rows (`journal-<resident_id>`).

defmodule Oneiroi.Seshat.Store.JournalEntry do
  @moduledoc "One journal row: a day, its number within the day, a kind and the text (F29)."
  use Ecto.Schema
  @primary_key false
  schema "seshat_journal_entry" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:day, :string, primary_key: true)
    field(:number, :integer, primary_key: true)
    field(:kind, :string)
    field(:text, :string)
    field(:at, :utc_datetime_usec)
    field(:actor_kind, :string)
    field(:register, :string)
    field(:summary, :string)
    field(:done_at, :utc_datetime_usec)
    # The writing turn and its labels (kumbukumbu#84); nil before.
    field(:session_key, :string)
    field(:turn_ref, :string)
    field(:labels, {:array, :map})
  end

  @type t :: %__MODULE__{}
end

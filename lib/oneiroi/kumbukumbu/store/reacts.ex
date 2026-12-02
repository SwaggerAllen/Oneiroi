# The reacts ledger's rows (kumbukumbu#56).

defmodule Oneiroi.Kumbukumbu.Store.React do
  @moduledoc "The witness's react on a message or letter of hers (kumbukumbu#56), and when it was told."
  use Ecto.Schema
  @primary_key false
  schema "kumbukumbu_react" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:number, :integer, primary_key: true)
    field(:target_kind, :string)
    field(:session_key, :string)
    field(:turn_ref, :string)
    field(:letter, :integer)
    # A document reacted on (kumbukumbu#61): its path and the hash of
    # the words it held then.
    field(:path, :string)
    field(:document_hash, :string)
    field(:emoji, :string)
    field(:by, :string)
    field(:reacted_at, :utc_datetime_usec)
    field(:told_at, :utc_datetime_usec)
    field(:told_in, :string)
  end

  @type t :: %__MODULE__{}
end

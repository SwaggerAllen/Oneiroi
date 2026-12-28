# The reacts ledger's rows (kumbukumbu#56), and the traversal runs (kumbukumbu#155).

defmodule Oneiroi.Kumbukumbu.MemoryStore.React do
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

defmodule Oneiroi.Kumbukumbu.MemoryStore.TraversalRun do
  @moduledoc "A traversal's run (kumbukumbu#151, #155): its turn (nil without one), its expression, a refusal's reason, and its record."
  use Ecto.Schema
  @primary_key false
  schema "kumbukumbu_traversal_run" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:number, :integer, primary_key: true)
    field(:session_key, :string)
    field(:turn_ref, :string)
    field(:origin, :string)
    field(:expression, :string)
    field(:refused, :string)
    field(:continues, :integer)
    field(:record, :map)
    field(:by, :string)
    field(:at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Kumbukumbu.MemoryStore.SplatDefault do
  @moduledoc "Her own default expression for the splat (brain/bookmarks#2): its branches, who set it and when."
  use Ecto.Schema
  @primary_key false
  schema "kumbukumbu_splat_default" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:branches, {:array, :string})
    field(:by, :string)
    field(:at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

# Her noun book's history as rows (seshat/library#2), folded from its
# `NounHistoryWritten` events by `Library.Projectors.NounHistory`:
# `nouns/history.json` in her repository, the record, a row an entry at
# its position. Resident-scoped.

defmodule Oneiroi.Seshat.Store.NounEvent do
  @moduledoc """
  One entry of her noun history at its `position` (seshat/library#2): the
  entry whole in `row`, and the fields a read follows its dependencies
  by, so the entries some evidence names are read with what they depend
  on and nothing else.
  """
  use Ecto.Schema
  @primary_key false
  schema "seshat_noun_event" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:position, :integer, primary_key: true)
    field(:event_id, :string)
    field(:op, :string)
    field(:noun, :string)
    field(:other, :string)
    field(:part, :string)
    field(:source, :string)
    field(:requires, {:array, :string}, default: [])
    field(:links, {:array, :string}, default: [])
    field(:supersedes, :string)
    field(:disagrees, :string)
    field(:portrait, :string)
    field(:labels, {:array, :map}, default: [])
    field(:cites, {:array, :string}, default: [])
    field(:row, :map, default: %{})
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Seshat.Store.NounHead do
  @moduledoc "Her noun history as the rows hold it (seshat/library#2): how many entries, and the blob of `nouns/history.json` they are."
  use Ecto.Schema
  @primary_key false
  schema "seshat_noun_head" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:blob_sha, :string)
    field(:total, :integer, default: 0)
    field(:cites_folded, :boolean, default: false)
  end

  @type t :: %__MODULE__{}
end

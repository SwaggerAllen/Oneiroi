# Her publications as rows (seshat/library#20, #21), folded from the
# library stream's `DocumentPublished` and `DocumentUnpublished` by
# `Library.Projectors.Publications`. Resident-scoped.

defmodule Oneiroi.Seshat.Store.Publication do
  @moduledoc "One commit of a path published to her household (seshat/library#20): when, by whom (`kind:id`), and why."
  use Ecto.Schema
  @primary_key false
  schema "seshat_publication" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:path, :string, primary_key: true)
    field(:sha, :string, primary_key: true)
    field(:at, :utc_datetime_usec)
    field(:actor, :string)
    field(:note, :string)
    # The event's place in the log: the order of two acts at one instant.
    field(:seq, :integer, default: 0)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Seshat.Store.Unpublication do
  @moduledoc "A path's latest unpublish (seshat/library#21): every commit of it published before `at` is no longer her housemates' to read."
  use Ecto.Schema
  @primary_key false
  schema "seshat_unpublication" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:path, :string, primary_key: true)
    field(:sha, :string)
    field(:at, :utc_datetime_usec)
    field(:actor, :string)
    field(:note, :string)
    # The event's place in the log: the order of two acts at one instant.
    field(:seq, :integer, default: 0)
  end

  @type t :: %__MODULE__{}
end

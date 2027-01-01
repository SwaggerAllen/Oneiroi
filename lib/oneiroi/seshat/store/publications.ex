# Her publications as rows (seshat/library#20, #21), folded from the
# library stream's `DocumentPublished` and `DocumentUnpublished` by
# `Library.Projectors.Publications`. Resident-scoped. Each row carries
# the document's lineage (seshat#144), and `key`, written by the
# database, is that lineage or, where none is known, `path:<path>`: what
# a document's publications and its unpublish are matched by, so a move
# carries them.

defmodule Oneiroi.Seshat.Store.Publication do
  @moduledoc "One commit of a document published to her household (seshat/library#20), at the path the commit holds it: when, by whom (`kind:id`), and why."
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
    field(:lineage, :binary_id)
    # Written by the database: the lineage, or `path:<path>`.
    field(:key, :string, read_after_writes: true)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Seshat.Store.Unpublication do
  @moduledoc "A document's latest unpublish (seshat/library#21), by lineage: every commit of it published before `at`, at any path, is no longer her housemates' to read; `path` where it stood."
  use Ecto.Schema
  @primary_key false
  schema "seshat_unpublication" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:path, :string)
    field(:sha, :string)
    field(:at, :utc_datetime_usec)
    field(:actor, :string)
    field(:note, :string)
    # The event's place in the log: the order of two acts at one instant.
    field(:seq, :integer, default: 0)
    field(:lineage, :binary_id)
    # Written by the database: the lineage, or `path:<path>`.
    field(:key, :string, read_after_writes: true)
  end

  @type t :: %__MODULE__{}
end

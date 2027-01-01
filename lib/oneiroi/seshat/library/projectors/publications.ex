defmodule Oneiroi.Seshat.Library.Projectors.Publications do
  @moduledoc """
  Folds her publications (seshat/library#20, #21) into
  `Store.Publication` and `Store.Unpublication`, as
  `Oneiroi.Seshat.Library.Publications` says a row is made; what every
  read of what she has published reads.
  """
  # New to the log (conventions §16, apsu#39): eventual, from :current.
  # What was published before it is seeded by its tables' migration from
  # the library streams' own events, never by replaying the log; a
  # publish and an unpublish wait on it by name (apsu#41).
  use Oneiroi.Projection,
    name: "seshat_publications",
    consistency: :eventual,
    start_from: :current,
    notices: false

  alias Ecto.Multi
  alias Oneiroi.Seshat.Events
  alias Oneiroi.Seshat.Library.Publications
  alias Oneiroi.Seshat.Store.Publication
  alias Oneiroi.Seshat.Store.Unpublication

  fold(%Events.DocumentPublished{} = e, metadata, fn multi ->
    Multi.insert_all(
      multi,
      :publication,
      Publication,
      [Publications.publication_row(e, Map.get(metadata, :event_number, 0))],
      Publications.publication_conflict()
    )
  end)

  fold(%Events.DocumentUnpublished{} = e, metadata, fn multi ->
    Multi.insert_all(
      multi,
      :unpublication,
      Unpublication,
      [Publications.unpublication_row(e, Map.get(metadata, :event_number, 0))],
      Publications.unpublication_conflict()
    )
  end)
end

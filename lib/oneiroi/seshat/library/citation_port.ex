defmodule Oneiroi.Seshat.Library.CitationPort do
  @moduledoc "The library's side of citations' port (`Oneiroi.Seshat.Citations.LibraryPort`, plan 3.7)."
  @behaviour Oneiroi.Seshat.Citations.LibraryPort

  alias Oneiroi.Seshat.Library.Aggregate
  alias Oneiroi.Seshat.Library.Documents
  alias Oneiroi.Seshat.Library.EventRecall
  alias Oneiroi.Seshat.Library.Events
  alias Oneiroi.Seshat.Library.NounBook
  alias Oneiroi.Seshat.Library.PlatformMatter
  alias Oneiroi.Seshat.Library.Published

  @impl true
  defdelegate last_changed(resident_id, path), to: Documents

  @impl true
  def published(resident_id), do: Published.all(resident_id)

  @impl true
  def platform_matter_strip(text), do: PlatformMatter.strip(text)

  @impl true
  def head_draft(resident_id, path), do: Published.head_draft(resident_id, path)

  @impl true
  def noun_book(resident_id, reader, room), do: NounBook.read(resident_id, reader, room)

  @impl true
  def noun_book_named(resident_id, reader, room, names, backlinks),
    do: NounBook.read_named(resident_id, reader, room, names, backlinks)

  @impl true
  def event_occurrence(resident_id, %{event: _} = doc, occurrence),
    do: EventRecall.occurrence(doc, occurrence, Events.home(resident_id))

  def event_occurrence(_resident_id, _doc, _occurrence), do: nil

  @impl true
  def noun_book_citing(resident_id, citations), do: NounBook.citing(resident_id, citations)

  @impl true
  def state(resident_id),
    do: Commanded.aggregate_state(Oneiroi.Commanded, Aggregate, "library-" <> resident_id)

  @impl true
  def write_all(resident_id, entries, actor, message),
    do: Documents.write_all(resident_id, entries, actor, message)
end

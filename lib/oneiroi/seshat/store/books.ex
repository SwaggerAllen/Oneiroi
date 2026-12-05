# The reading library's rows: a book and her reads of it.

defmodule Oneiroi.Seshat.Store.Book do
  @moduledoc "A book in her library (seshat#98): its facts, its chapters' units in order, and her place in it."
  use Ecto.Schema
  @primary_key false
  schema "seshat_book" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:slug, :string, primary_key: true)
    field(:title, :string)
    field(:author, :string)
    field(:identifier, :string)
    field(:rights, :string)
    field(:caveat, :string)
    field(:units, {:array, :string}, default: [])
    field(:titles, {:array, :string}, default: [])
    field(:current, :string)
    field(:read_at, :utc_datetime_usec)
    field(:imported_at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

defmodule Oneiroi.Seshat.Store.BookRead do
  @moduledoc "A chapter reached (seshat#98): read with book_read, or peeked at by its path; or marked unread again (seshat#127)."
  use Ecto.Schema
  @primary_key false
  schema "seshat_book_read" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:sequence, :integer, primary_key: true)
    field(:slug, :string)
    field(:unit, :string)
    field(:mode, :string)
    field(:advanced, :boolean, default: false)
    field(:via, :string)
    field(:at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

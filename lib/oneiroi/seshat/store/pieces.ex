# A piece's reviews (the pieces ledger).

defmodule Oneiroi.Seshat.Store.PieceReview do
  @moduledoc "A writing piece's review (seshat#42, seshat/library#12): approved, declined, drafted or not_drafted, the note, the version, the Substack draft."
  use Ecto.Schema
  @primary_key false
  schema "seshat_piece_review" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:path, :string, primary_key: true)
    field(:state, :string)
    field(:note, :string)
    field(:hash, :string)
    field(:decided_at, :utc_datetime_usec)
    field(:draft_url, :string)
    field(:drafted_at, :utc_datetime_usec)
    field(:failed_reason, :string)
    field(:failed_at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

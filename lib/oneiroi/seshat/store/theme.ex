# The theme ledger's rows (`theme-<resident_id>`, seshat#56).

defmodule Oneiroi.Seshat.Store.ThemeProposal do
  @moduledoc "Her proposal of the three theme seeds (seshat#56), and the witness's answer."
  use Ecto.Schema
  @primary_key false
  schema "seshat_theme_proposal" do
    field(:resident_id, :binary_id, primary_key: true)
    field(:number, :integer, primary_key: true)
    field(:ground, :string)
    field(:resident, :string)
    field(:witness, :string)
    field(:note, :string)
    field(:proposed_at, :utc_datetime_usec)
    field(:agree, :boolean)
    field(:answered_by, :string)
    field(:answer_note, :string)
    field(:answered_at, :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end

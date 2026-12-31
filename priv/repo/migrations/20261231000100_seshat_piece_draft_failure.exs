defmodule Oneiroi.Repo.Migrations.SeshatPieceDraftFailure do
  use Ecto.Migration

  def change do
    alter table(:seshat_piece_review) do
      add(:failed_reason, :text)
      add(:failed_at, :utc_datetime_usec)
    end
  end
end

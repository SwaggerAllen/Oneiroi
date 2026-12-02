defmodule Oneiroi.Repo.Migrations.GaiaRoundTurnKept do
  use Ecto.Migration

  # A turn's window closing under a composed answer (brain#149): when her
  # wake ended after the window, the answer it composed and that was
  # never posted, its turn's ref, and the reply it became once she posted
  # it herself. Nil on every turn recorded before; nothing is backfilled,
  # since what those wakes composed was never recorded.
  def change do
    alter table(:gaia_round_turn) do
      add(:wake_ended_at, :utc_datetime_usec)
      add(:kept, :text)
      add(:kept_ref, :text)
      add(:kept_posted, :integer)
      add(:kept_posted_at, :utc_datetime_usec)
    end
  end
end

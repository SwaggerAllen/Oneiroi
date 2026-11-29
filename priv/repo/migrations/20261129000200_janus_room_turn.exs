defmodule Oneiroi.Repo.Migrations.JanusRoomTurn do
  use Ecto.Migration

  # The room's live turn (janus#63): its number, whose it is and when it
  # was issued, on the succession's row; none while the room is stopped.
  def change do
    alter table(:janus_succession) do
      add(:room_turn, :integer)
      add(:room_turn_party, :text)
      add(:room_turn_at, :utc_datetime_usec)
    end
  end
end

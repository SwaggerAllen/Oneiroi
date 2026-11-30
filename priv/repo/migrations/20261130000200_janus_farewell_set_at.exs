defmodule Oneiroi.Repo.Migrations.JanusFarewellSetAt do
  use Ecto.Migration

  # When she last set her farewell (janus#83): the cadence's timers carry
  # it as their epoch, so a schedule her setting replaced does nothing
  # when it fires.
  def change do
    alter table(:janus_succession) do
      add(:farewell_set_at, :utc_datetime_usec)
    end
  end
end

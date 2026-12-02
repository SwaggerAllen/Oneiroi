defmodule Oneiroi.Repo.Migrations.JanusSuccessionAudience do
  use Ecto.Migration

  # The audience a succession counts as for policy checks (janus#108;
  # the witness, 2026-12-01): set by him before C0 opens, with his note.
  # Nil, as every succession recorded before this is, counts as her
  # house; nothing is backfilled.
  def change do
    alter table(:janus_succession) do
      add(:audience, :text)
      add(:audience_note, :text)
      add(:audience_set_at, :utc_datetime_usec)
    end
  end
end

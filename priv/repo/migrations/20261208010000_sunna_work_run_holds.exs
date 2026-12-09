defmodule Oneiroi.Repo.Migrations.SunnaWorkRunHolds do
  use Ecto.Migration

  # Each live run's one hold says which holds apply now (sunna#186):
  # `quiet`, `care` or both, none while no hold is open; #177 moves only a
  # step whose open hold has quiet among them. Seeded from the rows as
  # they stand (conventions §16), never by replaying the log: before this,
  # a run's hold was opened by quiet hours alone, so every open one is a
  # quiet hold.
  def up do
    alter table(:sunna_work_runs) do
      add(:holds, {:array, :string}, null: false, default: [])
    end

    execute("SET LOCAL oneiroi.scope = 'platform'")

    execute("""
    UPDATE sunna_work_runs SET holds = ARRAY['quiet'] WHERE held_since IS NOT NULL
    """)
  end

  def down do
    alter table(:sunna_work_runs) do
      remove(:holds)
    end
  end
end

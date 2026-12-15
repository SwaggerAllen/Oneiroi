defmodule Oneiroi.Repo.Migrations.NullWakesTruss do
  use Ecto.Migration

  # The wake with no session key (truss#10): at most one stands a
  # resident, held by the database rather than by a read before the
  # insert, so a handoff's consideration and a hello's or a Try again's
  # racing it cannot both send; and a parked one keeps the pending steps
  # it parked, so the park lasts exactly while one of them is still
  # pending, whatever the clocks say.
  def up do
    alter table(:truss_wake) do
      add(:parked_steps, {:array, :text}, null: false, default: [])
    end

    create(
      unique_index(:truss_wake, [:resident_id],
        name: :truss_wake_one_null_standing,
        where: "session_key IS NULL AND outcome IS NULL"
      )
    )
  end

  def down do
    drop(index(:truss_wake, [:resident_id], name: :truss_wake_one_null_standing))

    alter table(:truss_wake) do
      remove(:parked_steps)
    end
  end
end

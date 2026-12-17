defmodule Oneiroi.Repo.Migrations.SunnaBindingMoveCause do
  use Ecto.Migration

  def change do
    alter table(:sunna_queue_history) do
      add(:cause_id, :string)
    end

    create(index(:sunna_queue_history, [:cause_id], where: "cause_id IS NOT NULL"))
  end
end

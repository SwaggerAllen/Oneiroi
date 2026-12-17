defmodule Oneiroi.Repo.Migrations.QueueDeliveryRefactor do
  use Ecto.Migration

  def change do
    alter table(:truss_wake) do
      add(:attempts, {:array, :string}, default: [], null: false)
      add(:reported_key, :string)
    end

    create(index(:truss_wake, [:attempts], using: :gin))

    alter table(:sunna_queue_state) do
      add(:backlog_revision, :text, default: "", null: false)
    end
  end
end

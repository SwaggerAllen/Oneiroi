defmodule Oneiroi.Repo.Migrations.QueueBindingAttempt do
  use Ecto.Migration

  def change do
    alter table(:sunna_queue_activity) do
      add(:binding_attempt_id, :string)
    end
  end
end

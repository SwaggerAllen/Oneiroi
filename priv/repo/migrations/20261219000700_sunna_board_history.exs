defmodule Oneiroi.Repo.Migrations.SunnaBoardHistory do
  use Ecto.Migration

  def up do
    alter table(:sunna_queue_state) do
      add(:input_revisions, :map, null: false, default: %{})
    end

    alter table(:sunna_queue_history) do
      modify(:task, :integer, null: true)
      add(:batch, :integer)
      add(:details, :map)
    end

    # Discover only pre-deploy rows. The worker records its decisions on the stream.
    alter table(:sunna_queue_batch) do
      add(:legacy_order, :boolean, null: false, default: true)
    end

    alter table(:sunna_queue_batch) do
      modify(:legacy_order, :boolean, default: false)
    end
  end
end

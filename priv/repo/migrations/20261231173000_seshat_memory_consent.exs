defmodule Oneiroi.Repo.Migrations.SeshatMemoryConsent do
  use Ecto.Migration

  def change do
    alter table(:seshat_memory_filing) do
      add(:consents, {:array, :map}, null: false, default: [])
    end
  end
end

defmodule Oneiroi.Repo.Migrations.SeshatMemoryEffect do
  use Ecto.Migration

  def change do
    alter table(:seshat_memory_filing) do
      add(:effect, :map)
      add(:face_vector, {:array, :float})
      add(:face_model, :text)
    end
  end
end

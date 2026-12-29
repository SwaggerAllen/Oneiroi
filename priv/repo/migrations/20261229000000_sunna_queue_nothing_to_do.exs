defmodule Oneiroi.Repo.Migrations.SunnaQueueNothingToDo do
  use Ecto.Migration

  # A step the platform skipped for having nothing to do (sunna/queue#35)
  # keeps its plugin's words on its row, so the review read holds a
  # return that would put it back (sunna/queue#3, #32).
  def change do
    alter table(:sunna_queue_activity) do
      add(:nothing_to_do, :text)
    end
  end
end

defmodule Oneiroi.Repo.Migrations.KumbukumbuWorkSession do
  use Ecto.Migration

  # A work run's conversation is titled for its task (kumbukumbu#136):
  # its task, activity and queue space, and a succession workspace's
  # name for the title. Nil on every session opened before, whose work
  # sessions keep the title `Work`.
  def change do
    alter table(:kumbukumbu_session) do
      add(:task, :integer)
      add(:act, :text)
      add(:space, :text)
      add(:space_name, :text)
    end
  end
end

defmodule Oneiroi.Repo.Migrations.SunnaQueueBinding do
  use Ecto.Migration

  # A step's binding to her primary coder's conversation (sunna#219), on
  # its activity's row: the state (`live`, `ended`, `pending`), the session
  # key, the runtime, the conversation's title and since when; and a
  # limit block's source turn (sunna#219), the task page's to name.
  def change do
    alter table(:sunna_queue_activity) do
      add(:binding_state, :text)
      add(:binding_session_key, :text)
      add(:binding_runtime, :text)
      add(:binding_title, :text)
      add(:binding_since, :utc_datetime_usec)
      add(:binding_letters, {:array, :integer}, null: false, default: [])
      add(:block_source, :map)
    end

    create(
      index(:sunna_queue_activity, [:binding_session_key],
        where: "binding_session_key IS NOT NULL"
      )
    )
  end
end

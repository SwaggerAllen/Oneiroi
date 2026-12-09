defmodule Oneiroi.Repo.Migrations.KumbukumbuThreadReply do
  use Ecto.Migration
  import Oneiroi.Migration

  # A turn of hers whose answer is also a reply in a thread (kumbukumbu#146):
  # unread in its thread alone, never in the witness's count of her chat.
  # Both scopes, as its messages are: the witness reads it with them.
  def up do
    projection :kumbukumbu_thread_reply, scope: :both do
      add(:session_key, :string, null: false)
      add(:turn_ref, :string, null: false)
      add(:thread, :text, null: false)
      add(:reply, :integer)
      add(:at, :utc_datetime_usec, null: false)
    end

    create(unique_index(:kumbukumbu_thread_reply, [:resident_id, :session_key, :turn_ref]))
  end

  def down do
    drop(table(:kumbukumbu_thread_reply))
  end
end

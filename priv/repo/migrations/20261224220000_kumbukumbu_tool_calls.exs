defmodule Oneiroi.Repo.Migrations.KumbukumbuToolCalls do
  use Ecto.Migration
  import Oneiroi.Migration

  # A turn's call records (kumbukumbu#257): one row a call, the texts named
  # by digest in the turn context's store (#174). New and empty tables.
  def change do
    projection :kumbukumbu_tool_call, scope: :resident do
      add(:session_key, :text, null: false)
      add(:turn_ref, :text, null: false)
      add(:number, :integer, null: false)
      add(:runtime, :text)
      add(:model, :text)
      add(:outcome, :text)
      add(:record, :map, null: false)
      add(:at, :utc_datetime_usec, null: false)
    end

    create(unique_index(:kumbukumbu_tool_call, [:resident_id, :turn_ref, :number]))

    # A turn whose call records could not be kept (kumbukumbu#257): the
    # view says they are missing.
    projection :kumbukumbu_tool_call_missing, scope: :resident do
      add(:session_key, :text)
      add(:turn_ref, :text, null: false)
      add(:at, :utc_datetime_usec, null: false)
    end

    create(unique_index(:kumbukumbu_tool_call_missing, [:resident_id, :turn_ref]))
  end
end

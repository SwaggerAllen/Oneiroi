defmodule Oneiroi.Repo.Migrations.EthosSeedOriginAndIntention do
  use Ecto.Migration
  import Oneiroi.Migration

  # A seed's origin turn (ethos#25), a reference and never a citation:
  # empty on every seed planted before it, which reads as having none.
  # Change intentions (ethos#26): a record of their own, aimed at a seed,
  # a habit, a soul line or a position, open until she closes one as
  # acted (naming the change) or dropped (with a note).
  def change do
    alter table(:ethos_seed) do
      add(:origin_session, :text)
      add(:origin_turn, :text)
    end

    projection :ethos_intention, scope: :resident do
      add(:number, :bigint, null: false)
      add(:text, :text, null: false)
      add(:target_kind, :string, null: false)
      add(:target_id, :string, null: false)
      add(:origin_session, :text)
      add(:origin_turn, :text)
      add(:state, :string, null: false, default: "open")
      add(:recorded_at, :utc_datetime_usec, null: false)
      add(:closed_at, :utc_datetime_usec)
      add(:acted_kind, :string)
      add(:acted_id, :string)
      add(:note, :text)
    end

    create(unique_index(:ethos_intention, [:resident_id, :number]))
  end
end

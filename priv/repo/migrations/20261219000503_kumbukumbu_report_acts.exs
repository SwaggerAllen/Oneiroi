defmodule Oneiroi.Repo.Migrations.KumbukumbuReportActs do
  use Ecto.Migration
  import Oneiroi.Migration

  def change do
    projection :kumbukumbu_report_act, scope: :resident do
      add(:turn_ref, :text, null: false)
      add(:filing, :bigint, null: false)
      add(:record, :map, null: false)
      add(:at, :utc_datetime_usec, null: false)
    end

    create(unique_index(:kumbukumbu_report_act, [:resident_id, :filing, :turn_ref]))
  end
end

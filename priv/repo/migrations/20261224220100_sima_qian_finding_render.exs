defmodule Oneiroi.Repo.Migrations.SimaQianFindingRender do
  use Ecto.Migration
  import Oneiroi.Migration

  # For each finding her rendered files show, which of the two readers it
  # was open to at that rendering (sima-qian#99): the night tells from it
  # which files a finding's change moves. New and empty: the first backup
  # after it renders every file that shows a finding.
  def change do
    projection :sima_qian_finding_render, scope: :resident do
      add(:decision, :text, null: false)
      add(:resident_open, :boolean, null: false)
      add(:witness_open, :boolean, null: false)
      add(:at, :utc_datetime_usec, null: false)
    end

    create(unique_index(:sima_qian_finding_render, [:resident_id, :decision]))
  end
end

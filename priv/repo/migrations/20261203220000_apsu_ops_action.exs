defmodule Oneiroi.Repo.Migrations.ApsuOpsAction do
  use Ecto.Migration
  import Oneiroi.Migration

  # The operator's acts on the platform's machinery (apsu#52): a line an
  # act, what was done, to what, by whom and when, and its facts
  # (versions, counts); never content. The platform's own record.
  def change do
    projection :apsu_ops_action, scope: :platform do
      add(:id, :bigserial, primary_key: true)
      add(:kind, :string, null: false)
      add(:subject_id, :string, null: false)
      add(:facts, :map, null: false, default: %{})
      add(:done_by, :string, null: false)
      add(:at, :utc_datetime_usec, null: false)
    end

    create(index(:apsu_ops_action, [:subject_id, :at]))
  end
end

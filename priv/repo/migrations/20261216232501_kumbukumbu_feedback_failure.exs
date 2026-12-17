defmodule Oneiroi.Repo.Migrations.KumbukumbuFeedbackFailure do
  use Ecto.Migration

  def change do
    alter table(:kumbukumbu_capture_failure) do
      add(:feedback_settlement, :boolean, null: false, default: false)
    end
  end
end

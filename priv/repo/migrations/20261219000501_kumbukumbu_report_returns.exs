defmodule Oneiroi.Repo.Migrations.KumbukumbuReportReturns do
  use Ecto.Migration

  def change do
    alter table(:kumbukumbu_retrieval_use) do
      add(:reports, {:array, :map})
    end
  end
end

defmodule Oneiroi.Repo.Migrations.KumbukumbuReportReturns do
  use Ecto.Migration

  def change do
    alter table(:kumbukumbu_retrieval_use) do
      add(:reports, {:array, :map})
    end

    create(
      index(:kumbukumbu_retrieval_use, [:resident_id, :at],
        name: :kumbukumbu_report_returns,
        where: "reports IS NOT NULL"
      )
    )
  end
end

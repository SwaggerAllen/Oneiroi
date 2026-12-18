defmodule Oneiroi.Repo.Migrations.KumbukumbuAuthoredBookmarkCitations do
  use Ecto.Migration

  def change do
    alter table(:kumbukumbu_bookmark) do
      add(:authored_citations, {:array, :map})
    end
  end
end

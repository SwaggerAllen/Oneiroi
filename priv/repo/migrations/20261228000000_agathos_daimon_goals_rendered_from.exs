defmodule Oneiroi.Repo.Migrations.AgathosDaimonGoalsRenderedFrom do
  use Ecto.Migration

  # GOALS.md's cutover to goal and project nouns (agathos-daimon#78): the
  # migration its rendering comes from, nil while it is a file.
  def change do
    alter table(:agathos_daimon_file) do
      add(:rendered_from, :text)
    end
  end
end

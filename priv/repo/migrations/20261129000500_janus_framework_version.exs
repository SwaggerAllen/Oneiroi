defmodule Oneiroi.Repo.Migrations.JanusFrameworkVersion do
  use Ecto.Migration

  # The evaluation framework version an episode screens under (janus#66),
  # recorded at its first start-screening and kept to its end.
  def change do
    alter table(:janus_succession) do
      add(:framework_version, :text)
    end
  end
end

defmodule Oneiroi.Repo.Migrations.SunnaClaudeCodeCaps do
  use Ecto.Migration

  # Her Claude Code's code and docs caps (sunna#215), on her work line's
  # row beside her N: null until her witness sets them, each then 4.
  def change do
    alter table(:sunna_work_queue) do
      add(:code_cap, :integer)
      add(:docs_cap, :integer)
    end
  end
end

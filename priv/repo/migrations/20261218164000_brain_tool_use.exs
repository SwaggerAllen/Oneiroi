defmodule Oneiroi.Repo.Migrations.BrainToolUse do
  use Ecto.Migration
  import Oneiroi.Migration

  def change do
    projection :brain_tool_use, scope: :resident do
      add(:period, :date, null: false)
      add(:monthly, :boolean, null: false)
      add(:family, :text, null: false)
      add(:action, :text, null: false)
      add(:kind, :text, null: false)
      add(:outcome, :text, null: false)
      add(:turn_kind, :text, null: false)
      add(:model, :text, null: false)
      add(:calls, :bigint, null: false)
    end

    create(
      unique_index(
        :brain_tool_use,
        [:resident_id, :monthly, :period, :family, :action, :kind, :outcome, :turn_kind, :model],
        name: :brain_tool_use_key
      )
    )

    create(index(:brain_tool_use, [:period], where: "NOT monthly"))
  end
end

defmodule Oneiroi.Repo.Migrations.BrainRunner do
  use Ecto.Migration

  # The runner (brain#154, #158, #159): her runtime setting on her row,
  # the platform's until her witness sets it (and `dont_accept` while a
  # runner is away, the witness's ruling, brain#160), and the runtime a
  # model call ran on in the ledger, `platform` for every row before this.
  def change do
    alter table(:agathos_daimon_resident) do
      add(:runtime, :text, null: false, default: "platform")
      add(:runtime_backend, :text, null: false, default: "claude-code")
      add(:runtime_offline, :text, null: false, default: "dont_accept")
    end

    alter table(:nisaba_usage) do
      add(:runtime, :text, null: false, default: "platform")
    end
  end
end

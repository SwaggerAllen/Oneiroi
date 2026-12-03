defmodule Oneiroi.Repo.Migrations.GaiaRoundTurnDirect do
  use Ecto.Migration

  # A single turn (gaia#65): one resident's token on one thread, outside
  # its rounds. Every turn recorded before was a round's, so false.
  def change do
    alter table(:gaia_round_turn) do
      add(:direct, :boolean, null: false, default: false)
    end
  end
end

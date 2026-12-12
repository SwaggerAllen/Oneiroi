defmodule Oneiroi.Repo.Migrations.ApsuServerKey do
  use Ecto.Migration
  import Oneiroi.Migration

  # The server's key (apsu#64): generated once, when the server is first
  # set up or at the identity rebuild (seshat#149); its fingerprint is
  # the server's identifier. The private half at rest under the vault
  # (apsu#17). One row, the platform's own.
  def change do
    projection :apsu_server_key, scope: :platform do
      add(:id, :string, primary_key: true)
      add(:algorithm, :text, null: false)
      add(:public_key, :binary, null: false)
      add(:private_key, :binary, null: false)
      add(:fingerprint, :text, null: false)
      add(:created_at, :utc_datetime_usec, null: false)
    end
  end
end

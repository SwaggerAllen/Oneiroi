defmodule Oneiroi.Repo.Migrations.KumbukumbuRecallReceipts do
  use Ecto.Migration
  import Oneiroi.Migration

  def change do
    projection :kumbukumbu_recall_receipts, scope: :resident do
      add(:at, :utc_datetime_usec, null: false)
      add(:receipt, :map, null: false)
    end
  end
end

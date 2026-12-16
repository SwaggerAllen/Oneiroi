defmodule Oneiroi.Repo.Migrations.GaiaPushSubscriptionOrigin do
  use Ecto.Migration

  # The accepted origin (apsu#72) each device subscribed from (gaia#81).
  # Nothing to backfill: a subscription made before it says its origin
  # was not recorded, which a null is.
  def up do
    alter table(:gaia_push_subscription) do
      add(:origin, :text)
    end
  end
end

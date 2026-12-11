defmodule Oneiroi.Repo.Migrations.GaiaPushSubscriptionOrigin do
  use Ecto.Migration

  # The accepted origin (apsu#60) each device subscribed from (gaia#68).
  # Nothing to backfill: a subscription made before it says its origin
  # was not recorded, which a null is.
  def change do
    alter table(:gaia_push_subscription) do
      add(:origin, :text)
    end
  end
end

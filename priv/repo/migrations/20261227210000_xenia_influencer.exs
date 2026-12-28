defmodule Oneiroi.Repo.Migrations.XeniaInfluencer do
  use Ecto.Migration

  # Influencer (xenia#26 to #31): the witness's attestations; each pass's
  # task, its finish, the day's close and settlement, and the later steps
  # bound to it; each interaction's claim, token and reach.
  def change do
    alter table(:xenia_presence) do
      add(:subscription_attested_at, :utc_datetime_usec)
      add(:mask_attested_at, :utc_datetime_usec)
    end

    alter table(:xenia_presence_pass) do
      add(:task, :integer)
      add(:household, :text)
      add(:done_at, :utc_datetime_usec)
      add(:closed_at, :utc_datetime_usec)
      add(:closed_by, :text)
      add(:settled_at, :utc_datetime_usec)
      add(:review_act, :text)
      add(:deliver_act, :text)
      add(:gated, :boolean)
    end

    alter table(:xenia_presence_interaction) do
      add(:token, :text)
      add(:claimed_at, :utc_datetime_usec)
      add(:posted, :text)
      add(:in_set, :boolean, null: false, default: false)
    end
  end
end

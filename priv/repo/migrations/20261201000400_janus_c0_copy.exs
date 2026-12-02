defmodule Oneiroi.Repo.Migrations.JanusC0Copy do
  use Ecto.Migration

  # C0 by promotion (janus#103): an item her select or her yes promoted
  # into her succession's workspace keeps the copy's pinned citation,
  # what the freeze renders it from. Nil for a house record (it needs no
  # promotion) and for an item from before.
  def change do
    alter table(:janus_c0) do
      add(:copy, :text)
    end
  end
end

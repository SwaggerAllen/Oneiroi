defmodule Oneiroi.Repo.Migrations.KumbukumbuContextFingerprint do
  use Ecto.Migration

  # Each piece of a turn's assembled context, fingerprinted (kumbukumbu#120):
  # how long it was and the SHA-256 of exactly what the model was sent, so
  # a turn's input can be shown to have been what it should, without its
  # words kept.
  def change do
    alter table(:kumbukumbu_context_injection) do
      add(:chars, :integer)
      add(:digest, :text)
    end
  end
end

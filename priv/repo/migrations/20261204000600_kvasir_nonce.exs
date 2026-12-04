defmodule Oneiroi.Repo.Migrations.KvasirNonce do
  use Ecto.Migration

  import Oneiroi.Migration

  # The investigator surface's replay guard (kvasir#37): each signed call
  # names a nonce, seen at most once a credential. Content-free: a
  # credential id, the nonce the investigator chose and when it was seen.
  # The credential registry holds it, as it holds the keys the calls are
  # verified against; no other role reaches it, and the application none
  # (kvasir#33), whatever its default privileges granted it.
  def up do
    projection :kvasir_nonce, scope: :platform do
      add(:credential_id, :string, primary_key: true)
      add(:nonce, :text, primary_key: true)
      add(:seen_at, :utc_datetime_usec, null: false)
    end

    create(index(:kvasir_nonce, [:seen_at]))

    execute("REVOKE ALL ON kvasir_nonce FROM oneiroi_app")
    execute("GRANT SELECT, INSERT, DELETE ON kvasir_nonce TO kvasir_registry")
  end

  def down do
    execute("REVOKE ALL ON kvasir_nonce FROM kvasir_registry")
    drop(table(:kvasir_nonce))
  end
end

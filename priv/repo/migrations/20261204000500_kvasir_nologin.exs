defmodule Oneiroi.Repo.Migrations.KvasirNologin do
  use Ecto.Migration

  # One credential, a role a component (kvasir#17, as revised: Andrew,
  # 2026-12-03, "yeah, lets do that, I'd wondered if that was
  # overkill"). The five component roles can no longer log in and carry
  # no password: each component's pool opens with DATABASE_URL and takes
  # its role by SET ROLE on connect, as Oneiroi.Repo takes oneiroi_app
  # (20261026000003). So the migrator is granted each role, with
  # kvasir_reader for custody's executor. oneiroi_app's memberships
  # (20261204000400) are retired: the application reaches Kvasir's tables
  # only through the component pools, and holds no privilege on them.
  # The per-component grants are unchanged. A fresh database and one
  # migrated before this end the same: every step is idempotent.
  @roles ~w(kvasir_custody kvasir_gate kvasir_mailbox kvasir_mint kvasir_registry)

  def up do
    for role <- @roles do
      execute("ALTER ROLE #{role} NOLOGIN PASSWORD NULL")
      execute("REVOKE #{role} FROM oneiroi_app")
      execute("GRANT #{role} TO CURRENT_USER")
    end

    execute("GRANT kvasir_reader TO CURRENT_USER")
    # Custody's executor takes kvasir_reader from custody's own pool now,
    # never from the application's.
    execute("REVOKE kvasir_reader FROM oneiroi_app")
  end

  def down do
    execute("GRANT kvasir_reader TO oneiroi_app")

    for role <- @roles do
      execute("ALTER ROLE #{role} LOGIN")
      execute("GRANT #{role} TO oneiroi_app WITH INHERIT FALSE, SET TRUE")
    end
  end
end

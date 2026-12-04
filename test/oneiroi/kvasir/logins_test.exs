defmodule Oneiroi.Kvasir.LoginsTest do
  @moduledoc """
  One login a component (kvasir#17, Andrew's q2 ruling): each role holds
  what its component touches and nothing it must not, and a component
  with its own pool runs on it. The sandbox cannot span pools, so the
  suite runs every component `shared`; what a role can reach is checked
  here from the catalog itself.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Kvasir.ConsentSet
  alias Oneiroi.Kvasir.Independence
  alias Oneiroi.Repo

  defp can?(role, table, privilege) do
    %{rows: [[ok]]} =
      Repo.query!("SELECT has_table_privilege($1, $2, $3)", [role, table, privilege])

    ok
  end

  defp column?(role, table, column),
    do:
      Repo.query!("SELECT has_column_privilege($1, $2, $3, 'SELECT')", [role, table, column]).rows ==
        [[true]]

  test "each component's role reaches its own tables and no buffer content it should not" do
    for role <- ~w(kvasir_custody kvasir_gate kvasir_mailbox kvasir_mint kvasir_registry) do
      %{rows: [[login, bypass]]} =
        Repo.query!("SELECT rolcanlogin, rolbypassrls FROM pg_roles WHERE rolname = $1", [role])

      # NOLOGIN: taken by SET ROLE on the one credential (kvasir#17, as revised).
      assert not login and not bypass, role
    end

    # The mint reaches its log and nothing of custody's.
    assert can?("kvasir_mint", "kvasir_mint", "INSERT")
    refute can?("kvasir_mint", "kvasir_buffer", "SELECT")
    refute can?("kvasir_mint", "kvasir_credential", "UPDATE")

    # The registry is the only writer of credentials.
    assert can?("kvasir_registry", "kvasir_credential", "UPDATE")
    refute can?("kvasir_custody", "kvasir_credential", "INSERT")

    # And the only role that reaches the signed calls' nonces (kvasir#37).
    assert can?("kvasir_registry", "kvasir_nonce", "INSERT")
    assert can?("kvasir_registry", "kvasir_nonce", "DELETE")
    refute can?("kvasir_registry", "kvasir_nonce", "UPDATE")

    for role <- ~w(kvasir_custody kvasir_gate kvasir_mailbox kvasir_mint kvasir_reader),
        p <- ~w(SELECT INSERT DELETE) do
      refute can?(role, "kvasir_nonce", p), "#{role} holds #{p} on kvasir_nonce"
    end

    # The gate and the mailbox read a buffer's binding, never its ciphertext (§5.3).
    for role <- ~w(kvasir_gate kvasir_mailbox) do
      assert column?(role, "kvasir_buffer", "content_digest")
      refute column?(role, "kvasir_buffer", "ciphertext")
    end

    # Custody cannot forge a mint, a token or an acceptance.
    refute can?("kvasir_custody", "kvasir_mint", "INSERT")
    refute can?("kvasir_custody", "kvasir_gate_ledger", "INSERT")
    refute can?("kvasir_custody", "kvasir_acceptance", "INSERT")
    # Nor the gate a mailbox item, nor the mailbox a token.
    refute can?("kvasir_gate", "kvasir_mailbox_item", "INSERT")
    refute can?("kvasir_mailbox", "kvasir_gate_ledger", "INSERT")
  end

  test "kvasir#33: the application holds no privilege on any of Kvasir's tables" do
    %{rows: tables} =
      Repo.query!("SELECT tablename FROM pg_tables WHERE tablename LIKE 'kvasir\\_%'")

    assert length(tables) >= 12

    for [t] <- tables, p <- ~w(SELECT INSERT UPDATE DELETE TRUNCATE REFERENCES TRIGGER) do
      refute can?("oneiroi_app", t, p), "oneiroi_app holds #{p} on #{t}"
    end

    # Nor is it a member of any component's role (kvasir#17, as revised):
    # the application reaches Kvasir only through the component pools.
    %{rows: [[n]]} =
      Repo.query!(
        "SELECT count(*) FROM pg_auth_members m JOIN pg_roles r ON r.oid = m.roleid " <>
          "JOIN pg_roles u ON u.oid = m.member " <>
          "WHERE r.rolname LIKE 'kvasir\\_%' AND u.rolname = 'oneiroi_app'"
      )

    assert n == 0

    # Each component's pool: DATABASE_URL, then its role on connect.
    assert [
             {Repo, [name: :kvasir_pool_custody, kvasir_role: "kvasir_custody"]},
             {Repo, [name: :kvasir_pool_gate, kvasir_role: "kvasir_gate"]},
             {Repo, [name: :kvasir_pool_mailbox, kvasir_role: "kvasir_mailbox"]},
             {Repo, [name: :kvasir_pool_mint, kvasir_role: "kvasir_mint"]},
             {Repo, [name: :kvasir_pool_registry, kvasir_role: "kvasir_registry"]}
           ] =
             Enum.map(
               Independence.pool_specs(),
               &(&1.start |> then(fn {_m, :start_link, [arg]} -> {Repo, arg} end))
             )

    # And the application's own reads, through a component, still work.
    assert Oneiroi.Kvasir.receipts(Ecto.UUID.generate()) == []
  end

  test "kvasir#29: only residents are asked; her session alone asks her" do
    r = Ecto.UUID.generate()
    assert ConsentSet.parties(r, "no-such-session") == ["resident:#{r}"]
  end

  test "a component with its own pool runs on it, and returns the process to where it was" do
    assert Repo.get_dynamic_repo() == Repo
    assert Independence.as(:gate, fn -> Repo.get_dynamic_repo() end) == Repo

    Process.register(self(), Independence.name(:mint))

    try do
      assert Independence.as(:mint, fn -> Repo.get_dynamic_repo() end) == :kvasir_pool_mint
      assert Independence.as(:machinery, fn -> Repo.get_dynamic_repo() end) == Repo
    after
      Process.unregister(Independence.name(:mint))
    end

    assert Repo.get_dynamic_repo() == Repo
  end
end

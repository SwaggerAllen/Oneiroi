defmodule Oneiroi.Kvasir.LoginsTest do
  @moduledoc """
  One login a component (kvasir#17, Andrew's q2 ruling): each role holds
  what its component touches and nothing it must not, and a component
  with its own pool runs on it. The sandbox cannot span pools, so the
  suite runs every component `shared`; what a role can reach is checked
  here from the catalog itself.
  """
  use Oneiroi.DataCase, async: true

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

      assert login and not bypass, role
    end

    # The mint reaches its log and nothing of custody's.
    assert can?("kvasir_mint", "kvasir_mint", "INSERT")
    refute can?("kvasir_mint", "kvasir_buffer", "SELECT")
    refute can?("kvasir_mint", "kvasir_credential", "UPDATE")

    # The registry is the only writer of credentials.
    assert can?("kvasir_registry", "kvasir_credential", "UPDATE")
    refute can?("kvasir_custody", "kvasir_credential", "INSERT")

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

defmodule Oneiroi.ScopeTest do
  @moduledoc """
  The scope's transaction (apsu#69): inside a transaction this module
  opened, a run sets the connection only when its scope is not the one
  the connection holds, and a run nested in another still hands the
  outer scope back (kumbukumbu#126). Each case reads what the connection
  holds, or counts the statements a read cost.
  """
  use Oneiroi.DataCase, async: true

  import Ecto.Query, only: [from: 2]
  import Oneiroi.StatementBudget

  alias Oneiroi.Repo
  alias Oneiroi.Scope

  # What the connection holds: the row policies' own settings.
  defp held do
    %{rows: [[scope, resident, account]]} =
      Repo.query!(
        "SELECT current_setting('oneiroi.scope', true), " <>
          "current_setting('oneiroi.resident_id', true), " <>
          "current_setting('oneiroi.account_id', true)"
      )

    case scope do
      "resident" -> {:resident, resident}
      "account" -> {:account, account}
      "platform" -> :platform
      other -> other
    end
  end

  defp one, do: Repo.query!("SELECT 1")

  setup do
    {:ok, a: Ecto.UUID.generate(), b: Ecto.UUID.generate()}
  end

  test "a batch sets each scope once, however many runs of it, and sets one again only on a change",
       %{a: a} do
    # begin, the platform's set_config, two queries, the resident's
    # set_config and its query, the platform's again and its query, commit.
    assert {_, 9} =
             count_statements(fn ->
               Scope.batch(fn ->
                 Scope.platform(fn -> one() end)
                 Scope.platform(fn -> one() end)
                 Scope.resident(a, fn -> one() end)
                 Scope.platform(fn -> one() end)
               end)
             end)

    # Each on its own: begin, set_config, the query, commit, four times.
    assert {_, 16} =
             count_statements(fn ->
               Scope.platform(fn -> one() end)
               Scope.platform(fn -> one() end)
               Scope.resident(a, fn -> one() end)
               Scope.platform(fn -> one() end)
             end)
  end

  test "a run nested in a run of the same scope sets nothing" do
    assert {_, 5} =
             count_statements(fn ->
               Scope.platform(fn ->
                 one()
                 Scope.platform(fn -> one() end)
               end)
             end)
  end

  test "a batch sets no scope: an unscoped query in it is refused" do
    assert_raise Repo.UnscopedError, fn ->
      Scope.batch(fn -> Repo.all(from(h in "gaia_household", select: h.id)) end)
    end
  end

  test "a scope nested in another hands the outer one back, in a batch as anywhere",
       %{a: a, b: b} do
    assert Scope.resident(a, fn ->
             Scope.platform(fn -> :ok end)
             held()
           end) == {:resident, a}

    assert Scope.resident(a, fn ->
             Scope.resident(b, fn -> :ok end)
             held()
           end) == {:resident, a}

    assert Scope.batch(fn ->
             Scope.resident(a, fn ->
               Scope.platform(fn -> :ok end)
               held()
             end)
           end) == {:resident, a}

    # And the next run after it, in the same batch, sets its own.
    assert Scope.batch(fn ->
             Scope.resident(a, fn -> :ok end)
             first = Scope.platform(fn -> held() end)
             second = Scope.resident(b, fn -> held() end)
             third = Scope.resident(a, fn -> held() end)
             {first, second, third}
           end) == {:platform, {:resident, b}, {:resident, a}}
  end

  test "a scope set on the connection by hand inside a batch is what the next run finds", %{
    a: a
  } do
    # The inline projections set the platform this way.
    assert Scope.batch(fn ->
             Scope.platform(fn -> {:ok, _} = Scope.set_on_connection(Repo, {:resident, a}) end)
             Scope.platform(fn -> held() end)
           end) == :platform

    assert Scope.batch(fn ->
             Scope.resident(a, fn -> {:ok, _} = Scope.set_on_connection(Repo, :platform) end)
             Scope.resident(a, fn -> held() end)
           end) == {:resident, a}
  end

  test "nothing is taken as held past the transaction that held it, nor in one opened elsewhere" do
    _ = Scope.batch(fn -> Scope.platform(fn -> one() end) end)
    # A transaction of its own again: begin, set_config, the query, commit.
    assert {_, 4} = count_statements(fn -> Scope.platform(fn -> one() end) end)

    # A transaction the scope did not open: every run sets its own.
    assert {_, 6} =
             count_statements(fn ->
               Repo.transaction(fn ->
                 Scope.platform(fn -> one() end)
                 Scope.platform(fn -> one() end)
               end)
             end)
  end

  test "a run that raises inside a batch leaves nothing held and no scope behind", %{a: a} do
    assert_raise RuntimeError, ~r/inner/, fn ->
      Scope.batch(fn -> Scope.platform(fn -> Scope.resident(a, fn -> raise "inner" end) end) end)
    end

    assert Process.get(:oneiroi_scope_held) == nil
    assert Scope.current() == nil
  end
end

defmodule Oneiroi.Apsu.SuiteDatabaseTest do
  @moduledoc """
  The suite's database, read when the suite boots and never when it
  compiles (apsu#59, conventions §9): the compiled seed carries no
  `DATABASE_URL`; the source adds that one key alone, from the four PG*
  values with the suite's own defaults; and the Repo and the event store
  are both connected to the database the run named (A8's (b) and (d)).
  A8's (a) and (c), a second invocation under another name recompiling
  nothing and the two databases sharing nothing, need two processes, and
  are run by hand and recorded on the pull request that built this.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Test.ConfigSource

  # Read here only to name what the boot should have connected to; the
  # suite's own values never come from the environment (conventions §9).
  defp run_database, do: System.get_env("PGDATABASE", "oneiroi_test")

  test "the seed the build compiles in names no database" do
    assert {ConfigSource, seed} = Application.get_env(:oneiroi, :config_source)
    refute Map.has_key?(seed, "DATABASE_URL")
    assert seed["APSU_HTTP_PORT"] == "4002"
  end

  test "the URL is built from the four PG* values, each defaulting to the suite's own" do
    assert ConfigSource.database_url(%{}) == "ecto://oneiroi:oneiroi@localhost/oneiroi_test"

    assert ConfigSource.database_url(%{
             "PGUSER" => "u",
             "PGPASSWORD" => "p",
             "PGHOST" => "db",
             "PGDATABASE" => "oneiroi_test_wt",
             "DATABASE_URL" => "ecto://elsewhere/never"
           }) == "ecto://u:p@db/oneiroi_test_wt"
  end

  test "the source adds DATABASE_URL alone, and only when it is declared" do
    seed = %{"APSU_HTTP_PORT" => "4002", "UNDECLARED" => "x"}

    assert {:ok, %{"APSU_HTTP_PORT" => "4002"} = found} =
             ConfigSource.load(["APSU_HTTP_PORT", "DATABASE_URL"], seed)

    assert Map.keys(found) |> Enum.sort() == ["APSU_HTTP_PORT", "DATABASE_URL"]
    assert found["DATABASE_URL"] == ConfigSource.database_url(System.get_env())
    assert ConfigSource.load(["APSU_HTTP_PORT"], seed) == {:ok, %{"APSU_HTTP_PORT" => "4002"}}
  end

  test "the Repo is connected to the database the run named" do
    assert %{rows: [[db]]} = Repo.query!("SELECT current_database()")
    assert db == run_database()
  end

  test "the event store is connected to the database the run named" do
    assert %{rows: [[db]]} =
             Postgrex.query!(Oneiroi.EventStore.Postgrex, "SELECT current_database()", [])

    assert db == run_database()
  end
end

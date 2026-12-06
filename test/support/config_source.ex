defmodule Oneiroi.Test.ConfigSource do
  @moduledoc """
  The suite's config source (apsu#59): the static seed `config/test.exs`
  builds, exactly as `Oneiroi.Config.Static` takes it, plus one value read
  when the suite boots, never when it compiles: `DATABASE_URL`, assembled
  from `PGUSER`, `PGPASSWORD`, `PGHOST` and `PGDATABASE`, each defaulting
  to what the suite always used (`oneiroi`, `oneiroi`, `localhost`,
  `oneiroi_test`).

  `Oneiroi.Boot` captures the source with `Application.compile_env`, so a
  value in the seed is compiled in: a URL built there from the
  environment made every change of database a full build. Read here, at
  boot, one build serves any number of databases, and the Repo, the event
  store and the migrator, which all read this one value, follow it.

  Conventions §9's narrow exception, and the whole of it: no other key is
  read from the environment, and the seed's other values are untouched.
  Compiled only into the test build (`test/support`); dev and production
  keep their own sources.
  """

  @behaviour Oneiroi.Config.Source

  alias Oneiroi.Config.Static

  @database_url "DATABASE_URL"

  @impl Oneiroi.Config.Source
  def load(names, seed) do
    with {:ok, found} <- Static.load(names, seed) do
      if @database_url in names,
        do: {:ok, Map.put(found, @database_url, database_url(System.get_env()))},
        else: {:ok, found}
    end
  end

  @doc """
  The suite's connection, from the four PG* values in `env`, each
  defaulting to the suite's own.
  """
  @spec database_url(%{String.t() => String.t()}) :: String.t()
  def database_url(env) do
    user = Map.get(env, "PGUSER", "oneiroi")
    password = Map.get(env, "PGPASSWORD", "oneiroi")
    host = Map.get(env, "PGHOST", "localhost")
    database = Map.get(env, "PGDATABASE", "oneiroi_test")
    "ecto://#{user}:#{password}@#{host}/#{database}"
  end
end

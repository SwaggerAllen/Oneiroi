defmodule Oneiroi.Repo.Migrations.KumbukumbuPassageNearestIndex do
  use Ecto.Migration
  require Logger

  # The approximate index recall's transcript read orders her nearest
  # paragraph passages by (kumbukumbu#244). On the vectors cast to half
  # precision: half the size of the full vectors, and an expression no
  # other query of the passage table orders by, so transcript search and
  # every other reader keep their exact scans. Built only where pgvector
  # has iterative scans (0.8), the one place the read uses it; on an
  # older pgvector the read stays exact and nothing is built.
  #
  # Concurrently, so the turns writing passages never wait on the build.
  # This runs at boot: a build that fails (out of shared memory for its
  # workers, say) drops what it left and lets the boot go on, the read
  # staying exact, rather than holding the application down; the warning
  # says so and the index can be built by hand with the statement below.
  @disable_ddl_transaction true
  @disable_migration_lock true

  @name "kumbukumbu_passage_paragraph_hnsw"

  def up do
    %{rows: rows} =
      repo().query!("SELECT extversion FROM pg_extension WHERE extname = 'vector'")

    with [[version]] <- rows,
         {:ok, v} <- Version.parse(version),
         true <- Version.compare(v, "0.8.0") != :lt do
      build()
    end

    :ok
  end

  defp build do
    repo().query!(
      "CREATE INDEX CONCURRENTLY IF NOT EXISTS #{@name} ON kumbukumbu_passage " <>
        "USING hnsw ((embedding::halfvec(1536)) halfvec_cosine_ops) WHERE paragraph",
      [],
      timeout: :infinity
    )
  rescue
    e in Postgrex.Error ->
      repo().query!("DROP INDEX CONCURRENTLY IF EXISTS #{@name}")

      Logger.warning(
        "kumbukumbu: the passage index was not built (#{Exception.message(e)}); recall's transcript read stays exact until it is (kumbukumbu#244)"
      )
  end

  def down do
    repo().query!("DROP INDEX CONCURRENTLY IF EXISTS #{@name}")
  end
end

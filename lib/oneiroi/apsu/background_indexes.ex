defmodule Oneiroi.Apsu.BackgroundIndexes do
  @moduledoc """
  The indexes built in the background after a deploy rather than by a
  migration (apsu#82): an index on a table that grows with every
  resident's history, which a concurrent build may take minutes to hours
  to make, and which a deploy must never wait on.

  The registry below declares each one: its name, its table, its
  definition (what follows `ON <table>`), the column it indexes, the
  least pgvector it needs, if any, and the decision it serves. Every
  embedding column has one (apsu#83, the `vector_index` audit check),
  each on the vectors at half precision under cosine distance, the
  expression `Oneiroi.Apsu.Nearest.Order.distance/2` orders by. A reader of
  one uses it only once it is present and valid (`Nearest.usable?/1`,
  forgotten when the index is built so it reads again), and reads
  without it until then.

  `build/1` takes each in turn on one connection of the migrator's
  credential, since the application role runs no DDL (`Oneiroi.Repo`),
  under a session advisory lock so one build runs at a time anywhere: a
  valid index is left as it is; an invalid one, which a failed or
  interrupted concurrent build leaves behind and writes still maintain,
  is dropped and built again; one whose pgvector is too old is skipped;
  anything else is built concurrently, with no statement timeout and
  `APSU_INDEX_BUILD_MEMORY_MB` of maintenance memory, so the turns
  writing to the table never wait on it.
  """

  require Logger

  alias Oneiroi.Apsu.Error
  alias Oneiroi.Apsu.Nearest
  alias Oneiroi.Config
  alias Oneiroi.Repo.Migrator

  @type index :: %{
          name: String.t(),
          table: String.t(),
          definition: String.t(),
          column: String.t(),
          pgvector: String.t() | nil,
          decision: String.t()
        }

  @type outcome :: :present | :built | {:skipped, String.t()} | {:error, Oneiroi.Error.t()}

  # Each on the vectors at half precision: half the size of the full
  # vectors, so more of the graph stays in memory, and their order is
  # only which rows are near: the readers order those by their exact
  # distances (apsu#83). Each needs pgvector's iterative scans (0.8), so
  # a scan filtered by the resident goes on until enough rows pass.
  @half "USING hnsw ((embedding::halfvec(1536)) halfvec_cosine_ops)"

  @registry [
    # Recall's transcript read orders her nearest paragraph passages by
    # it (kumbukumbu#247); the transcript search reads it past its bound or when asked (kumbukumbu#245).
    %{
      name: "kumbukumbu_passage_paragraph_hnsw",
      table: "kumbukumbu_passage",
      definition: @half <> " WHERE paragraph",
      column: "embedding",
      pgvector: "0.8.0",
      decision: "kumbukumbu#247"
    },
    # A turn's record chunks, of the records admitted (kumbukumbu/retrieval#4).
    %{
      name: "kumbukumbu_record_chunk_hnsw",
      table: "kumbukumbu_record_chunk",
      definition: @half,
      column: "embedding",
      pgvector: "0.8.0",
      decision: "apsu#83"
    },
    # The ranked index's and the madeleine's bookmarks (kumbukumbu#46,
    # #34). Not partial: the only other kind is the one limits row.
    %{
      name: "kumbukumbu_vector_hnsw",
      table: "kumbukumbu_vector",
      definition: @half,
      column: "embedding",
      pgvector: "0.8.0",
      decision: "apsu#83"
    },
    # The library's search and a turn's document chunks (seshat#198).
    %{
      name: "seshat_chunk_hnsw",
      table: "seshat_chunk",
      definition: @half,
      column: "embedding",
      pgvector: "0.8.0",
      decision: "apsu#83"
    },
    # A house's passages, read by a turn's paragraphs and a house search
    # by the stamps of the units admitted (seshat/household#4).
    %{
      name: "seshat_house_passage_hnsw",
      table: "seshat_house_passage",
      definition: @half,
      column: "embedding",
      pgvector: "0.8.0",
      decision: "seshat/household#4"
    },
    # The trigger lane's habits and seeds (ethos#16, #28): both kinds
    # are searched, so one index, filtered by kind as it is scanned.
    %{
      name: "ethos_vector_hnsw",
      table: "ethos_vector",
      definition: @half,
      column: "embedding",
      pgvector: "0.8.0",
      decision: "apsu#83"
    }
  ]

  # The session lock that keeps to one build at a time across nodes,
  # deploys and a job Lifeline rescued while it still ran.
  @lock "apsu:background_indexes"

  @doc "The declared background indexes (apsu#82)."
  @spec registry() :: [index()]
  def registry, do: @registry

  @doc """
  Builds each of `indexes` that is not present and valid, in order, on one
  connection (apsu#82): `{:ok, outcomes}`, each index's name and outcome,
  or `:busy` when another build holds the lock and nothing was done.
  """
  @spec build([index()]) :: {:ok, [{String.t(), outcome()}]} | :busy
  def build(indexes) do
    on_migrator(fn ->
      if locked?() do
        try do
          session()
          version = pgvector()
          {:ok, Enum.map(indexes, &{&1.name, one(&1, version)})}
        after
          reset()
          unlock()
        end
      else
        :busy
      end
    end)
  end

  defp one(index, version) do
    case valid(index.name) do
      true -> :present
      state -> absent(index, version, state)
    end
  end

  defp absent(index, version, state) do
    if supported?(index, version) do
      if state == false, do: drop_invalid(index)
      create(index)
    else
      why = "pgvector #{version || "absent"} is older than the #{index.pgvector} it needs"

      Logger.info(
        "apsu: the background index #{index.name} is not built: #{why}; its readers stay exact (#{index.decision}, apsu#82)"
      )

      {:skipped, why}
    end
  end

  defp create(index) do
    started = System.monotonic_time(:millisecond)

    Logger.info(
      "apsu: building the background index #{index.name} on #{index.table} (#{index.decision}, apsu#82)"
    )

    try do
      # The name, table and definition are this module's own literals.
      # sobelow_skip ["SQL.Query"]
      query!(
        "CREATE INDEX CONCURRENTLY IF NOT EXISTS #{index.name} ON #{index.table} #{index.definition}"
      )

      Logger.info(
        "apsu: built the background index #{index.name} in #{System.monotonic_time(:millisecond) - started} ms (#{index.decision}, apsu#82)"
      )

      Nearest.forget(index.name)
      :built
    rescue
      exception in [Postgrex.Error, DBConnection.ConnectionError] ->
        e = Error.caught(:apsu_index_unbuilt, :apsu_indexes_build_failed, exception)

        Logger.warning(
          "apsu: the background index #{index.name} was not built after #{System.monotonic_time(:millisecond) - started} ms; its readers stay exact and the build is tried again (#{index.decision}, apsu#82)",
          Oneiroi.Error.metadata(e)
        )

        drop_left(index)
        {:error, e}
    end
  end

  # What a failed concurrent build left is an invalid index that every
  # write still maintains: dropped at once where the connection lives,
  # and otherwise by the next build.
  defp drop_left(index) do
    drop(index)
  rescue
    exception in [Postgrex.Error, DBConnection.ConnectionError] ->
      e = Error.caught(:apsu_index_unbuilt, :apsu_indexes_drop_failed, exception)

      Logger.warning(
        "apsu: what the failed build of #{index.name} left was not dropped; the next build drops it (apsu#82)",
        Oneiroi.Error.metadata(e)
      )
  end

  defp drop_invalid(index) do
    Logger.warning(
      "apsu: the background index #{index.name} is invalid, left by a build that did not finish; dropping it to build it again (apsu#82)"
    )

    drop(index)
  end

  # sobelow_skip ["SQL.Query"]
  defp drop(index), do: query!("DROP INDEX CONCURRENTLY IF EXISTS #{index.name}")

  # `true` valid, `false` present and invalid, `nil` absent.
  defp valid(name) do
    case query!(
           "SELECT i.indisvalid FROM pg_index i JOIN pg_class c ON c.oid = i.indexrelid " <>
             "WHERE c.relname = $1 AND c.relnamespace = current_schema()::regnamespace",
           [name]
         ) do
      %{rows: [[valid]]} -> valid
      %{rows: []} -> nil
    end
  end

  defp pgvector do
    case query!("SELECT extversion FROM pg_extension WHERE extname = 'vector'") do
      %{rows: [[version]]} -> version
      %{rows: []} -> nil
    end
  end

  defp supported?(%{pgvector: nil}, _version), do: true
  defp supported?(_index, nil), do: false

  defp supported?(%{pgvector: least}, version) do
    case Version.parse(version) do
      {:ok, v} -> Version.compare(v, least) != :lt
      :error -> false
    end
  end

  # The build's session: no statement timeout, the declared maintenance
  # memory, and no parallel workers, whose shared memory a small
  # database runs out of; put back before the connection goes.
  defp session do
    query!("SET statement_timeout = 0")
    query!("SET maintenance_work_mem = '#{Config.fetch!(:apsu, :index_build_memory_mb)}MB'")
    query!("SET max_parallel_maintenance_workers = 0")
  end

  defp reset do
    query!("RESET statement_timeout")
    query!("RESET maintenance_work_mem")
    query!("RESET max_parallel_maintenance_workers")
  end

  defp locked? do
    %{rows: [[locked]]} = query!("SELECT pg_try_advisory_lock(hashtext($1))", [@lock])
    locked
  end

  defp unlock, do: query!("SELECT pg_advisory_unlock(hashtext($1))", [@lock])

  defp query!(sql, params \\ []), do: Migrator.query!(sql, params, timeout: :infinity)

  # A pool of the migrator's own, started for this build and stopped
  # after it: the application role cannot build an index, and a build
  # holding one connection for hours must not hold one of the Repo's.
  # Checked out once, so the session's settings and lock stay on it.
  defp on_migrator(fun) do
    {:ok, pid} = Migrator.start_link(name: nil, pool_size: 1)
    previous = Migrator.get_dynamic_repo()
    Migrator.put_dynamic_repo(pid)

    try do
      Migrator.checkout(fun, timeout: :infinity)
    after
      Migrator.put_dynamic_repo(previous)
      Supervisor.stop(pid)
    end
  end
end

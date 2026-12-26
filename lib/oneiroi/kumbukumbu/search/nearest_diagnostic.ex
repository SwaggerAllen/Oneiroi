defmodule Oneiroi.Kumbukumbu.Search.NearestDiagnostic do
  @moduledoc """
  Why a nearest read is slow, answered from production without guessing
  (apsu#85): the plans of the statements recall's transcript read
  issues, explained with `EXPLAIN (ANALYZE, BUFFERS)` under her own
  scope and the settings the read's helper (`Oneiroi.Apsu.Nearest`,
  apsu#83) sets on its transaction: plans for their own values
  (kumbukumbu#248) and, through the index, iterative scans as wide as
  the read's fetch, under this diagnostic's longer statement timeout.
  The query is her most recent paragraph passage's vector, and the
  facts the plans depend on come beside them.

  The vector is read here and never leaves: no vector, parameter, text or
  row of hers is in the answer. A plan is kept to an allowlist of its
  keys (node types, relation and index names, rows, loops, timings,
  costs and buffers), so an `Order By`, a `Filter`, a `Sort Key` or an
  `Index Cond`, where the values of a custom plan are written out,
  never reaches it.
  """

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu.RetrievalStore
  alias Oneiroi.Kumbukumbu.RetrievalStore.Passage
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @hnsw "kumbukumbu_passage_paragraph_hnsw"

  # A diagnostic waits longer than a turn's read, so the plan of a read
  # that times out is still read whole; the turn's own timeout is
  # reported beside it.
  @timeout_ms 30_000

  @kept [
    "Node Type",
    "Parent Relationship",
    "Relation Name",
    "Index Name",
    "CTE Name",
    "Subplan Name",
    "Join Type",
    "Strategy",
    "Partial Mode",
    "Parallel Aware",
    "Async Capable",
    "Scan Direction",
    "Startup Cost",
    "Total Cost",
    "Plan Rows",
    "Plan Width",
    "Actual Startup Time",
    "Actual Total Time",
    "Actual Rows",
    "Actual Loops",
    "Rows Removed by Filter",
    "Rows Removed by Index Recheck",
    "Rows Removed by Join Filter",
    "Heap Fetches",
    "Exact Heap Blocks",
    "Lossy Heap Blocks",
    "Sort Method",
    "Sort Space Used",
    "Sort Space Type",
    "Presorted Key",
    "Workers Planned",
    "Workers Launched",
    "Shared Hit Blocks",
    "Shared Read Blocks",
    "Shared Dirtied Blocks",
    "Shared Written Blocks",
    "Local Hit Blocks",
    "Local Read Blocks",
    "Temp Read Blocks",
    "Temp Written Blocks",
    "I/O Read Time",
    "I/O Write Time",
    "Shared I/O Read Time",
    "Shared I/O Write Time",
    "Planning Time",
    "Execution Time"
  ]

  @settings ~w(server_version shared_buffers effective_cache_size work_mem random_page_cost
               effective_io_concurrency plan_cache_mode track_io_timing jit
               max_parallel_workers_per_gather default_statistics_target statement_timeout
               hnsw.ef_search hnsw.iterative_scan hnsw.max_scan_tuples hnsw.scan_mem_multiplier)

  @doc """
  The diagnostic of a resident's nearest read of `kind` (`"passage"`
  alone today): `{:ok, report}`, or
  `kumbukumbu_diagnostic_kind_unknown` for a kind it does not read.
  """
  @spec explain(String.t(), String.t()) :: {:ok, map()} | {:error, Oneiroi.Error.t()}
  def explain(id, "passage"), do: {:ok, passage(id)}

  def explain(_id, _kind),
    do:
      {:error,
       Oneiroi.Kumbukumbu.Error.new(
         :kumbukumbu_diagnostic_kind_unknown,
         :kumbukumbu_nearest_diagnostic_kind
       )}

  defp passage(id) do
    model = Config.fetch!(:kumbukumbu, :embedding_model)

    fetch =
      Config.fetch!(:kumbukumbu, :index_considered) *
        Config.fetch!(:kumbukumbu, :passage_overfetch)

    cached = RetrievalStore.passage_index?()

    Scope.resident(id, fn ->
      RetrievalStore.passage_bounded(@timeout_ms, cached, fetch, fn ->
        report(id, model, fetch, cached)
      end)
    end)
  end

  defp report(id, model, fetch, cached) do
    plans =
      case latest(id, model) do
        nil -> %{}
        vector -> plans(id, vector, model, fetch, cached)
      end

    %{
      kind: "passage",
      path: if(cached, do: "approximate", else: "exact"),
      node_cache: cached,
      index_found: RetrievalStore.passage_index_status() == :usable,
      fetch: fetch,
      turn_timeout_ms: Config.fetch!(:kumbukumbu, :passage_timeout_ms),
      passages: her_passages(id, model),
      index: index_facts(),
      table: table_facts(),
      plans: plans,
      settings: settings()
    }
  end

  # Her paragraph passages of the model: a count, the size of what the
  # exact path reads.
  defp her_passages(id, model),
    do:
      Repo.one(
        from(p in Passage,
          where: p.resident_id == ^id and p.model == ^model and p.paragraph,
          select: count()
        )
      )

  # Her most recent paragraph passage's vector: the query of every plan.
  defp latest(id, model),
    do:
      Repo.one(
        from(p in Passage,
          where: p.resident_id == ^id and p.model == ^model and p.paragraph,
          order_by: [desc: p.at],
          limit: 1,
          select: p.embedding
        )
      )

  # The first page as the read runs it, the same page planned as a
  # connection's cached generic plan would be, the next page from the
  # first one's edge, and the doors of the first page's candidates.
  defp plans(id, vector, model, fetch, approximate) do
    first = RetrievalStore.passage_candidates_query(id, vector, model, fetch, nil, approximate)

    {candidates, next} =
      case RetrievalStore.canceled(fn ->
             RetrievalStore.passage_candidates(id, vector, model, fetch, nil, approximate)
           end) do
        {:ok, rows} -> RetrievalStore.passage_edge(rows, fetch)
        {:error, _} -> {[], nil}
      end

    {sql, params} = Repo.to_sql(:all, first)
    {doors, doors_params} = RetrievalStore.passage_doors_statement(id, model, candidates)

    %{
      candidates: analyze(sql, params),
      candidates_generic: generic(sql, length(params)),
      next_page: next_page(id, vector, model, fetch, next, approximate),
      doors: if(candidates == [], do: nil, else: analyze(doors, doors_params)),
      candidates_read: length(candidates)
    }
  end

  defp next_page(_id, _vector, _model, _fetch, nil, _approximate), do: nil

  defp next_page(id, vector, model, fetch, cursor, approximate) do
    {sql, params} =
      Repo.to_sql(
        :all,
        RetrievalStore.passage_candidates_query(id, vector, model, fetch, cursor, approximate)
      )

    analyze(sql, params)
  end

  # sobelow_skip ["SQL.Query"]
  defp analyze(sql, params),
    do:
      plan(
        Repo.query("EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON) " <> sql, params, mode: :savepoint)
      )

  # The plan a connection's statement cache may settle on after its
  # custom plans: planned for no value at all, so it is not run, and its
  # parameters are sent empty.
  # sobelow_skip ["SQL.Query"]
  defp generic(sql, count),
    do:
      plan(
        Repo.query(
          "EXPLAIN (GENERIC_PLAN, FORMAT JSON) " <> sql,
          List.duplicate(nil, count),
          mode: :savepoint
        )
      )

  defp plan({:ok, %{rows: [[json]]}}) do
    [%{"Plan" => root} = top] = decode(json)
    top |> Map.delete("Plan") |> kept() |> Map.put("plan", plan_node(root))
  end

  defp plan({:error, %Postgrex.Error{postgres: %{code: code}}}),
    do: %{"error" => Atom.to_string(code)}

  defp plan({:error, _}), do: %{"error" => "unexplained"}

  defp decode(json) when is_binary(json), do: Jason.decode!(json)
  defp decode(json), do: json

  defp plan_node(%{} = n) do
    kept = kept(n)

    case n["Plans"] do
      [_ | _] = children -> Map.put(kept, "plans", Enum.map(children, &plan_node/1))
      _ -> kept
    end
  end

  defp kept(map), do: Map.filter(Map.take(map, @kept), fn {_k, v} -> scalar?(v) end)

  defp scalar?(v), do: is_number(v) or is_boolean(v) or (is_binary(v) and byte_size(v) <= 64)

  defp index_facts do
    case Repo.query!(
           "SELECT i.indisvalid, i.indisready, pg_relation_size(c.oid), s.idx_scan, s.idx_tup_read, " <>
             "io.idx_blks_read, io.idx_blks_hit FROM pg_class c JOIN pg_index i ON i.indexrelid = c.oid " <>
             "LEFT JOIN pg_stat_user_indexes s ON s.indexrelid = c.oid " <>
             "LEFT JOIN pg_statio_user_indexes io ON io.indexrelid = c.oid WHERE c.relname = $1",
           [@hnsw]
         ) do
      %{rows: [[valid, ready, bytes, scans, read, blocks_read, blocks_hit]]} ->
        %{
          name: @hnsw,
          valid: valid,
          ready: ready,
          bytes: bytes,
          scans: scans,
          tuples_read: read,
          blocks_read: blocks_read,
          blocks_hit: blocks_hit,
          pgvector: pgvector()
        }

      %{rows: []} ->
        %{name: @hnsw, present: false, pgvector: pgvector()}
    end
  end

  defp pgvector do
    case Repo.query!("SELECT extversion FROM pg_extension WHERE extname = 'vector'") do
      %{rows: [[v]]} -> v
      _ -> nil
    end
  end

  defp table_facts do
    %{rows: [[heap, toast, indexes, tuples, live, dead, analyzed, autoanalyzed, modified]]} =
      Repo.query!(
        "SELECT pg_relation_size(c.oid), coalesce(pg_total_relation_size(nullif(c.reltoastrelid, 0)), 0), " <>
          "pg_indexes_size(c.oid), c.reltuples, s.n_live_tup, s.n_dead_tup, s.last_analyze, s.last_autoanalyze, " <>
          "s.n_mod_since_analyze FROM pg_class c LEFT JOIN pg_stat_user_tables s ON s.relid = c.oid " <>
          "WHERE c.oid = 'kumbukumbu_passage'::regclass"
      )

    %{
      name: "kumbukumbu_passage",
      heap_bytes: heap,
      toast_bytes: toast,
      index_bytes: indexes,
      planner_rows: tuples,
      live: live,
      dead: dead,
      last_analyze: analyzed,
      last_autoanalyze: autoanalyzed,
      modified_since_analyze: modified
    }
  end

  # The settings in force in the read's transaction, its own included.
  defp settings do
    %{rows: rows} =
      Repo.query!("SELECT name, setting, unit FROM pg_settings WHERE name = ANY($1)", [@settings])

    Map.new(rows, fn [name, setting, unit] ->
      {name, if(unit, do: "#{setting} #{unit}", else: setting)}
    end)
  end
end

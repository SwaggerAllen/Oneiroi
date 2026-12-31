defmodule Oneiroi.Apsu.Nearest do
  @moduledoc """
  The nearest reads over the embedding tables (apsu#83): each orders by
  its background index's expression (`Oneiroi.Apsu.BackgroundIndexes`,
  apsu#82) on the embedding table alone, the tenant named, and takes its
  joins and doors after, on the candidates alone.

  A read written to it gives `nearest/4` a function of one flag: with
  `true` it takes its candidates in the index's order
  (`Oneiroi.Apsu.Nearest.Order.distance/2`,
  the vectors at half precision) and a bounded count of them; with
  `false` it computes every distance exactly. Either way the rows it
  answers are put in order by their exact distances and the read's own
  tie keys, so the index chooses which rows are near, never how they are
  ordered.

  The index is used only where it is present and valid and pgvector has
  iterative scans (0.8), so a scan filtered by the tenant and the read's
  other conditions goes on until enough rows pass them. A read over an
  admitted set of at most `APSU_NEAREST_EXACT_SET` keys is exact: the
  table's index on the tenant and the key finds those rows and computing
  their distances is cheaper than scanning the graph past every other
  row. A read through the index that comes back short of its limit, the
  graph scanned to its end or the doors after turning candidates away,
  is read again exactly, so the index never answers fewer rows than the
  exact read would.

  Every read through it names the path it took, `approximate` or
  `exact`, on the process's log metadata while its statements run
  (apsu#84), so a span row's statements say which. Every read under its
  bound (`timed/2`, `bounded/1`) or through the index (`scanning/2`)
  plans its statements for their own values, never a connection's cached
  generic plan (kumbukumbu#248), set in the same statement as the read's
  other settings, so it costs no statement of its own. Both are put back
  after.

  `bounded/2` runs a read on a turn's path under
  `APSU_NEAREST_TIMEOUT_MS` a statement: past it the read answers
  `{:error, _}` and its caller goes on without it, never failing the
  turn. Every bounded read (`timed/2`) runs in a savepoint of its own
  besides its statements' own: a statement of it cancelled outside a
  savepoint of its own (the index check, say) aborts only that
  savepoint, which is rolled back to, its settings with it, so the
  transaction it joins goes on.
  """

  import Ecto.Query, only: [from: 2]

  require Logger

  alias Oneiroi.Apsu.Error
  alias Oneiroi.Config
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  # Iterative scans arrive in pgvector 0.8; without them a filtered scan
  # stops at the graph's first candidates and answers fewer than asked.
  @iterative "0.8.0"

  # A read through the index takes twice its limit as candidates, so the
  # few the doors after turn away (a stale digest, an unindexed document)
  # still leave it full.
  @margin 2

  # The deadline of the bounded read running in this process (apsu#97).
  @deadline :apsu_nearest_deadline

  # A connection's cached generic plan is planned for no tenant, limit or
  # vector, so it scans every row of the table (kumbukumbu#248).
  @custom {"plan_cache_mode", "force_custom_plan", "auto"}

  # The savepoint a bounded read runs in (`timed/2`). Nested bounds reuse
  # the name: each release or rollback reaches the newest.
  @bound "apsu_nearest_bound"

  @doc """
  The rows `read` answers, through the index `index` where it may be
  used (apsu#83): `read.(true)` takes the index's candidates, `read.(false)`
  the exact ones; a read through it answering fewer than `limit` rows is
  read again exactly. `set:` is the size of the admitted set the read
  keeps to, if any: at most `APSU_NEAREST_EXACT_SET` reads exactly.
  """
  @spec nearest(String.t(), pos_integer(), (boolean() -> [row]), keyword()) :: [row]
        when row: term()
  def nearest(index, limit, read, opts \\ []) do
    if approximate?(index, Keyword.get(opts, :set)) do
      rows = scanning(limit * @margin, fn -> read.(true) end)
      if length(rows) < limit, do: again(read), else: rows
    else
      exact(read)
    end
  end

  defp exact(read), do: path(false, fn -> read.(false) end)

  # A short answer's exact read under a bound runs under what is left of
  # it, never a whole statement timeout again (apsu#97).
  defp again(read) do
    case Process.get(@deadline) do
      nil ->
        exact(read)

      deadline ->
        with_settings([{"statement_timeout", left(deadline), "0"}], fn -> exact(read) end)
    end
  end

  @doc """
  Runs `fun` with the path its statements take, `approximate` when
  `approximate` is true and `exact` otherwise, on the process's log
  metadata, and puts back what was there after (apsu#84).
  """
  @spec path(boolean(), (-> result)) :: result when result: term()
  def path(approximate, fun) do
    was = Logger.metadata()[:statement_path]
    Logger.metadata(statement_path: if(approximate, do: "approximate", else: "exact"))

    try do
      fun.()
    after
      Logger.metadata(statement_path: was)
    end
  end

  @doc """
  `query`, a read's candidates from its embedding table (its first
  binding, with an `embedding` column), as `nearest/4` hands it the
  flag: through the index, ordered by its expression
  (`Oneiroi.Apsu.Nearest.Order.distance/2`) and
  bounded by `fetch/1`; exactly, as it is, every distance computed.
  """
  @spec candidates(Ecto.Query.t(), Pgvector.t() | [float()], pos_integer(), boolean()) ::
          Ecto.Query.t()
  def candidates(query, _vector, _limit, false), do: query

  def candidates(query, vector, limit, true),
    do:
      from(x in query,
        order_by:
          fragment(
            "(?::halfvec(1536)) <=> ((?::vector)::halfvec(1536))",
            x.embedding,
            ^vector
          ),
        limit: ^fetch(limit)
      )

  @doc "How many candidates a read through the index takes for `limit` rows."
  @spec fetch(pos_integer()) :: pos_integer()
  def fetch(limit), do: limit * @margin

  defp approximate?(index, set) do
    usable?(index) and (is_nil(set) or set > Config.fetch!(:apsu, :nearest_exact_set))
  end

  @doc """
  Whether the background index `name` may be read (apsu#83): built and
  valid, with pgvector's iterative scans. Read once a node and kept until
  the background build forgets it on building the index (apsu#82).
  """
  @spec usable?(String.t()) :: boolean()
  def usable?(name) do
    case :persistent_term.get({__MODULE__, name}, nil) do
      nil ->
        found = found?(name)
        :persistent_term.put({__MODULE__, name}, found)
        found

      found ->
        found
    end
  end

  @doc "Forgets what `usable?/1` kept of `name`, so its next read asks again."
  @spec forget(String.t()) :: :ok
  def forget(name) do
    :persistent_term.erase({__MODULE__, name})
    :ok
  end

  defp found?(name), do: status(name) == :usable

  @doc """
  Why the background index `name` may or may not be read, asked of the
  database each call (`usable?/1` keeps its answer): `:usable`; or the
  check that fails first, `:old_pgvector` (no pgvector, or one without
  iterative scans), `:unbuilt` (no such index yet) or `:invalid` (left
  by a concurrent build that did not finish). A reader that must say why
  it could not use an index names the check from it (apsu#83).
  """
  @spec status(String.t()) :: :usable | :old_pgvector | :unbuilt | :invalid
  def status(name) do
    # Asked inside a bounded read, so in a savepoint of its own.
    %{rows: rows} =
      Repo.query!(
        "SELECT (SELECT e.extversion FROM pg_extension e WHERE e.extname = 'vector'), " <>
          "(SELECT i.indisvalid FROM pg_index i JOIN pg_class c ON c.oid = i.indexrelid WHERE c.relname = $1)",
        [name],
        savepoint()
      )

    [[version, valid]] = rows

    cond do
      not (is_binary(version) and iterative_scans?(version)) -> :old_pgvector
      is_nil(valid) -> :unbuilt
      valid -> :usable
      true -> :invalid
    end
  end

  @doc false
  def iterative_scans?(version) do
    case Version.parse(version) do
      {:ok, v} -> Version.compare(v, @iterative) != :lt
      :error -> false
    end
  end

  @doc """
  Runs `fun` with the index's scans iterative and as wide as `fetch`
  (pgvector 0.8), its statements planned for their own values and named
  `approximate`, set on the transaction it joins and put back after.
  """
  @spec scanning(pos_integer(), (-> result)) :: result when result: term()
  def scanning(fetch, fun) do
    with_settings(
      [
        {"hnsw.iterative_scan", "relaxed_order", "off"},
        {"hnsw.ef_search", "#{min(max(fetch, 40), 1000)}", "40"},
        @custom
      ],
      fn -> path(true, fun) end
    )
  end

  @doc """
  Runs `fun` under a statement timeout of `ms`, its statements planned
  for their own values, set on the transaction it joins and put back
  after. The timeout never runs past `APSU_NEAREST_CHECKOUT_MS` from the
  start of the checkout it joins, nor past a bound it runs inside
  (apsu#97). Each statement of a bounded read runs in a
  savepoint of its own (`savepoint/0`), and the read as a whole in one
  more, taken before its settings: a statement cancelled outside its own
  aborts only that savepoint, which is rolled back to, so the
  transaction is usable after either.
  """
  @spec timed(non_neg_integer(), (-> result)) :: result when result: term()
  def timed(ms, fun) do
    deadline = deadline(ms)
    outer = Process.put(@deadline, deadline)

    try do
      in_savepoint(fn ->
        with_settings([{"statement_timeout", left(deadline), "0"}, @custom], fun)
      end)
    after
      if outer, do: Process.put(@deadline, outer), else: Process.delete(@deadline)
    end
  end

  # When a bounded read must be done (apsu#97): `ms` from now, but never
  # past `APSU_NEAREST_CHECKOUT_MS` from the start of the checkout it
  # runs in, nor past a bound it runs inside.
  defp deadline(ms) do
    own = System.monotonic_time(:millisecond) + ms

    checkout =
      case Scope.since() do
        nil -> own
        since -> since + Config.fetch!(:apsu, :nearest_checkout_ms)
      end

    Enum.min([own, checkout, Process.get(@deadline, own)])
  end

  # `fun` in the bound's savepoint, when it joins a transaction (outside
  # one each statement is its own). Taken before the bound's settings, so
  # rolling back to it puts them back too. Released when the transaction
  # is usable after `fun`; rolled back to when a statement of it was
  # cancelled outside a savepoint of its own and aborted it, so the
  # transaction goes on with `fun`'s answer, and on a raise before the
  # raise goes on.
  defp in_savepoint(fun) do
    if Repo.in_transaction?() do
      Repo.query!("SAVEPOINT " <> @bound)

      try do
        fun.()
      rescue
        e ->
          back_to_bound()
          reraise e, __STACKTRACE__
      else
        value ->
          release_bound()
          value
      end
    else
      fun.()
    end
  end

  defp release_bound do
    Repo.query!("RELEASE SAVEPOINT " <> @bound)
  rescue
    e in Postgrex.Error ->
      if match?(%{postgres: %{code: :in_failed_sql_transaction}}, e),
        do: back_to_bound(),
        else: reraise(e, __STACKTRACE__)
  end

  # Run under whatever timeout is still in force, so tried again on a
  # cancel as a settings statement is.
  defp back_to_bound do
    settings!(fn -> Repo.query!("ROLLBACK TO SAVEPOINT " <> @bound) end)
    Repo.query!("RELEASE SAVEPOINT " <> @bound)
  end

  # What is left of `deadline` as a statement timeout: at least a
  # millisecond, since zero would be none.
  defp left(deadline), do: "#{max(deadline - System.monotonic_time(:millisecond), 1)}ms"

  # Each setting's value, read before it is set in the same statement
  # (the subquery is fenced so it is read first), and put back after.
  defp with_settings(settings, fun) do
    {names, values, defaults} =
      Enum.reduce(Enum.reverse(settings), {[], [], []}, fn {n, v, d}, {ns, vs, ds} ->
        {[n | ns], [v | vs], [d | ds]}
      end)

    %{rows: rows} =
      settings!(fn ->
        Repo.query!(
          "SELECT w.was, set_config(w.n, w.v, true) FROM (SELECT s.n, s.v, s.o, " <>
            "coalesce(nullif(current_setting(s.n, true), ''), s.d) AS was " <>
            "FROM unnest($1::text[], $2::text[], $3::text[]) WITH ORDINALITY AS s(n, v, d, o) OFFSET 0) w " <>
            "ORDER BY w.o",
          [names, values, defaults],
          savepoint()
        )
      end)

    was = Enum.map(rows, &hd/1)

    try do
      fun.()
    after
      put_back(names, was)
    end
  end

  # A transaction a cancel aborted cannot be set again: the bound's
  # savepoint around it puts these settings back as it is rolled back to
  # (`in_savepoint/1`), and the answer or the raise goes on.
  defp put_back(names, was) do
    settings!(fn ->
      Repo.query!(
        "SELECT set_config(s.n, s.v, true) FROM unnest($1::text[], $2::text[]) AS s(n, v)",
        [names, was],
        savepoint()
      )
    end)
  rescue
    e in DBConnection.TransactionError ->
      # A statement of the read ran outside a savepoint of its own: said,
      # so the statement is found, while the bound's rollback recovers.
      Logger.warning(
        "apsu: a bounded read's statement aborted its transaction outside a savepoint of its own; the bound's savepoint puts it back (apsu#83)",
        Oneiroi.Error.metadata(
          Error.caught(:apsu_nearest_timed_out, :apsu_nearest_transaction_aborted, e)
        )
      )

      :aborted
  end

  # A settings statement runs under whatever statement timeout is in
  # force, a bound's millisecond past its checkout included (apsu#97),
  # and a busy machine can cancel even one that cheap. Each runs in a
  # savepoint of its own, so a cancelled one leaves the transaction
  # usable, and is run again until it lands: a settings statement given
  # up on would leave the timeout set on everything after it. Each try
  # is a millisecond's statement at most, so the tries cost what a
  # single slow statement would.
  @settings_tries 50

  defp settings!(statement, tries \\ @settings_tries) do
    statement.()
  rescue
    e in Postgrex.Error ->
      if tries > 1 and match?(%{postgres: %{code: :query_canceled}}, e),
        do: settings!(statement, tries - 1),
        else: reraise(e, __STACKTRACE__)
  end

  @doc """
  A nearest read on a turn's path, bounded (apsu#83): `{:ok, fun.()}`, or
  `{:error, _}` (`apsu_nearest_timed_out`) when `APSU_NEAREST_TIMEOUT_MS`
  cancelled one of its statements. Its statements run in savepoints of
  their own, so the caller's transaction goes on.
  """
  @spec bounded((-> result)) :: {:ok, result} | {:error, Oneiroi.Error.t()}
        when result: term()
  def bounded(fun) do
    timed(Config.fetch!(:apsu, :nearest_timeout_ms), fn ->
      canceled(fun, &Error.caught(:apsu_nearest_timed_out, :apsu_nearest_read_timeout, &1))
    end)
  end

  @doc """
  `bounded/1`'s value, or `empty` when the timeout cancelled it, logged
  as a warning naming `what`, so the turn goes on without it (apsu#83).
  """
  @spec bounded((-> result), result, String.t()) :: result when result: term()
  def bounded(fun, empty, what) do
    case bounded(fun) do
      {:ok, value} ->
        value

      {:error, e} ->
        Logger.warning(
          "apsu: #{what} ran past its statement timeout (APSU_NEAREST_TIMEOUT_MS); the turn goes on without it (apsu#83)",
          Oneiroi.Error.metadata(e)
        )

        empty
    end
  end

  @doc """
  `{:ok, fun.()}`, or `{:error, error.(e)}` when the statement timeout
  cancelled a statement of it; any other database error is raised.
  """
  @spec canceled((-> result), (Postgrex.Error.t() -> Oneiroi.Error.t())) ::
          {:ok, result} | {:error, Oneiroi.Error.t()}
        when result: term()
  def canceled(fun, error) do
    {:ok, fun.()}
  rescue
    e in Postgrex.Error ->
      if match?(%{postgres: %{code: :query_canceled}}, e),
        do: {:error, error.(e)},
        else: reraise(e, __STACKTRACE__)
  end

  @doc "The Repo option a bounded read's statements run with: a savepoint of their own."
  @spec savepoint() :: keyword()
  def savepoint, do: [mode: :savepoint]
end

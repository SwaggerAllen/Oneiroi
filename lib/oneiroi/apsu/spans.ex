defmodule Oneiroi.Apsu.Spans do
  @moduledoc """
  Where the time goes (apsu#25, #26; the witness, 2026-11-13: "see which
  calls are taking so long and map them to sets of events").

  Two jobs, one set of telemetry handlers, attached at boot:

  - **Every export as one event** (apsu#25). Each boundary export
    already runs in a `:telemetry.span` named for its system and function
    (`defexport`); this re-emits each one's stop as
    `[:oneiroi, :apsu, :export]` with `component` and `function` tags,
    so one histogram covers every export and the dashboards need no list.

  - **The span collector** (apsu#26). A unit of work is a request (the
    router's dispatch), an Oban job or a brain turn. While one runs in a
    process, the process keeps its totals: the queries it ran, their time
    and the time each waited for a pool connection, and the time in each
    export. At its end it emits `[:oneiroi, :apsu, :span]` (the metrics
    read it) and, when it took `APSU_SPAN_SLOW_MS` or more, or falls in
    the `APSU_SPAN_SAMPLE_PERCENT` sample, hands a row to this process,
    which writes the rows in batches, off the request's path. A row
    carries the trace id, the same one stamped on every event the work
    dispatched (apsu#27), which is the join from a slow call to the
    events it caused. Work a unit starts in another process is not
    counted to it; a nested unit (a job's request) is counted to the
    outer one.

  - **Which statements** (apsu#81). Each query's telemetry carries the
    caller's stacktrace (the Repo's `stacktrace: true`); the unit keeps
    its `APSU_SPAN_STATEMENTS_KEPT` slowest statements, each with its
    time, its pool wait, its table, the first frame in our own code and
    the innermost export open, and every call site's count and time, of
    which the row keeps the costliest. A statement that errors is kept
    with its error's kind, and a fatal one (a cancel, a lost or timed-out
    connection) is logged with its call site. A statement whose read
    names its path on the log metadata (an approximate index or an exact
    scan) carries it, and a site's tally is kept apart by path (apsu#84).
    Never a parameter, never the SQL.
  """
  use GenServer

  require Logger

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Error
  alias Oneiroi.Apsu.Health
  alias Oneiroi.Apsu.Vault
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @key {__MODULE__, :span}
  @flush_ms 5_000
  @batch 500
  # The slowest exports a row keeps, by total time.
  @exports_kept 12
  # The call sites a unit tallies before the rest count as one, so a unit
  # that loops over generated code stays bounded (apsu#81).
  @sites_cap 200
  # The frames that wrap a statement rather than ask for it: the first
  # frame past them is the caller (apsu#81).
  @wrappers [Oneiroi.Repo, Oneiroi.Scope, __MODULE__]
  @stack_depth 20

  @roots [
    {[:phoenix, :router_dispatch], :http},
    {[:oban, :job], :job},
    {[:oneiroi, :brain, :turn], :turn}
  ]

  def start_link(_opts), do: GenServer.start_link(__MODULE__, :ok, name: :apsu_spans)

  # What is kept with no row set: every unit (the witness, 2026-11-13:
  # "while it's just Lily and maybe a sibling … it'll be much better data").
  @default_policy %{mode: "all", slow_ms: 250, sample_percent: 1}
  @modes ~w(all sample)
  @policy_key {__MODULE__, :policy}

  @impl GenServer
  def init(:ok) do
    # A raw statement's stack is taken under five frames of telemetry and
    # driver frames and a scope's transaction (apsu#81); at the VM's
    # default of eight its caller was cut off.
    old = :erlang.system_flag(:backtrace_depth, @stack_depth)
    if old > @stack_depth, do: :erlang.system_flag(:backtrace_depth, old)
    attach()
    load_policy()
    Process.send_after(self(), :flush, @flush_ms)
    {:ok, []}
  end

  @doc """
  What the collector keeps (apsu#26): `mode` "all", every unit a row; or
  "sample", a unit of `slow_ms` or more, a failed one, and
  `sample_percent` of the rest. The newest row the operator set, or every
  unit when none is.
  """
  @spec policy() :: map()
  def policy, do: :persistent_term.get(@policy_key, @default_policy)

  @doc "Sets what the collector keeps, with a note: a new row, in force at once on this node and within a minute on any other."
  @spec set_policy(String.t(), integer(), integer(), String.t(), String.t() | nil) ::
          :ok | {:error, Oneiroi.Error.t()}
  def set_policy(mode, slow_ms, percent, note, set_by) do
    if mode in @modes and is_integer(slow_ms) and slow_ms >= 0 and is_integer(percent) and
         percent in 0..100 and is_binary(note) and String.trim(note) != "" do
      Scope.platform(fn ->
        Repo.insert_all("apsu_span_policy", [
          %{
            mode: mode,
            slow_ms: slow_ms,
            sample_percent: percent,
            note: String.trim(note),
            set_by: set_by,
            set_at: Clock.now()
          }
        ])
      end)

      load_policy()
    else
      {:error, Error.new(:apsu_span_policy_invalid, :apsu_spans_policy_invalid)}
    end
  end

  @doc "Every policy set, newest first: what was kept when, by whom and why."
  @spec policies() :: [map()]
  def policies do
    Scope.platform(fn ->
      Repo.all(
        from(p in "apsu_span_policy",
          order_by: [desc: p.id],
          limit: 20,
          select: %{
            mode: p.mode,
            slow_ms: p.slow_ms,
            sample_percent: p.sample_percent,
            note: p.note,
            set_by: p.set_by,
            set_at: p.set_at
          }
        )
      )
    end)
  end

  defp load_policy do
    newest =
      case policies() do
        [p | _] -> Map.take(p, [:mode, :slow_ms, :sample_percent])
        [] -> @default_policy
      end

    :persistent_term.put(@policy_key, newest)
    :ok
  rescue
    # Before the table exists (a migration not yet run) the default holds.
    exception ->
      e = Error.caught(:apsu_spans_unwritten, :apsu_spans_policy_read_raised, exception)
      Logger.warning("apsu: the span policy was not read", Oneiroi.Error.metadata(e))
      :ok
  catch
    # The connection's owner gone mid-read arrives as an exit, not a raise.
    :exit, reason ->
      e = Error.caught(:apsu_spans_unwritten, :apsu_spans_policy_read_exited, reason)
      Logger.warning("apsu: the span policy was not read", Oneiroi.Error.metadata(e))
      :ok
  end

  @impl GenServer
  def terminate(_reason, rows) do
    detach()
    write(rows)
  end

  @impl GenServer
  def handle_cast({:row, row}, rows) do
    rows = [row | rows]
    if length(rows) >= @batch, do: {:noreply, write(rows)}, else: {:noreply, rows}
  end

  @impl GenServer
  def handle_info(:flush, rows) do
    Process.send_after(self(), :flush, @flush_ms)
    # Another node's change reaches this one within a minute.
    if rem(System.system_time(:second), 60) < div(@flush_ms, 1000), do: load_policy()
    {:noreply, write(rows)}
  end

  def handle_info(_other, rows), do: {:noreply, rows}

  # A failed write loses a batch of measurements, never the app: it is
  # logged and dropped.
  defp write([]), do: []

  defp write(rows) do
    Scope.platform(fn -> Repo.insert_all("apsu_span", Enum.reverse(rows)) end)
    []
  rescue
    exception ->
      e = Error.caught(:apsu_spans_unwritten, :apsu_spans_write_raised, exception)
      Logger.warning("apsu: span rows were not written", Oneiroi.Error.metadata(e))
      []
  catch
    # A connection lost mid-write (its pool's checkout timing out; under
    # the suite, the sandbox's owner ending) is an exit, not a raise, and
    # crashed the writer until 2026-12-03.
    :exit, reason ->
      e = Error.caught(:apsu_spans_unwritten, :apsu_spans_write_exited, reason)
      Logger.warning("apsu: span rows were not written", Oneiroi.Error.metadata(e))
      []
  end

  # ---- the handlers ----

  @doc false
  def attach do
    detach()
    :telemetry.attach_many({__MODULE__, :exports}, export_events(), &__MODULE__.export/4, nil)

    :telemetry.attach_many(
      {__MODULE__, :export_starts},
      export_starts(),
      &__MODULE__.export_started/4,
      nil
    )

    :telemetry.attach(
      {__MODULE__, :query},
      [:oneiroi, :apsu, :repo, :query],
      &__MODULE__.query/4,
      nil
    )

    :telemetry.attach(
      {__MODULE__, :dispatch},
      [:oneiroi, :apsu, :dispatch],
      &__MODULE__.dispatched/4,
      nil
    )

    for {prefix, kind} <- @roots do
      :telemetry.attach_many(
        {__MODULE__, kind},
        [prefix ++ [:start], prefix ++ [:stop], prefix ++ [:exception]],
        &__MODULE__.root/4,
        kind
      )
    end

    :ok
  end

  defp detach do
    fixed = [
      {__MODULE__, :exports},
      {__MODULE__, :export_starts},
      {__MODULE__, :query},
      {__MODULE__, :dispatch}
    ]

    for id <- fixed ++ Enum.map(@roots, &{__MODULE__, elem(&1, 1)}),
        do: :telemetry.detach(id)
  end

  # Every export's stop and exception, from the systems' own registries
  # and their subsystems' facades (apsu#93).
  defp export_events do
    for system <- Oneiroi.Boot.components(),
        component <- [system | subsystems(system)],
        function_exported?(component, :__oneiroi_exports__, 0),
        {name, _arity} <- component.__oneiroi_exports__(),
        suffix <- [:stop, :exception],
        uniq: true,
        do: [:oneiroi, component.slug(), name, suffix]
  end

  defp subsystems(system) do
    if function_exported?(system, :__oneiroi_subsystems__, 0),
      do: system.__oneiroi_subsystems__(),
      else: []
  end

  defp export_starts do
    for [:oneiroi, slug, name, :stop] <- export_events(), do: [:oneiroi, slug, name, :start]
  end

  # The exports open in the unit, innermost first, so a statement can say
  # which one asked for it (apsu#81).
  @doc false
  def export_started([:oneiroi, component, function, :start], _measurements, _meta, _config) do
    case Process.get(@key) do
      nil -> :ok
      span -> Process.put(@key, %{span | open: [{component, function} | span.open]})
    end
  end

  @doc false
  def export([:oneiroi, component, function, _stop], %{duration: duration}, _meta, _config) do
    # A subsystem's slug (`:"sunna/queue"`) is its system and subsystem,
    # so the metric's `component` stays the system (apsu#93).
    {system, subsystem} = Oneiroi.Subsystem.split(component)

    :telemetry.execute([:oneiroi, :apsu, :export], %{duration: duration}, %{
      component: system,
      subsystem: subsystem || :none,
      function: function
    })

    case Process.get(@key) do
      nil ->
        :ok

      span ->
        key = "#{component}.#{function}"
        ms = System.convert_time_unit(duration, :native, :microsecond) / 1000
        {total, count} = Map.get(span.exports, key, {0.0, 0})

        Process.put(@key, %{
          span
          | exports: Map.put(span.exports, key, {total + ms, count + 1}),
            open: close_export(span.open)
        })
    end
  end

  def export(_event, _measurements, _meta, _config), do: :ok

  # A unit that began inside an export sees its stop with nothing open.
  defp close_export([_ | rest]), do: rest
  defp close_export([]), do: []

  @doc false
  def query(_event, measurements, meta, _config) do
    span = Process.get(@key)
    error = error_kind(meta[:result])

    # Only a failed statement, or one inside a unit, reads its caller.
    if span != nil or error != nil do
      total = ms(measurements[:total_time])
      queue = ms(measurements[:queue_time])
      site = site(meta[:stacktrace] || own_stack())
      path = path(Logger.metadata()[:statement_path])
      if error != nil, do: failed_statement(error, site, meta[:source], total)

      if span != nil do
        Process.put(@key, %{
          span
          | db_count: span.db_count + 1,
            db_ms: span.db_ms + total,
            queue_ms: span.queue_ms + queue,
            sites: tally(span.sites, sited(site, path), total),
            slowest: keep(span, total, queue, {site, path}, meta[:source], error),
            failed: failed(span, total, queue, {site, path}, meta[:source], error)
        })
      end
    end

    :ok
  end

  # Raw SQL (`Repo.query/3`) carries no stack of its own: it is taken
  # here, under the telemetry and driver frames, which is why the VM's
  # backtrace depth is raised at boot.
  defp own_stack do
    {:current_stacktrace, stack} = Process.info(self(), :current_stacktrace)
    stack
  end

  # The first frame in our own code past the wrappers: the call site.
  # Ecto takes the stack at the Repo's entry, so the caller is near its
  # top. A frame is kept as a tuple; it becomes text only on the row.
  defp site([{module, function, arity, location} | rest]) when is_atom(module) do
    if ours?(module),
      do: {module, function, arity, location[:file], location[:line]},
      else: site(rest)
  end

  defp site([_ | rest]), do: site(rest)
  defp site(_none), do: nil

  defp ours?(module) when module in @wrappers, do: false

  defp ours?(module) do
    case Atom.to_string(module) do
      "Elixir.Oneiroi." <> _ -> true
      "Elixir.OneiroiWeb." <> _ -> true
      _ -> false
    end
  end

  # The path a statement's read took, as its caller named it on the
  # process's log metadata (apsu#84): a short lowercase word or nothing,
  # so no value of the caller's can ride on it.
  defp path(path) when is_binary(path) and byte_size(path) <= 32 do
    if Regex.match?(~r/\A[a-z][a-z_]*\z/, path), do: path, else: nil
  end

  defp path(_other), do: nil

  # A call site's tally is kept apart for each path its statements took.
  defp sited(site, nil), do: site
  defp sited(site, path), do: {:path, site, path}

  # An error's kind, never its message: a Postgres code, or how the
  # connection was lost (apsu#81).
  defp error_kind({:error, %{__struct__: Postgrex.Error, postgres: %{code: code}}})
       when is_atom(code),
       do: Atom.to_string(code)

  defp error_kind({:error, %{__struct__: DBConnection.ConnectionError, reason: reason}})
       when is_atom(reason),
       do: "connection_#{reason}"

  defp error_kind({:error, %{__struct__: module}}), do: inspect(module)
  defp error_kind({:error, _other}), do: "error"
  defp error_kind(_ok), do: nil

  # A statement the database cancelled or a connection lost is the unit's
  # end, and the log line that reports it names no app frame of its own:
  # this one names the call site, and the unit's later lines carry it. A
  # constraint refused is the caller's answer, recorded on the row alone.
  defp failed_statement(kind, site, source, total) do
    if kind == "query_canceled" or String.starts_with?(kind, "connection_") do
      at = site_text(site)

      metadata = [
        statement_error: kind,
        statement_site: at,
        statement_source: source,
        statement_ms: round(total)
      ]

      Logger.metadata(metadata)

      Logger.warning(
        "apsu: a statement failed (#{kind}) at #{at || "no app frame"} on #{source || "?"} after #{round(total)} ms",
        metadata
      )
    end

    :ok
  end

  defp tally(sites, site, total) do
    key = if map_size(sites) < @sites_cap or Map.has_key?(sites, site), do: site, else: :other

    case sites do
      %{^key => {count, ms}} -> %{sites | key => {count + 1, ms + total}}
      _ -> Map.put(sites, key, {1, total})
    end
  end

  # The slowest, ascending, at most `kept`: a statement past the fastest
  # kept, or one while there is room, takes a place.
  defp keep(%{slowest: slowest, kept: kept, open: open}, total, queue, site, source, error) do
    cond do
      kept == 0 ->
        slowest

      length(slowest) < kept ->
        insert(slowest, {total, queue, site, source, open_export(open), error})

      total > elem(hd(slowest), 0) ->
        insert(tl(slowest), {total, queue, site, source, open_export(open), error})

      true ->
        slowest
    end
  end

  defp insert([head | rest], entry) when elem(head, 0) < elem(entry, 0),
    do: [head | insert(rest, entry)]

  defp insert(list, entry), do: [entry | list]

  # The last `kept` statements that errored, newest first.
  defp failed(span, _total, _queue, _site, _source, nil), do: span.failed

  defp failed(span, total, queue, site, source, error),
    do:
      Enum.take(
        [{total, queue, site, source, open_export(span.open), error} | span.failed],
        span.kept
      )

  defp open_export([innermost | _]), do: innermost
  defp open_export([]), do: nil

  @doc false
  def dispatched(_event, _measurements, %{events: names}, _config) do
    case Process.get(@key) do
      nil ->
        :ok

      span ->
        events =
          Enum.reduce(names, span.events, fn n, acc -> Map.update(acc, n, 1, &(&1 + 1)) end)

        Process.put(@key, %{span | events: events})
    end
  end

  def dispatched(_event, _measurements, _meta, _config), do: :ok

  @doc false
  def root(event, measurements, meta, kind) do
    case List.last(event) do
      :start -> start(kind, meta)
      :stop -> stop(kind, measurements, false)
      :exception -> stop(kind, measurements, true)
    end
  end

  # A unit already running in this process keeps the count: the inner
  # one's work is the outer one's.
  # Only common delivery on an ordinary shared turn. Do not attach
  # arbitrary metadata, adapter names, user-defined kinds or raw hashes.
  def common_delivery(ref, route, adapter, runtime, us, injections)
      when route in [:platform, :adapter, :runner] and is_integer(us) do
    {items, bytes} = delivered_section(injections)

    report = %{
      lane: "common",
      route: route,
      turn: Vault.recall_digest(ref),
      adapter: Vault.recall_digest(adapter || ""),
      runtime: runtime_name(runtime),
      count: length(items),
      kinds: Enum.frequencies_by(items, &family/1),
      tokens: div(byte_size(bytes) + 3, 4),
      us: us,
      ms: div(us, 1000),
      digest: Vault.recall_digest(bytes)
    }

    :telemetry.execute([:oneiroi, :apsu, :common_delivery], %{duration_us: us}, report)

    case Process.get(@key) do
      nil -> :ok
      span -> Process.put(@key, Map.put(span, :recall, report))
    end

    :ok
  rescue
    exception ->
      error = Error.caught(:apsu_spans_unwritten, :apsu_spans_common_delivery_raised, exception)

      Logger.warning(
        "apsu: common delivery measurement unavailable",
        Oneiroi.Error.metadata(error)
      )

      :ok
  end

  defp delivered_section(injections) do
    case Enum.find(injections, &(&1.label == "index" and is_list(&1[:common]))) do
      nil -> {[], ""}
      section -> {section.common, section.text || ""}
    end
  end

  defp runtime_name(name) when name in ~w(claude-code codex openclaw platform), do: name
  defp runtime_name(name), do: Vault.recall_digest(name || "")

  defp family(%{target: target}) do
    case String.split(target, "/", parts: 2) do
      [kind, _] when kind in ~w(bookmark journal scenes position letter transcript) -> kind
      _ -> "document"
    end
  end

  defp start(kind, meta) do
    if is_nil(Process.get(@key)) do
      fresh_trace(kind)

      Process.put(@key, %{
        kind: kind,
        name: name(kind, meta),
        subject: subject(kind, meta),
        depth: 1,
        db_count: 0,
        db_ms: 0.0,
        queue_ms: 0.0,
        exports: %{},
        events: %{},
        kept: statements_kept(),
        slowest: [],
        failed: [],
        sites: %{},
        open: []
      })
    else
      Process.put(@key, Map.update!(Process.get(@key), :depth, &(&1 + 1)))
    end
  end

  defp stop(_kind, measurements, failed?) do
    case Process.get(@key) do
      %{depth: depth} = span when depth > 1 ->
        Process.put(@key, %{span | depth: depth - 1})

      %{} = span ->
        Process.delete(@key)

        Logger.metadata(
          statement_error: nil,
          statement_site: nil,
          statement_source: nil,
          statement_ms: nil
        )

        finish(span, ms(measurements[:duration]), failed?)

      nil ->
        :ok
    end
  end

  defp finish(span, duration_ms, failed?) do
    :telemetry.execute(
      [:oneiroi, :apsu, :span],
      %{
        duration_ms: duration_ms,
        db_ms: span.db_ms,
        queue_ms: span.queue_ms,
        db_count: span.db_count
      },
      %{kind: span.kind, name: span.name}
    )

    # Every unit counts to the public hour (apsu#29), kept as a row or not.
    Health.tick(span, duration_ms, failed?)

    %{mode: mode, slow_ms: slow_ms, sample_percent: percent} = policy()
    slow? = duration_ms >= slow_ms
    sampled? = mode == "sample" and not slow? and :rand.uniform(100) <= percent

    if mode == "all" or slow? or sampled? or failed?,
      do: GenServer.cast(:apsu_spans, {:row, row(span, duration_ms, failed?, sampled?)})
  rescue
    # Measuring must never fail the work it measures.
    exception ->
      e = Error.caught(:apsu_spans_unwritten, :apsu_spans_finish_raised, exception)
      Logger.warning("apsu: a span was not measured", Oneiroi.Error.metadata(e))
      :ok
  end

  defp row(span, duration_ms, failed?, sampled?) do
    exports =
      span.exports
      |> Enum.sort_by(fn {_key, {total, _count}} -> -total end)
      |> Enum.take(@exports_kept)
      |> Map.new(fn {key, {total, count}} -> {key, %{"ms" => round(total), "count" => count}} end)

    %{
      at: Clock.now(),
      kind: Atom.to_string(span.kind),
      name: span.name,
      subject_id: span.subject,
      trace_id: Logger.metadata() |> Keyword.get(:trace_id) |> trace(),
      duration_ms: round(duration_ms),
      db_count: span.db_count,
      db_ms: round(span.db_ms),
      queue_ms: round(span.queue_ms),
      exports: if(span[:recall], do: Map.put(exports, "recall", span.recall), else: exports),
      events: span.events,
      statements: statements(span),
      failed: failed?,
      sampled: sampled?
    }
  end

  # What the row says about its statements (apsu#81): the slowest, the
  # failed and the costliest call sites, each bounded by `kept`.
  defp statements(%{kept: kept} = span) do
    sites =
      span.sites
      |> Enum.sort_by(fn {_site, {_count, total}} -> -total end)
      |> Enum.take(kept)
      |> Enum.map(fn {site, {count, total}} -> tallied(site, count, total) end)

    %{
      "slowest" => span.slowest |> Enum.reverse() |> Enum.map(&statement/1),
      "failed" => Enum.map(span.failed, &statement/1),
      "sites" => sites
    }
  end

  defp tallied({:path, site, path}, count, total),
    do: Map.put(tallied(site, count, total), "path", path)

  defp tallied(site, count, total),
    do: %{"site" => site_text(site), "count" => count, "ms" => round(total)}

  defp statement({total, queue, {site, path}, source, export, error}) do
    entry = %{
      "ms" => round(total),
      "queue_ms" => round(queue),
      "source" => source,
      "site" => site_text(site),
      "export" => export_text(export),
      "error" => error
    }

    if path, do: Map.put(entry, "path", path), else: entry
  end

  defp site_text(nil), do: nil
  defp site_text(:other), do: "other"

  defp site_text({module, function, arity, file, line}),
    do: "#{inspect(module)}.#{function}/#{arity} #{file}:#{line}"

  defp export_text(nil), do: nil
  defp export_text({component, function}), do: "#{component}.#{function}"

  # Read once a unit, at its start, never a query.
  defp statements_kept, do: Oneiroi.Config.fetch!(:apsu, :span_statements_kept)

  # A request or a turn is a trace of its own (apsu#27): without this a
  # keep-alive connection's process carried the last request's trace id
  # into the next, since the first export of a process sets it and nothing
  # cleared it. A job keeps the trace its enqueuer handed it.
  defp fresh_trace(:job), do: :ok

  defp fresh_trace(_kind),
    do: Logger.metadata(trace_id: 8 |> :crypto.strong_rand_bytes() |> Base.encode16(case: :lower))

  defp trace(nil), do: nil
  defp trace(id), do: to_string(id)

  defp name(:http, meta) do
    method = meta |> Map.get(:conn, %{}) |> Map.get(:method, "")
    "#{method} #{Map.get(meta, :route, "?")}"
  end

  defp name(:job, %{job: %{worker: worker}}), do: worker
  defp name(:turn, meta), do: "turn #{Map.get(meta, :kind) || "?"}"
  defp name(kind, _meta), do: Atom.to_string(kind)

  # The resident a unit served, when it says: a route's :id, a job's
  # resident_id, a turn's resident.
  defp subject(:http, %{conn: %{path_params: %{"id" => id}}}), do: uuid(id)
  defp subject(:job, %{job: %{args: %{"resident_id" => id}}}), do: uuid(id)
  defp subject(:turn, %{resident_id: id}), do: uuid(id)
  defp subject(_kind, _meta), do: nil

  defp uuid(id) when is_binary(id) do
    case Ecto.UUID.dump(id) do
      {:ok, binary} -> binary
      :error -> nil
    end
  end

  defp uuid(_id), do: nil

  defp ms(nil), do: 0.0
  defp ms(native), do: System.convert_time_unit(native, :native, :microsecond) / 1000
end

defmodule Oneiroi.Apsu.SpansTest do
  @moduledoc """
  Where the time goes (apsu#25 to #28): a unit of work's totals (its
  queries, their time and pool wait, its exports, the events it
  dispatched) kept as a row when slow, read back by name and summarised;
  every export one histogram; every event stamped with its trace id; the
  scrape closed without its token.
  """
  # Sync: the span collector is one process for the whole node, owned by no test.
  use OneiroiWeb.ConnCase, async: false

  import ExUnit.CaptureLog

  alias Commanded.Middleware.Pipeline
  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Spans
  alias Oneiroi.Commanded.Middleware.Actor, as: Middleware
  alias Oneiroi.Fixtures

  defmodule Ping do
    use Oneiroi.Command, fields: [:id]
  end

  # Known call sites for the statements a unit keeps (apsu#81). Each
  # statement is followed by `:ok`: a call in tail position leaves no
  # frame, and its site is then the nearest caller that is not one.
  defmodule Sites do
    @moduledoc false
    import Ecto.Query, only: [from: 2]

    alias Oneiroi.Repo
    alias Oneiroi.Scope

    def slow do
      Scope.platform(fn ->
        Repo.query!("SELECT pg_sleep(0.06), $1::text", ["canary-5521"])
        :ok
      end)
    end

    def table do
      Scope.platform(fn ->
        Repo.all(from(p in "apsu_span_policy", select: p.id, limit: 1))
        :ok
      end)
    end

    # A statement whose caller names its path (apsu#84), and one whose
    # path is no short lowercase word, which the row drops.
    def pathed(path) do
      Logger.metadata(statement_path: path)

      Scope.platform(fn ->
        Repo.all(from(p in "apsu_span_policy", select: p.id, limit: 1))
        :ok
      end)
    after
      Logger.metadata(statement_path: nil)
    end

    # Cancelled by the database (57014), as a statement past its timeout
    # is; the savepoint keeps the scope's transaction usable after it.
    def cancelled do
      Scope.platform(fn ->
        Repo.query!("SAVEPOINT cancelled")
        Repo.query!("SET LOCAL statement_timeout = 20")
        result = Repo.query("SELECT pg_sleep(0.5)")
        Repo.query!("ROLLBACK TO SAVEPOINT cancelled")
        result
      end)
    end
  end

  setup do
    :ok
  end

  defp native(ms), do: System.convert_time_unit(ms, :millisecond, :native)

  # The collector writes from its own process every few seconds; a test
  # asks it to write now.
  defp flush do
    send(:apsu_spans, :flush)
    :sys.get_state(:apsu_spans)
  end

  test "a slow request keeps its totals, exports and events, read back slowest first and summarised" do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)

    # The collector's handlers are called as telemetry would call them;
    # executing the router's own events would reach Phoenix's handlers
    # with a conn they cannot read.
    Spans.root(
      [:phoenix, :router_dispatch, :start],
      %{},
      %{
        conn: %{method: "GET", path_params: %{"id" => resident.id}},
        route: "/v1/residents/:id/slow"
      },
      :http
    )

    # Work inside it: an export (with its queries) and a dispatch's events.
    _ = Oneiroi.Brain.needs_you(resident.id)

    :telemetry.execute([:oneiroi, :apsu, :dispatch], %{count: 2}, %{
      events: ["WorkAdded", "WorkAdded"]
    })

    Spans.root([:phoenix, :router_dispatch, :stop], %{duration: native(1_200)}, %{}, :http)
    flush()

    assert [row] = Oneiroi.Apsu.spans(%{name: "/slow"})
    assert row.kind == "http"
    assert row.name == "GET /v1/residents/:id/slow"
    assert row.subject_id == resident.id
    assert row.duration_ms == 1_200
    assert row.db_count > 0
    assert %{"brain.needs_you" => %{"count" => 1}} = row.exports
    assert row.events == %{"WorkAdded" => 2}
    assert is_binary(row.trace_id)

    assert [%{name: "GET /v1/residents/:id/slow", rows: 1, p95_ms: 1_200}] =
             Enum.filter(Oneiroi.Apsu.span_summary(%{}), &(&1.name =~ "/slow"))
  end

  defp unit(route, fun) do
    Spans.root(
      [:phoenix, :router_dispatch, :start],
      %{},
      %{route: route, conn: %{method: "GET"}},
      :http
    )

    fun.()
    Spans.root([:phoenix, :router_dispatch, :stop], %{duration: native(1_500)}, %{}, :http)
    flush()
    [row] = Oneiroi.Apsu.spans(%{name: route})
    row
  end

  test "a unit keeps its slowest statements with their call site and table, never a parameter or the SQL (apsu#81)" do
    row =
      unit("/statements-slow", fn ->
        for _ <- 1..5, do: Sites.table()
        Sites.slow()
      end)

    %{"slowest" => [slowest | _] = kept, "sites" => sites, "failed" => []} = row.statements
    assert length(kept) <= 8
    assert slowest["ms"] >= 60

    assert slowest["site"] =~
             "Oneiroi.Apsu.SpansTest.Sites.-slow/0-fun-0-/0 test/oneiroi/apsu/spans_test.exs:"

    assert slowest["source"] == nil
    assert slowest["error"] == nil

    assert Enum.any?(
             kept,
             &(&1["source"] == "apsu_span_policy" and &1["site"] =~ "Sites.-table/0")
           )

    # The slowest are the slowest, descending.
    assert Enum.map(kept, & &1["ms"]) == Enum.sort(Enum.map(kept, & &1["ms"]), :desc)

    # Five calls from one site are one tally; its scope's own statements
    # count to the caller of the scope, never to the scope.
    assert %{"count" => 5} = Enum.find(sites, &(&1["site"] =~ "Sites.-table/0-fun-0-/0"))
    assert Enum.any?(sites, &(&1["site"] =~ "Oneiroi.Apsu.SpansTest.-test a unit keeps"))
    refute Enum.any?(sites, &(&1["site"] =~ "Oneiroi.Scope."))
    assert Enum.map(sites, & &1["ms"]) == Enum.sort(Enum.map(sites, & &1["ms"]), :desc)

    encoded = Jason.encode!(row)
    refute encoded =~ "canary-5521"
    refute encoded =~ "pg_sleep"
    refute encoded =~ "SELECT"
  end

  test "a statement names the path its caller gave it, apart in the tally, and never another value (apsu#84)" do
    row =
      unit("/statements-path", fn ->
        Sites.pathed("approximate")
        Sites.pathed("approximate")
        Sites.pathed("exact")
        Sites.pathed("x'); DROP TABLE apsu_span; --")
        Sites.table()
      end)

    %{"slowest" => kept, "sites" => sites} = row.statements
    pathed = Enum.filter(kept, &(&1["site"] =~ "Sites.-pathed/1"))

    assert [_ | _] = pathed
    assert Enum.all?(pathed, &(&1["path"] in [nil, "approximate", "exact"]))

    refute Enum.any?(kept, &(&1["site"] =~ "Sites.-table/0" and Map.has_key?(&1, "path")))

    assert %{"count" => 2} =
             Enum.find(sites, &(&1["site"] =~ "Sites.-pathed/1" and &1["path"] == "approximate"))

    assert %{"count" => 1} =
             Enum.find(sites, &(&1["site"] =~ "Sites.-pathed/1" and &1["path"] == "exact"))

    assert %{"count" => 1} =
             Enum.find(sites, &(&1["site"] =~ "Sites.-pathed/1" and not Map.has_key?(&1, "path")))

    refute Jason.encode!(row) =~ "DROP"
  end

  test "a statement the database cancels is kept with its kind and logged with its call site (apsu#81)" do
    log =
      capture_log(fn ->
        row = unit("/statements-cancelled", fn -> {:error, _} = Sites.cancelled() end)
        send(self(), {:row, row})
      end)

    assert_received {:row, row}
    assert [failed] = row.statements["failed"]
    assert failed["error"] == "query_canceled"
    assert failed["site"] =~ "Sites.-cancelled/0-fun-0-/0"
    assert Enum.any?(row.statements["slowest"], &(&1["error"] == "query_canceled"))

    assert log =~
             "apsu: a statement failed (query_canceled) at Oneiroi.Apsu.SpansTest.Sites.-cancelled/0"

    assert log =~ "statement_error=query_canceled"
    # The unit's end clears what it set.
    assert Logger.metadata()[:statement_error] == nil
  end

  test "a statement inside an export names the export open, and the ops read returns the statements",
       %{conn: conn} do
    Process.put(Oneiroi.Gaia.Door, "platform-test-#{System.unique_integer([:positive])}")
    founder = Fixtures.account!()
    resident = Fixtures.resident!(founder)

    row = unit("/statements-export", fn -> Oneiroi.Brain.needs_you(resident.id) end)
    # Each statement names the innermost export open when it ran.
    assert Enum.all?(row.statements["slowest"], &is_binary(&1["export"]))

    {:ok, token, _} = Oneiroi.Gaia.issue_token(founder.id, "t", Actor.new(:witness, founder.id))

    assert [read] =
             conn
             |> put_req_header("authorization", "Bearer " <> token)
             |> get("/v1/ops/spans", %{name: "/statements-export"})
             |> json_response(200)

    assert %{"slowest" => [%{"site" => site} | _], "sites" => [_ | _], "failed" => []} =
             read["statements"]

    assert site =~ "Oneiroi."
  end

  test "a fast request outside the sample is not kept, and a nested unit counts to the outer one" do
    Spans.root(
      [:phoenix, :router_dispatch, :start],
      %{},
      %{route: "/fast", conn: %{method: "GET"}},
      :http
    )

    Spans.root([:oban, :job, :start], %{}, %{job: %{worker: "Inner", args: %{}}}, :job)
    Spans.root([:oban, :job, :stop], %{duration: native(5)}, %{}, :job)
    # Still inside the outer unit.
    assert Process.get({Oneiroi.Apsu.Spans, :span}).name == "GET /fast"
    Spans.root([:phoenix, :router_dispatch, :stop], %{duration: native(1)}, %{}, :http)
    flush()

    # The sample is 1%: a single fast row is almost always dropped, never a slow one.
    assert Oneiroi.Apsu.spans(%{name: "Inner"}) == []
  end

  test "every event a dispatch writes carries the trace id of the work that dispatched it (apsu#27)" do
    Logger.metadata(trace_id: "feedc0de")

    pipeline = %Pipeline{
      command: %Ping{actor: Actor.platform(), at: DateTime.utc_now(), id: "x"},
      metadata: %{}
    }

    assert %Pipeline{metadata: %{"trace_id" => "feedc0de"}} = Middleware.before_dispatch(pipeline)
  after
    Logger.metadata(trace_id: nil)
  end

  test "every export lands in one histogram, and /metrics is closed without its token", %{
    conn: conn
  } do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness)
    _ = Oneiroi.Brain.needs_you(resident.id)

    text = PromEx.get_metrics(OneiroiWeb.Metrics)

    assert text =~
             ~s(oneiroi_export_duration_milliseconds_bucket{component="brain",function="needs_you")

    # The Repo's queries reach PromEx's Ecto plugin under the slug-spine
    # prefix (apsu#32): Grafana saw no oneiroi_prom_ex_ecto_* series while
    # the prefix was set at runtime only.
    assert text =~ "oneiroi_prom_ex_ecto_repo_query_total_time_milliseconds_bucket"

    assert conn |> get("/metrics") |> response(404)
  end

  test "negative 32a common delivery reports survive the ops read without words or identifiers" do
    secret = "secret-canary-8812"

    section = %{
      label: "index",
      text: secret,
      common: [%{target: secret <> "/1", origins: [secret]}]
    }

    for runtime <- ["codex", "claude-code", "openclaw", secret] do
      Spans.root([:phoenix, :router_dispatch, :start], %{}, %{route: "/recall-check"}, :http)
      :ok = Oneiroi.Apsu.common_delivery(secret, :adapter, secret, runtime, 123, [section])
      Spans.root([:phoenix, :router_dispatch, :stop], %{duration: native(1200)}, %{}, :http)
    end

    flush()
    rows = Oneiroi.Apsu.spans(%{name: "/recall-check"})
    assert length(rows) == 4
    refute Jason.encode!(rows) =~ secret
    reports = Enum.map(rows, & &1.exports["recall"])
    assert [_] = Enum.uniq_by(reports, & &1["digest"])

    for report <- reports do
      assert %{"us" => 123, "lane" => "common", "count" => 1, "kinds" => %{"document" => 1}} =
               report

      assert byte_size(report["digest"]) == 64
      refute Map.has_key?(report, "private")
    end
  end

  test "negative 32a a malformed section cannot leak through measurement failures" do
    canary = "measurement-secret-8812"

    log =
      capture_log(fn ->
        assert :ok =
                 Oneiroi.Apsu.common_delivery(canary, :runner, canary, canary, 9, [
                   %{text: canary}
                 ])
      end)

    assert log =~ "common delivery measurement unavailable"
    refute log =~ canary
  end
end

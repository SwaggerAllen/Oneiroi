defmodule OneiroiWeb.OpsController do
  @moduledoc """
  The ops read surface (apsu#23; design/logging-and-alerting.md step 1):
  facts about what failed and what has stopped happening, never content.

  - `GET /v1/ops/failures`, the operator's: the in-process failure ring
    (`Oneiroi.Apsu.Ops`), narrowed by kind, site, component or trace id,
    and the jobs Oban discarded in the last day. Platform-wide, so a
    super admin's alone.
  - `GET /v1/ops/subscriptions`, the operator's: each subscription's lag
    behind the log's head (apsu#40), so a catch-up is seen as information.
  - `GET /v1/residents/:id/ops/heartbeats`, the witness's: when each
    thing that always happens for this resident last did, against how
    often it should, read from the records where they already are
    (backup, free time, rounds) and the adapters' last asks of `/waiting`.
    A heartbeat interprets nothing; it says "this has not happened".
  """
  use OneiroiWeb, :controller

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Ops
  alias OneiroiWeb.Params
  alias OpenApiSpex.Schema

  tags(["ops"])

  plug(
    :operator
    when action in [
           :failures,
           :spans,
           :span_summary,
           :subscriptions,
           :nearest,
           :storage,
           :queue,
           :pull_tasks,
           :raise_item,
           :close_item,
           :record_work_consent
         ]
  )

  # Every resident, and a resident's snapshot, are the operator's
  # (apsu#52, #53), refused by the contract's kind.
  plug(:snapshot_operator when action in [:residents, :verify_snapshot, :rebuild_snapshot])

  # A resident's letters folded again are the operator's too (apsu#54).
  plug(:letters_operator when action in [:verify_letters, :rebuild_letters])

  # Closing is the operator's own act: an ops token raises, never closes.
  plug(:by_hand when action in [:close_item])

  # Recording a yes she gave is the operator's own act too (sunna/work#3).
  plug(:by_hand when action in [:record_work_consent])

  plug(
    OneiroiWeb.Plugs.Witnessed,
    [site: :agathos_daimon_web_ops_not_witnessed] when action in [:heartbeats]
  )

  @hour 3600

  operation(:failures,
    summary:
      "The last warnings and errors the platform logged, as facts (when, level, component, kind, site, cause, trace id, the message trimmed and scrubbed), and the jobs discarded in the last day",
    parameters: [
      kind: [in: :query, type: :string],
      site: [in: :query, type: :string],
      component: [in: :query, type: :string],
      trace_id: [in: :query, type: :string]
    ],
    responses: [ok: {"failures", "application/json", %Schema{type: :object}}]
  )

  def failures(conn, params) do
    filters = %{
      error_kind: params["kind"],
      error_site: params["site"],
      component: params["component"],
      trace_id: params["trace_id"]
    }

    since = DateTime.add(Clock.now(), -24 * @hour, :second)
    json(conn, %{failures: Ops.failures(filters), discarded_jobs: Ops.discarded_jobs(since)})
  end

  operation(:spans,
    summary:
      "The slowest requests, jobs and turns in a window (apsu#28): each with its time, its time in queries and waiting for a database connection, its slowest exports, the events it dispatched, its statements (apsu#81: the slowest, the failed and the costliest call sites, each with time, pool wait, table, call site and the export open; never a parameter or the SQL), the resident it served and its trace id; never content",
    parameters: [
      hours: [
        in: :query,
        type: :integer,
        description: "the window, 1 to 720 hours back; 24 by default"
      ],
      name: [in: :query, type: :string, description: "a phrase of the route, worker or turn"],
      kind: [in: :query, type: :string, description: "http, job or turn"],
      subject: [in: :query, type: :string, description: "a resident id"],
      trace_id: [in: :query, type: :string],
      min_ms: [in: :query, type: :integer],
      limit: [in: :query, type: :integer, description: "at most 500; 100 by default"]
    ],
    responses: [ok: {"spans", "application/json", %Schema{type: :array}}]
  )

  def spans(conn, params) do
    json(
      conn,
      Oneiroi.Apsu.spans(%{
        hours: int(params["hours"]),
        name: params["name"],
        kind: params["kind"],
        subject: params["subject"],
        trace_id: params["trace_id"],
        min_ms: int(params["min_ms"]),
        limit: int(params["limit"])
      })
    )
  end

  operation(:span_summary,
    summary:
      "The span rows by unit of work in a window (apsu#28): how many, p50, p95 and longest, mean time in queries, waiting for a connection and queries run, slowest p95 first",
    parameters: [hours: [in: :query, type: :integer]],
    responses: [ok: {"summary", "application/json", %Schema{type: :array}}]
  )

  def span_summary(conn, params),
    do: json(conn, Oneiroi.Apsu.span_summary(%{hours: int(params["hours"])}))

  operation(:subscriptions,
    summary:
      "How far each subscription is behind the log (apsu#40): the store's last event number, and each handler's and projection's position and lag, the furthest behind first. Information, never a gate: /health does not read it",
    responses: [ok: {"the lag", "application/json", %Schema{type: :object}}]
  )

  def subscriptions(conn, _params) do
    case Oneiroi.Apsu.subscription_lag() do
      {:ok, report} -> json(conn, report)
      {:error, e} -> error(conn, 503, e)
    end
  end

  operation(:nearest,
    summary:
      "Why a resident's nearest read is slow (apsu#85): the plans of the statements the read issues, explained with ANALYZE and BUFFERS under her scope and the read's settings, her own latest vector the query, read on the server and never returned; node types, index names, rows, timings and buffers alone; the path the node takes, the index's size, validity and reads, the table's sizes and statistics and the settings in force. Never a vector, a parameter or a row's content. Refusals: not_an_operator, ops_no_such_resident, kumbukumbu_diagnostic_kind_unknown",
    parameters: [
      resident: [in: :query, type: :string, description: "a resident id"],
      kind: [in: :query, type: :string, description: "passage, the one read explained today"]
    ],
    responses: [ok: {"the diagnostic", "application/json", %Schema{type: :object}}]
  )

  def nearest(conn, params) do
    with :ok <- diagnosed_resident(params["resident"]),
         {:ok, report} <-
           Oneiroi.Kumbukumbu.nearest_diagnostic(params["resident"], params["kind"]) do
      json(conn, report)
    else
      :no_such_resident ->
        problem(
          conn,
          404,
          :ops_no_such_resident,
          :web_ops_nearest_no_resident,
          "no resident stands on that id"
        )

      {:error, e} ->
        error(conn, 422, e)
    end
  end

  defp diagnosed_resident(id) when is_binary(id) do
    if Regex.match?(~r/\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/i, id),
      do: letters_resident(id),
      else: :no_such_resident
  end

  defp diagnosed_resident(_id), do: :no_such_resident

  operation(:storage,
    summary:
      "Where the database's disk goes (apsu#85): every table's total, heap, index and TOAST sizes, live and dead tuples, last vacuum and analyze, planner estimate and autovacuum options; the database's size and counter reset; WAL and replication-slot retention where readable; vacuums running; sessions by state with the oldest open transaction; the autovacuum settings. Sizes and counts only, never a row's content",
    responses: [ok: {"the storage picture", "application/json", %Schema{type: :object}}]
  )

  def storage(conn, _params), do: json(conn, Oneiroi.Apsu.storage())

  operation(:queue,
    summary:
      "The operator's queue (apsu#31): what waits on the person running the platform, the open items oldest first and the last twenty closed",
    responses: [ok: {"the queue", "application/json", %Schema{type: :object}}]
  )

  def queue(conn, _params), do: json(conn, Oneiroi.Apsu.operator_queue())

  @max_pulls 300

  operation(:pull_tasks,
    summary:
      "The house tasks holding each pull request (apsu#100), for the release pull request's changelog: for each citation asked, in the order asked, its full form and the tasks holding it on a step, each its number and title and nothing more; none when no task holds it. Refusals: not_an_operator, ops_pull_citation_invalid",
    parameters: [
      prs: [
        in: :query,
        type: :string,
        required: true,
        description:
          "pull request citations, comma-separated, at most 300: github/<owner>/<repo>:pr/<n>, its address or github:pr/<n>"
      ]
    ],
    responses: [ok: {"the pulls", "application/json", %Schema{type: :object}}]
  )

  def pull_tasks(conn, params) do
    case pulls(params["prs"]) do
      {:ok, pulls} ->
        rows = Oneiroi.Sunna.queue_tasks_holding(pulls, Oneiroi.Brain.pulls_repo())
        json(conn, %{pulls: Enum.map(pulls, &held(&1, rows))})

      {:refused, meaning} ->
        conn
        |> problem(422, :ops_pull_citation_invalid, :web_ops_pull_citation_invalid, meaning)
    end
  end

  # Each citation in its full form (sunna#212), in the order asked.
  defp pulls(prs) when is_binary(prs) do
    cites =
      prs |> String.split(",", trim: true) |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == ""))

    cond do
      cites == [] -> {:refused, "name at least one pull request in prs"}
      length(cites) > @max_pulls -> {:refused, "at most #{@max_pulls} pull requests a call"}
      true -> parse_pulls(cites, Oneiroi.Brain.pulls_repo())
    end
  end

  defp pulls(_prs), do: {:refused, "name at least one pull request in prs"}

  defp parse_pulls(cites, own) do
    Enum.reduce_while(cites, {:ok, []}, fn c, {:ok, acc} ->
      case Oneiroi.Ref.pull_request(c, own) do
        {:ok, %{full: full}} -> {:cont, {:ok, [full | acc]}}
        :error -> {:halt, {:refused, "#{inspect(c)} is no pull request's citation"}}
      end
    end)
    |> case do
      {:ok, acc} -> {:ok, acc |> Enum.reverse() |> Enum.uniq()}
      refused -> refused
    end
  end

  defp held(pr, rows) do
    tasks =
      for(r <- rows, r.pr == pr, do: %{task: r.task, title: r.title})
      |> Enum.uniq_by(& &1.task)
      |> Enum.sort_by(& &1.task)

    %{pr: pr, tasks: tasks}
  end

  operation(:raise_item,
    summary:
      "Raise an item on the operator's queue (apsu#31): what is needed, why, links, and an optional key that keeps it single while open; the ops token's one write",
    request_body:
      {"the item", "application/json",
       %Schema{
         type: :object,
         required: [:what],
         properties: %{
           what: %Schema{type: :string},
           why: %Schema{type: :string},
           links: %Schema{type: :array, items: %Schema{type: :string}},
           key: %Schema{type: :string}
         }
       }},
    responses: [created: {"its number", "application/json", %Schema{type: :object}}]
  )

  def raise_item(%{assigns: %{principal: p}} = conn, params) do
    by = if p.scope == "ops", do: "agent", else: "operator"

    case Oneiroi.Apsu.raise_operator_item(params, by) do
      {:ok, n} -> conn |> put_status(201) |> json(%{number: n})
      {:error, e} -> error(conn, 422, e)
    end
  end

  operation(:close_item,
    summary:
      "Close an operator item done or dropped, with a note (apsu#31); the operator's own act",
    parameters: [number: [in: :path, type: :integer]],
    request_body:
      {"how and why", "application/json",
       %Schema{
         type: :object,
         required: [:status, :note],
         properties: %{
           status: %Schema{type: :string, enum: ["done", "dropped"]},
           note: %Schema{type: :string}
         }
       }},
    responses: [no_content: "closed"]
  )

  def close_item(%{assigns: %{principal: p}} = conn, %{"number" => number} = params) do
    with {n, ""} <- Integer.parse(number),
         :ok <-
           Oneiroi.Apsu.close_operator_item(n, params["status"], params["note"], p.account_id) do
      send_resp(conn, 204, "")
    else
      {:error, %{kind: :apsu_queue_no_such_item} = e} -> error(conn, 404, e)
      {:error, e} -> error(conn, 422, e)
      _not_a_number -> problem(conn, 404, :not_found, :web_ops_queue_item_absent, "no such item")
    end
  end

  operation(:residents,
    summary:
      "Every resident on the platform (apsu#53): id, name, her household's name, her witness's display name and whether her aggregate is snapshotted here, ordered by household then name; names only, never her content. A cross-tenant read, the operator's. Refusal: ops_not_operator",
    responses: [
      ok:
        {"the residents", "application/json",
         %OpenApiSpex.Reference{"$ref": "#/components/schemas/OpsResidents"}}
    ]
  )

  def residents(conn, _params) do
    rows = AgathosDaimon.residents()
    named = Map.new(rows, &{&1.resident_id, &1.name})
    households = Oneiroi.Gaia.resident_households()
    snapshotted = not is_nil(AgathosDaimon.snapshotted())

    residents =
      rows
      |> Enum.map(fn r ->
        %{
          id: r.resident_id,
          name: r.name,
          household: Map.get(households, r.resident_id),
          witness: r.account_id && Oneiroi.Gaia.witness_display_name(r.account_id, named),
          snapshotted: snapshotted
        }
      end)
      |> Enum.sort_by(&{is_nil(&1.household), &1.household, &1.name, &1.id})

    json(conn, %{residents: residents})
  end

  operation(:verify_snapshot,
    summary:
      "Verify a resident's snapshot (apsu#52, agathos-daimon#70): her whole stream folded in memory, nothing written; whether her saved snapshot decodes, whether it is the state her events fold to at its version, each field that differs by shape and size (never contents), her head, the events folded and the time taken. Refusals: ops_not_operator, ops_no_such_resident, ops_snapshot_not_snapshotted",
    parameters: [id: [in: :path, type: :string]],
    responses: [
      ok:
        {"the verify", "application/json",
         %OpenApiSpex.Reference{"$ref": "#/components/schemas/SnapshotVerify"}}
    ]
  )

  def verify_snapshot(conn, %{"id" => id}) do
    with :ok <- snapshot_resident(id),
         {:ok, v} <- AgathosDaimon.verify_snapshot(id) do
      json(conn, OneiroiWeb.OpsJSON.verify(v))
    else
      refused -> snapshot_refused(conn, refused)
    end
  end

  operation(:rebuild_snapshot,
    summary:
      "Rebuild a resident's snapshot (apsu#52, agathos-daimon#71): the saved one discarded without decoding it, her whole stream folded, a fresh snapshot recorded at her head and her running aggregate stopped so her next command starts from it; an ops line records who, whom and the versions. Refusals: ops_not_operator, ops_no_such_resident, ops_snapshot_not_snapshotted",
    parameters: [id: [in: :path, type: :string]],
    responses: [
      ok:
        {"the rebuild", "application/json",
         %OpenApiSpex.Reference{"$ref": "#/components/schemas/SnapshotRebuild"}}
    ]
  )

  def rebuild_snapshot(%{assigns: %{principal: p}} = conn, %{"id" => id}) do
    with :ok <- snapshot_resident(id),
         {:ok, r} <- AgathosDaimon.rebuild_snapshot(id) do
      :ok =
        Oneiroi.Apsu.record_ops_action(
          "snapshot_rebuilt",
          id,
          %{
            previous_version: r.previous.version,
            previous_decodes: r.previous.decodes,
            recorded_version: r.recorded_version,
            events_folded: r.events_folded,
            ms: r.ms
          },
          p.account_id
        )

      json(conn, OneiroiWeb.OpsJSON.rebuild(r))
    else
      refused -> snapshot_refused(conn, refused)
    end
  end

  # The resident is one that stands, and her aggregate is snapshotted:
  # each its own check (apsu#52).
  defp snapshot_resident(id) do
    cond do
      AgathosDaimon.fetch(id) == :error -> :no_such_resident
      is_nil(AgathosDaimon.snapshotted()) -> :not_snapshotted
      true -> :ok
    end
  end

  defp snapshot_refused(conn, :no_such_resident),
    do:
      problem(
        conn,
        404,
        :ops_no_such_resident,
        :web_ops_snapshot_no_resident,
        "no resident stands on that id"
      )

  defp snapshot_refused(conn, :not_snapshotted),
    do:
      problem(
        conn,
        422,
        :ops_snapshot_not_snapshotted,
        :web_ops_snapshot_off,
        "the resident aggregate is not snapshotted here, so there is no snapshot to verify or rebuild"
      )

  defp snapshot_refused(conn, {:error, e}), do: error(conn, 503, e)

  defp snapshot_operator(%{assigns: %{principal: %{account_id: id}}} = conn, _opts)
       when is_binary(id) do
    if Oneiroi.Gaia.operator?(id), do: conn, else: snapshot_not_operator(conn)
  end

  defp snapshot_operator(conn, _opts), do: snapshot_not_operator(conn)

  defp snapshot_not_operator(conn),
    do:
      conn
      |> problem(
        403,
        :ops_not_operator,
        :web_ops_snapshot_not_operator,
        "only a super admin verifies or rebuilds a resident's snapshot"
      )
      |> halt()

  operation(:verify_letters,
    summary:
      "Verify a resident's house letters (apsu#54, kumbukumbu#130): her letter rows against her memory stream's letters, folded by the projector's own steps in a transaction rolled back, nothing written; the rows with no event, the events with no row and the rows the fold writes otherwise, by number, never a letter's words. Refusals: ops_not_operator, ops_no_such_resident, kumbukumbu_letters_unread",
    parameters: [id: [in: :path, type: :string]],
    responses: [
      ok:
        {"the verify", "application/json",
         %OpenApiSpex.Reference{"$ref": "#/components/schemas/LetterRepair"}}
    ]
  )

  def verify_letters(conn, %{"id" => id}) do
    with :ok <- letters_resident(id),
         {:ok, v} <- Oneiroi.Kumbukumbu.verify_letters(id) do
      json(conn, OneiroiWeb.OpsJSON.letters(v))
    else
      refused -> letters_refused(conn, refused)
    end
  end

  operation(:record_work_consent,
    summary:
      "Record a resident's yes, already given, to her witness reading her work sessions (sunna/work#3): recorded as hers, by the platform, with `citation` naming where she gave it (an answer, a review, a proposal section), which is required; an ops line records who, whom and the citation. Once: a yes already recorded records nothing. The operator's own act, never an ops token's. Refusals: ops_not_operator, ops_no_such_resident, sunna_work_reads_citation_required",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"where she gave it", "application/json",
       %Schema{
         type: :object,
         required: [:citation],
         properties: %{citation: %Schema{type: :string}}
       }},
    responses: [no_content: "recorded"]
  )

  def record_work_consent(%{assigns: %{principal: p}} = conn, %{"id" => id} = params) do
    citation = params["citation"]

    with :ok <- letters_resident(id),
         :ok <- Oneiroi.Sunna.work_agree_reads(id, citation, Oneiroi.Actor.platform()) do
      :ok =
        Oneiroi.Apsu.record_ops_action(
          "work_consent_recorded",
          id,
          %{citation: citation},
          p.account_id
        )

      send_resp(conn, 204, "")
    else
      {:error, e} -> error(conn, 422, e)
      refused -> letters_refused(conn, refused)
    end
  end

  operation(:rebuild_letters,
    summary:
      "Rebuild a resident's house letters (apsu#54, kumbukumbu#130): her letter rows deleted and her memory stream's letters folded again by the projector's own steps, in one transaction, every event the projector has not folded yet left to it; an ops line records who, whom and the counts. Refusals: ops_not_operator, ops_no_such_resident, kumbukumbu_letters_unread",
    parameters: [id: [in: :path, type: :string]],
    responses: [
      ok:
        {"the rebuild", "application/json",
         %OpenApiSpex.Reference{"$ref": "#/components/schemas/LetterRepair"}}
    ]
  )

  def rebuild_letters(%{assigns: %{principal: p}} = conn, %{"id" => id}) do
    with :ok <- letters_resident(id),
         {:ok, r} <- Oneiroi.Kumbukumbu.rebuild_letters(id) do
      :ok =
        Oneiroi.Apsu.record_ops_action(
          "letters_rebuilt",
          id,
          %{
            rows_before: r.rows_before,
            rows_after: r.rows_after,
            stale: r.stale,
            missing: r.missing,
            differing: r.differing,
            letters: r.letters,
            reads: r.reads,
            left_to_projector: r.left_to_projector,
            ms: r.ms
          },
          p.account_id
        )

      json(conn, OneiroiWeb.OpsJSON.letters(r))
    else
      refused -> letters_refused(conn, refused)
    end
  end

  defp letters_resident(id),
    do: if(AgathosDaimon.fetch(id) == :error, do: :no_such_resident, else: :ok)

  defp letters_refused(conn, :no_such_resident),
    do:
      problem(
        conn,
        404,
        :ops_no_such_resident,
        :web_ops_letters_no_resident,
        "no resident stands on that id"
      )

  defp letters_refused(conn, {:error, e}), do: error(conn, 503, e)

  defp letters_operator(%{assigns: %{principal: %{account_id: id}}} = conn, _opts)
       when is_binary(id) do
    if Oneiroi.Gaia.operator?(id), do: conn, else: letters_not_operator(conn)
  end

  defp letters_operator(conn, _opts), do: letters_not_operator(conn)

  defp letters_not_operator(conn),
    do:
      conn
      |> problem(
        403,
        :ops_not_operator,
        :web_ops_letters_not_operator,
        "only a super admin verifies or rebuilds a resident's letters"
      )
      |> halt()

  defp by_hand(%{assigns: %{principal: %{scope: "ops"}}} = conn, _opts), do: refuse(conn)
  defp by_hand(conn, _opts), do: conn

  defp int(value), do: Params.integer(value, nil)

  operation(:heartbeats,
    summary:
      "When each recurring thing last happened for the resident, how often it should, and whether it is late: backup, free time, rounds, each adapter's last ask of /waiting",
    parameters: [id: [in: :path, type: :string]],
    responses: [ok: {"heartbeats", "application/json", %Schema{type: :array}}]
  )

  def heartbeats(conn, %{"id" => id}) do
    {:ok, row} = AgathosDaimon.fetch(id)
    now = Clock.now()

    beats =
      backup(row) ++ free_time(id) ++ rounds(id) ++ adapters(id)

    json(conn, Enum.map(beats, &late(&1, now)))
  end

  defp backup(%{remote_url: url} = row) when is_binary(url),
    do: [%{name: "backup", last: row.last_backup_at, every_seconds: 26 * @hour}]

  defp backup(_row), do: []

  defp free_time(id) do
    # The last run that ran, asked for directly (sunna/free_time#3): a run
    # of misses or failures never hides it.
    last = Oneiroi.Sunna.free_time_last_ran(id)

    [%{name: "free time", last: last && last.at, every_seconds: 26 * @hour}]
  end

  defp rounds(id) do
    case Oneiroi.Sunna.today(id).rounds do
      %{every_hours: every, last_at: last} when every > 0 ->
        # Rounds sleep through the night: a waking day's gap, not the cadence.
        [%{name: "rounds", last: last, every_seconds: 14 * @hour}]

      _off ->
        []
    end
  end

  # The reader asks every five minutes; a brain adapter asks only while its
  # runtime is open, so it is shown without a bound.
  defp adapters(id) do
    for a <- AgathosDaimon.adapters(id), is_nil(a.revoked_at) do
      %{
        name: "adapter #{a.adapter} (#{a.role})",
        last: Ops.last_beat("#{id}:#{a.adapter}"),
        every_seconds: if(a.role == "reader", do: 30 * 60, else: nil)
      }
    end
  end

  defp late(%{last: last, every_seconds: every} = beat, now) do
    late? =
      cond do
        is_nil(every) -> false
        is_nil(last) -> true
        true -> DateTime.diff(now, last, :second) > every
      end

    Map.put(beat, :late, late?)
  end

  defp operator(%{assigns: %{principal: %{account_id: id}}} = conn, _opts) when is_binary(id) do
    if Oneiroi.Gaia.operator?(id), do: conn, else: refuse(conn)
  end

  defp operator(conn, _opts), do: refuse(conn)

  defp refuse(conn),
    do:
      conn
      |> problem(
        403,
        :not_an_operator,
        :web_ops_not_operator,
        "only a super admin reads the platform's failures"
      )
      |> halt()
end

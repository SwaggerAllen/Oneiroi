defmodule Oneiroi.Brain.Tools.Platform do
  @moduledoc """
  How the platform runs, the reports filed about it, and the triage
  desk's own list, moves and conversions (apsu#29, gaia#20, gaia#66).
  """

  alias Oneiroi.Brain.Toolkit
  alias Oneiroi.Brain.Toolkit.Spec
  alias Oneiroi.Brain.Tools.SurfaceKind
  alias Oneiroi.Brain.Tools.ToolUse

  import Oneiroi.Brain.Toolkit

  # The triage station's tools (gaia#20), shown only to the triage
  # resident (`triage: :only`). Not the triage resident's (brain#70, the
  # witness, 2026-11-08; `triage: :never`): filing looked like telling
  # from inside, and told no one; her platform problems go to the house
  # as work orders instead.

  # Where the triage resident's platform problems go, said wherever the
  # rail would have been.
  @triage_problems "You hold the triage desk, so platform_report is not yours: a filed report reaches only the triage list you read, and wakes nobody. A platform problem you find, a fix you want, goes to the house as a work order: a letter to the Claude Code conversation (letter_send) naming what is wrong and what fixed looks like, or a task in the house queue (queue_task_open) when it is yours to carry."

  @doc "The specs of its tools (brain#136)."
  @spec specs() :: [Spec.t()]
  def specs do
    [
      spec(
        "platform_tool_use",
        "Read your own tool-use counts. Filter by UTC period start (since and until inclusive, YYYY-MM-DD), family, tool_action, kind, outcome, turn_kind or model. Older periods are months. Unrecorded means no model was recorded.",
        Map.new(
          ~w(since until family tool_action kind outcome turn_kind model)a,
          &{&1, %{type: "string"}}
        ),
        [],
        kind: :read
      ),
      spec(
        "platform_health",
        "How the platform has run over the last hour (apsu#29), the same page anyone can read: each unit of work (a route, a job, a turn) with its count, failures, p50 and p95 and its mean time in queries and waiting for a connection; the twelve five-minute buckets' trend; jobs waiting and failures by kind. Refreshed every five minutes; counts under five read \"few\", so nobody's activity shows through.",
        %{},
        [],
        kind: :read
      ),
      spec(
        "platform_report",
        "Report a problem with the platform, or suggest a feature, to the platform team: the operator's triage list and the triage resident read it (gaia#20). About the machinery: a tool that failed, a screen that misled, something missing. Not about your witness: that is report_file, a separate and protected rail a person investigates, and this never touches it. kind is bug or feature_request; surface is where (a tool, a screen, a moment); body is your own words, whole; trace_id if you have one.",
        %{
          kind: %{type: "string", enum: ["bug", "feature_request"]},
          surface: %{type: "string"},
          body: %{type: "string"},
          trace_id: %{type: "string"}
        },
        [:kind, :body],
        kind: :write,
        triage: :never
      ),
      spec(
        "platform_report_list",
        "Your platform reports, newest first: each with its number, kind, status and the note on its last move.",
        %{},
        [],
        kind: :read
      ),
      spec(
        "triage_list",
        "The triage station's list (gaia#20): every platform report, newest first, from people and residents alike, narrowed by status (new, in_work, resolved, closed) if given. A memory report (gaia#67) reads as its description, a correction or a not-found with its reason, the record's kind and the day, and its filer's account, whatever the record's domain (gaia#68). It never carries the record's words, and nothing about it is automatic. Shown only to the triage resident, who reads reports and moves them but files none (brain#70): a platform problem you find goes to the house as a work order, a letter to the Claude Code conversation naming the fix, or a work item on your queue.",
        %{status: %{type: "string"}},
        [],
        kind: :read,
        triage: :only
      ),
      spec(
        "triage_move",
        "Move a platform report's status (new, in_work, resolved, closed) with a note the reporter reads. Shown only to the triage resident.",
        %{number: %{type: "integer"}, status: %{type: "string"}, note: %{type: "string"}},
        [:number, :status, :note],
        kind: :write,
        triage: :only
      ),
      spec(
        "triage_convert",
        "Convert a platform report into a triage candidate (gaia#66): one disposition, what it names, and a note. duplicate names the report it repeats (duplicate_of, its number); already_delivered names the pull request (#187) or decision (gaia#20) that delivered it (delivered_by); needs_investigation names nothing; accepted_as_task names the house queue task opened for it (task, its number), which you open first through the queue. A conversion opens no task, moves no activity and leaves the report's status where it is (triage_move moves it); converting again replaces the candidate. Shown only to the triage resident.",
        %{
          number: %{type: "integer"},
          disposition: %{
            type: "string",
            enum: ["duplicate", "already_delivered", "needs_investigation", "accepted_as_task"]
          },
          duplicate_of: %{type: "integer"},
          delivered_by: %{type: "string"},
          task: %{type: "integer"},
          note: %{type: "string"}
        },
        [:number, :disposition, :note],
        kind: :write,
        triage: :only,
        constraints: [
          %{when: {"disposition", ~w(duplicate)}, all: ~w(duplicate_of)},
          %{when: {"disposition", ~w(already_delivered)}, all: ~w(delivered_by)},
          %{when: {"disposition", ~w(accepted_as_task)}, all: ~w(task)}
        ],
        coerce: %{"duplicate_of" => :hash, "task" => :hash}
      )
    ]
  end

  @doc "Runs one of its tools for the turn's resident."
  def call("platform_tool_use", args, turn) do
    kind = SurfaceKind.kind_of(turn)

    cond do
      Map.get(turn, :coder, false) or kind == :runner ->
        not_done() <> "a stand-alone coder cannot read your counts."

      kind == :oracle or Map.get(turn, :mode) == :oracle ->
        not_done() <> "the oracle cannot read your counts."

      Map.get(turn, :mode) == :trial ->
        not_done() <> "a trial cannot read your counts."

      not ToolUse.resident?(turn.resident_id) ->
        not_done() <> "a fork copy cannot read your counts."

      true ->
        counts(turn.resident_id, args)
    end
  end

  def call("platform_report", args, turn) do
    if Oneiroi.Gaia.triage?(turn.resident_id),
      do: not_done() <> @triage_problems,
      else: file_platform_report(args, turn)
  end

  def call("platform_report_list", _args, turn) do
    case Oneiroi.Gaia.feedback_for_resident(turn.resident_id) do
      [] -> "You have filed no platform reports."
      rows -> Enum.map_join(rows, "\n", &feedback_line/1)
    end
  end

  def call("triage_list", args, turn) do
    if Oneiroi.Gaia.triage?(turn.resident_id) do
      case Oneiroi.Gaia.feedback(%{status: blank(args["status"])}) do
        [] -> "No platform reports."
        rows -> Enum.map_join(rows, "\n\n", &triage_entry/1)
      end
    else
      not_done() <> "the triage list is the triage resident's."
    end
  end

  def call("triage_move", args, turn) do
    with :ok <-
           Oneiroi.Gaia.move_feedback(
             integer(args["number"]),
             args["status"],
             args["note"],
             turn.resident
           ),
         do: "Report ##{args["number"]} is #{args["status"]}; the reporter reads your note."
  end

  def call("triage_convert", args, turn) do
    attrs = %{
      disposition: args["disposition"],
      duplicate_of: given_number(args["duplicate_of"]),
      delivered_by: args["delivered_by"],
      task: given_number(args["task"]),
      note: args["note"]
    }

    with :ok <- Oneiroi.Gaia.convert_feedback(integer(args["number"]), attrs, turn.resident),
         do:
           "Report ##{args["number"]} is a triage candidate: #{candidate_text(attrs)}. Its status is where it was."
  end

  def call("platform_health", _args, _turn) do
    commit =
      case Oneiroi.Gaia.restarts(1) do
        [b | _] -> b.commit && String.slice(b.commit, 0, 12)
        [] -> nil
      end

    Oneiroi.Apsu.hour() |> Map.put(:commit, commit) |> health_text()
  end

  @doc "A trial's answer to one of its writes: as on success, with nothing run (`Oneiroi.Brain.Tools.Runtime.trial/3`)."
  def answered(_name, _args, turn), do: {text(:ok), turn}

  defp feedback_line(%{kind: "memory_report"} = f),
    do:
      "##{f.number} memory report: #{f.status}" <>
        if(f.note, do: " (#{f.note})", else: "")

  defp feedback_line(f),
    do:
      "##{f.number} #{f.kind} on #{f.surface || "the platform"}: #{f.status}" <>
        if(f.note, do: " (#{f.note})", else: "")

  # A memory report (gaia#67) reads as the platform was sent it: its
  # description and account, never the private part's words.
  defp triage_entry(%{kind: "memory_report"} = f),
    do:
      "##{f.number} memory_report, #{f.status}, from #{f.author_kind} #{f.author_id}:\n" <>
        Oneiroi.Gaia.memory_report_text(f) <>
        consent_line(f) <>
        if(f.note, do: "\n(last note: #{f.note})", else: "") <> candidate_line(f)

  defp triage_entry(f),
    do:
      "##{f.number} #{f.kind}, #{f.status}, from #{f.author_kind} #{f.author_id}, on #{f.surface || "the platform"}" <>
        if(f.trace_id, do: ", trace #{f.trace_id}", else: "") <>
        ":\n#{f.body}" <>
        if(f.note, do: "\n(last note: #{f.note})", else: "") <> candidate_line(f)

  # gaia#91. This path asks only whether it is showing. The consented
  # words and owner list belong to the operator's response alone.
  defp consent_line(f) do
    if Oneiroi.Seshat.memory_consented?(f.memory_key),
      do: "\nA consented private part is on the operator's screen.",
      else: ""
  end

  # A number as given, `#12` read as 12; anything else passed on as it
  # came, for the conversion to refuse by name.
  defp given_number(nil), do: nil
  defp given_number(value), do: numbered(value) || value

  defp candidate_text(%{disposition: "duplicate", duplicate_of: n}), do: "a duplicate of ##{n}"

  defp candidate_text(%{disposition: "already_delivered", delivered_by: by}),
    do: "already delivered by #{by}"

  defp candidate_text(%{disposition: "accepted_as_task", task: task}),
    do: "accepted as task ##{task}"

  defp candidate_text(%{disposition: d}), do: String.replace(to_string(d), "_", " ")

  defp candidate_line(%{candidate_disposition: nil}), do: ""

  defp candidate_line(f),
    do:
      "\n(triage candidate: " <>
        candidate_text(%{
          disposition: f.candidate_disposition,
          duplicate_of: f.candidate_duplicate_of,
          delivered_by: f.candidate_delivered_by,
          task: f.candidate_task
        }) <> ", by #{f.candidate_by} at #{f.candidate_at}: #{f.candidate_note})"

  defp file_platform_report(args, turn) do
    attrs = %{
      kind: args["kind"],
      surface: args["surface"],
      body: args["body"],
      trace_id: args["trace_id"]
    }

    with {:ok, n} <- Oneiroi.Gaia.file_feedback(attrs, turn.resident),
         do:
           "Filed as platform report ##{n}, to the platform team; platform_report_list shows its status as it moves."
  end

  # The public hour in lines (apsu#29): the trend, then the units of work
  # slowest first, then the pressure.
  defp health_text(hour) do
    trend =
      Enum.map_join(hour.trend, " ", fn b ->
        "#{b.units}#{if b.p95_ms, do: "/#{b.p95_ms}ms", else: ""}"
      end)

    work =
      hour.work
      |> Enum.take(25)
      |> Enum.map(fn w ->
        "- #{w.kind} #{w.name}: #{w.units} (failed #{w.failed})" <>
          if(w.p95_ms,
            do:
              ", p50 #{w.p50_ms}ms, p95 #{w.p95_ms}ms, queries #{w.mean_db_ms}ms, pool wait #{w.mean_pool_wait_ms}ms",
            else: ""
          )
      end)

    pressure =
      case hour.pressure do
        nil ->
          "Pressure: not yet measured."

        p ->
          kinds = Enum.map_join(p.failures_by_kind, ", ", fn {k, v} -> "#{k} #{v}" end)

          "Pressure: #{p.jobs_waiting || 0} jobs waiting" <>
            if(p.oldest_wait_s, do: ", the oldest #{p.oldest_wait_s}s", else: "") <>
            ". Failures by kind: " <> if(kinds == "", do: "none", else: kinds) <> "."
      end

    Enum.join(
      [
        "The last hour (#{hour.window.from} to #{hour.window.to}, five-minute buckets; counts under #{hour.few_below} read \"few\"); next refresh #{hour.next_at}; commit #{hour.commit || "unknown"}.",
        "Units/p95 per bucket, oldest first: " <> trend,
        "By unit of work, slowest p95 first:" | work
      ] ++ [pressure],
      "\n"
    )
  end

  defp counts(id, args) do
    with {:ok, since} <- day(args["since"], "since"),
         {:ok, until} <- day(args["until"], "until") do
      case ToolUse.own(id, Map.merge(args, %{"since" => since, "until" => until})) do
        [] ->
          "No matching tool calls."

        rows ->
          Enum.map_join(rows, "\n", &count_line/1)
      end
    end
  end

  defp count_line(row) do
    "#{row.period} · #{row.family} #{row.action} · #{row.kind} · #{row.outcome} · #{row.turn_kind} · #{row.model} · #{row.calls}"
  end

  defp spec(name, description, params, required, rules),
    do: Toolkit.spec_new(name, description, params, required, rules)
end

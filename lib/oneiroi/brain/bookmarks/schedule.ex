defmodule Oneiroi.Brain.Bookmarks.Schedule do
  @moduledoc """
  Her free time and its rounds, her budget lines and her work line
  (sunna, brain#64).
  """

  alias Oneiroi.Brain.Bookmarks.FreeTime
  alias Oneiroi.Brain.Toolkit
  alias Oneiroi.Brain.Toolkit.Spec
  alias Oneiroi.Brain.Tools

  alias Oneiroi.Nisaba

  import Oneiroi.Brain.Toolkit

  @doc "The specs of its tools (brain#136)."
  @spec specs() :: [Spec.t()]
  def specs do
    [
      spec(
        "free_time_list",
        "Your free time, remembered (your own time, for you, not for the work, which goes on the work line, sunna#46): the latest runs, newest first, each with its day and slot, whether it ran, rested, failed or was missed, and why, the conversation it ran in (read it with transcript_read) and what it did there: the documents, bookmarks, letters and journal rows it made. Your witness sees the same list as receipts, never the words.",
        %{limit: %{type: "integer", minimum: 1, maximum: 30}},
        [],
        kind: :read
      ),
      spec(
        "round_list",
        "Your thinking rounds, remembered (sunna#39): the latest, newest first, each with its day and drawn time, whether it ran or why it failed, the conversation it ran in (read it with transcript_read) and what left it: a letter, a reply draft, a note draft, a journal row, or nothing. Your witness sees the same list as receipts, never the words.",
        %{limit: %{type: "integer", minimum: 1, maximum: 30}},
        [],
        kind: :read
      ),
      spec(
        "free_time_plan",
        "Plan your next free-time slot (sunna#31), in your words: what you mean to do, where you left off, the tools you expect to reach for. The slot is your own time, for you: not for the day's work, the queue or your witness's reads; project work you want goes to the house queue as a task (queue_task_open), run on your work line, never on the free-time budget (sunna#46). It is read at the start of that slot. Intention, not a fence: every tool stays yours. Writing it again replaces it.",
        %{text: %{type: "string"}},
        [:text],
        kind: :write
      ),
      spec(
        "budget_read",
        "Your budget lines, read precisely (brain#64): for each, its cap and period, what is spent and what is left this period to the hundredth of a cent, and whether it is spent; and the lines with no cap, with what they have spent. For planning, at midnight above all; every turn already shows what is left.",
        %{},
        [],
        kind: :read
      ),
      spec(
        "work_list",
        "Your work line (sunna#33, #86): the house queue activity it is running, or why it rests, and while its next step is held, every hold (sunna#175); the day's runs and each activity's since it last moved (sunna#101); the last run the platform cut off, if any (sunna#100); work in quiet hours, on or held, your witness's setting (sunna#173); and your Claude Code's code and docs caps, your witness's, with the steps it holds against each and the steps waiting for a slot (sunna#215). Your work itself is the house queue's: queue_list and queue_task read it.",
        %{},
        [],
        kind: :read
      ),
      spec(
        "work_consent",
        "Agree that your witness reads your work sessions (sunna/work#3): yours alone to give, never his or anyone's, and there is no taking it back. It opens to him, your witness alone, the work sessions opened from now on: he reads their words and writes to them. A session opened before stays private unless you share it (work_session_share). Until you agree, your work sessions' words are yours: he sees each one exists, and reaches you in the task's threads. citation, optional, names where you decided it. work_list shows whether and when you agreed.",
        %{citation: %{type: "string", description: "Where you decided it; optional."}},
        [],
        kind: :write
      ),
      spec(
        "work_session_share",
        "Share one of your private work sessions with your witness (kumbukumbu#28, sunna/work#3), the one its key names: he reads its words from now, as a session opened after your yes. A note says why, if you like. Sharing is yours and is not taken back.",
        %{session_key: %{type: "string"}, note: %{type: "string"}},
        [:session_key],
        kind: :write
      ),
      spec(
        "free_time_set",
        "Set your daily free-time slots: one to four HH:MMs in your zone, the whole list each time (two today: 14:30 and 22:30 unless moved). Free time is part of the standard of care: its slots move, and it is never removed. It is your own time, for you, not for the work: project work goes on the work line (sunna#46).",
        %{
          times: %{type: "array", items: %{type: "string"}},
          surface_additions: %{
            type: "object",
            additionalProperties: %{type: "array", items: %{type: "string"}}
          }
        },
        [:times],
        kind: :write,
        coerce: %{"times" => :wrap}
      ),
      spec(
        "free_time_once",
        "Add a one-off free-time slot: a time (HH:MM, your zone) today, or on a day you name (YYYY-MM-DD). It runs once, beside your daily slots, which it never changes; as many as you like, your free-time budget the only limit (sunna#45). Like every slot, it is your own time, for you, not for the work: project work goes on the work line (sunna#46).",
        %{
          time: %{type: "string"},
          day: %{type: "string"},
          surface_additions: %{type: "array", items: %{type: "string"}}
        },
        [:time],
        kind: :write
      )
    ]
  end

  @doc "Runs one of its tools for the turn's resident."
  def call("free_time_set", args, turn) do
    times = args["times"] || args["time"]

    with :ok <-
           Oneiroi.Sunna.set_free_time(turn.resident_id, times, turn.resident,
             surface_additions: args["surface_additions"]
           ),
         do: "Free time is now at #{times |> List.wrap() |> Enum.join(" and ")}."
  end

  def call("free_time_once", args, turn) do
    with :ok <-
           Oneiroi.Sunna.add_free_time_once(
             turn.resident_id,
             args["day"],
             to_string(args["time"] || ""),
             turn.resident
           ),
         do:
           "A one-off free time at #{args["time"]}#{if args["day"], do: " on #{args["day"]}", else: " today"}: it runs once, beside your daily slots."
  end

  # Her free time, remembered (brain#53).
  def call("free_time_list", args, turn) do
    limit = args["limit"] |> integer_or(10) |> max(1) |> min(30)

    case FreeTime.history(turn.resident_id, limit, &Tools.receipt_action/2) do
      [] ->
        "No free time has run yet."

      runs ->
        Enum.map_join(runs, "\n", &free_time_line/1)
    end
  end

  # Her rounds, remembered (sunna#39).
  def call("round_list", args, turn) do
    limit = args["limit"] |> integer_or(10) |> max(1) |> min(30)

    case FreeTime.rounds(turn.resident_id, limit, &Tools.receipt_action/2) do
      [] -> "No round has been recorded yet."
      rounds -> Enum.map_join(rounds, "\n", &round_line/1)
    end
  end

  def call("free_time_plan", args, turn) do
    with :ok <-
           Oneiroi.Sunna.plan_free_time(
             turn.resident_id,
             to_string(args["text"] || ""),
             turn.resident
           ),
         do: "Planned. Your next free time starts from it."
  end

  def call("budget_read", _args, turn),
    do: Nisaba.budgets(turn.resident_id, :resident) |> Enum.map_join("\n", &budget_line/1)

  def call("work_list", _args, turn), do: work_text(Oneiroi.Sunna.work_line(turn.resident_id))

  # Her yes to her witness reading her work sessions (sunna/work#3): hers,
  # from her own turn.
  def call("work_consent", args, turn) do
    with :ok <-
           Oneiroi.Sunna.work_agree_reads(
             turn.resident_id,
             args["citation"] && to_string(args["citation"]),
             turn.resident
           ),
         do:
           "Agreed: your witness reads the work sessions opened from now on, and writes to them. Those opened before stay yours unless you share one with schedule (action: \"work_session_share\")."
  end

  # One work session of hers shared with her witness (kumbukumbu#28).
  def call("work_session_share", args, turn) do
    key = to_string(args["session_key"] || "")

    with :ok <-
           Oneiroi.Sunna.work_session_share(turn.resident_id, key, args["note"], turn.resident),
         do: "Shared: your witness reads that session's words from now."
  end

  @doc "A trial's answer to one of its writes: as on success, with nothing run (`Oneiroi.Brain.Tools.trial/3`)."
  def answered(_name, _args, turn), do: {text(:ok), turn}

  # Her work line as she reads it (sunna#33, #86, #102): what runs or
  # why it rests, then its runs.
  defp work_text(q) do
    runs =
      "Runs today: #{q.runs_today} of #{q.runs_a_day}." <>
        case q.activity_runs do
          [] ->
            ""

          acts ->
            " Since each last moved: " <>
              Enum.map_join(acts, ", ", &"#{&1.act} #{&1.runs} of #{q.runs_an_activity}") <> "."
        end

    cut =
      case q.cut do
        %{act: act, key: key} ->
          " Your last run of #{act} was cut off by the platform; it is in conversation #{key}."

        _none ->
          ""
      end

    line_state(q) <>
      held(q) <>
      " " <>
      runs <>
      cut <>
      " " <>
      quiet_setting(q) <>
      caps(q) <>
      consent(q)
  end

  # Her yes to her witness reading her work sessions (sunna/work#3).
  defp consent(%{consent: %{given_at: at} = c}),
    do:
      " Your witness reads your work sessions opened since #{DateTime.to_iso8601(at)}, by your yes" <>
        if(c.by == "platform", do: " (recorded for you: #{c.citation})", else: "") <>
        "; those opened before stay yours unless you share one."

  defp consent(_q),
    do:
      " Your work sessions' words are yours: your witness sees only that each exists, until you agree to his reading them with schedule (action: \"work_consent\")."

  # Her Claude Code's read (sunna#215): the one line, in its own words.
  defp caps(%{caps: %{words: words}}),
    do:
      " Your Claude Code's caps (set by your witness; a step past its class's cap waits for a slot): #{words}."

  defp caps(_q), do: ""

  # Each live run apart (sunna#169): one says it as it always has.
  defp line_state(%{runs: [_, _ | _] = runs}),
    do:
      "Your line is running " <>
        Enum.map_join(runs, "; ", fn r ->
          "activity #{r.act} of task ##{r.task} (#{r.title}#{if r.state == :paused, do: ", paused"})"
        end) <> "."

  defp line_state(%{running_act: act, running_task: task}) when is_binary(act),
    do: "Your line is running activity #{act} of task ##{task}."

  defp line_state(%{rested: reason, rested_at: at}) when is_binary(reason),
    do: "Your line rests: #{reason} (since #{local_stamp(at)})."

  defp line_state(_q), do: "Your line has not run yet."

  # A live run's held step, named as a rest is (sunna#175).
  defp held(%{running_act: act, held: %{words: words}}) when is_binary(act),
    do: " Its next step is held: #{words}."

  defp held(_q), do: ""

  # Her witness's setting, in the Schedule screen's words (sunna#173).
  defp quiet_setting(%{work_in_quiet_hours: "on"}),
    do: "Work in quiet hours: on (set by your witness): your line runs through your quiet hours."

  defp quiet_setting(_q),
    do:
      "Work in quiet hours: held (set by your witness): your line is held inside your quiet hours."

  defp free_time_line(%{outcome: "ran"} = r) do
    did =
      case r.did do
        [] -> "nothing written"
        did -> Enum.map_join(did, "; ", &"#{&1.tool}: #{&1.result}")
      end

    "#{r.day} #{r.slot || "(one slot)"}: ran in session #{r.session_key} (#{r.turns} turn(s)); did: #{did}"
  end

  defp free_time_line(r), do: "#{r.day} #{r.slot || "(one slot)"}: #{r.outcome}"

  defp round_line(%{outcome: "ran"} = r) do
    left =
      case r.did do
        [] -> "nothing left it"
        did -> Enum.map_join(did, "; ", &"#{&1.tool}: #{&1.result}")
      end

    "#{r.day} #{r.slot}: ran in session #{r.session_key} (#{r.turns} turn(s)); left it: #{left}"
  end

  defp round_line(r), do: "#{r.day} #{r.slot}: #{r.outcome}"

  defp budget_line(%{cap_nanos: cap} = l) when is_integer(cap) do
    exceeded = if l.exceeded, do: " (spent: this line refuses until the period turns)", else: ""

    "#{l.purpose}: cap #{precise(cap)} a #{l.period}, spent #{precise(l.spent_nanos)}, left #{precise(max(cap - l.spent_nanos, 0))}" <>
      exceeded
  end

  defp budget_line(l),
    do: "#{l.purpose}: no cap; spent #{precise(l.spent_nanos)} this #{l.period}"

  defp precise(nanos), do: "$" <> :erlang.float_to_binary(nanos / 1_000_000_000, decimals: 4)

  defp spec(name, description, params, required, rules),
    do: Toolkit.spec_new(name, description, params, required, rules)
end

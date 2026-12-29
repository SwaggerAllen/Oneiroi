defmodule Oneiroi.Sunna.Work.Brief do
  @moduledoc """
  The two short parts at the head of every turn that opens in a task
  session (sunna/work#4): where the task stands now, and what changed
  since the session's last turn ended.

  - **Where it stands now.** Each step's status and holder and its pins,
    the open questions, and what waits on this resident. A step's
    artifact shows its current pin, a review its decided pin, a task
    with a frozen proposal its frozen pin: each a separate, labelled
    value, never folded into one (a client's `approved_pin ?? pin` is
    not done here). Where there is none the words are `no pin`.
  - **Since you last ran.** The net change after `since`: decisions and
    their notes, artifact pins that moved (the pin the session last saw
    and the pin now), lapses as events of their own, questions asked or
    answered, steps that moved (each shown where it is now, a block
    since mentioned once), edits to the task, and how many new posts
    there are and where. None at a session's first turn; one line when
    nothing changed; decisions and pins always kept whole, the other
    sections only while the whole stays within #{3000} characters (so
    many decisions or pins can run it over), and what was left out is
    named with where to read it.

  It only reports: it reads the queue's task page and moves nothing.
  """

  alias Oneiroi.Config
  alias Oneiroi.Nisaba
  alias Oneiroi.Scope
  alias Oneiroi.Sunna.Queue
  alias Oneiroi.Sunna.Store

  # The summary's length limit, in characters (the build's, sunna/work#4).
  @limit 3000
  # Any one note quoted in the summary is cut to this.
  @note 300

  # The history lines that are the session's own receipts, never news.
  @receipts ["session claimed", "session released"]
  @lapses ["lapsed", "approvals lapsed"]

  @doc "The authority rule every prompt a task session reads carries (sunna/questions#4)."
  def authority, do: "task_session_authority" |> Nisaba.render_prompt!(%{}) |> String.trim()

  @doc "The summary's length limit in characters."
  def limit, do: @limit

  @doc """
  The brief for `resident_id` on task `task` of `household_id`: the state
  now and, when `since` is given, the summary since it. `seen` is the
  artifact pins the session saw at its last turn's end (citation =>
  pin), nil when unknown. Empty when there is no such task.
  """
  @spec brief(String.t(), pos_integer(), String.t(), DateTime.t() | nil, map() | nil) ::
          String.t()
  def brief(household_id, task, resident_id, since, seen \\ nil) do
    case Queue.task(household_id, task) do
      nil ->
        ""

      page ->
        names = names(household_id)
        pins = pins(household_id, page)
        now = state(page, resident_id, names, pins)

        case since do
          %DateTime{} -> now <> "\n\n" <> summary(household_id, page, since, seen, pins, names)
          _first -> now
        end
    end
  end

  @doc """
  The brief for her on a task (`Oneiroi.Sunna.task_brief/4`): the state
  now and, with `since`, the summary since it, the pins compared
  against those her open session saw at its last turn's end.
  """
  @spec for_resident(String.t(), pos_integer(), String.t(), DateTime.t() | nil) :: String.t()
  def for_resident(household_id, task, resident_id, since) do
    seen =
      case Scope.resident(resident_id, fn -> Store.work_session(household_id, task) end) do
        %{pins_seen: %{} = pins} -> pins
        _none -> nil
      end

    brief(household_id, task, resident_id, since, seen)
  end

  @doc """
  The brief of a task session, by its conversation's key, as its next
  turn opens: since its last turn's end, against the pins it saw then.
  Nil for a conversation that is no open task session.
  """
  @spec of_session(String.t(), String.t() | nil) :: String.t() | nil
  # A run with no conversation (a step a schedule starts outside her
  # line, sunna/work#9) opens in no task session.
  def of_session(_resident_id, nil), do: nil

  def of_session(resident_id, key) do
    case Scope.resident(resident_id, fn -> Store.work_session_by_key(key) end) do
      %{released_at: nil, space: h, task: task} = s ->
        brief(h, task, resident_id, s.last_turn_ended_at, s.pins_seen)

      _none ->
        nil
    end
  end

  @doc """
  The artifact pins of a task now, by citation without its pin: each
  step's artifact and the frozen proposal's, read through the wake port
  where it can say (`task_artifact_head/2`), else the pin the step
  recorded; nil where there is none.
  """
  @spec pins(String.t(), map()) :: %{String.t() => String.t() | nil}
  def pins(household_id, page) do
    port = Config.fetch!(:sunna, :wake)

    page.layers
    |> List.flatten()
    |> Enum.filter(&is_binary(&1.artifact))
    |> Enum.reject(&String.starts_with?(&1.artifact, "slot:"))
    |> Enum.map(fn a -> {base(a.artifact), head(port, household_id, a.artifact) || a.pin} end)
    |> Enum.concat(frozen_pin(port, household_id, page[:frozen]))
    |> Enum.reduce(%{}, fn {cite, pin}, acc -> Map.update(acc, cite, pin, &(&1 || pin)) end)
  end

  defp frozen_pin(port, h, %{artifact: a}) when is_binary(a), do: [{base(a), head(port, h, a)}]
  defp frozen_pin(_port, _h, _none), do: []

  defp head(port, household_id, citation) do
    case String.split(citation, "@", parts: 2) do
      [_cite, pin] when pin != "" ->
        pin

      _unpinned ->
        if Code.ensure_loaded?(port) and function_exported?(port, :task_artifact_head, 2),
          do: port.task_artifact_head(household_id, citation)
    end
  end

  defp base(citation), do: citation |> String.split("@", parts: 2) |> hd()

  # ---- where it stands now ----

  defp state(page, resident_id, names, pins) do
    t = page.task
    steps = List.flatten(page.layers)

    lines =
      [
        "**Where task ##{t.number} stands now** (#{t.title}). Done when: #{t.outcome}",
        "Steps:"
      ] ++
        Enum.map(steps, &step_line(&1, page, names, pins)) ++
        frozen_lines(page[:frozen], pins) ++
        questions_lines(page.questions, names) ++
        [waiting_line(steps, page.questions, resident_id)]

    Enum.join(lines, "\n")
  end

  defp step_line(a, page, names, pins) do
    what = "- #{a.act_id} #{a.name || a.type}, #{where(a)}, held by #{holder(a.assignee, names)}"

    blocked =
      if a.status == "blocked" and is_binary(a.reason),
        do: " (blocked: #{cut(a.reason)})",
        else: ""

    what <> blocked <> ": " <> pins_words(a, page, pins)
  end

  # Where a step stands as the queue's pages read it: its view, else its status.
  defp where(a), do: Map.get(a, :view) || a.status

  defp pins_words(%{artifact: nil} = a, page, _pins),
    do: "no artifact, no pin" <> decided(a, page)

  defp pins_words(%{artifact: "slot:" <> _ = slot} = a, page, _pins),
    do: "#{slot} (not filled), no pin" <> decided(a, page)

  defp pins_words(a, page, pins),
    do: "#{a.artifact}, current pin #{pin(pins[base(a.artifact)])}" <> decided(a, page)

  # A review's decided pin, its own labelled value: the pin it approved
  # at, else the pin of its last decision, else none.
  defp decided(%{type: "review"} = a, page) do
    last =
      page.history
      |> Enum.filter(&(&1.what == "decided" and &1.act_id == a.act_id))
      |> List.last()

    case {a.approved_pin, last} do
      {pin, _} when is_binary(pin) -> "; decided pin #{pin(pin)} (approved)"
      {nil, %{pin: pin, outcome: outcome}} -> "; decided pin #{pin(pin)} (#{outcome})"
      {nil, nil} -> "; decided pin: no pin (undecided)"
    end
  end

  defp decided(_a, _page), do: ""

  defp frozen_lines(%{artifact: a, pin: frozen, act: act}, pins),
    do: [
      "Frozen proposal: #{a}, frozen pin #{pin(frozen)} (approved by #{act}); its current pin #{pin(pins[base(a)])}"
    ]

  defp frozen_lines(_none, _pins), do: []

  defp questions_lines(questions, names) do
    case for(q <- questions || [], q.status == "open", do: q) do
      [] -> ["Open questions: none."]
      open -> ["Open questions:" | Enum.map(open, &question_line(&1, names))]
    end
  end

  defp question_line(q, names) do
    lean = if q.lean in [nil, ""], do: "", else: " (lean: #{cut(q.lean)})"
    "- #{q.citation} to #{holder(q.answerer, names)}: #{cut(q.decision || "")}#{lean}"
  end

  defp waiting_line(steps, questions, resident_id) do
    hers = ["resident:" <> resident_id, "coder:" <> resident_id]

    mine =
      for(a <- steps, a.assignee in hers, a.view in ["ready", "active"], do: a.act_id) ++
        for q <- questions || [], q.status == "open", q.answerer in hers, do: q.citation

    case mine do
      [] -> "Waiting on you: nothing."
      list -> "Waiting on you: " <> Enum.join(list, ", ") <> "."
    end
  end

  # ---- since you last ran ----

  defp summary(household_id, page, since, seen, pins, names) do
    rows =
      for r <- page.history,
          DateTime.compare(r.at, since) == :gt,
          r.what not in @receipts,
          do: r

    {decisions, rows} = Enum.split_with(rows, &(&1.what == "decided"))
    {lapses, rows} = Enum.split_with(rows, &(&1.what in @lapses))
    {questions, rows} = Enum.split_with(rows, &question?/1)
    {steps, edits} = Enum.split_with(rows, &is_binary(&1.act_id))

    sections = [
      {"decisions", Enum.map(decisions, &decision_line/1)},
      {"pins", pin_lines(seen, pins)},
      {"lapses", Enum.map(lapses, &lapse_line/1)},
      {"questions", Enum.map(questions, &"- #{&1.what}#{note(&1.note)}")},
      {"steps", step_moves(steps, page, names)},
      {"task edits", Enum.map(edits, &edit_line/1)},
      {"posts", posts(household_id, page.task.number, since)}
    ]

    head = "**Since you last ran** (after #{stamp(since)}):"

    case Enum.reject(sections, fn {_name, lines} -> lines == [] end) do
      [] -> head <> " nothing has changed on the task."
      present -> head <> "\n" <> fit(present, page.task.number)
    end
  end

  defp question?(%{what: what}),
    do: Regex.match?(~r{/q\d+ (asked|answered|withdrawn|routed to |superseded by )}, what)

  defp decision_line(r),
    do: "- #{r.act_id} decided #{r.outcome} at #{pin(r.pin)}#{note(r.note)}"

  # An approval lapsing or a review opening again is an event of its own,
  # reported, never caused here (sunna#82, sunna#200, sunna#152).
  defp lapse_line(r),
    do: "- event: #{r.act_id}'s approval #{r.what} (now at #{pin(r.pin)})#{note(r.note)}"

  defp pin_lines(nil, _pins), do: []

  defp pin_lines(seen, pins) do
    for {cite, now} <- Enum.sort(pins),
        Map.has_key?(seen, cite),
        was = seen[cite],
        was != now,
        do: "- #{cite}: pin #{pin(was)} → #{pin(now)}"
  end

  # Each step that moved, once, where it is now; a block since mentioned once.
  defp step_moves(rows, page, names) do
    by_act = Enum.group_by(rows, & &1.act_id)
    steps = Map.new(List.flatten(page.layers), &{&1.act_id, &1})

    for {act, lines} <- Enum.sort_by(by_act, fn {act, _} -> act end) do
      a = steps[act]
      now = if a, do: "#{where(a)}, held by #{holder(a.assignee, names)}", else: "removed"
      blocks = for l <- lines, l.what == "blocked", do: l.note

      block =
        cond do
          a && a.status == "blocked" -> ""
          blocks != [] -> " (blocked since, then reopened: #{cut(List.last(blocks) || "")})"
          true -> ""
        end

      "- #{act} is now #{now}#{block}"
    end
  end

  defp edit_line(r) do
    outcome = if r.outcome in [nil, ""], do: "", else: " #{r.outcome}"
    "- #{r.what}#{outcome}#{note(r.note)}"
  end

  defp posts(household_id, task, since) do
    port = Config.fetch!(:sunna, :wake)

    if Code.ensure_loaded?(port) and function_exported?(port, :task_posts_since, 3) do
      case port.task_posts_since(household_id, task, since) do
        [] ->
          []

        threads ->
          total = Enum.sum(Enum.map(threads, & &1.count))
          where = Enum.map_join(threads, ", ", &"#{&1.count} in #{&1.thread}")
          ["- #{total} new #{if total == 1, do: "post", else: "posts"}: #{where}"]
      end
    else
      []
    end
  end

  # Decisions and pins always kept; the rest while the limit holds, the
  # sections left out named with where to read them.
  defp fit(sections, task) do
    {kept, left, _size} =
      Enum.reduce(sections, {[], [], 0}, fn {name, lines}, {kept, left, size} ->
        text = Enum.join(lines, "\n")
        grown = size + String.length(text) + 1

        if name in ["decisions", "pins"] or grown <= @limit,
          do: {[text | kept], left, grown},
          else: {kept, [name | left], size}
      end)

    body = kept |> Enum.reverse() |> Enum.join("\n")

    case Enum.reverse(left) do
      [] ->
        body

      names ->
        body <>
          "\nLeft out for length: #{Enum.join(names, ", ")}. Read them in task ##{task}'s history on its page, and in its thread."
    end
  end

  # ---- words ----

  defp names(household_id),
    do: Map.new(Queue.reads_members(household_id), &{&1.assignee, &1.name})

  defp holder(nil, _names), do: "nobody yet"

  defp holder("coder:" <> id, names),
    do: "#{Map.get(names, "resident:" <> id, "a resident")}'s coder"

  defp holder(member, names), do: Map.get(names, member, member)

  defp pin(nil), do: "no pin"
  defp pin(""), do: "no pin"
  defp pin(pin), do: String.slice(pin, 0, 12)

  defp note(nil), do: ""
  defp note(""), do: ""
  defp note(words), do: ": " <> cut(words)

  defp cut(words) do
    words = String.trim(words)
    if String.length(words) > @note, do: String.slice(words, 0, @note - 1) <> "…", else: words
  end

  defp stamp(%DateTime{} = at), do: Calendar.strftime(at, "%Y-%m-%d %H:%M UTC")
end

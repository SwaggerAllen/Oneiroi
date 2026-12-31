defmodule Oneiroi.Seshat.Household.QueueIndex do
  @moduledoc """
  A house queue task's index document (sunna#80, lily:design/queue-ia
  §4): the citable anchor for the task, rendered from its rows. Its
  outcome line, owner and template; its links; its layers and activities,
  each with its assignee, status and artifact at the pin it was approved
  or done on; what waits on it; and its history, every decision with its
  note. Written by the platform, never by hand: an edit is overwritten by
  the next render, and the queue is where the task changes.

  The cutover's record of the old queue (§6.2) was written here once, at
  `records/work-queue-at-cutover.md`; the old queue retired (sunna#102)
  and that record stays in the house's history.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Seshat.Household.Records
  alias Oneiroi.Seshat.Words
  alias Oneiroi.Seshat.Workspace
  alias Oneiroi.Sunna

  @doc "Renders task `n`'s index document; `{:ok, commit | :nothing}`."
  def render(household_id, n) do
    w = Workspace.keyed(household_id)

    # Load both the reservation and the task under the same lock as
    # the write. An already queued render can wait behind the move.
    Workspace.under_lock(w, fn _view ->
      if Enum.any?(Sunna.unfinished_task_moves(household_id), &(&1.task == n)) do
        {:ok, :nothing}
      else
        render_locked(w, Sunna.queue_task(household_id, n))
      end
    end)
  end

  defp render_locked(_, nil), do: {:ok, :nothing}

  defp render_locked(w, page) do
    t = page.task

    Records.write(
      w,
      [{t.index_doc, words(w.id, page)}],
      "Task ##{t.number}: #{t.title}",
      Actor.platform()
    )
  end

  @doc false
  def words(h, n) when is_integer(n), do: words(h, Sunna.queue_task(h, n))

  def words(h, page) do
    names = Map.new(Sunna.queue_members(h), &{&1.assignee, &1.name})
    text(page, names)
  end

  @doc false
  def text(%{task: t, layers: layers, history: history} = page, names) do
    closed = Map.get(page, :closed)

    """
    ---
    title: #{yaml(t.title)}
    kind: task
    task: #{t.number}
    project: #{t.project}
    owner: #{yaml(name(t.owner, names))}
    by: #{yaml(name(t.owner, names))}
    posted_at: #{DateTime.to_iso8601(t.opened_at)}
    edited_at: #{edited(history, t)}
    status: #{t.status}
    template: #{t.template || "none"}
    rendered: from the house queue's rows; edits here are overwritten
    ---

    # #{t.title}

    **Done when:** #{t.outcome}

    Project `#{t.project}` · owner #{name(t.owner, names)} · #{closed || t.status}#{open(t)}
    #{waits_text(Map.get(page, :waits_on, []))}#{lineage(page)}
    #{links(t.links)}## Layers

    #{Enum.with_index(layers, 1) |> Enum.map_join("\n", &layer(&1, t, names, questions(page)))}
    #{removed_text(layers, questions(page), names)}#{waiting_text(Map.get(page, :waiting_tasks, []))}#{session_record(page, names)}
    ## History

    #{Enum.map_join(history, "\n", &history_line(&1, names))}
    """
  end

  # A delegated session's record (seshat#194): as fired; each accepted
  # write that changed its target, with its identity before and after;
  # those that changed nothing; its letters by citation and recipient,
  # held where held; its refused calls with the refusal's words; the tasks
  # and questions it linked; and how it stands. A receipt, naming targets
  # and never copying a write's words; each entry rendered once, by the
  # event it came from.
  defp session_record(%{task: %{session: %{} = s}} = page, names) do
    entries = s["entries"] || []
    by = &Enum.filter(entries, fn e -> e["outcome"] == &1 end)

    scope = Enum.map_join(s["scope"] || [], ", ", &"#{&1["kind"]} #{&1["given"] || &1["ref"]}")

    """

    ## Session record

    **As fired:** outcome as above; scope #{scope}; toolset #{Enum.join(s["tools"] || [], ", ")}; turn ceiling #{s["turns"]}; fired from #{from_kind(s["from"])}.

    **Prompt:** #{Words.one_line(to_string(s["prompt"] || ""))}

    #{record_list("Changed", by.("changed"), &changed_line/1)}#{record_list("No-op", by.("noop"), &"- #{&1["tool"]} on #{&1["target"]}")}#{record_list("Letters", by.("letter"), &letter_line/1)}#{record_list("Refused", by.("refused"), &"- #{&1["tool"]} on #{&1["target"]}: #{Words.one_line(to_string(&1["words"]))}")}#{linked(page, entries, names)}**How it stands:** #{standing(page, s)}
    """
  end

  defp session_record(_page, _names), do: ""

  defp from_kind(%{"kind" => "work", "task" => n}), do: "a work run on task ##{n}"
  defp from_kind(%{"kind" => "free_time"}), do: "free time"
  defp from_kind(_chat), do: "her chat"

  defp record_list(title, [], _line), do: "**#{title}:** none.\n\n"

  defp record_list(title, entries, line),
    do: "**#{title}:**\n\n" <> Enum.map_join(entries, "\n", line) <> "\n\n"

  defp changed_line(e) do
    identities =
      case {e["before"], e["after"]} do
        {nil, nil} -> ""
        {before, now} -> " (#{before || "none"} → #{now || "none"})"
      end

    "- #{e["tool"]} on #{e["target"]}#{identities}"
  end

  # By its citation, her own letter's (brain#225); an entry from before
  # citations were kept by its number, and one whose number could not be
  # read as sent all the same.
  defp letter_line(e) do
    how = if e["held"], do: "held for her chat's next batch", else: "sent"

    cited =
      cond do
        is_binary(e["citation"]) -> e["citation"]
        is_integer(e["letter"]) -> "letter ##{e["letter"]}"
        true -> "a letter, its number unread,"
      end

    "- #{cited} to #{e["to"]}, #{how}"
  end

  defp linked(page, entries, _names) do
    tasks = for %{"linked" => true, "target" => t} <- entries, do: t
    asked = for q <- questions(page), do: q.citation

    case tasks ++ asked do
      [] -> "**Linked tasks and questions:** none.\n\n"
      all -> "**Linked tasks and questions:** " <> Enum.join(all, ", ") <> ".\n\n"
    end
  end

  defp standing(page, s) do
    step =
      page.layers
      |> List.flatten()
      |> Enum.map_join(", ", &"#{&1.act_id} #{&1.status}")

    ends =
      case s["ended"] || [] do
        [] -> ""
        ended -> "; ended " <> Enum.map_join(ended, ", then ", & &1["how"])
      end

    "#{step}#{ends}."
  end

  # The last change the task's history records: what the Records list
  # reads as written.
  defp edited([], t), do: DateTime.to_iso8601(t.opened_at)
  defp edited(history, _t), do: history |> List.last() |> Map.fetch!(:at) |> DateTime.to_iso8601()

  defp open(%{status: "open", open_layer: i}) when is_integer(i), do: ", layer #{i + 1} open"
  defp open(_t), do: ""

  # The frozen proposal and its successor documents (sunna#152), and where
  # an adjacent task was found (sunna#156).
  defp lineage(page) do
    case Sunna.queue_lineage(page) do
      [] -> ""
      lines -> "\n" <> Enum.map_join(lines, "\n", &"**#{&1}**") <> "\n"
    end
  end

  defp links([]), do: ""
  defp links(links), do: "## Links\n\n" <> Enum.map_join(links, "\n", &"- #{&1}") <> "\n\n"

  defp layer({acts, i}, t, names, questions) do
    mark = if t.open_layer == i - 1, do: " (open)", else: ""

    "#{i}.#{mark} " <>
      Enum.map_join(acts, "; ", &act_text(&1, names)) <>
      Enum.map_join(acts, "", &step_questions(&1.act_id, questions, names))
  end

  defp questions(page), do: Map.get(page, :questions) || []

  # A step's questions under it (sunna#197, seshat#104): each by its
  # citation, with its status, answerer and answer; never an activity.
  defp step_questions(step, questions, names) do
    for q <- questions, q.asks == step, into: "", do: "\n   - " <> question_text(q, names)
  end

  # The questions of steps a layer edit removed (sunna#197), still citable.
  defp removed_text(layers, questions, names) do
    steps = layers |> List.flatten() |> Enum.map(& &1.act_id)

    case Enum.reject(questions, &(&1.asks in steps)) do
      [] ->
        ""

      qs ->
        "\n**Questions on removed steps** (sunna#197)\n\n" <>
          Enum.map_join(qs, "\n", &("- " <> question_text(&1, names) <> " (removed)")) <> "\n"
    end
  end

  defp question_text(q, names) do
    was = if q.alias, do: " (was `#{q.alias}`)", else: ""

    status =
      case q.status do
        "answered" -> "answered by #{name(q.answered_by, names)}: #{q.answer}"
        "withdrawn" -> "withdrawn: #{q.note}"
        "superseded" -> "superseded by `#{q.superseded_by}`"
        _open -> "open"
      end

    "`#{q.citation}`#{was} for #{name(q.answerer, names)}: #{q.decision} (lean: #{q.lean || "not recorded"}) — #{status}"
  end

  defp act_text(a, names) do
    pin = a.approved_pin || a.pin
    art = if a.artifact, do: " on #{a.artifact}#{pin_text(pin)}", else: ""
    imported = if a.imported, do: ", imported", else: ""
    "`#{a.act_id}` #{a.type}#{art}, #{name(a.assignee, names)}, #{a.view}#{imported}"
  end

  defp pin_text(nil), do: ""
  defp pin_text(false), do: ""
  defp pin_text(pin), do: "@#{short(pin)}"

  # What the task waits on, and the tasks waiting on it (sunna#144).
  defp waits_text([]), do: ""

  defp waits_text(on),
    do: "\n**Waits on:** " <> Enum.map_join(on, "; ", &"task ##{&1.number} #{&1.title}") <> "\n"

  defp waiting_text([]), do: ""

  defp waiting_text(waiting),
    do:
      "\n## Waiting on this task\n\n" <>
        Enum.map_join(waiting, "\n", &"- task ##{&1.number} #{&1.title}") <> "\n"

  defp history_line(h, names) do
    who = name("#{h.actor_kind}:#{h.actor_id}", names)

    what =
      [h.act_id && "`#{h.act_id}`", h.what, h.outcome] |> Enum.reject(&is_nil/1) |> Enum.join(" ")

    pin = if h.pin, do: " @#{short(h.pin)}", else: ""
    note = if h.note, do: ": #{h.note}", else: ""
    "- #{Calendar.strftime(h.at, "%Y-%m-%d %H:%M")}Z #{what}#{pin} (#{who})#{note}"
  end

  defp name("coder:" <> id = a, names), do: coder_name(id, a, names)
  defp name("claude-code:" <> id = a, names), do: coder_name(id, a, names)

  defp name(a, names), do: Map.get(names, a, a)
  defp short(pin), do: String.slice(pin, 0, 7)
  # One line of the house's front matter, as `Words.render/2` writes it.
  defp yaml(text), do: Words.one_line(to_string(text))

  # Her coder by her name, never a runtime (sunna#217).
  defp coder_name(id, a, names) do
    case names["resident:" <> id] do
      nil -> a
      hers -> "#{hers}'s coder"
    end
  end
end

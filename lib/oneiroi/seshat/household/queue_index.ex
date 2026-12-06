defmodule Oneiroi.Seshat.QueueIndex do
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
  alias Oneiroi.Seshat.Household.Files
  alias Oneiroi.Seshat.Household.Records
  alias Oneiroi.Seshat.Workspace
  alias Oneiroi.Sunna

  @doc "Renders task `n`'s index document; `{:ok, commit | :nothing}`."
  def render(household_id, n) do
    case Sunna.queue_task(household_id, n) do
      nil ->
        {:ok, :nothing}

      page ->
        names = Map.new(Sunna.queue_members(household_id), &{&1.assignee, &1.name})

        # Into the queue's own workspace (sunna#135): the house's
        # repository for the house, a succession's for its own.
        Records.write(
          Workspace.keyed(household_id),
          [{page.task.index_doc, text(page, names)}],
          "Task ##{n}: #{page.task.title}",
          Actor.platform()
        )
    end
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

    #{Enum.with_index(layers, 1) |> Enum.map_join("\n", &layer(&1, t, names))}
    #{waiting_text(Map.get(page, :waiting_tasks, []))}
    ## History

    #{Enum.map_join(history, "\n", &history_line(&1, names))}
    """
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

  defp layer({acts, i}, t, names) do
    mark = if t.open_layer == i - 1, do: " (open)", else: ""

    "#{i}.#{mark} " <> Enum.map_join(acts, "; ", &act_text(&1, names))
  end

  defp act_text(a, names) do
    pin = a.approved_pin || a.pin
    art = if a.artifact, do: " on #{a.artifact}#{pin_text(pin)}", else: ""
    imported = if a.imported, do: ", imported", else: ""
    "`#{a.act_id}` #{a.type}#{art}, #{name(a.assignee, names)}, #{a.view}#{imported}#{asked(a)}"
  end

  # A question names the step it asks for and the decision (sunna#157).
  defp asked(%{type: "question", asks: asks, decision: decision}),
    do: ", asking for `#{asks}`: #{decision}"

  defp asked(_a), do: ""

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

  defp name("claude-code:" <> id = a, names) do
    case names["resident:" <> id] do
      nil -> a
      hers -> "#{hers}'s Claude Code"
    end
  end

  defp name(a, names), do: Map.get(names, a, a)
  defp short(pin), do: String.slice(pin, 0, 7)
  # One line of the house's front matter, as `Files.render/2` writes it.
  defp yaml(text), do: Files.one_line(to_string(text))
end

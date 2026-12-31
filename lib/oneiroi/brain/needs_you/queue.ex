defmodule Oneiroi.Brain.NeedsYou.Queue do
  @moduledoc """
  The house queue (sunna#80, brain#161): what needs the witness now,
  sunna#191's first group and nothing that comes later (brain#174): his
  activities ready or active in an open layer, and his open questions
  (sunna#197), each a question of his cited by its citation, a review only while it can be decided (one approved and awaiting
  its merge is the platform's), in a task that waits on nothing
  (sunna#144), as the bell's backlog section, in the queue's one order
  (sunna#265) with each one's place in words: the scheduled ones, then
  those whose backlog entry is closed, marked not scheduled. A step of a
  later layer is never listed, counted or pushed.

  The first group is read here from the queue's activities
  (`Sunna.queue_first_group/1`), by the same test as the waiting view's
  `now` group (sunna#191), `QueueReads.now?/1`.

  The section is the house's: the same on every resident's bell in the
  household. A step rings once (brain#112): `about.rings` is true on the
  bell of the resident who owns its task, or, for a task the witness
  owns, on the household's first resident's, and the push and the
  check-in count read only those.
  """
  @behaviour Oneiroi.Brain.NeedsYou.Source

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Brain.NeedsYou.Entry
  alias Oneiroi.Gaia
  alias Oneiroi.Sunna

  @doc "The entry kind."
  @spec kind() :: String.t()
  def kind, do: "activity"

  @doc "The bell's section these entries make (brain#161)."
  @spec section() :: String.t()
  def section, do: "backlog"

  @impl true
  def stages, do: [%{kind: kind(), screen: "queue"}]

  @impl true
  def entries(resident_id) do
    with {:ok, %{account_id: account_id}} when is_binary(account_id) <-
           AgathosDaimon.fetch(resident_id),
         %{id: household_id, members: members} <- Gaia.resident_household(resident_id) do
      residents = for m <- members, m.kind == "resident", do: "resident:#{m.id}"
      me = "resident:#{resident_id}"
      first? = List.first(residents) == me

      order =
        household_id
        |> Sunna.queue_activities(%{who: "witness:#{account_id}", views: ["ready", "active"]})
        |> Sunna.queue_first_group()
        |> Sunna.queue_order()

      steps =
        for c <- order.scheduled ++ order.not_scheduled do
          %Entry{
            kind: kind(),
            ref: c.act,
            since: c.ready_at || c.updated_at,
            screen: "queue",
            section: section(),
            about: %{
              task: c.task,
              task_title: c.task_title,
              project: c.project,
              type: c.type,
              artifact: c.artifact,
              # Why the platform has not merged this review's pull request
              # into staging yet (sunna#182), or nil.
              merge_gate: Map.get(c, :merge_gate),
              subject: "#{String.capitalize(c.type)} · #{c.task_title}",
              place: c.explanation,
              rings: c.owner == me or (first? and c.owner not in residents)
            }
          }
        end

      marks =
        for t <- Sunna.queue_tasks(household_id),
            m = t.mark,
            m["answerer"] == "witness:#{account_id}" do
          {:ok, since, _} = DateTime.from_iso8601(m["at"])

          %Entry{
            kind: kind(),
            ref: "#{t.number}/mark/#{m["at"]}",
            since: since,
            screen: "queue",
            section: section(),
            about: %{
              task: t.number,
              task_title: t.title,
              project: t.project,
              type: "questionable",
              artifact: nil,
              merge_gate: nil,
              subject:
                "Questionable ##{t.number} #{t.title} — #{m["marker"]} asked #{m["question"]}" <>
                  recommendation(m["referral"]) <>
                  Enum.map_join(m["concerns"], "", &" · #{&1["by"]}: #{&1["concern"]}"),
              place: nil,
              rings: t.owner == me or (first? and t.owner not in residents)
            }
          }
        end

      stopped(household_id, first?) ++
        marks ++
        steps ++
        questions(household_id, account_id, me, first?, residents) ++
        triage(household_id, me, first?, residents)
    else
      _none -> []
    end
  end

  defp stopped(household_id, first?) do
    for %{stopped: true} = m <- Sunna.unfinished_task_moves(household_id) do
      {:ok, since, _} = DateTime.from_iso8601(m.since)

      %Entry{
        kind: kind(),
        ref: "project-move/#{m.id}",
        since: since,
        screen: "queue",
        section: section(),
        about: %{
          task: m.task,
          task_title: "Index recovery stopped",
          project: m.new_project,
          type: "task",
          artifact: nil,
          merge_gate: nil,
          place: nil,
          rings: first?,
          subject:
            "Task ##{m.task} moved to #{m.new_project}. Index recovery stopped. #{m.last_failure} Ask for the same move to resume."
        }
      }
    end
  end

  # His open questions (sunna#197, brain#112, brain#174): each a question
  # of his, cited `<step>/q<n>`, counted while open and once, its ref the
  # citation, so nothing a send-back does rings or pushes it again.
  defp questions(household_id, account_id, me, first?, residents) do
    for q <- Sunna.queue_open_questions(household_id, "witness:#{account_id}") do
      %Entry{
        kind: kind(),
        ref: q.citation,
        since: q.asked_at,
        screen: "queue",
        section: section(),
        about: %{
          task: q.task,
          task_title: q.title,
          project: nil,
          type: "question",
          artifact: q.subject,
          merge_gate: nil,
          question: q.citation,
          asks: q.asks,
          subject: question_line(q),
          place: nil,
          rings: q.owner == me or (first? and q.owner not in residents)
        }
      }
    end
  end

  # What triage needs of him (sunna/queue#13): an attached filing, which
  # holds a step's close, as a question does; an unattached one only while
  # its source waits on it. Its ref is the task's triage, so it rings once.
  defp triage(household_id, me, first?, residents) do
    for e <- Sunna.queue_triage_list(household_id).open,
        is_map(e.attached) or e.source_waits do
      %Entry{
        kind: kind(),
        ref: "#{e.number}/triage",
        since: e.filed_at,
        screen: "queue",
        section: section(),
        about: %{
          task: e.number,
          task_title: e.title,
          project: nil,
          type: "triage",
          artifact: nil,
          merge_gate: nil,
          subject: triage_line(e),
          place: nil,
          rings: e.owner == me or (first? and e.owner not in residents)
        }
      }
    end
  end

  defp triage_line(%{attached: %{"act" => act}} = e),
    do: "In triage ##{e.number} #{e.title}: holds #{act}'s close"

  defp triage_line(e), do: "In triage ##{e.number} #{e.title}: its source waits on it"

  @doc "A witness's open question on his bell (sunna#197, U6): `Question <citation> on #<task> <title>: <decision>`."
  @spec question_line(map()) :: String.t()
  def question_line(q), do: "Question #{q.citation} on ##{q.task} #{q.title}: #{q.decision}"

  @doc "Whether an entry rings this resident's bell (brain#112): every entry but a house entry (a backlog step, a task's notice, brain#174, or a house check-in's miss, sunna/checkins#22) another resident's bell rings for."
  @spec rings?(map()) :: boolean()
  def rings?(%{about: %{rings: false}}), do: false
  def rings?(_entry), do: true
  defp recommendation(nil), do: ""

  defp recommendation(r),
    do: " · #{r["by"]} recommends #{r["recommendation"]} #{r["outcome"]} — #{r["note"]}"
end

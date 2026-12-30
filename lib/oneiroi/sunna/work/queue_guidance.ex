defmodule Oneiroi.Sunna.Work.QueueGuidance do
  @moduledoc """
  What a work-line run's prompt says beyond the activity itself
  (sunna#151 to sunna#158): the guidance its type takes in a task with a
  decision transfer, the questions on it with their answers (sunna#197),
  and the rules for work found beside the outcome and for asking.

  - a draft in a task with a decision transfer is a behavior proposal
    (`queue_behavior_proposal`, sunna#151);
  - a decision transfer reads the frozen pin and proposes the documents
    (`queue_decision_transfer`, sunna#153);
  - a review of the transfer's pull request checks the proposed
    documents (`queue_transfer_review`, sunna#154);
  - the implement after a transfer brings the documents to what it built
    (`queue_implement_docs`, sunna#155), and the author's review beside
    the PR review is the as-built review (`queue_as_built`);
  - resolve-conflicts reads the pull request's state and leaves a head
    (`queue_resolve_conflicts`, sunna#198), and a review of the pull
    request after a return whose approvals did not carry reads the
    resolution's range-diff as its main evidence (`queue_range_diff`,
    sunna#202);
  - every run carries the adjacent-task rule, the question and its
    fallback, and the copy-back (`queue_asking`, sunna#156 to sunna#158).

  Pure over a task's page as `QueueReads.task/2` reads it.
  """

  alias Oneiroi.Nisaba
  alias Oneiroi.Sunna.Rules
  alias Oneiroi.Sunna.Work.Sessions

  @doc """
  The type's guidance for activity `a` of the task `page`, or "", after
  what the task's waits hold, when it waits on another (sunna/queue#56):
  its gated sends, publishes and spends held by instruction.
  """
  @spec guidance(map(), map()) :: String.t()
  def guidance(page, a), do: waits(page) <> type_guidance(page, a)

  defp waits(%{waits_on: [_ | _] = on}),
    do:
      "\n\n" <>
        Nisaba.render_prompt!("queue_task_waits", %{
          waits: Enum.map_join(on, ", ", &"task ##{&1.number}")
        })

  defp waits(_page), do: ""

  defp type_guidance(page, a) do
    case {page, Rules.plugins_key(a)} do
      {%{task: %{session: %{} = s} = t}, "queue.session"} -> session_guidance(s, t, a)
      _other -> step_guidance(page, a)
    end
  end

  defp session_guidance(s, t, a) do
    c = Sessions.counts(s)

    record =
      case s["ended"] || [] do
        [] ->
          ""

        ended ->
          last = List.last(ended)

          "\n\n**Reopened.** It ended before as #{last["how"]}; its record so far, on this task's index document: changed #{c.changed}, no-op #{c.noop}, letters #{c.letters}, refused #{c.refused}."
      end

    Nisaba.render_prompt!("queue_session", %{
      from: from_words(s["from"]),
      prompt: s["prompt"],
      scope: Enum.map_join(s["scope"] || [], ", ", &"#{&1["kind"]} #{&1["ref"]}"),
      tools: Enum.join(s["tools"] || [], ", "),
      task: t.number,
      act: a.act_id,
      turns: s["turns"],
      spent: s["turns_spent"] || 0,
      record: record
    })
  end

  defp step_guidance(page, a) do
    acts = List.flatten(page.layers)

    case kind(acts, a) do
      nil -> ""
      name -> Nisaba.render_prompt!(name, %{frozen: frozen_words(page)}) <> range_diff(page, a)
    end
  end

  # A review of the pull request after a return whose approvals did not
  # carry reads the resolution's range-diff as its main evidence
  # (sunna#202): old base and approved head against new base and head.
  defp range_diff(page, a), do: range_diff(page, a, Rules.plugins_key(a))

  defp range_diff(%{merge: %{range_diff: %{} = rd}}, %{artifact: artifact}, "queue.review")
       when is_binary(artifact),
       do:
         "\n\n" <>
           Nisaba.render_prompt!("queue_range_diff", %{
             command: rd.command,
             old_base: rd.old_base || "unknown",
             old_head: rd.old_head,
             new_base: rd.new_base || "unknown",
             new_head: rd.new_head
           })

  defp range_diff(_page, _a, _key), do: ""

  @doc "The questions attached to activity `a` (sunna#197), each with its lean and its answer or open, or \"\": the step's record its next run reads."
  @spec questions(map(), map()) :: String.t()
  def questions(page, a) do
    case Enum.filter(Map.get(page, :questions) || [], &(&1.asks == a.act_id)) do
      [] ->
        ""

      qs ->
        "\n\n**Questions on it** (sunna#197), each with its answer once given; while one is open the step's work goes on, on its lean, and its close waits:\n\n" <>
          Enum.map_join(qs, "\n", &question_line/1)
    end
  end

  @doc "The rules for work found beside the outcome and for asking (sunna#156 to sunna#158)."
  @spec asking(pos_integer(), String.t()) :: String.t()
  def asking(task, act), do: Nisaba.render_prompt!("queue_asking", %{task: task, act: act})

  defp question_line(q) do
    answer =
      case q.status do
        "answered" -> "answered by #{q.answered_by}: #{q.answer}"
        "withdrawn" -> "withdrawn#{if q.note, do: ": #{q.note}", else: ""}, the lean standing"
        "superseded" -> "superseded by #{q.superseded_by}"
        _open -> "open, with #{q.answerer}"
      end

    "- #{q.citation} to #{q.answerer}: #{q.decision} (lean: #{q.lean || "not recorded"}) — #{answer}"
  end

  # Which guidance an activity takes: only in a task with a decision
  # transfer.
  # Resolve-conflicts takes its own in any task (sunna#198).
  # Dispatched by the activity's plugin, never its verb (sunna/queue#27):
  # a plugin that is not one of these takes none of their guidance.
  defp kind(acts, a), do: kind(acts, a, Rules.plugins_key(a))

  defp kind(_acts, _a, "queue.resolve-conflicts"), do: "queue_resolve_conflicts"

  defp kind(acts, a, key) do
    transfer = Enum.find(acts, &(Rules.plugins_key(&1) == "queue.decision-transfer"))

    cond do
      is_nil(transfer) -> nil
      key == "queue.decision-transfer" -> "queue_decision_transfer"
      key == "queue.draft" and a.layer < transfer.layer -> "queue_behavior_proposal"
      key == "queue.implement" and a.layer > transfer.layer -> "queue_implement_docs"
      key == "queue.review" -> review_kind(acts, a, transfer)
      true -> nil
    end
  end

  # A review thrown back to the transfer reviews it (sunna#154); one thrown
  # back to the implement after it, naming no merge, is the as-built
  # review (sunna#155). A review throwing back nowhere, as a task's layers
  # edited by hand can leave one, takes none: `back` is nil there, and
  # a run whose prompt raised on it never reached her.
  defp review_kind(acts, a, transfer) do
    back = Enum.find(acts, &(&1.act_id == a.throwback))

    cond do
      a.throwback == transfer.act_id ->
        "queue_transfer_review"

      a.action == "merge" ->
        nil

      is_map(back) and Rules.plugins_key(back) == "queue.implement" and
          back.layer > transfer.layer ->
        "queue_as_built"

      is_map(back) and Rules.plugins_key(back) == "queue.resolve-conflicts" ->
        "queue_as_built"

      true ->
        nil
    end
  end

  defp from_words(%{"kind" => "work", "task" => n}), do: "a work run on task ##{n}"
  defp from_words(%{"kind" => "free_time"}), do: "free time"
  defp from_words(_chat), do: "your chat"

  defp frozen_words(%{frozen: %{artifact: artifact, pin: pin}}) when is_binary(pin),
    do: "#{artifact}@#{String.slice(pin, 0, 12)}"

  defp frozen_words(_page), do: "its final behavior review's approved pin"
end

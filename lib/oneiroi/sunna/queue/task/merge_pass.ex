defmodule Oneiroi.Sunna.Queue.Task.MergePass do
  @moduledoc """
  The merge pass's moves on a task, a part of a task's aggregate
  (`Oneiroi.Sunna.Queue.Task`, sunna#136), the platform's alone and only on
  a task on doc-to-pr's resolve-conflicts version (sunna#199 (b)) whose
  merge's review has not settled:

  - a return (sunna#202, `QueueTask.Returns`): a conflict, failing checks
    after the head's one re-run, never a head behind staging alone
    (sunna/merge_pass#5); the third
    counted return escalates instead (sunna#203);
  - a refusal that is not a return (sunna#201, #204), recorded when its
    reason or head changes;
  - a head's one re-run of its failed checks, a queue fact (sunna#201);
  - the approvals of a head moved by more than a clean merge of staging
    lapsed, the reviews open again on the new head (sunna#200).

  Writes the task's `bounces`, `escalation`, `reruns` and `held`, and the
  returned activities' state.
  """

  import Kernel, except: [apply: 2]

  import Oneiroi.Sunna.Queue.Task.Acts, only: [activity: 3, completing: 4, put_act: 3]
  import Oneiroi.Sunna.Queue.Task.Guards, only: [same_pin?: 2]

  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Queue.Task.Acts
  alias Oneiroi.Sunna.Queue.Task.Questions
  alias Oneiroi.Sunna.Queue.Task.Returns
  alias Oneiroi.Sunna.Rules

  @held ~w(head_mismatch checks_not_green blocked mergeability_pending mergeability_unresolved)

  @doc "The commands this part decides."
  @spec handles() :: [module()]
  def handles, do: [C.ReturnPr, C.HoldMergePass, C.RecordRerun, C.LapseApprovals]

  @doc "The events this part folds."
  @spec folds() :: [module()]
  def folds, do: [E.PrReturned, E.MergePassHeld, E.ChecksRerun, E.ApprovalsLapsed]

  # ---- execute ----

  def execute(%{} = s, %C.ReturnPr{} = c) do
    with {:ok, task, review} <- pass_review(s, c),
         :ok <- reason_ok(c.reason, Returns.reasons()),
         :ok <- not_escalated(task),
         {:ok, rc} <- resolve_step(s, task, review) do
      attrs = %{
        reason: c.reason,
        head: c.head,
        failed_base: c.failed_base,
        ahead: c.ahead,
        witness: c.witness
      }

      Returns.events(s, task, review, rc, attrs, c, false)
    end
  end

  def execute(%{} = s, %C.HoldMergePass{} = c) do
    with {:ok, task, review} <- pass_review(s, c),
         :ok <- reason_ok(c.reason, @held) do
      if Map.get(task, :held) == {c.reason, c.head},
        do: [],
        else: %E.MergePassHeld{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          act: c.act,
          pr: review.artifact,
          reason: c.reason,
          head: c.head,
          approved_head: pin_of(s, task, review),
          approved_base: base_of(s, task, review),
          failed_base: c.failed_base,
          words: c.words
        }
    end
  end

  def execute(%{} = s, %C.RecordRerun{} = c) do
    with {:ok, task, review} <- pass_review(s, c),
         :ok <- named_head(c.head) do
      if c.head in (Map.get(task, :reruns) || []),
        do:
          {:error,
           Error.new(:sunna_queue_merge_pass_refused, :sunna_queue_rerun_spent,
             named: "#{Returns.short(c.head)} has had its one re-run already"
           )},
        else: %E.ChecksRerun{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          act: c.act,
          pr: review.artifact,
          head: c.head,
          runs: List.wrap(c.runs),
          words: rerun_words(c.head, List.wrap(c.runs))
        }
    end
  end

  def execute(%{} = s, %C.LapseApprovals{} = c) do
    with {:ok, task, review} <- pass_review(s, c),
         :ok <- named_head(c.head) do
      acts =
        for id <- Enum.at(task.layers, Rules.graph_layer_of(task, review.id)),
            a = s.acts[id],
            a.type == "review",
            is_binary(a.approved_pin),
            not same_pin?(a.approved_pin, c.head),
            do: id

      case acts do
        [] ->
          []

        [first | _] ->
          pin = s.acts[first].approved_pin

          completing(
            s,
            [
              %E.ApprovalsLapsed{
                actor: c.actor,
                at: c.at,
                id: c.id,
                task: c.task,
                act: c.act,
                pr: review.artifact,
                acts: acts,
                pin: pin,
                head: c.head,
                words:
                  "#{review.artifact} moved from #{Returns.short(pin)} to #{Returns.short(c.head)} by more than a clean merge of staging: the approvals of #{Returns.short(pin)} no longer count, and #{Enum.join(acts, ", ")} open again on the new head (sunna#200)."
              }
            ],
            c,
            &apply/2
          )
      end
    end
  end

  # ---- apply ----

  def apply(%{} = s, %E.PrReturned{} = e), do: Returns.fold(s, e)

  # The escalation's question, folded as its own part folds it.
  def apply(%{} = s, %E.QuestionAsked{} = e), do: Questions.apply(s, e)

  def apply(%{} = s, %E.MergePassHeld{} = e),
    do: put_task(s, e.task, held: {e.reason, e.head})

  def apply(%{} = s, %E.ChecksRerun{} = e) do
    task = s.tasks[e.task]
    put_task(s, e.task, reruns: (Map.get(task, :reruns) || []) ++ [e.head])
  end

  def apply(%{} = s, %E.ApprovalsLapsed{} = e) do
    s =
      Enum.reduce(List.wrap(e.acts), s, fn id, s ->
        put_act(s, id,
          status: "pending",
          approved_pin: nil,
          approved_base: nil,
          awaiting_merge: false
        )
      end)

    put_task(s, e.task, held: nil)
  end

  # The standing waiver's own pass may follow a lapse (sunna#181).
  def apply(%{} = s, %E.ReviewWaived{} = e), do: Acts.waived(s, e)

  # ---- the checks ----

  # The platform's, on a live merge's review into staging of a task on
  # the resolve-conflicts version, not yet settled.
  defp pass_review(s, c) do
    with :ok <- platform(c.actor),
         {:ok, task, review} <- activity(s, c.task, c.act) do
      cond do
        Map.get(task, :resolve_conflicts) != true ->
          {:error,
           Error.new(:sunna_queue_merge_pass_refused, :sunna_queue_pass_old_version,
             named: "task ##{task.number} is not on doc-to-pr's resolve-conflicts version"
           )}

        not (review.type == "review" and review.action == "merge" and
                 review.destination == "staging") ->
          {:error,
           Error.new(:sunna_queue_merge_pass_refused, :sunna_queue_pass_not_merge_review,
             named: "#{review.id} is not a merge's review into staging"
           )}

        review.status in ~w(done skipped) ->
          {:error,
           Error.new(:sunna_queue_merge_pass_refused, :sunna_queue_pass_settled,
             named: "#{review.id} has settled"
           )}

        true ->
          {:ok, task, review}
      end
    end
  end

  defp platform(%{kind: kind}) when kind in [:job, :platform], do: :ok

  defp platform(_actor),
    do:
      {:error,
       Error.new(:sunna_queue_merge_pass_refused, :sunna_queue_pass_not_platform,
         named: "only the merge pass makes this move"
       )}

  defp reason_ok(reason, allowed) do
    if reason in allowed,
      do: :ok,
      else:
        {:error,
         Error.new(:sunna_queue_merge_pass_refused, :sunna_queue_pass_reason,
           named: "#{inspect(reason)} is not one of #{Enum.join(allowed, ", ")}"
         )}
  end

  defp named_head(head) when is_binary(head) and head != "", do: :ok

  defp named_head(_none),
    do:
      {:error,
       Error.new(:sunna_queue_merge_pass_refused, :sunna_queue_pass_no_head,
         named: "the move names no head"
       )}

  defp not_escalated(task) do
    case Map.get(task, :escalation) do
      nil ->
        :ok

      _escalated ->
        {:error,
         Error.new(:sunna_queue_merge_pass_refused, :sunna_queue_pass_escalated,
           named: "task ##{task.number} is escalated to the witness"
         )}
    end
  end

  defp resolve_step(s, task, review) do
    case Returns.resolve_step(s, task, review) do
      nil ->
        {:error,
         Error.new(:sunna_queue_merge_pass_refused, :sunna_queue_pass_no_resolve_step,
           named: "task ##{task.number} has no resolve-conflicts step before #{review.id}"
         )}

      rc ->
        {:ok, rc}
    end
  end

  defp pin_of(s, task, review), do: layer_value(s, task, review, :approved_pin)
  defp base_of(s, task, review), do: layer_value(s, task, review, :approved_base)

  defp layer_value(s, task, review, key) do
    task.layers
    |> Enum.at(Rules.graph_layer_of(task, review.id) || 0, [])
    |> Enum.find_value(&Map.get(s.acts[&1] || %{}, key))
  end

  defp put_task(s, n, kv),
    do: %{s | tasks: Map.update!(s.tasks, n, &Enum.into(kv, &1))}

  defp rerun_words(head, []),
    do:
      "#{Returns.short(head)}'s checks failed and none is an Actions run the platform can re-run, so its one re-run counts as spent (sunna#201)."

  defp rerun_words(head, runs),
    do:
      "#{Returns.short(head)}'s failed Actions jobs re-run (runs #{Enum.join(runs, ", ")}): the head's one re-run (sunna#201)."
end

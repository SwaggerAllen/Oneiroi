defmodule Oneiroi.Sunna.QueueTask.Review do
  @moduledoc """
  A review decided and its merge settled, a part of a task's aggregate
  (`Oneiroi.Sunna.QueueTask`, sunna#136). A review is decided by its
  assignee alone, since the decision is the authorization (§6.1): an
  approval at the pin the reviewer saw, a refusal sending work back to
  an earlier activity (§7, sunna#114). A pull request's review with no
  merge step after it waits for the merge, which the platform settles
  from what it reads off GitHub (sunna#118). A lapsed approval
  (`QueueTask.Guards`) is folded here.

  Writes each activity's `status`, `approved_pin`, `waits_on`,
  `handed_off` and `awaiting_merge`.
  """

  import Kernel, except: [apply: 2]

  import Oneiroi.Sunna.QueueTask.Acts,
    only: [activity: 3, completing: 4, live: 3, me: 1, put_act: 3]

  import Oneiroi.Sunna.QueueTask.Guards, only: [authorized: 3, guards?: 2, same_pin?: 2]

  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.QueueCommands, as: C
  alias Oneiroi.Sunna.QueueGraph, as: G
  alias Oneiroi.Sunna.QueueRules, as: R

  @outcomes ~w(approved changes declined)

  @doc "The commands this part decides."
  @spec handles() :: [module()]
  def handles, do: [C.DecideReview, C.SettleMerge]

  @doc "The events this part folds."
  @spec folds() :: [module()]
  def folds, do: [E.ReviewDecided, E.ApprovalLapsed, E.MergeAwaited, E.MergeSettled]

  # ---- execute ----

  # The pull request merged (sunna#118): at the approved head the review
  # is done; at another, what merged was never approved, and the review
  # is blocked for a person to settle.
  def execute(%{} = s, %C.SettleMerge{} = c) do
    with {:ok, _task, act} <- activity(s, c.task, c.act),
         :ok <- platform_only(c.actor),
         :ok <- awaiting_merge(act) do
      if is_binary(c.sha) and is_binary(act.approved_pin) and same_pin?(c.sha, act.approved_pin) do
        completing(
          s,
          [
            %E.MergeSettled{
              actor: c.actor,
              at: c.at,
              id: c.id,
              task: c.task,
              act: c.act,
              sha: c.sha
            }
          ],
          c,
          &apply/2
        )
      else
        %E.ActivityBlocked{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          act: c.act,
          reason:
            "the pull request merged at #{short(c.sha)}, not at #{short(act.approved_pin)}, the revision approved; reopen the review to approve what merged, or skip it",
          waits_on: nil
        }
      end
    end
  end

  def execute(%{} = s, %C.DecideReview{} = c) do
    with {:ok, task, act} <- activity(s, c.task, c.act),
         :ok <- review(act),
         :ok <- live(s, task, act),
         :ok <- reviewer(act, c.actor),
         :ok <- outcome_ok(c.outcome),
         :ok <- seen_ok(act, c.pin, c.head) do
      decide(s, task, act, c)
    end
  end

  # ---- apply ----

  def apply(%{} = s, %E.MergeAwaited{} = e),
    do: put_act(s, e.act, status: "active", approved_pin: e.pin, awaiting_merge: true)

  def apply(%{} = s, %E.MergeSettled{} = e),
    do: put_act(s, e.act, status: "done", awaiting_merge: false)

  def apply(%{} = s, %E.ReviewDecided{outcome: "approved"} = e) do
    s = put_act(s, e.act, status: "done", approved_pin: e.pin)
    Enum.reduce(List.wrap(e.skipped), s, &put_act(&2, &1, status: "skipped"))
  end

  def apply(%{} = s, %E.ReviewDecided{} = e) do
    s = put_act(s, e.act, status: "pending", approved_pin: nil, awaiting_merge: false)
    # A returned review's approval goes with it (sunna#114): it approved
    # a revision that has just been sent back.
    Enum.reduce(
      List.wrap(e.returned),
      s,
      # Work sent back is handed off again, with what the review asked
      # (sunna#117).
      &put_act(&2, &1, status: "pending", waits_on: nil, approved_pin: nil, handed_off: false)
    )
  end

  def apply(%{} = s, %E.ApprovalLapsed{} = e) do
    s
    |> put_act(e.act, status: "pending", approved_pin: nil)
    |> put_act(e.gated, status: "pending")
  end

  # ---- the review's decision ----

  defp decide(s, task, act, %{outcome: "approved"} = c) do
    cond do
      slot?(act.artifact) ->
        {:error, Error.new(:sunna_queue_slot_open, :sunna_queue_decide_slot)}

      act.artifact && not R.words?(c.pin, 64) ->
        {:error, Error.new(:sunna_queue_pin_required, :sunna_queue_decide_pin)}

      true ->
        approve(s, task, act, c)
    end
  end

  defp decide(s, task, act, c) do
    target = c.return_to || act.throwback

    case returned(s, task, act, target) do
      {:ok, returned} ->
        %E.ReviewDecided{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          act: c.act,
          outcome: c.outcome,
          pin: c.pin,
          return_to: target,
          withhold: false,
          returned: returned,
          skipped: [],
          note: c.note
        }

      :error ->
        {:error, Error.new(:sunna_queue_return_required, :sunna_queue_decide_return)}
    end
  end

  defp approve(s, task, act, c) do
    skipped = if c.withhold == true, do: authorized(s, task, act), else: []

    decided = %E.ReviewDecided{
      actor: c.actor,
      at: c.at,
      id: c.id,
      task: c.task,
      act: c.act,
      outcome: "approved",
      pin: c.pin,
      return_to: nil,
      withhold: c.withhold == true,
      returned: [],
      skipped: skipped,
      note: c.note
    }

    if merge_awaited?(s, task, act),
      do:
        completing(
          s,
          [
            decided,
            %E.MergeAwaited{
              actor: c.actor,
              at: c.at,
              id: c.id,
              task: c.task,
              act: c.act,
              pin: c.pin
            }
          ],
          c,
          &apply/2
        ),
      else: completing(s, [decided], c, &apply/2)
  end

  # A pull request's review with no merge step after it is the merge
  # (sunna#118; the witness, 2026-11-27: "the conclusion of the pr review
  # is the merge"): approving it waits for the merge, at the pin approved.
  # A task that still has its merge step keeps it.
  defp merge_awaited?(s, task, review) do
    i = G.layer_of(task, review.id)

    review.action == "merge" and is_binary(review.artifact) and
      not Enum.any?(
        Enum.at(task.layers, i + 1) || [],
        &(s.acts[&1].type == "merge" and guards?(review, s.acts[&1]))
      )
  end

  # What a refusal sends back (§7): the target, an earlier activity of
  # the same task, ready again; everything finished between it and the
  # review back to waiting, and everything finished beside the review in
  # its own layer (sunna#114, the witness, 2026-11-27: a peer review
  # sharing the final review's layer kept its approval of the text sent
  # back). The review itself opens again (a new review, the refused one
  # kept in history).
  defp returned(_s, _task, _act, nil), do: :error

  defp returned(s, task, act, target) do
    from = G.layer_of(task, target)
    to = G.layer_of(task, act.id)

    if is_integer(from) and from < to do
      between =
        for i <- (from + 1)..to//1,
            id <- Enum.at(task.layers, i),
            id != act.id,
            s.acts[id].status in ~w(done skipped),
            do: id

      {:ok, [target | between]}
    else
      :error
    end
  end

  # ---- the checks ----

  # A merge is settled by what the platform reads off GitHub, never by a
  # person's word.
  defp platform_only(%{kind: kind}) when kind in [:job, :platform], do: :ok

  defp platform_only(_actor),
    do: {:error, Error.new(:sunna_queue_not_yours, :sunna_queue_merge_settle_not_yours)}

  defp awaiting_merge(act) do
    if Map.get(act, :awaiting_merge) == true and act.status == "active",
      do: :ok,
      else: {:error, Error.new(:sunna_queue_not_ready, :sunna_queue_merge_not_awaited)}
  end

  defp short(sha) when is_binary(sha), do: String.slice(sha, 0, 7)
  defp short(_none), do: "an unknown head"

  # The reviewer approves what was in front of them: a head read now that
  # differs from the pin they saw means the artifact changed as they read.
  defp seen_ok(_act, _pin, nil), do: :ok
  defp seen_ok(%{artifact: nil}, _pin, _head), do: :ok

  defp seen_ok(_act, pin, head) do
    if is_binary(pin) and same_pin?(pin, head),
      do: :ok,
      else: {:error, Error.new(:sunna_queue_changed_while_read, :sunna_queue_decide_moved)}
  end

  defp review(%{type: "review"}), do: :ok

  defp review(_act),
    do: {:error, Error.new(:sunna_queue_not_a_review, :sunna_queue_decide_not_review)}

  defp reviewer(act, actor) do
    if act.assignee == me(actor),
      do: :ok,
      else: {:error, Error.new(:sunna_queue_not_yours, :sunna_queue_decide_not_reviewer)}
  end

  defp outcome_ok(outcome) when outcome in @outcomes, do: :ok

  defp outcome_ok(_other),
    do: {:error, Error.new(:sunna_queue_invalid, :sunna_queue_decide_outcome)}

  defp slot?(artifact), do: is_binary(artifact) and String.starts_with?(artifact, "slot:")
end

defmodule Oneiroi.Sunna.Queue.Task.Review do
  @moduledoc """
  A review decided and its merge settled, a part of a task's aggregate
  (`Oneiroi.Sunna.Queue.Task`, sunna#136). A review is decided by its
  assignee alone, since the decision is the authorization (§6.1): an
  approval at the pin the reviewer saw, a refusal sending work back to
  an earlier activity (§7, sunna#114). A pull request's review with no
  merge step after it waits for the merge, which the platform settles
  from what it reads off GitHub (sunna#118). A lapsed approval
  (`QueueTask.Guards`) is folded here.

  A merge's review is of a pull request: one is attached to it, in place
  of whatever it named (sunna#139), and an approval of one that names
  none is refused rather than left waiting on a merge nothing can see
  (sunna#140). A refusal goes back to the earlier activity the reviewer
  names, else to the review's throwback (sunna#142).

  Writes each activity's `status`, `approved_pin`, `waits_on`,
  `handed_off`, `awaiting_merge` and, for a pull request attached,
  `artifact`.
  """

  import Kernel, except: [apply: 2]

  import Oneiroi.Sunna.Queue.Task.Acts,
    only: [
      activity: 3,
      coder_of: 1,
      close_waits: 2,
      completing: 4,
      finished_words: 1,
      live: 3,
      me: 1,
      moved_past: 3,
      open_task: 2,
      optional_words: 1,
      put_act: 3,
      returned_after: 4,
      standing_waiver: 5,
      waived: 2
    ]

  import Oneiroi.Sunna.Queue.Task.Guards,
    only: [authorized: 3, merge_awaited?: 3, same_pin?: 2, waivable: 3]

  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Queue.Task.Returns
  alias Oneiroi.Sunna.Rules

  @outcomes ~w(approved changes declined)

  @doc "The commands this part decides."
  @spec handles() :: [module()]
  def handles,
    do: [
      C.DecideReview,
      C.SettleMerge,
      C.AttachPr,
      C.RespellArtifacts,
      C.SettleRelease,
      C.SettleAutoMerge,
      C.HoldAutoMerge,
      C.StandWaiver,
      C.WithdrawWaiver
    ]

  @doc "The events this part folds."
  @spec folds() :: [module()]
  def folds,
    do: [
      E.ReviewDecided,
      E.ApprovalLapsed,
      E.MergeAwaited,
      E.MergeSettled,
      E.PrAttached,
      E.ArtifactsRespelled,
      E.ReleaseAwaited,
      E.ReleaseSettled,
      E.ReviewWaived,
      E.WaiverStood,
      E.WaiverWithdrawn,
      E.MergedByPlatform,
      E.AutoMergeHeld
    ]

  # ---- execute ----

  # The pull request merged (sunna#118): at the approved head the review
  # is done; at another, what merged was never approved, and the review
  # is blocked for a person to settle. Into another branch than the
  # review's destination (sunna#161), it can never settle, since a pull
  # request merges once: blocked, saying both branches.
  def execute(%{} = s, %C.SettleMerge{} = c) do
    with {:ok, task, act} <- activity(s, c.task, c.act),
         :ok <- platform_only(c.actor),
         :ok <- awaiting_merge(act) do
      cond do
        other_base?(act, c.base) ->
          blocked(
            c,
            "the pull request merged into #{c.base}, not into #{act.destination}, the branch this review expects; reopen the review and attach a pull request into #{act.destination}, or skip it"
          )

        is_binary(c.sha) and is_binary(act.approved_pin) and same_pin?(c.sha, act.approved_pin) ->
          settled(s, c)

        # A waived review pinned nothing (sunna#180): whatever merged into
        # its destination settles it.
        is_binary(Map.get(act, :waived_by)) and is_nil(act.approved_pin) ->
          settled(s, c)

        true ->
          [
            blocked(
              c,
              "the pull request merged at #{short(c.sha)}, not at #{short(act.approved_pin)}, the revision approved; reopen the review to approve what merged, or skip it"
            )
            | anomaly(s, task, act, c)
          ]
      end
    end
  end

  # A pull request attached to a merge's review (sunna#139): in place of
  # an open slot, a word, or a document named by mistake (task #12,
  # 2026-12-04: 12.7 named the design, was approved, and waited on a
  # merge that could never come). Approved and waiting already, the
  # review stands for the pull request's head as read now.
  # The citation migration's respelling (sunna#212, seshat#150): only
  # the platform's, and only what still holds the string it read.
  def execute(%{} = s, %C.RespellArtifacts{actor: %{kind: :platform}} = c) do
    changes =
      for %{"act" => act, "field" => field, "from" => from, "to" => _to} = change <-
            List.wrap(c.changes),
          field in ["artifact", "result"],
          %{} = a <- [Map.get(s.acts, act)],
          Map.get(a, String.to_existing_atom(field)) == from,
          do: change

    if changes == [],
      do: [],
      else: %E.ArtifactsRespelled{
        actor: c.actor,
        at: c.at,
        id: c.id,
        task: c.task,
        changes: changes
      }
  end

  def execute(_s, %C.RespellArtifacts{}),
    do: {:error, Error.new(:sunna_queue_not_yours, :sunna_queue_respell_platform)}

  def execute(%{} = s, %C.AttachPr{} = c) do
    artifact = Rules.blank_nil(c.artifact)

    with {:ok, task, act} <- activity(s, c.task, c.act),
         :ok <- merge_review(act),
         :ok <- not_finished(act),
         :ok <- pr_given(act, artifact),
         :ok <- base_ok(act, artifact, c.base),
         :ok <- may_attach_pr(s, task, act, c.actor) do
      if artifact == act.artifact,
        do: [],
        else: %E.PrAttached{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          act: c.act,
          from: act.artifact,
          to: artifact,
          acts: [act.id | sharing(s, task, act)],
          pin: if(Map.get(act, :awaiting_merge) == true, do: c.head)
        }
    end
  end

  # Main contains the commit that merged the task's pull request into
  # staging (sunna#161, brain#164): the release is done, by the platform
  # alone, completing its task as any last activity does.
  def execute(%{} = s, %C.SettleRelease{} = c) do
    with {:ok, _task, act} <- activity(s, c.task, c.act),
         :ok <- platform_settles_release(c.actor),
         :ok <- awaiting_release(act) do
      completing(
        s,
        [
          %E.ReleaseSettled{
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
    end
  end

  # The platform merged the task's pull request into staging (sunna#182):
  # only a review already approved or waived can settle.
  def execute(%{} = s, %C.SettleAutoMerge{} = c) do
    with {:ok, task, act} <- activity(s, c.task, c.act),
         :ok <- platform_merges(c.actor),
         :ok <- staging_merge(s, task, act),
         :ok <- awaiting_merge(act) do
      completing(
        s,
        [
          %E.MergedByPlatform{
            actor: c.actor,
            at: c.at,
            id: c.id,
            task: c.task,
            act: c.act,
            pr: act.artifact,
            sha: c.sha,
            gate: c.gate
          }
        ],
        c,
        &apply/2
      )
    end
  end

  # Why nothing merged yet (sunna#182), recorded when the line changes.
  def execute(%{} = s, %C.HoldAutoMerge{} = c) do
    with {:ok, task, act} <- activity(s, c.task, c.act),
         :ok <- platform_merges(c.actor),
         :ok <- staging_merge(s, task, act) do
      if Map.get(act, :merge_gate) == c.line,
        do: [],
        else: %E.AutoMergeHeld{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          act: c.act,
          kind: c.kind,
          line: c.line
        }
    end
  end

  # A reviewer waives her own review (sunna#180): its assignee alone,
  # while it is undecided, never in front of a gated activity still to
  # run. Ready or active, it is waived now; still pending behind an
  # earlier layer, it is waived ahead (sunna#184): her standing waiver
  # stands from it and waives it when it becomes ready.
  def execute(%{} = s, %C.DecideReview{outcome: "waived"} = c) do
    with {:ok, task, act} <- activity(s, c.task, c.act),
         :ok <- review(act),
         :ok <- waiver(act, c.actor),
         :ok <- undecided(act),
         :ok <- optional_words(c.note) do
      case live(s, task, act) do
        :ok -> waive_now(s, task, act, c)
        refused -> waive_ahead(s, task, act, c, refused)
      end
    end
  end

  def execute(%{} = s, %C.DecideReview{} = c) do
    with {:ok, task, act} <- activity(s, c.task, c.act),
         :ok <- review(act),
         :ok <- live(s, task, act),
         :ok <- reviewer(act, c.actor),
         :ok <- outcome_ok(c.outcome),
         :ok <- close_waits(s, act),
         :ok <- rest_ok(c.outcome, c.waive_rest),
         :ok <- pr_named(s, task, act, c.outcome),
         :ok <- fresh_pin(task, c),
         :ok <- seen_ok(act, c.pin, c.head) do
      decide(s, task, act, c)
    end
  end

  # Waive all my reviews, from the task (sunna#184): her standing waiver
  # stands from the task itself; every review of hers live now and
  # undecided is waived at once, and each later one as it becomes ready
  # (sunna#181). One the waiver may not waive (sunna#180) waits for her.
  def execute(%{} = s, %C.StandWaiver{} = c) do
    with {:ok, task} <- open_task(s, c.task),
         :ok <- holds_a_review(s, task, me(c.actor)),
         :ok <- optional_words(c.note) do
      by = me(c.actor)

      stood = %E.WaiverStood{
        actor: c.actor,
        at: c.at,
        id: c.id,
        task: c.task,
        act: nil,
        by: by,
        note: Rules.blank_nil(c.note) || "#{by} waives her reviews on this task."
      }

      # Taken already, so not pending: the standing waiver's own pass
      # (`Acts.standing_waived/3`) waives only those ready and untaken.
      taken =
        for layer <- task.layers,
            id <- layer,
            %{type: "review", status: "active", assignee: ^by} = act <- [s.acts[id]],
            undecided(act) == :ok,
            waivable(s, task, act) == :ok,
            do: standing_waiver(s, task, act, "task", c)

      completing(s, [stood | taken], c, &apply/2)
    end
  end

  # Unwaive (sunna#184): her standing waiver on the task withdrawn, from
  # the task or from one of her reviews; a review she waived opens again
  # for her to decide, as a reopen does, while nothing after it has moved
  # past it.
  def execute(%{} = s, %C.WithdrawWaiver{act: nil} = c) do
    with {:ok, task} <- open_task(s, c.task),
         :ok <- optional_words(c.note) do
      case withdrawn(task, me(c.actor), nil, c) do
        [] ->
          {:error,
           Error.new(:sunna_queue_not_ready, :sunna_queue_unwaive_none,
             named: "you hold no standing waiver on task ##{c.task}"
           )}

        events ->
          events
      end
    end
  end

  def execute(%{} = s, %C.WithdrawWaiver{} = c) do
    with {:ok, task, act} <- activity(s, c.task, c.act),
         :ok <- review(act),
         :ok <- waiver(act, c.actor),
         :ok <- optional_words(c.note) do
      withdrawn = withdrawn(task, act.assignee, act.id, c)

      cond do
        is_binary(Map.get(act, :waived_by)) ->
          unwaived(s, task, act, withdrawn, c)

        withdrawn != [] and act.status == "pending" ->
          withdrawn

        true ->
          {:error,
           Error.new(:sunna_queue_not_ready, :sunna_queue_unwaive_not_waived,
             named: "#{act.id} is not waived"
           )}
      end
    end
  end

  # A review she waived opens again for her, while nothing after it has
  # moved past it.
  defp unwaived(s, task, act, withdrawn, c) do
    with :ok <- nothing_moved_past(s, task, act) do
      reopened = %E.ActivityReopened{
        actor: c.actor,
        at: c.at,
        id: c.id,
        task: c.task,
        act: act.id,
        released: false,
        note: Rules.blank_nil(c.note) || "Unwaived by its reviewer: hers to decide again."
      }

      withdrawn ++ [reopened | returned_after(s, task, act, c)]
    end
  end

  # ---- the waiver, now or ahead (sunna#180, #184) ----

  defp waive_now(s, task, act, c) do
    with :ok <- waivable(s, task, act) do
      waived =
        %E.ReviewWaived{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          act: c.act,
          by: act.assignee,
          from: nil,
          awaiting: merge_awaited?(s, task, act),
          note: c.note
        }

      completing(s, [waived | stood(act, c)], c, &apply/2)
    end
  end

  # Pending behind a layer still to open (sunna#184): its standing waiver
  # stands from it, and waives it, and her others, as each becomes ready.
  # One in front of a gated activity is refused now, since its waiver
  # would never come; a merge's review needs its pull request only by
  # then (the build attaches it, sunna#141).
  defp waive_ahead(_s, _task, %{status: status}, _c, refused) when status != "pending",
    do: refused

  defp waive_ahead(s, task, act, c, _refused) do
    case authorized(s, task, act) do
      [] ->
        stood = %E.WaiverStood{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          act: act.id,
          by: act.assignee,
          note: ahead_note(act, c.note)
        }

        completing(s, [stood], c, &apply/2)

      gated ->
        {:error,
         Error.new(:sunna_queue_review_required, :sunna_queue_waive_ahead_gated,
           named:
             "#{act.id} stands in front of #{Enum.join(gated, ", ")}, which runs only on its approval, so it cannot be waived"
         )}
    end
  end

  # Her own note, or one saying what the waiver ahead is.
  defp ahead_note(act, note) do
    case Rules.blank_nil(note) do
      text when text in [nil, "Waived without a note."] ->
        "#{act.id}'s reviewer waives it ahead, and her later reviews on this task."

      text ->
        text
    end
  end

  # Her standing waiver withdrawn, when she holds one (sunna#184).
  defp withdrawn(task, by, act, c) do
    if Map.has_key?(Map.get(task, :waivers) || %{}, by),
      do: [
        %E.WaiverWithdrawn{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          act: act,
          by: by,
          note: Rules.blank_nil(c.note) || "#{by} no longer waives her reviews on this task."
        }
      ],
      else: []
  end

  # Nothing after it has moved past it (sunna#116, #132), or the refusal
  # naming what has: an unwaive reopens, and a reopen refuses the same.
  defp nothing_moved_past(s, task, act) do
    case moved_past(s, task, act) do
      [] ->
        :ok

      moved ->
        {:error,
         Error.new(:sunna_queue_waiver_moved_on, :sunna_queue_unwaive_moved_on,
           moved: moved,
           named: "#{Enum.join(moved, ", ")} after #{act.id} #{finished_words(moved)}"
         )}
    end
  end

  # ---- apply ----

  def apply(%{} = s, %E.MergeAwaited{} = e),
    do: put_act(s, e.act, status: "active", approved_pin: e.pin, awaiting_merge: true)

  def apply(%{} = s, %E.MergeSettled{} = e),
    do: put_act(remember_merge(s, e), e.act, status: "done", awaiting_merge: false)

  def apply(%{} = s, %E.ReleaseAwaited{} = e),
    do: put_act(s, e.act, status: "active", awaiting_release: true)

  def apply(%{} = s, %E.ReleaseSettled{} = e),
    do: put_act(remember_merge(s, e), e.act, status: "done", awaiting_release: false)

  def apply(%{} = s, %E.ReviewWaived{} = e), do: waived(s, e)

  # Her standing waiver on the task (sunna#181), from this decision; set
  # from the task itself, from "task" (sunna#184).
  def apply(%{} = s, %E.WaiverStood{} = e) do
    task = s.tasks[e.task]
    waivers = Map.put(Map.get(task, :waivers) || %{}, e.by, e.act || "task")
    %{s | tasks: Map.put(s.tasks, e.task, Map.put(task, :waivers, waivers))}
  end

  def apply(%{} = s, %E.WaiverWithdrawn{} = e) do
    task = s.tasks[e.task]
    waivers = Map.delete(Map.get(task, :waivers) || %{}, e.by)
    %{s | tasks: Map.put(s.tasks, e.task, Map.put(task, :waivers, waivers))}
  end

  def apply(%{} = s, %E.MergedByPlatform{} = e),
    do:
      put_act(remember_merge(s, e), e.act, status: "done", awaiting_merge: false, merge_gate: nil)

  def apply(%{} = s, %E.AutoMergeHeld{} = e), do: put_act(s, e.act, merge_gate: e.line)

  def apply(%{} = s, %E.ArtifactsRespelled{} = e) do
    e.changes
    |> List.wrap()
    # Stored and read back, each change's keys come back as atoms.
    |> Enum.map(&Map.new(&1, fn {k, v} -> {to_string(k), v} end))
    |> Enum.reduce(s, fn %{"act" => act, "field" => field, "to" => to}, s ->
      if Map.has_key?(s.acts, act),
        do: put_act(s, act, [{String.to_existing_atom(field), to}]),
        else: s
    end)
  end

  def apply(%{} = s, %E.PrAttached{} = e) do
    s = Enum.reduce(List.wrap(e.acts), s, &put_act(&2, &1, artifact: e.to))

    if Map.get(s.acts[e.act], :awaiting_merge) == true,
      do: put_act(s, e.act, approved_pin: e.pin),
      else: s
  end

  def apply(%{} = s, %E.ReviewDecided{outcome: "approved"} = e) do
    s = put_act(s, e.act, status: "done", approved_pin: e.pin, approved_base: e.base)
    Enum.reduce(List.wrap(e.skipped), s, &put_act(&2, &1, status: "skipped"))
  end

  def apply(%{} = s, %E.ReviewDecided{} = e) do
    s =
      put_act(s, e.act,
        status: "pending",
        approved_pin: nil,
        awaiting_merge: false,
        waived_by: nil,
        waived_from: nil
      )

    # A returned review's approval goes with it (sunna#114): it approved
    # a revision that has just been sent back.
    Enum.reduce(
      List.wrap(e.returned),
      s,
      # Work sent back is handed off again, with what the review asked
      # (sunna#117).
      &put_act(&2, &1,
        status: "pending",
        waits_on: nil,
        approved_pin: nil,
        handed_off: false,
        awaiting_merge: false,
        waived_by: nil,
        waived_from: nil
      )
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

      act.artifact && Rules.words_fault(c.pin, 64) == :blank ->
        {:error, Error.new(:sunna_queue_pin_required, :sunna_queue_decide_pin)}

      act.artifact && not Rules.words?(c.pin, 64) ->
        {:error,
         Error.new(:sunna_queue_pin_required, :sunna_queue_decide_pin_long,
           named:
             Rules.too_long_words("the pin", String.length(c.pin), 64, "give the commit you read")
         )}

      true ->
        approve(s, task, act, c)
    end
  end

  # A refusal goes back to the activity the reviewer names, else to the
  # review's throwback (sunna#142); with neither, or one that is not an
  # earlier activity of the task, the refusal says which, and names the
  # activities it could go back to.
  defp decide(s, task, act, c) do
    target = Rules.blank_nil(c.return_to) || act.throwback

    with {:ok, returned} <- return_check(s, task, act, target) do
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
    end
  end

  @doc """
  Whether a refusal of review `act` may go back to `target` (nil: none
  named and no throwback), by the decide route's own rule (sunna/queue#32):
  `{:ok, returned}`, the activities it would put back, or `{:error,
  error}` with the route's refusal. The review read asks it of each
  earlier activity (sunna/queue#3), so it holds what the route refuses.
  """
  @spec return_check(map(), map(), map(), String.t() | nil) ::
          {:ok, [String.t()]} | {:error, map()}
  def return_check(s, task, act, target) do
    with {:ok, returned} <- returned(s, task, act, target),
         :ok <- returns_allowed(s, act, returned) do
      {:ok, returned}
    else
      :error -> {:error, return_refused(s, task, act, target)}
      {:error, _} = refused -> refused
    end
  end

  # A return that would put back a step whose plugin refuses a reopen as
  # it stands, or one skipped for having nothing to do, is refused, and
  # nothing is recorded (sunna/queue#32): the reviewer blocks her review
  # with her reason instead. Whether it may be put back is the one check
  # the step's own Reopen asks, said in its words (sunna/queue#47).
  defp returns_allowed(s, act, returned) do
    case Enum.find_value(returned, &((e = Rules.gates_reopen_refusal(s.acts[&1])) && {&1, e})) do
      nil ->
        :ok

      {id, reopen} ->
        {:error,
         Error.new(:sunna_queue_return_refused, :sunna_queue_decide_return_reopen_refused,
           named:
             "#{act.id}'s return would put #{id} back to waiting, and #{Keyword.fetch!(reopen.details, :named)}; if you cannot approve, block your review with your reason (queue (action: \"move\", move: \"block\")), which reaches the witness"
         )}
    end
  end

  defp return_refused(s, task, act, nil),
    do:
      Error.new(:sunna_queue_return_required, :sunna_queue_decide_return,
        named:
          "#{act.id} has no throwback and none was named; it can go back to #{earlier(s, task, act)}"
      )

  defp return_refused(s, task, act, target),
    do:
      Error.new(:sunna_queue_return_required, :sunna_queue_decide_return_not_earlier,
        named:
          "#{target} is not an earlier activity of task ##{task.number}; #{act.id} can go back to #{earlier(s, task, act)}"
      )

  # The activities before the review's layer, as a refusal names them.
  defp earlier(s, task, act) do
    ids =
      for layer <- Enum.take(task.layers, Rules.graph_layer_of(task, act.id) || 0),
          id <- layer,
          Map.has_key?(s.acts, id),
          do: id

    case ids do
      [] -> "nothing: it is in the task's first layer"
      ids -> Enum.join(ids, ", ")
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
      note: c.note,
      base: c.base
    }

    # A pull request's review with no merge step after it is the merge
    # (sunna#118; the witness, 2026-11-27: "the conclusion of the pr
    # review is the merge"): approving it waits for the merge, at the pin
    # approved (`Guards.merge_awaited?/3`).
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
          ] ++ stood(act, c),
          c,
          &apply/2
        ),
      else: completing(s, [decided | stood(act, c)], c, &apply/2)
  end

  # Review once, then waive the rest (sunna#181): the decision also
  # stands as a waiver of her later reviews on the task.
  defp stood(act, %{waive_rest: true} = c),
    do: [
      %E.WaiverStood{
        actor: c.actor,
        at: c.at,
        id: c.id,
        task: c.task,
        act: act.id,
        by: act.assignee,
        note: "#{act.id}'s reviewer waives her later reviews on this task."
      }
    ]

  defp stood(_act, _c), do: []

  # What a refusal sends back (§7): the target, an earlier activity of
  # the same task, ready again; everything finished between it and the
  # review back to waiting, and everything finished beside the review in
  # its own layer (sunna#114, the witness, 2026-11-27: a peer review
  # sharing the final review's layer kept its approval of the text sent
  # back). The review itself opens again (a new review, the refused one
  # kept in history).
  defp returned(_s, _task, _act, nil), do: :error

  defp returned(s, task, act, target) do
    from = Rules.graph_layer_of(task, target)
    to = Rules.graph_layer_of(task, act.id)

    if is_integer(from) and from < to do
      between =
        for i <- (from + 1)..to//1,
            id <- Enum.at(task.layers, i),
            id != act.id,
            s.acts[id].status in ~w(done skipped) or awaiting_merge?(s.acts[id]),
            do: id

      {:ok, [target | between]}
    else
      :error
    end
  end

  # ---- the checks ----

  # A waiver is its assignee's alone (sunna#180): the owner and a witness
  # cannot give up another's review.
  # Waive all is a reviewer's (sunna/queue#25): she holds a review on the
  # task while one is assigned exactly to her and neither done nor
  # skipped; a waived review is done.
  defp holds_a_review(s, task, by) do
    held? =
      Enum.any?(List.flatten(task.layers), fn id ->
        a = s.acts[id]

        a.type == "review" and a.assignee == by and a.status not in ~w(done skipped) and
          not is_binary(Map.get(a, :waived_by))
      end)

    if not is_nil(by) and held?,
      do: :ok,
      else:
        {:error,
         Error.new(:sunna_queue_no_review_held, :sunna_queue_waive_all_none,
           named:
             "you hold no review on task ##{task.number}, so there is nothing of yours to waive"
         )}
  end

  defp waiver(act, actor) do
    if act.assignee == me(actor),
      do: :ok,
      else:
        {:error,
         Error.new(:sunna_queue_not_yours, :sunna_queue_waive_not_reviewer,
           named: "#{act.id} is #{act.assignee}'s review, and only its reviewer waives it"
         )}
  end

  # A review approved and waiting on its merge, or waived already, has
  # been decided.
  defp undecided(act) do
    if is_binary(act.approved_pin) or is_binary(Map.get(act, :waived_by)),
      do:
        {:error,
         Error.new(:sunna_queue_not_ready, :sunna_queue_waive_decided,
           named: "#{act.id} is already #{if act.approved_pin, do: "approved", else: "waived"}"
         )},
      else: :ok
  end

  # A refusal sets no standing waiver (sunna#181).
  defp rest_ok(outcome, true) when outcome != "approved",
    do: {:error, Error.new(:sunna_queue_invalid, :sunna_queue_waive_rest_on_refusal)}

  defp rest_ok(_outcome, _rest), do: :ok

  defp platform_merges(%{kind: kind}) when kind in [:job, :platform], do: :ok

  defp platform_merges(_actor),
    do: {:error, Error.new(:sunna_queue_not_yours, :sunna_queue_auto_merge_not_yours)}

  # A live merge's review into staging (sunna#182): ready or active.
  defp staging_merge(s, task, act) do
    with :ok <- live(s, task, act) do
      if act.type == "review" and act.action == "merge" and act.destination == "staging",
        do: :ok,
        else:
          {:error,
           Error.new(:sunna_queue_not_a_merge_review, :sunna_queue_auto_merge_not_staging,
             named: "#{act.id} is not a merge's review into staging"
           )}
    end
  end

  # A merge is settled by what the platform reads off GitHub, never by a
  # person's word.
  defp platform_only(%{kind: kind}) when kind in [:job, :platform], do: :ok

  defp platform_only(_actor),
    do: {:error, Error.new(:sunna_queue_not_yours, :sunna_queue_merge_settle_not_yours)}

  defp platform_settles_release(%{kind: kind}) when kind in [:job, :platform], do: :ok

  defp platform_settles_release(_actor),
    do:
      {:error, Error.new(:sunna_queue_release_by_platform, :sunna_queue_release_settle_not_yours)}

  defp awaiting_release(act) do
    if Map.get(act, :awaiting_release) == true and act.status == "active",
      do: :ok,
      else: {:error, Error.new(:sunna_queue_not_ready, :sunna_queue_release_not_awaited)}
  end

  # A pull request goes into the branch its review names (sunna#161): one
  # whose base is another is refused at its attach, naming both. A base
  # that cannot be read, or a review naming no destination, checks
  # nothing.
  defp base_ok(%{destination: dest} = act, artifact, base)
       when is_binary(dest) and is_binary(base) and base != dest,
       do:
         {:error,
          Error.new(:sunna_queue_pr_base, :sunna_queue_attach_pr_base,
            named: "#{artifact} goes into #{base}, and #{act.id} names #{dest} as its destination"
          )}

  defp base_ok(_act, _artifact, _base), do: :ok

  defp awaiting_merge(act) do
    if Map.get(act, :awaiting_merge) == true and act.status == "active",
      do: :ok,
      else: {:error, Error.new(:sunna_queue_not_ready, :sunna_queue_merge_not_awaited)}
  end

  # An approval of a merge's review that waits on the merge names a pull
  # request, or it is refused before anything else is read (sunna#140):
  # approved, a document would wait on a merge the platform can never
  # see. An open slot keeps its own refusal.
  defp pr_named(s, task, act, "approved") do
    if slot?(act.artifact) or not merge_awaited?(s, task, act) or Rules.pr_citation?(act.artifact),
      do: :ok,
      else:
        {:error,
         Error.new(:sunna_queue_pr_required, :sunna_queue_decide_not_a_pr,
           named: "#{act.id} lets a pull request merge, and #{act.artifact} is not one"
         )}
  end

  defp pr_named(_s, _task, _act, _refusal), do: :ok

  # A review whose approval lets a merge (sunna#139).
  defp merge_review(%{type: "review", action: "merge"}), do: :ok

  defp merge_review(act),
    do:
      {:error,
       Error.new(:sunna_queue_not_a_merge_review, :sunna_queue_attach_pr_not_merge,
         named: "#{act.id} is a #{act.type}#{if act.action, do: " letting #{act.action}"}"
       )}

  defp not_finished(%{status: status} = act) when status in ~w(done skipped),
    do:
      {:error,
       Error.new(:sunna_queue_not_ready, :sunna_queue_attach_pr_finished,
         named: "#{act.id} is #{status}"
       )}

  defp not_finished(_act), do: :ok

  defp pr_given(act, artifact) do
    if Rules.pr_citation?(artifact),
      do: :ok,
      else:
        {:error,
         Error.new(:sunna_queue_pr_required, :sunna_queue_attach_pr_invalid,
           named: "#{inspect(artifact)} is not a pull request's citation, for #{act.id}"
         )}
  end

  # Before the decision: the task's owner, a witness, or anyone holding
  # one of its activities (the build attaching what it built, as a slot
  # is filled). Once approved, only the owner, a witness or the reviewer:
  # the pull request is then what the approval stands for.
  defp may_attach_pr(s, task, act, actor) do
    mine = me(actor)

    cond do
      actor.kind == :witness or (not is_nil(mine) and mine in [task.owner, act.assignee]) ->
        :ok

      Map.get(act, :awaiting_merge) != true and holds_one?(s, task, mine) ->
        :ok

      true ->
        {:error, Error.new(:sunna_queue_not_yours, :sunna_queue_attach_pr_not_yours)}
    end
  end

  defp holds_one?(_s, _task, nil), do: false

  # Her Claude Code's activity is hers to move (sunna#117).
  defp holds_one?(s, task, mine) do
    Enum.any?(List.flatten(task.layers), fn id ->
      held = Map.get(s.acts[id] || %{}, :assignee)
      held == mine or coder_of(held) == mine
    end)
  end

  # The unfinished activities after the review that named what it names,
  # with it: a merge step on it, or the same open slot. A document's other
  # activities (the build that read the design) keep the document.
  defp sharing(_s, _task, %{artifact: nil}), do: []

  defp sharing(s, task, review) do
    from = review.artifact
    slot? = String.starts_with?(from, "slot:")

    for later <- Enum.drop(task.layers, Rules.graph_layer_of(task, review.id)),
        id <- later,
        id != review.id,
        a = s.acts[id],
        a.status not in ~w(done skipped),
        a.artifact == from,
        slot? or a.type in ["merge", "release"],
        do: id
  end

  # A merge's review approved and waiting on its merge has moved past its
  # layer as a decision: a refusal beside it in its layer sends it back too
  # (sunna#114, #155).
  defp awaiting_merge?(act), do: Map.get(act, :awaiting_merge) == true

  # A pull request's base names a branch the review does not (sunna#161).
  # A review naming no destination, or a base unread, checks nothing.
  defp other_base?(%{destination: dest}, base)
       when is_binary(dest) and is_binary(base),
       do: dest != base

  defp other_base?(_act, _base), do: false

  defp settled(s, c),
    do:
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

  # On the resolve-conflicts version the comparison at the merge is an
  # audit (sunna#200): a merge at a head its approvals did not pin is an
  # anomaly, and the witness is asked beside the merge's review.
  defp anomaly(s, %{resolve_conflicts: true} = task, act, %{witness: witness} = c)
       when is_binary(witness) do
    [
      Returns.ask(s, task, act.id, witness, c,
        decision:
          "#{act.artifact} merged at #{short(c.sha)}, not at #{short(act.approved_pin)}, the head its approvals pinned: the merge pass never merges another head, so it was merged by hand. Say what is to be done with what merged (sunna#200).",
        lean:
          "Unanswered, the review stays blocked on the anomaly; nothing is reverted by itself."
      )
    ]
  end

  defp anomaly(_s, _task, _act, _c), do: []

  defp blocked(c, reason),
    do: %E.ActivityBlocked{
      actor: c.actor,
      at: c.at,
      id: c.id,
      task: c.task,
      act: c.act,
      reason: reason,
      waits_on: nil
    }

  defp short(sha) when is_binary(sha), do: String.slice(sha, 0, 7)
  defp short(_none), do: "an unknown head"

  # The reviewer approves what was in front of them: a head read now that
  # differs from the pin they saw means the artifact changed as they read.
  defp fresh_pin(task, %{outcome: "approved", pin: pin}) when is_binary(pin) do
    if Enum.any?(Map.get(task, :old_pins, []), &same_pin?(pin, &1)),
      do:
        {:error,
         Error.new(:sunna_queue_invalid, :sunna_prior_outcome_pin,
           named: "Approve a revision made after the outcome change"
         )},
      else: :ok
  end

  defp fresh_pin(_, _), do: :ok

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

  # A review its plugin closes on a record of its own (xenia#28): the
  # platform records it approved on that record, decided on his
  # decisions, never his hand.
  defp reviewer(act, %{kind: :platform}) do
    case Rules.plugins_resolve(act) do
      %{close: :ledger_record} -> :ok
      _other -> {:error, Error.new(:sunna_queue_not_yours, :sunna_queue_decide_platform_review)}
    end
  end

  defp reviewer(act, actor) do
    if act.assignee == me(actor),
      do: :ok,
      else: {:error, Error.new(:sunna_queue_not_yours, :sunna_queue_decide_not_reviewer)}
  end

  defp outcome_ok(outcome) when outcome in @outcomes, do: :ok

  defp outcome_ok(_other),
    do: {:error, Error.new(:sunna_queue_invalid, :sunna_queue_decide_outcome)}

  defp slot?(artifact), do: is_binary(artifact) and String.starts_with?(artifact, "slot:")

  defp remember_merge(s, e) do
    update_in(s.tasks[e.task], &Map.put(&1, :merged, %{pr: s.acts[e.act].artifact}))
  end
end

defmodule Oneiroi.Sunna.QueueTask.Work do
  @moduledoc """
  An activity worked, a part of a task's aggregate
  (`Oneiroi.Sunna.QueueTask`, sunna#136): taken, finished, skipped,
  blocked, failed and reopened, and released when the task it waited on
  completes (sunna#125). A gated activity is taken and finished only on
  its review's pin (`QueueTask.Guards`); a promotion finished repoints
  what follows it to the house copy (sunna#133).

  Writes each activity's `status`, `assignee`, `waits_on`,
  `approved_pin`, `handed_off`, `awaiting_merge` and `artifact`.
  """

  import Kernel, except: [apply: 2]

  import Oneiroi.Sunna.QueueTask.Acts,
    only: [
      activity: 3,
      claude_code_of: 1,
      completing: 4,
      doc_key: 1,
      finished_words: 1,
      live: 3,
      may_edit: 2,
      me: 1,
      moved_past: 3,
      optional_words: 1,
      put_act: 3,
      ready: 3,
      returned_after: 4,
      unfinished: 1
    ]

  import Oneiroi.Sunna.QueueTask.Guards,
    only: [lapsed: 5, not_guarding: 3, pin_ok: 4, unless_lapsed: 2]

  alias Oneiroi.Sunna.Assignee
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.QueueCommands, as: C
  alias Oneiroi.Sunna.QueueGraph, as: G
  alias Oneiroi.Sunna.QueueRules, as: R

  @doc "The commands this part decides."
  @spec handles() :: [module()]
  def handles,
    do: [
      C.ReleaseActivity,
      C.TakeActivity,
      C.FinishActivity,
      C.SkipActivity,
      C.BlockActivity,
      C.ReopenActivity,
      C.FailActivity
    ]

  @doc "The events this part folds."
  @spec folds() :: [module()]
  def folds,
    do: [
      E.ActivityTaken,
      E.ActivityDone,
      E.ActivitySkipped,
      E.ActivityBlocked,
      E.ActivityReopened,
      E.ActivitiesReturned,
      E.ArtifactRepointed,
      E.ActivityFailed
    ]

  # ---- execute ----

  # What waited on another task, released by its completion (sunna#125):
  # only while it is still blocked waiting on that task; anything else is
  # nothing, so a release asked twice, or after a person moved it, writes
  # nothing.
  def execute(%{} = s, %C.ReleaseActivity{} = c) do
    case s.acts[c.act] do
      %{status: "blocked", waits_on: on} when on == c.of ->
        %E.ActivityReopened{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          act: c.act,
          released: true,
          note: "Task ##{c.of} is complete (#{c.how}), so this is no longer blocked."
        }

      _other ->
        []
    end
  end

  def execute(%{} = s, %C.TakeActivity{} = c) do
    with {:ok, task, act} <- activity(s, c.task, c.act),
         :ok <- ready(s, task, act),
         :ok <- may_work(task, act, c.actor) do
      unless_lapsed(lapsed(s, task, act, c.head, c), fn -> taken(act, c) end)
    end
  end

  def execute(%{} = s, %C.FinishActivity{} = c) do
    with {:ok, task, act} <- activity(s, c.task, c.act),
         :ok <- live(s, task, act),
         :ok <- not_review(act),
         :ok <- promoted(act, c.promoted),
         :ok <- may_work(task, act, c.actor),
         :ok <- optional_words(c.note) do
      unless_lapsed(lapsed(s, task, act, c.head, c), fn -> finished(s, task, act, c) end)
    end
  end

  def execute(%{} = s, %C.SkipActivity{} = c) do
    with {:ok, task, act} <- activity(s, c.task, c.act),
         :ok <- unfinished(act),
         :ok <- may_skip(task, act, c.actor),
         :ok <- not_guarding(s, task, act) do
      skipped = %E.ActivitySkipped{
        actor: c.actor,
        at: c.at,
        id: c.id,
        task: c.task,
        act: c.act,
        note: c.note
      }

      completing(s, [skipped], c, &apply/2)
    end
  end

  def execute(%{} = s, %C.BlockActivity{} = c) do
    with {:ok, task, act} <- activity(s, c.task, c.act),
         :ok <- blockable(act),
         :ok <- may_work(task, act, c.actor),
         :ok <- reason_ok(c.reason),
         :ok <- block_ok(task, c.waits_on, c.waits) do
      # A target already complete clears the block at once (§1): the
      # release is `QueueRelease`'s (sunna#125).
      %E.ActivityBlocked{
        actor: c.actor,
        at: c.at,
        id: c.id,
        task: c.task,
        act: c.act,
        reason: String.trim(c.reason),
        waits_on: c.waits_on
      }
    end
  end

  def execute(%{} = s, %C.ReopenActivity{} = c) do
    with {:ok, task, act} <- any_activity(s, c.task, c.act),
         :ok <- may_reopen(s, task, act, c.actor) do
      reopened = %E.ActivityReopened{
        actor: c.actor,
        at: c.at,
        id: c.id,
        task: c.task,
        act: c.act,
        released: false,
        note: c.note
      }

      # Finished work reopened sends what was taken after it back to
      # waiting (sunna#132).
      if act.status in ~w(done skipped),
        do: [reopened | returned_after(s, task, act, c)],
        else: reopened
    end
  end

  def execute(%{} = s, %C.FailActivity{} = c) do
    with {:ok, task, act} <- activity(s, c.task, c.act),
         :ok <- live(s, task, act),
         :ok <- may_work(task, act, c.actor),
         :ok <- reason_ok(c.what) do
      %E.ActivityFailed{
        actor: c.actor,
        at: c.at,
        id: c.id,
        task: c.task,
        act: c.act,
        what: String.trim(c.what)
      }
    end
  end

  # ---- apply ----

  def apply(%{} = s, %E.ActivityTaken{} = e),
    do: put_act(s, e.act, status: "active", assignee: e.assignee)

  def apply(%{} = s, %E.ActivityDone{} = e),
    do: put_act(s, e.act, status: "done", waits_on: nil)

  def apply(%{} = s, %E.ActivitySkipped{} = e),
    do: put_act(s, e.act, status: "skipped", waits_on: nil)

  def apply(%{} = s, %E.ActivityBlocked{} = e),
    do: put_act(s, e.act, status: "blocked", waits_on: e.waits_on)

  def apply(%{} = s, %E.ActivityReopened{} = e),
    do:
      put_act(s, e.act,
        status: "pending",
        waits_on: nil,
        approved_pin: nil,
        handed_off: false,
        awaiting_merge: false
      )

  def apply(%{} = s, %E.ActivitiesReturned{} = e),
    do:
      Enum.reduce(
        List.wrap(e.acts),
        s,
        &put_act(&2, &1, status: "pending", waits_on: nil, awaiting_merge: false)
      )

  def apply(%{} = s, %E.ArtifactRepointed{} = e),
    do: Enum.reduce(List.wrap(e.acts), s, &put_act(&2, &1, artifact: e.to))

  def apply(%{} = s, %E.ActivityFailed{} = e),
    do: put_act(s, e.act, status: "failed")

  # ---- the moves ----

  defp taken(act, c) do
    assignee = if Assignee.unknown?(act.assignee), do: me(c.actor), else: act.assignee

    %E.ActivityTaken{
      actor: c.actor,
      at: c.at,
      id: c.id,
      task: c.task,
      act: c.act,
      assignee: assignee
    }
  end

  defp finished(s, task, act, c) do
    with :ok <- pin_ok(s, task, act, c.pin) do
      done = %E.ActivityDone{
        actor: c.actor,
        at: c.at,
        id: c.id,
        task: c.task,
        act: c.act,
        pin: c.pin,
        result: c.promoted || c.result,
        note: c.note && String.trim(c.note)
      }

      completing(s, [done | repointed(s, task, act, c)], c, &apply/2)
    end
  end

  # A promotion finished repoints the later activities on the document it
  # shared to the house copy (sunna#133): what follows a promotion works
  # on what the house holds. Finished work keeps what it worked on.
  defp repointed(s, task, %{type: "promote-to-house"} = act, %{cited: cited} = c)
       when is_binary(cited) and cited != "" do
    i = G.layer_of(task, act.id)
    shared = same_document(act.artifact)

    acts =
      for later <- Enum.drop(task.layers, i + 1),
          id <- later,
          a = s.acts[id],
          a.status not in ~w(done skipped),
          is_binary(a.artifact),
          a.artifact != cited,
          same_document(a.artifact) == shared,
          do: id

    if acts == [] or is_nil(shared),
      do: [],
      else: [
        %E.ArtifactRepointed{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          act: act.id,
          from: act.artifact,
          to: cited,
          acts: acts
        }
      ]
  end

  defp repointed(_s, _task, _act, _c), do: []

  # The document an artifact names, its pin aside: a citation or a word
  # alike (`design` and `design.md` are one, as citations resolve).
  defp same_document(artifact) when is_binary(artifact) do
    if String.starts_with?(artifact, "slot:"), do: nil, else: doc_key(artifact)
  end

  defp same_document(_none), do: nil

  # ---- reopening ----

  # A task's activity whether the task is open or complete (a finished
  # activity reopened can reopen its task, sunna#116); never a dropped one.
  defp any_activity(s, n, id) do
    case {s.tasks[n], s.acts[id]} do
      {%{status: "dropped"}, _act} ->
        {:error, Error.new(:sunna_queue_no_such_task, :sunna_queue_task_dropped)}

      {%{} = task, %{task: ^n} = act} ->
        {:ok, task, act}

      {nil, _act} ->
        {:error, Error.new(:sunna_queue_no_such_task, :sunna_queue_reopen_task_absent)}

      _none ->
        {:error, Error.new(:sunna_queue_no_such_activity, :sunna_queue_reopen_act_absent)}
    end
  end

  # Stuck work (blocked or failed) reopens for whoever may work it. A
  # finished one (done or skipped) reopens for a witness or the task's
  # owner, and only while nothing after it has moved (sunna#116, the
  # witness, 2026-11-27: he finished 15.6 meaning to reassign it): undoing
  # it must not leave later work resting on undone work.
  defp may_reopen(s, task, act, actor) do
    cond do
      act.status in ~w(blocked failed) ->
        may_work(task, act, actor)

      act.status in ~w(done skipped) ->
        with :ok <- may_edit(task, actor), do: nothing_past(s, task, act)

      true ->
        {:error, Error.new(:sunna_queue_not_ready, :sunna_queue_reopen_not_stuck)}
    end
  end

  # Nothing after it has moved past it (sunna#116, #132), or the refusal
  # naming what has.
  defp nothing_past(s, task, act) do
    case moved_past(s, task, act) do
      [] ->
        :ok

      moved ->
        {:error,
         Error.new(:sunna_queue_not_ready, :sunna_queue_reopen_moved_on,
           moved: moved,
           named: "#{Enum.join(moved, ", ")} after #{act.id} #{finished_words(moved)}"
         )}
    end
  end

  # ---- the checks ----

  defp blockable(act) do
    if act.status in ~w(pending active),
      do: :ok,
      else: {:error, Error.new(:sunna_queue_not_ready, :sunna_queue_block_not_live)}
  end

  defp not_review(%{type: "review"}),
    do: {:error, Error.new(:sunna_queue_review_decides, :sunna_queue_finish_review)}

  defp not_review(_act), do: :ok

  # Scarlett's second guard: a promotion to the house is finished only by
  # the promotion, which runs the library's audience check on its own.
  defp promoted(%{type: "promote-to-house"}, copy) do
    if R.words?(copy, 300),
      do: :ok,
      else: {:error, Error.new(:sunna_queue_promote_by_promotion, :sunna_queue_finish_promote)}
  end

  defp promoted(_act, _copy), do: :ok

  defp may_work(task, act, actor) do
    mine = me(actor)

    if actor.kind == :witness or work_line?(actor) or member_may_work?(task, act, mine),
      do: :ok,
      else: {:error, Error.new(:sunna_queue_not_yours, :sunna_queue_activity_not_yours)}
  end

  # Her work line's own job (sunna#109): it fails the activity a stop
  # ended, on her behalf, its actor saying it was the line, not she.
  defp work_line?(%{kind: :job, id: "sunna_work"}), do: true
  defp work_line?(_actor), do: false

  defp member_may_work?(_task, _act, nil), do: false

  defp member_may_work?(task, act, mine) do
    mine in [act.assignee, task.owner] or Assignee.unknown?(act.assignee) or
      (not is_nil(mine) and mine == claude_code_of(act.assignee))
  end

  # The task's owner, a witness (sunna#115, the witness, 2026-11-27: he
  # could work an activity but never skip one), or an optional
  # activity's assignee. A review guarding the next layer stays unskipped
  # whoever asks (sunna#82).
  defp may_skip(task, act, actor) do
    mine = me(actor)

    cond do
      actor.kind == :witness -> :ok
      not is_nil(mine) and mine == task.owner -> :ok
      act.optional and not is_nil(mine) and mine == act.assignee -> :ok
      true -> {:error, Error.new(:sunna_queue_not_yours, :sunna_queue_skip_not_yours)}
    end
  end

  # A block waiting on another task, read against the house's waits as
  # the caller read them (sunna#124): `waits` is `%{known: [n], waits:
  # %{n => [m]}}`.
  defp block_ok(_task, nil, _waits), do: :ok

  defp block_ok(task, waits_on, %{known: known, waits: waits}) when is_integer(waits_on) do
    case G.block_verdict(known, waits, task.number, waits_on) do
      :ok -> :ok
      :self -> {:error, Error.new(:sunna_queue_block_refused, :sunna_queue_block_self)}
      :cycle -> {:error, Error.new(:sunna_queue_block_refused, :sunna_queue_block_cycle)}
      :no_such_task -> {:error, Error.new(:sunna_queue_block_refused, :sunna_queue_block_missing)}
    end
  end

  defp block_ok(_task, _other, _waits),
    do: {:error, Error.new(:sunna_queue_block_refused, :sunna_queue_block_not_a_task)}

  defp reason_ok(text) do
    if R.words?(text, 500),
      do: :ok,
      else: {:error, Error.new(:sunna_queue_invalid, :sunna_queue_reason_invalid)}
  end
end

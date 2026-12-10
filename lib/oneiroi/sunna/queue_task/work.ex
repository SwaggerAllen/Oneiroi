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
      absent: 2,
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
  alias Oneiroi.Sunna.QueueTask.Returns

  @doc "The commands this part decides."
  @spec handles() :: [module()]
  def handles,
    do: [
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
      E.ActivityFailed,
      E.QuestionAnswered
    ]

  # ---- execute ----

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
         :ok <- not_release(act),
         :ok <- promoted(act, c.promoted),
         :ok <- may_finish(task, act, c.actor),
         :ok <- answer_ok(act, c.note),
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
         :ok <- no_task_named(c.waits_on),
         :ok <- reason_ok(c.reason) do
      %E.ActivityBlocked{
        actor: c.actor,
        at: c.at,
        id: c.id,
        task: c.task,
        act: c.act,
        reason: String.trim(c.reason),
        waits_on: nil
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
        awaiting_merge: false,
        awaiting_release: false,
        waived_by: nil,
        waived_from: nil
      )

  def apply(%{} = s, %E.ActivitiesReturned{} = e),
    do:
      Enum.reduce(
        List.wrap(e.acts),
        s,
        &put_act(&2, &1,
          status: "pending",
          waits_on: nil,
          awaiting_merge: false,
          awaiting_release: false
        )
      )

  # The answer goes back to the step that asked (sunna#157): nothing on
  # that step changes, so the aggregate keeps nothing of it; the
  # projection writes it onto the step's record and the delivery carries
  # it to its holder.
  def apply(%{} = s, %E.QuestionAnswered{} = e), do: put_act(s, e.act, answer: e.answer)

  def apply(%{} = s, %E.ArtifactRepointed{} = e),
    do: Enum.reduce(List.wrap(e.acts), s, &put_act(&2, &1, artifact: e.to))

  def apply(%{} = s, %E.ActivityFailed{} = e),
    do: put_act(s, e.act, status: "failed")

  # A release of an escalation, made with the answer (sunna#203).
  def apply(%{} = s, %E.PrReturned{} = e), do: Returns.fold(s, e)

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
        note: c.note && String.trim(c.note),
        base: if(act.type == "resolve-conflicts", do: c.base)
      }

      completing(
        s,
        [done | answered(act, c) ++ released(s, task, act, c) ++ repointed(s, task, act, c)],
        c,
        &apply/2
      )
    end
  end

  # A question's finish is its answer (sunna#157), carried back to the
  # step that asked it.
  defp answered(%{type: "question"} = act, c),
    do: [
      %E.QuestionAnswered{
        actor: c.actor,
        at: c.at,
        id: c.id,
        task: c.task,
        act: act.id,
        asks: act.asks,
        answer: String.trim(c.note)
      }
    ]

  defp answered(_act, _c), do: []

  # The witness's answer to an escalation releases it for another try
  # (sunna#203): the count reset, and a return to resolve-conflicts made
  # by his answer (sunna#202).
  defp released(s, task, %{type: "question"} = act, c) do
    with %{question: q} = esc when q == act.id <- Map.get(task, :escalation),
         %{} = review <- s.acts[esc.act],
         %{} = rc <- Returns.resolve_step(s, task, review) do
      Returns.events(s, task, review, rc, Map.put(esc, :witness, nil), c, true)
    else
      _not_one -> []
    end
  end

  defp released(_s, _task, _act, _c), do: []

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

      # A step a reset removed is refused naming the reset (sunna#206).
      {%{removed: %{^id => _words}} = task, _act} ->
        {:error, absent(task, id)}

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

  # A release is done by the platform alone, when main contains the
  # commit that merged its pull request into staging (sunna#161); a
  # person skips it with a note, never finishes it.
  defp not_release(%{type: "release"} = act),
    do:
      {:error,
       Error.new(:sunna_queue_release_by_platform, :sunna_queue_finish_release,
         named:
           "#{act.id} is a release: the platform settles it once main contains the commit that merged its pull request; skip it with a note instead"
       )}

  defp not_release(_act), do: :ok

  # A question is answered by its answerer alone (sunna#157): the answer
  # is the decision it asked for.
  defp may_finish(_task, %{type: "question"} = act, actor) do
    if me(actor) == act.assignee,
      do: :ok,
      else:
        {:error,
         Error.new(:sunna_queue_not_yours, :sunna_queue_question_not_answerer,
           named: "#{act.id} is answered by #{act.assignee} alone"
         )}
  end

  defp may_finish(task, act, actor), do: may_work(task, act, actor)

  # Its note is the answer, naming the maintained documents it changes or
  # saying it changes none (sunna#157).
  defp answer_ok(%{type: "question"} = act, note) do
    if R.words?(note, R.words()),
      do: :ok,
      else:
        {:error,
         Error.new(:sunna_queue_question_refused, :sunna_queue_question_answer_required,
           named:
             "#{act.id}'s answer is its note: the decision, and the maintained documents it changes or that it changes none"
         )}
  end

  defp answer_ok(_act, _note), do: :ok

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

  # A block no longer waits on a task (sunna#145): a task waits on whole
  # tasks, set on the task (sunna#144). One naming a task is refused by
  # name, never dropped silently.
  defp no_task_named(nil), do: :ok

  defp no_task_named(waits_on),
    do:
      {:error,
       Error.new(:sunna_queue_activity_wait_retired, :sunna_queue_activity_wait_retired,
         shown: %{waits_on: waits_on}
       )}

  defp reason_ok(text) do
    if R.words?(text, 500),
      do: :ok,
      else: {:error, Error.new(:sunna_queue_invalid, :sunna_queue_reason_invalid)}
  end
end

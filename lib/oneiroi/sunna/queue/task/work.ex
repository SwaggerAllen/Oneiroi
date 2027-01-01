defmodule Oneiroi.Sunna.Queue.Task.Work do
  @moduledoc """
  An activity worked, a part of a task's aggregate
  (`Oneiroi.Sunna.Queue.Task`, sunna#136): taken, finished, skipped,
  blocked, failed and reopened, and released when the task it waited on
  completes (sunna#125). A gated activity is taken and finished only on
  its review's pin (`QueueTask.Guards`); a promotion finished repoints
  what follows it to the house copy (sunna#133).

  Writes each activity's `status`, `assignee`, `waits_on`,
  `approved_pin`, `handed_off`, `awaiting_merge` and `artifact`.
  """

  import Kernel, except: [apply: 2]

  import Oneiroi.Sunna.Queue.Task.Acts,
    only: [
      absent: 2,
      activity: 3,
      coder_of: 1,
      close_waits: 2,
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

  import Oneiroi.Sunna.Queue.Task.Guards,
    only: [lapsed: 5, not_guarding: 3, pin_ok: 4, unless_lapsed: 2]

  alias Oneiroi.Ref
  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Queue.Task.Acts
  alias Oneiroi.Sunna.Queue.Task.Binding
  alias Oneiroi.Sunna.Queue.Task.Gates
  alias Oneiroi.Sunna.Rules

  @doc "The commands this part decides."
  @spec handles() :: [module()]
  def handles,
    do: [
      C.TakeActivity,
      C.FinishActivity,
      C.SkipActivity,
      C.SkipNothingToDo,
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

  def execute(%{} = s, %C.TakeActivity{} = c) do
    with {:ok, task, act} <- activity(s, c.task, c.act),
         :ok <- ready(s, task, act),
         :ok <- line_unwaited(task, c),
         :ok <- may_work(task, act, c.actor) do
      unless_lapsed(lapsed(s, task, act, c.head, c), fn -> taken_binding(act, c) end)
    end
  end

  def execute(%{} = s, %C.FinishActivity{} = c) do
    with {:ok, task, act} <- activity(s, c.task, c.act),
         :ok <- live(s, task, act),
         :ok <- not_review(act),
         :ok <- not_release(act, c.actor),
         :ok <- promoted(act, c.promoted),
         :ok <- may_work(task, act, c.actor),
         :ok <- close_waits(s, act),
         :ok <- optional_words(c.note) do
      unless_lapsed(lapsed(s, task, act, c.head, c), fn -> finished(s, task, act, c) end)
    end
  end

  def execute(%{} = s, %C.SkipActivity{} = c) do
    with {:ok, task, act} <- activity(s, c.task, c.act),
         :ok <- unfinished(act),
         :ok <- may_skip(task, act, c.actor),
         :ok <- not_guarding(s, task, act),
         :ok <- close_waits(s, act) do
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

  # The platform's skip of the steps with nothing to do (sunna/queue#35):
  # one act, the platform's alone, each step checked on the state the
  # skips before it leave, so a review is skipped only once the gated step
  # it guards is; nothing is recorded as approved.
  # While the task waits the platform skips nothing (sunna/queue#56): read
  # here, as the skip acts.
  def execute(%{} = s, %C.SkipNothingToDo{actor: %{kind: :job, id: "plugins"}} = c) do
    if Acts.waiting?(s.tasks[c.task]), do: [], else: skip_each(s, c)
  end

  def execute(%{}, %C.SkipNothingToDo{}),
    do: {:error, Error.new(:sunna_queue_not_yours, :sunna_queue_nothing_skip_not_yours)}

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
         :ok <- not_failed_review(act, c.actor),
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

  defp skip_each(s, c) do
    c.skips
    |> List.wrap()
    |> Enum.reduce_while({s, []}, fn %{"act" => act, "words" => words}, {state, events} ->
      with {:ok, task, a} <- activity(state, c.task, act),
           :ok <- unfinished(a),
           :ok <- not_guarding(state, task, a),
           :ok <- close_waits(state, a) do
        skipped = %E.ActivitySkipped{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          act: act,
          note: "Nothing to do: " <> words,
          nothing_to_do: words
        }

        {:cont, {apply(state, skipped), events ++ [skipped]}}
      else
        refused -> {:halt, refused}
      end
    end)
    |> case do
      {_state, []} -> []
      {_state, events} -> completing(s, events, c, &apply/2)
      refused -> refused
    end
  end

  # ---- apply ----

  # A finish under a drop, folded here for the completion read after it;
  # its part is the gates' (sunna/queue#30).
  def apply(%{} = s, %E.DropFinishRecorded{} = e), do: Gates.apply(s, e)

  def apply(%{} = s, %E.ActivityTaken{} = e),
    do: put_act(s, e.act, status: "active", assignee: e.assignee)

  def apply(%{} = s, %E.ActivityDone{} = e),
    do: put_act(s, e.act, status: "done", waits_on: nil)

  def apply(%{} = s, %E.ActivitySkipped{} = e),
    do: put_act(s, e.act, status: "skipped", waits_on: nil, nothing_to_do: e.nothing_to_do)

  def apply(%{} = s, %E.ActivityBlocked{} = e) do
    s = put_act(s, e.act, status: "blocked", waits_on: e.waits_on)

    case e.source do
      %{} = source -> Binding.limit_turn(s, e.act, source["turn_ref"] || source[:turn_ref])
      _none -> s
    end
  end

  # A task it had completed opens again, its recorded completion
  # cleared (sunna/queue#47, #58).
  def apply(%{} = s, %E.ActivityReopened{} = e) do
    s =
      put_act(s, e.act,
        status: "pending",
        waits_on: nil,
        approved_pin: nil,
        handed_off: false,
        awaiting_merge: false,
        awaiting_release: false,
        waived_by: nil,
        waived_from: nil,
        nothing_to_do: nil
      )

    case s.acts[e.act] do
      %{task: n} when is_map_key(s.tasks, n) ->
        %{s | tasks: Map.update!(s.tasks, n, &Map.put(&1, :completed, false))}

      _none ->
        s
    end
  end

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

  def apply(%{} = s, %E.ArtifactRepointed{} = e),
    do: Enum.reduce(List.wrap(e.acts), s, &put_act(&2, &1, artifact: e.to))

  def apply(%{} = s, %E.ActivityFailed{} = e),
    do: put_act(s, e.act, status: "failed")

  # ---- the moves ----

  # Her primary coder's take from one of its conversations binds the step
  # there, live, when it is unbound or its binding has ended (sunna#219):
  # the same event a handoff binds by. A step bound live, or pending on
  # the conversation the daemon starts, keeps its binding.
  defp taken_binding(act, c) do
    if take_binds?(act, c),
      do: [
        taken(act, c),
        %E.StepBound{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          act: c.act,
          resident_id: c.resident_id,
          runtime: c.runtime,
          session_key: c.session_key,
          title: c.title,
          letters: c.letters || []
        }
      ],
      else: taken(act, c)
  end

  defp take_binds?(act, c) do
    hers = coder_of(act.assignee)

    is_binary(c.session_key) and is_binary(c.runtime) and is_binary(hers) and
      hers == me(c.actor) and unbound?(Map.get(act, :binding))
  end

  defp unbound?(nil), do: true
  defp unbound?(%{state: "ended"}), do: true
  defp unbound?(_bound), do: false

  defp taken(act, c) do
    assignee =
      cond do
        c.actor.kind == :job and Rules.platform_run?(act) ->
          "platform"

        # A platform plugin's step its own job runs (sunna/work#9).
        match?(%{kind: :job, id: "plugins"}, c.actor) and Rules.assignee_unknown?(act.assignee) ->
          "platform"

        Rules.assignee_unknown?(act.assignee) ->
          me(c.actor)

        true ->
          act.assignee
      end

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
        [done | Gates.finish_under_drop(s, task, act, c)] ++
          repointed(s, task, act, c) ++ redrafted(s, task, act, c),
        c,
        &apply/2
      )
    end
  end

  # A promotion finished repoints the later activities on the document it
  # shared to the house copy (sunna#133): what follows a promotion works
  # on what the house holds. Finished work keeps what it worked on.
  defp repointed(s, task, %{type: "promote-to-house"} = act, %{cited: cited} = c)
       when is_binary(cited) and cited != "" do
    i = Rules.graph_layer_of(task, act.id)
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

  # A draft finished frees the later activities on its document from an
  # earlier revision's pin (sunna#209): a slot filled with a pinned
  # citation held every activity on it to that revision, so a redraft's
  # promote copied the old words again. They now name the revision the
  # draft finished at, or the document unpinned when it named none.
  defp redrafted(s, task, %{type: "draft", artifact: artifact} = act, c)
       when is_binary(artifact) do
    shared = same_document(act.artifact)

    to =
      if(is_binary(c.pin) and c.pin != "",
        do: "#{doc(act.artifact)}@#{c.pin}",
        else: doc(act.artifact)
      )

    i = Rules.graph_layer_of(task, act.id)

    acts =
      for later <- Enum.drop(task.layers, i + 1),
          id <- later,
          a = s.acts[id],
          a.status not in ~w(done skipped),
          is_binary(a.artifact),
          Ref.pin_of(a.artifact) != nil,
          a.artifact != to,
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
          to: to,
          acts: acts,
          why: "redraft"
        }
      ]
  end

  defp redrafted(_s, _task, _act, _c), do: []

  # A citation without its pin, as written (never the `.md` key).
  defp doc(artifact), do: artifact |> Ref.unpinned() |> String.trim()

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

  # The work line's claim reads the task's waits as it takes the step
  # (sunna/queue#56): a wait landed since the line read it refuses the
  # claim, naming it. A person's take is never refused for a wait.
  defp line_unwaited(task, %C.TakeActivity{line: true}) do
    case Acts.waits(task) do
      [] ->
        :ok

      ons ->
        {:error,
         Error.new(:sunna_queue_not_ready, :sunna_queue_take_task_waits,
           waits: true,
           named:
             "task ##{task.number} waits on #{Enum.map_join(ons, ", ", &"##{&1}")}: the line claims none of its steps until that clears"
         )}
    end
  end

  defp line_unwaited(_task, _c), do: :ok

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
        with :ok <- may_edit(task, actor),
             :ok <- plugin_reopens(act),
             do: nothing_past(s, task, act)

      true ->
        {:error, Error.new(:sunna_queue_not_ready, :sunna_queue_reopen_not_stuck)}
    end
  end

  # A done activity whose plugin refuses a reopen, or one skipped for
  # having nothing to do, refuses it, saying why (sunna/queue#33), by the
  # one check a retry and a review's return ask too (sunna/queue#47).
  defp plugin_reopens(act) do
    case Rules.gates_reopen_refusal(act) do
      nil -> :ok
      refused -> {:error, refused}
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

  # Its close rule is its plugin's (sunna/queue#27): a review's is the
  # decision (sunna#170).
  defp not_review(act) do
    if Rules.plugins_close(act) == :decision,
      do: {:error, Error.new(:sunna_queue_review_decides, :sunna_queue_finish_review)},
      else: :ok
  end

  # A step whose plugin closes it as the platform (sunna/queue#43) is
  # finished by the platform's own jobs alone: a release once main
  # contains the commit that merged its pull request into staging
  # (sunna#161), a check-in's or an influencer's step by its run
  # (sunna/checkins#3, xenia#27). A person skips it with a note, never
  # finishes it.
  defp not_release(act, actor) do
    if Rules.plugins_close(act) == :platform and actor.kind not in [:job, :platform],
      do: {:error, advised(platform_refusal(act))},
      else: :ok
  end

  # Its reason says what to do, skip it with a note, so it carries no
  # remedy of its kind's: the release's merge would not fit a check-in's
  # step, and said after the reason it would say it twice (sunna/queue#45).
  defp advised(e), do: %{e | remedy: nil}

  # A review ends by its decision (sunna/queue#23): a person's Failed on
  # one is refused, and Block stays open; the work line's own fail of a
  # review whose run a stop ended stays (sunna#109, #165).
  defp not_failed_review(%{type: "review"} = act, actor) do
    if work_line?(actor),
      do: :ok,
      else:
        {:error,
         Error.new(:sunna_queue_review_decides, :sunna_queue_fail_review,
           named:
             "#{act.id} is a review: a review ends by its decision, and is blocked when it cannot be decided"
         )}
  end

  defp not_failed_review(_act, _actor), do: :ok

  # A release's refusal is a release's; any other step the platform ends
  # has a kind of its own, never the release's (sunna/queue#45).
  defp platform_refusal(act) do
    if Rules.plugins_key(act) == "queue.release",
      do:
        Error.new(:sunna_queue_release_by_platform, :sunna_queue_finish_release,
          named: platform_words(act),
          whole: true
        ),
      else:
        Error.new(:sunna_queue_finish_by_platform, :sunna_queue_finish_by_platform_run,
          named: platform_words(act),
          whole: true
        )
  end

  defp platform_words(act) do
    if Rules.plugins_key(act) == "queue.release",
      do:
        "#{act.id} is a release: the platform settles it once main contains the commit that merged its pull request; skip it with a note instead.",
      else: "#{act.id} is finished by the platform as its run ends; skip it with a note instead."
  end

  # Scarlett's second guard: a promotion to the house is finished only by
  # the promotion, which runs the library's audience check on its own.
  defp promoted(act, copy) do
    if Rules.plugins_close(act) != :promotion or Rules.words?(copy, 300),
      do: :ok,
      else: {:error, Error.new(:sunna_queue_promote_by_promotion, :sunna_queue_finish_promote)}
  end

  defp may_work(task, act, actor) do
    mine = me(actor)

    if actor.kind == :witness or work_line?(actor) or platform_closes?(act, actor) or
         member_may_work?(task, act, mine),
       do: :ok,
       else: {:error, Error.new(:sunna_queue_not_yours, :sunna_queue_activity_not_yours)}
  end

  # Her work line's own job (sunna#109): it fails the activity a stop
  # ended, on her behalf, its actor saying it was the line, not she.
  defp work_line?(%{kind: :job, id: "schedule"}), do: true
  defp work_line?(%{kind: :job, id: "sunna_work"}), do: true
  # A plugin step's run, started by its holder (sunna/work#9).
  defp work_line?(%{kind: :job, id: "plugins"}), do: true
  defp work_line?(_actor), do: false

  # A step whose plugin's platform closes it (influencer's pass, ended by
  # its run, and its delivery, once its set has settled; xenia#27, #30).
  defp platform_closes?(act, %{kind: :platform}),
    do: match?(%{close: close} when close in [:platform, :settled], Rules.plugins_resolve(act))

  defp platform_closes?(_act, _actor), do: false

  defp member_may_work?(_task, _act, nil), do: false

  defp member_may_work?(task, act, mine) do
    mine in [act.assignee, task.owner] or Rules.assignee_unknown?(act.assignee) or
      (not is_nil(mine) and mine == coder_of(act.assignee))
  end

  # The task's owner, a witness (sunna#115, the witness, 2026-11-27: he
  # could work an activity but never skip one), or an optional
  # activity's assignee. A review guarding the next layer stays unskipped
  # whoever asks (sunna#82).
  defp may_skip(%{scheduled: true}, _, %{kind: :job, id: "schedule"}), do: :ok
  # A step its holder cannot be woken for, whose plugin skips it (sunna/work#9).
  defp may_skip(_task, _act, %{kind: :job, id: "plugins"}), do: :ok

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
    case Rules.words_fault(text, 500) do
      nil ->
        :ok

      :blank ->
        {:error, Error.new(:sunna_queue_invalid, :sunna_queue_reason_invalid)}

      {:long, n} ->
        {:error,
         Error.new(:sunna_queue_invalid, :sunna_queue_reason_long,
           named: Rules.too_long_words("the reason", n, 500)
         )}
    end
  end
end

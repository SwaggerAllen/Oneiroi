defmodule Oneiroi.Sunna.Queue.Task.Triage do
  @moduledoc """
  Triage on a task's own stream (sunna/queue#5 to #11), a part of a task's
  aggregate (`Oneiroi.Sunna.Queue.Task`, sunna#136).

  On a filing: its filing record (`TaskFiled`), written with its opening;
  its one triage decision (`TriageDecided`), accepted, dropped, folded,
  or withdrawn by its owner's own drop or archive; and, while it is in
  triage, the refusal of every move that would work it.

  On a source: the steps its attached filings hold (`StepHeld`,
  `StepReleased`), the closes they hold (`CloseHeld`, taken up or
  returned when the last is decided, `HeldCloseEnded`), a fold's write
  (`TaskFolded`), the work a fold leaves owed until its owing step's next
  finish (`OwedWorkDone`), and the end a spin-off wait holds.

  `around/5` is the hold's guard over every other command: the other close
  guards run first (they are the command's own), so a close they refuse is
  refused and never held; only a close they accept is recorded and waits.

  Writes the task's `triage`, `holds`, `held_closes`, `owes`, `needs`,
  `folds` and `fold_lines`.
  """

  import Kernel, except: [apply: 2]

  alias Oneiroi.Actor
  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Queue.Task.Acts
  alias Oneiroi.Sunna.Queue.Task.Guards
  alias Oneiroi.Sunna.Rules

  # The queue's maintained list of work steps (sunna/queue#9): a step of
  # one of these types takes folded work; a new type is off it until
  # added here.
  @work_types ~w(draft implement decision-transfer resolve-conflicts)

  # The moves that work a task; refused on a task in triage.
  @working [
    C.TakeActivity,
    C.FinishActivity,
    C.SkipActivity,
    C.SkipNothingToDo,
    C.HandOffActivity,
    C.ListenActivity,
    C.DecideReview,
    C.StandWaiver,
    C.FailActivity,
    C.BlockActivity,
    C.ReopenActivity
  ]

  # The closes a person makes by hand, which a wait holds when they would
  # end the task (sunna/queue#55, #60); a settlement is a fact, and is not.
  @by_hand [C.FinishActivity, C.DecideReview, C.SkipActivity]

  # The closes a held close records, by their command (sunna/queue#7).
  @replayable %{
    "FinishActivity" => C.FinishActivity,
    "DecideReview" => C.DecideReview,
    "SkipActivity" => C.SkipActivity,
    "SettleMerge" => C.SettleMerge,
    "SettleAutoMerge" => C.SettleAutoMerge,
    "SettleRelease" => C.SettleRelease
  }

  @doc "The queue's maintained list of work steps (sunna/queue#9)."
  @spec work_types() :: [String.t()]
  def work_types, do: @work_types

  @doc "The commands this part decides."
  @spec handles() :: [module()]
  def handles,
    do: [
      C.HoldStep,
      C.ReleaseHold,
      C.UnattachFiling,
      C.WithdrawHeldClose,
      C.TakeHeldClose,
      C.DecideTriage,
      C.SortTask,
      C.FoldIn
    ]

  @doc "The events this part folds."
  @spec folds() :: [module()]
  def folds,
    do: [
      E.TaskFiled,
      E.StepHeld,
      E.StepReleased,
      E.FilingUnattached,
      E.CloseHeld,
      E.HeldCloseEnded,
      E.TriageDecided,
      E.TaskFolded,
      E.OwedWorkDone
    ]

  # ---- the filing, written with its opening ----

  @doc "The filing record written with a task's opening, or nothing for a task no agent filed."
  @spec filed(map()) :: [struct()]
  def filed(%C.OpenTask{filing: %{} = f} = c) do
    [
      %E.TaskFiled{
        actor: c.actor,
        at: c.at,
        id: c.id,
        task: c.task,
        state: get(f, :state) || "open",
        conversation: get(f, :conversation),
        surface: get(f, :surface),
        filer: get(f, :filer),
        attached: get(f, :attached),
        named: get(f, :named),
        batch: get(f, :batch),
        labels: List.wrap(get(f, :labels)),
        source_waits: get(f, :source_waits) == true
      }
    ]
  end

  def filed(_c), do: []

  # ---- execute ----

  def execute(%{} = s, %C.HoldStep{} = c) do
    with {:ok, task, act} <- Acts.activity(s, c.task, c.act),
         :ok <- holdable(task, act) do
      if c.filing in held_by(task, act.id),
        do: [],
        else: %E.StepHeld{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          act: c.act,
          filing: c.filing
        }
    end
  end

  def execute(%{} = s, %C.ReleaseHold{} = c) do
    case s.tasks[c.task] do
      %{} = task ->
        if c.filing in held_by(task, c.act),
          do: %E.StepReleased{
            actor: c.actor,
            at: c.at,
            id: c.id,
            task: c.task,
            act: c.act,
            filing: c.filing,
            how: c.how,
            note: c.note
          },
          else: []

      nil ->
        []
    end
  end

  def execute(%{} = s, %C.UnattachFiling{} = c) do
    case s.tasks[c.task] do
      %{triage: %{attached: %{}}} ->
        %E.FilingUnattached{actor: c.actor, at: c.at, id: c.id, task: c.task, note: c.note}

      _ ->
        []
    end
  end

  def execute(%{} = s, %C.WithdrawHeldClose{} = c) do
    with {:ok, task, act} <- Acts.activity(s, c.task, c.act),
         %{} = held <- held_close(task, act.id) || not_held(act),
         :ok <- holder(held, act, c.actor) do
      %E.HeldCloseEnded{
        actor: c.actor,
        at: c.at,
        id: c.id,
        task: c.task,
        act: c.act,
        how: "withdrawn",
        note: c.note
      }
    end
  end

  def execute(%{} = s, %C.DecideTriage{} = c) do
    with {:ok, task} <- in_triage(s, c.task),
         :ok <- what_ok(c.what),
         :ok <- unmarked(task, c.what),
         :ok <- reason(c.what, c.note) do
      decided(s, task, c)
    end
  end

  # The release's sort (sunna/queue#14): once, and a repeat leaves what
  # it sorted. An accepted task is filed accepted and decided at once, so
  # it reads accepted, by the platform, with why.
  def execute(%{} = s, %C.SortTask{} = c) do
    case s.tasks[c.task] do
      %{triage: %{}} ->
        []

      %{} = t ->
        sorted(t, c)

      nil ->
        {:error, Error.new(:sunna_queue_no_such_task, :sunna_triage_sort_no_task)}
    end
  end

  def execute(%{} = s, %C.FoldIn{} = c) do
    with {:ok, task} <- Acts.open_task(s, c.task),
         :ok <- source_unmarked(task),
         :ok <- unmerged(task),
         :ok <- outcome_unchanged(task, c.read),
         {:ok, act} <- held_step(s, task, c.act, c.filing),
         {:ok, owing} <- owing_step(s, task, act, c.owing),
         :ok <- no_loop(task, c.waits, c.waits_in) do
      folded(s, task, act, owing, c)
    end
  end

  defp sorted(t, c) do
    filed = %E.TaskFiled{
      actor: c.actor,
      at: c.at,
      id: c.id,
      task: c.task,
      state: "open",
      conversation: nil,
      surface: "release",
      filer: "platform",
      attached: nil,
      named: c.why,
      batch: nil,
      labels: List.wrap(Map.get(t, :labels)),
      source_waits: false
    }

    case c.into do
      "triage" ->
        [filed]

      "accepted" ->
        [
          %{filed | state: "accepted"},
          %E.TriageDecided{
            actor: c.actor,
            at: c.at,
            id: c.id,
            task: c.task,
            what: "accepted",
            labels: List.wrap(Map.get(t, :labels)),
            source_waits: false,
            note: c.why
          }
        ]
    end
  end

  # ---- the guard over every other command ----

  @doc """
  The hold's guard around a command (sunna/queue#6, #7, #10, #11): `run`
  decides the command as given (its own guards first); `fold` and `exec`
  are the aggregate's, for a held close taken up in the same command.
  """
  @spec around(map(), struct(), (struct() -> term()), function(), function()) :: term()
  def around(s, c, run, fold, exec) do
    with :ok <- not_in_triage(s, c),
         :ok <- held_refusals(s, c),
         :ok <- owed_refusals(s, c),
         {:ok, c} <- owed_return(s, c),
         result when not is_tuple(result) <- run.(c) do
      events = List.wrap(result)

      out =
        events
        |> held(s, c, fold)
        |> owed_done(s, c, fold)
        |> owner_withdrawal(s, c)
        |> then(&take_up(s, c, &1, fold, exec))
        |> then(&reconciled(s, c, &1, fold))

      # Untouched, the command's own result goes back in its own shape.
      if out == events, do: result, else: out
    end
  end

  # A task in triage is worked by no one until it is accepted (sunna/queue#6).
  defp not_in_triage(s, %type{} = c) when type in @working do
    case s.tasks[Map.get(c, :task)] do
      %{triage: %{state: "open"}} = t ->
        {:error,
         Error.new(:sunna_queue_in_triage, :sunna_triage_in_triage,
           named: "task ##{t.number} is in triage: it must be accepted first"
         )}

      _ ->
        :ok
    end
  end

  defp not_in_triage(_s, _c), do: :ok

  # A held step is never skipped or promoted past its filing, and a
  # document reset of its source waits for the filing (sunna/queue#7).
  defp held_refusals(s, %C.SkipActivity{} = c), do: held_refusal(s, c.task, c.act, "skipped")

  # The platform's nothing-to-do skip is a skip like any other: none of
  # its steps may be one a filing holds (sunna/queue#7, #35).
  defp held_refusals(s, %C.SkipNothingToDo{} = c),
    do: each_skip(c, &held_refusal(s, c.task, &1, "skipped"))

  defp held_refusals(s, %C.FinishActivity{promoted: p} = c) when is_binary(p),
    do: held_refusal(s, c.task, c.act, "promoted")

  defp held_refusals(s, %C.ResetTask{kind: "documents"} = c) do
    case all_holds(s.tasks[c.task]) do
      [] ->
        :ok

      [{act, [filing | _]} | _] ->
        {:error,
         Error.new(:sunna_queue_step_held, :sunna_triage_step_held,
           named:
             "#{act} is held by ##{filing} in triage; decide ##{filing} before the document reset"
         )}
    end
  end

  # An edit never removes a step a filing holds or one that owes folded
  # work (sunna/queue#7, #10, example 54), saying what holds it.
  defp held_refusals(s, %C.EditLayers{layers: layers} = c) when is_list(layers) do
    task = s.tasks[c.task] || %{}
    kept = for l <- layers, is_list(l), a <- l, is_map(a), id = get(a, :id), do: id
    holding = Map.merge(Map.new(all_holds(task)), owes(task), fn _k, a, b -> a ++ b end)

    case Enum.find(holding, fn {act, fs} -> fs != [] and act not in kept end) do
      nil ->
        :ok

      {act, [f | _]} ->
        {:error,
         Error.new(:sunna_queue_step_held, :sunna_triage_step_held_3,
           named: "#{act} is held by, or owes the work of, ##{f}, so an edit cannot remove it"
         )}
    end
  end

  defp held_refusals(_s, _c), do: :ok

  # Each step a nothing-to-do skip names, checked in turn; the first
  # refusal is the skip's.
  defp each_skip(%C.SkipNothingToDo{skips: skips}, check) do
    Enum.reduce_while(List.wrap(skips), :ok, fn skip, :ok ->
      case check.(skip["act"] || skip[:act]) do
        :ok -> {:cont, :ok}
        refused -> {:halt, refused}
      end
    end)
  end

  defp held_refusal(s, n, act, how) do
    case s.tasks[n] do
      %{} = task ->
        case held_by(task, act) do
          [] ->
            :ok

          [f | _] ->
            {:error,
             Error.new(:sunna_queue_step_held, :sunna_triage_step_held_2,
               named:
                 "#{act} is held by ##{f} in triage, so it cannot be #{how} until ##{f} is decided"
             )}
        end

      _ ->
        :ok
    end
  end

  # Owed work (sunna/queue#10): no review after the owing step approved,
  # waived or skipped; the owing step never skipped.
  defp owed_refusals(s, %C.DecideReview{outcome: o} = c) when o in ["approved", "waived"],
    do: owed_before(s, c.task, c.act)

  defp owed_refusals(s, %C.SkipActivity{} = c) do
    with :ok <- owed_before(s, c.task, c.act) do
      case owes(s.tasks[c.task])[c.act] do
        [f | _] ->
          {:error,
           Error.new(:sunna_queue_owed_work, :sunna_triage_owed_work,
             named: "#{c.act} owes ##{f}'s folded work, so it cannot be skipped"
           )}

        _ ->
          :ok
      end
    end
  end

  # The platform's nothing-to-do skip skips no step owing folded work,
  # and none after it (sunna/queue#10, #35).
  defp owed_refusals(s, %C.SkipNothingToDo{} = c),
    do:
      each_skip(
        c,
        &owed_refusals(s, %C.SkipActivity{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          act: &1
        })
      )

  defp owed_refusals(s, %C.FinishActivity{} = c) do
    task = s.tasks[c.task] || %{}

    case owes(task)[c.act] do
      [_ | _] = filings -> needed_waits(task, c.act, filings)
      _ -> :ok
    end
  end

  defp owed_refusals(_s, _c), do: :ok

  @doc "The owing step before a step, with what it owes, or nil (sunna/queue#10)."
  @spec owing_before(map(), String.t()) :: {String.t(), [integer()]} | nil
  def owing_before(%{} = task, act) do
    at = Rules.graph_layer_of(task, act)

    Enum.find_value(Enum.sort(owes(task)), fn {owing, filings} ->
      i = Rules.graph_layer_of(task, owing)
      if is_integer(i) and is_integer(at) and i < at and filings != [], do: {owing, filings}
    end)
  end

  def owing_before(_task, _act), do: nil

  defp owed_before(s, n, act) do
    case owing_before(s.tasks[n], act) do
      nil ->
        :ok

      {owing, [f | _]} ->
        {:error,
         Error.new(:sunna_queue_owed_work, :sunna_triage_owed_work_2,
           named:
             "#{owing} owes ##{f}'s folded work: send #{act} back (changes or declined); it cannot be approved, waived or skipped until #{owing}'s next finish"
         )}
    end
  end

  # A send-back over owed work goes to the owing step, or to an earlier
  # step the reviewer names, never a later one (sunna/queue#10).
  defp owed_return(s, %C.DecideReview{outcome: o} = c) when o in ["changes", "declined"] do
    task = s.tasks[c.task]

    case task && owing_before(task, c.act) do
      {owing, _} ->
        named = Rules.blank_nil(c.return_to)

        cond do
          is_nil(named) ->
            {:ok, %{c | return_to: owing}}

          later?(task, named, owing) ->
            {:error,
             Error.new(:sunna_queue_owed_work, :sunna_triage_owed_work_3,
               named:
                 "#{named} is after #{owing}, which owes folded work; send #{c.act} back to #{owing} or earlier"
             )}

          true ->
            {:ok, c}
        end

      _ ->
        {:ok, c}
    end
  end

  defp owed_return(_s, c), do: {:ok, c}

  defp later?(task, a, b) do
    i = Rules.graph_layer_of(task, a)
    j = Rules.graph_layer_of(task, b)
    is_integer(i) and is_integer(j) and i > j
  end

  # The work a fold left owed needs every wait it was folded with: while
  # one stands, the owing step's finish is refused (sunna/queue#10).
  defp needed_waits(task, act, filings) do
    waits = List.wrap(Map.get(task, :waits_on))

    blocking =
      for {on, needers} <- Enum.sort(needs(task)),
          on in waits,
          f <- needers,
          f in filings,
          do: {f, on}

    case blocking do
      [] ->
        :ok

      [{f, on} | _] ->
        {:error,
         Error.new(:sunna_queue_owed_work, :sunna_triage_owed_waits,
           named:
             "##{f}'s folded work in #{act} waits on task ##{on}: it cannot be finished until that wait clears or the task's owner or a witness removes it"
         )}
    end
  end

  # ---- what a command's events become ----

  # A close a held step's filings hold is recorded and waits (sunna/queue#7).
  # So is a person's close that would complete the task or open its
  # release while any wait stands, of either kind (sunna/queue#55); a
  # fact from outside (a merge or a release settled) is recorded as it
  # is, and what follows it waits (sunna/queue#57). Waive all my reviews
  # waives her live reviews at once, holding the one whose waiver would
  # end the task (sunna/queue#61 example 16).
  defp held(events, s, %C.StandWaiver{} = c, fold), do: stood_held(events, s, c, fold)

  defp held(events, s, c, fold) do
    task = s.tasks[Map.get(c, :task)]
    act = Map.get(c, :act)

    cond do
      is_nil(task) or not is_binary(act) or not replayable?(c) ->
        events

      held_by(task, act) != [] and closes?(events, act) ->
        [close_held(task, act, c, "triage")]

      wait_held?(s, c, events, fold) ->
        [close_held(task, act, c, "wait")]

      true ->
        events
    end
  end

  # By hand, the close of its own step, under a wait standing before and
  # after it, ending the task: its graph complete, or its release opened.
  defp wait_held?(s, %type{} = c, events, fold) when type in @by_hand do
    after_s = Enum.reduce(events, s, &fold.(&2, &1))

    Acts.waiting?(s.tasks[c.task]) and Acts.waiting?(after_s.tasks[c.task]) and
      closes?(events, c.act) and ends?(s, after_s, c.task)
  end

  defp wait_held?(_s, _c, _events, _fold), do: false

  @doc """
  Whether these events end the task (sunna/queue#55): its graph complete,
  or a layer opened holding a release step still pending.
  """
  @spec ends?(map(), map(), pos_integer()) :: boolean()
  def ends?(s, after_s, n) do
    t = after_s.tasks[n]

    Rules.graph_complete?(t, after_s.acts) or
      (Rules.graph_open_layer(t, after_s.acts) != Rules.graph_open_layer(s.tasks[n], s.acts) and
         Acts.release_pending?(after_s, t))
  end

  # Waive all my reviews while the task waits (sunna#184, sunna/queue#57):
  # her own ready reviews waived at once as the standing pass would, never
  # another's standing waiver; each in turn, the one whose waiver would
  # end the task held as her waiver of it, and none after it.
  defp stood_held(events, s, c, fold) do
    task = s.tasks[c.task]

    if is_list(events) and Acts.waiting?(task) do
      after_s = Enum.reduce(events, s, &fold.(&2, &1))
      by = Acts.me(c.actor)

      ready =
        for %E.ReviewWaived{by: ^by} = w <-
              Acts.standing_waived(after_s, after_s.tasks[c.task], c),
            do: w

      waived_until_end(ready, after_s, events, task, c)
    else
      events
    end
  end

  # Her waivers in order, until one would end the task: that one held.
  defp waived_until_end(ready, after_s, events, task, c) do
    {_state, out} =
      Enum.reduce_while(ready, {after_s, events}, fn w, {state, acc} ->
        next = Acts.waived(state, w)

        if ends?(state, next, c.task),
          do: {:halt, {state, acc ++ [close_held(task, w.act, waive_command(c, w), "wait")]}},
          else: {:cont, {next, acc ++ [w]}}
      end)

    out
  end

  # Her waiver of one review, as the held close records it.
  defp waive_command(c, w),
    do: %C.DecideReview{
      actor: c.actor,
      at: c.at,
      id: c.id,
      task: c.task,
      act: w.act,
      outcome: "waived",
      note: w.note
    }

  defp replayable?(%type{}), do: type in Map.values(@replayable)

  defp closes?(events, act) do
    Enum.any?(events, fn
      %E.ActivityDone{act: ^act} -> true
      %E.ReviewDecided{act: ^act} -> true
      %E.ReviewWaived{act: ^act} -> true
      %E.MergeAwaited{act: ^act} -> true
      %E.ActivitySkipped{act: ^act} -> true
      _ -> false
    end)
  end

  defp close_held(task, act, c, why) do
    %E.CloseHeld{
      actor: c.actor,
      at: c.at,
      id: c.id,
      task: c.task,
      act: act,
      why: why,
      command: encode(c),
      by: Acts.me(c.actor),
      folds: Map.get(fold_counts(task), act, 0),
      note: held_words(task, act, why)
    }
  end

  defp held_words(task, act, "triage"),
    do: "Recorded; waits for triage of #{Enum.map_join(held_by(task, act), ", ", &"##{&1}")}."

  defp held_words(task, _act, "spin_off"),
    do: "Recorded; waits on the spin-off #{Enum.map_join(spin_waits(task), ", ", &"##{&1}")}."

  defp held_words(task, _act, "wait"),
    do: "Recorded; it takes effect when #{Acts.waits_words(task)} clears."

  # The owing step's finish says what was done for the folded work, even
  # when nothing had to change (sunna/queue#10).
  defp owed_done(events, s, %C.FinishActivity{} = c, _fold) do
    case {owes(s.tasks[c.task] || %{})[c.act],
          Enum.any?(events, &match?(%E.ActivityDone{act: a} when a == c.act, &1))} do
      {[_ | _] = filings, true} ->
        events ++
          [
            %E.OwedWorkDone{
              actor: c.actor,
              at: c.at,
              id: c.id,
              task: c.task,
              act: c.act,
              filings: filings,
              note: c.note
            }
          ]

      _ ->
        events
    end
  end

  # A reset, a retemplate or a change answer runs every step again on an
  # outcome that includes the fold, so nothing is owed apart (sunna/queue#10).
  defp owed_done(events, s, c, _fold) do
    task = s.tasks[Map.get(c, :task)] || %{}

    restarted =
      Enum.any?(events, fn
        %E.TaskReset{} -> true
        %E.OutcomeChanged{class: "change"} -> true
        _ -> false
      end)

    if restarted and map_size(owes(task)) > 0,
      do:
        events ++
          [
            %E.OwedWorkDone{
              actor: c.actor,
              at: c.at,
              id: c.id,
              task: c.task,
              act: nil,
              filings: Enum.flat_map(owes(task), &elem(&1, 1)),
              note: "Restarted on an outcome that includes the fold."
            }
          ],
      else: events
  end

  # Her own drop or archive of a task in triage is her withdrawal; a
  # witness's drop of another's, or a mark answered with drop
  # (sunna/questions#5), is a triage drop (sunna/queue#6). The hold on
  # its source is released by the caller, the source being another
  # task's stream.
  defp owner_withdrawal(events, s, %type{} = c)
       when type in [C.DropTask, C.ArchiveTask, C.ChangeMark] do
    with %{triage: %{state: "open"}} = t <- s.tasks[c.task],
         true <- Enum.any?(events, &match?(%E.TaskDropped{}, &1)) do
      what =
        if type != C.ChangeMark and Acts.me(c.actor) == t.owner,
          do: "withdrawn",
          else: "dropped"

      decided = %E.TriageDecided{
        actor: c.actor,
        at: c.at,
        id: c.id,
        task: c.task,
        what: what,
        labels: [],
        source: source_of(t),
        note: closing_note(c)
      }

      events ++ [decided]
    else
      _ -> events
    end
  end

  defp owner_withdrawal(events, _s, _c), do: events

  defp closing_note(%C.ChangeMark{args: args}),
    do: "the mark answered drop: " <> to_string(Map.get(args || %{}, "note") || "")

  defp closing_note(c), do: c.note

  # A hold's last release, or a wait's clearing, takes the held close up
  # in the same command (sunna/queue#7, #59); so does a mark's end or the
  # owing step's finish, when it was the last hold. Under a mark or owed
  # work a clearing takes up nothing: the last of those to lift does
  # (sunna/queue#59).
  defp take_up(s, c, events, fold, exec) do
    after_s = Enum.reduce(events, s, &fold.(&2, &1))

    case after_s.tasks[Map.get(c, :task)] do
      %{} = task ->
        task
        |> held_closes()
        |> Enum.sort()
        |> Enum.reduce({after_s, events}, &take_one(&1, &2, c, events, fold, exec))
        |> elem(1)

      _ ->
        events
    end
  end

  defp take_one({act, hc}, {state, acc}, c, events, fold, exec) do
    task = state.tasks[c.task]

    if free?(task, act, hc) and touched?(c, events, act) and
         not (Rules.get(hc, :why) in ["spin_off", "wait"] and Acts.held_back?(task)) do
      extra = take(state, c, act, head_for(c, act), fold, exec)
      {Enum.reduce(extra, state, &fold.(&2, &1)), acc ++ extra}
    else
      {state, acc}
    end
  end

  # The head the freeing command read for the step (sunna/queue#7): a
  # release's own, or a clearing's by step; nil when none was read.
  defp head_for(%C.ReleaseHold{head: head}, _act), do: head
  defp head_for(%C.ClearTaskWait{heads: %{} = heads}, act), do: Map.get(heads, act)
  defp head_for(_c, _act), do: nil

  # Only what this command freed is taken up here.
  defp touched?(%C.ReleaseHold{act: act}, _events, act), do: true

  defp touched?(_c, events, _act),
    do:
      Enum.any?(events, fn
        %E.TaskWaitCleared{} -> true
        %E.MarkChanged{question: nil} -> true
        %E.OwedWorkDone{} -> true
        _ -> false
      end)

  # The last wait's clearing reconciles what the waits held, after the
  # held closes it freed (sunna/queue#59): the standing waivers' pass for
  # the reviews ready then, the release step's wait, then the completion,
  # once, all by the completing pass, which a mark or owed work still
  # standing holds. A mark's end or the owing step's finish runs it as
  # its own move's completing pass does.
  defp reconciled(s, %C.ClearTaskWait{} = c, events, fold) do
    task = s.tasks[c.task]
    after_s = Enum.reduce(events, s, &fold.(&2, &1))
    later = after_s.tasks[c.task]

    if is_map(task) and Acts.waiting?(task) and is_map(later) and later.status == "open" and
         not Acts.waiting?(later) and Enum.any?(events, &match?(%E.TaskWaitCleared{}, &1)),
       do: events ++ Acts.completing(after_s, [], c, fold),
       else: events
  end

  defp reconciled(_s, _c, events, _fold), do: events

  # A close held by triage is free once its filings are decided; taken
  # up, it is held again if it still completes the task under a spin-off
  # wait. One held by a spin-off wait is free once that wait clears too.
  @doc "Whether a step's held close is free to be taken up: nothing holds it now (sunna/queue#7, #11)."
  def free?(task, act) do
    case held_close(task, act) do
      nil -> false
      hc -> free?(task, act, hc)
    end
  end

  defp free?(task, act, hc) do
    held_by(task, act) == [] and
      (Rules.get(hc, :why) not in ["spin_off", "wait"] or not Acts.waiting?(task))
  end

  @doc """
  A held close taken up (sunna/queue#7, #11, `TakeHeldClose`): `exec`
  decides the close as submitted again, as things stand now, so every
  guard checks it again; refused, it is returned, naming why. Made before a
  fold into its step, a finish is returned and a review decided as changes
  (sunna/queue#10).
  """
  def take(s, c, act, head, fold, exec) do
    task = s.tasks[c.task]

    case held_close(task, act) do
      nil -> []
      hc -> take_held(s, task, c, act, hc, head, fold, exec)
    end
  end

  defp take_held(s, task, c, act, hc, head, fold, exec) do
    original = decode(hc.command, c)
    folded_since? = Map.get(fold_counts(task), act, 0) > (hc.folds || 0)

    cond do
      folded_since? and match?(%C.DecideReview{}, original) ->
        thrown = %{
          original
          | outcome: "changes",
            return_to: nil,
            waive_rest: nil,
            note: thrown_words(task, act, original)
        }

        retry(
          s,
          c,
          act,
          thrown,
          "thrown_back",
          "Thrown back by the fold of #{fold_names(task, act)}.",
          fold,
          exec
        )

      folded_since? ->
        [
          ended(
            c,
            act,
            "returned",
            "close returned: #{fold_names(task, act)} was folded into #{act} after this close was submitted, so it was made without that work"
          )
        ]

      true ->
        take_at_head(s, c, act, original, head, fold, exec)
    end
  end

  # Checked against the head read as it is taken up (sunna/queue#7).
  defp take_at_head(s, c, act, original, head, fold, exec) do
    checked? = needs_head?(s, act, original)

    cond do
      # Its head never read here: it stays held, free, until a head is
      # read for it (`TakeHeldClose`), never taken as unmoved.
      checked? and is_nil(head) ->
        []

      checked? and match?({:unreadable, _}, head) ->
        {:unreadable, why} = head

        [
          ended(
            c,
            act,
            "returned",
            "close returned: its approval at #{original.pin} could not be checked, the head of #{artifact_of(s, act)} not being readable (#{why}), so it is decided again"
          )
        ]

      moved?(original, head) ->
        [
          ended(
            c,
            act,
            "returned",
            "close returned: its approval at #{original.pin} lapsed, the head having moved to #{head} while it was held"
          )
        ]

      true ->
        original = if is_binary(head), do: put_head(original, head), else: original
        retry(s, c, act, original, "took", took_words(c), fold, exec)
    end
  end

  # A clearing's take-up says which wait it came on (sunna/queue#59).
  defp took_words(%C.ClearTaskWait{on: on}), do: "Taken up: the wait on ##{on} cleared."
  defp took_words(_c), do: "Taken up: what held it was decided."

  # A held approval with a pin, on a step with an artifact, is checked
  # against the head read as it is taken up (sunna/queue#7); one with no
  # artifact has no head to read and goes on as before.
  defp needs_head?(s, act, %C.DecideReview{outcome: "approved", pin: pin}) when is_binary(pin),
    do: is_binary(artifact_of(s, act))

  defp needs_head?(_s, _act, _original), do: false

  defp artifact_of(s, act), do: get(Map.get(s.acts, act) || %{}, :artifact)

  # A held approval whose pin is no longer the head lapses at once
  # (sunna/queue#7, example 29); the head is the one read at the decision.
  # A short sha and the full one are one revision (Guards.same_pin?/2).
  defp moved?(%C.DecideReview{outcome: "approved", pin: pin}, head)
       when is_binary(pin) and is_binary(head),
       do: not Guards.same_pin?(pin, head)

  defp moved?(_original, _head), do: false

  # The close decided again after its end is folded; refused, only its
  # return is written.
  defp retry(s, c, act, command, how, note, fold, exec) do
    first = ended(c, act, how, note)

    case exec.(fold.(s, first), command) do
      {:error, e} -> [ended(c, act, "returned", "close returned: " <> words(e))]
      more -> [first | List.wrap(more)]
    end
  end

  defp ended(c, act, how, note),
    do: %E.HeldCloseEnded{
      actor: Actor.platform(),
      at: c.at,
      id: c.id,
      task: c.task,
      act: act,
      how: how,
      note: note
    }

  defp put_head(%{head: _} = c, head), do: %{c | head: head}
  defp put_head(c, _head), do: c

  defp thrown_words(task, act, original) do
    lines = Enum.join(Map.get(Map.get(task, :fold_lines) || %{}, act, []), " ")

    "Thrown back by the fold: #{lines} #{original.outcome} at #{original.pin || "no pin"} was submitted." <>
      if(Rules.blank_nil(original.note), do: " " <> original.note, else: "")
  end

  defp fold_names(task, act) do
    case Map.get(Map.get(task, :fold_lines) || %{}, act, []) do
      [] -> "a filing"
      lines -> Enum.join(lines, "; ")
    end
  end

  defp words(%{details: %{named: named}}) when is_binary(named), do: named
  defp words(%{meaning: meaning}) when is_binary(meaning), do: meaning
  defp words(e), do: inspect(e)

  # ---- decisions ----

  defp decided(s, task, %{what: "dropped"} = c) do
    marked = mark_closed(task, c)
    withdrawn = questions_withdrawn(s, c, "dropped from triage")
    dropped = %E.TaskDropped{actor: c.actor, at: c.at, id: c.id, task: c.task, note: c.note}
    marked ++ withdrawn ++ [dropped, decision(task, c)]
  end

  defp decided(s, task, %{what: "folded"} = c) do
    questions_withdrawn(s, c, "folded into its source") ++ [decision(task, c)]
  end

  defp decided(_s, task, c), do: [decision(task, c)]

  defp decision(task, c),
    do: %E.TriageDecided{
      actor: c.actor,
      at: c.at,
      id: c.id,
      task: c.task,
      what: c.what,
      conversation: c.conversation,
      surface: c.surface,
      batch: c.batch,
      labels: List.wrap(c.labels),
      template: c.template,
      source_waits: c.source_waits,
      source: source_of(task),
      fold: c.fold,
      note: c.note
    }

  defp mark_closed(%{mark: %{} = m}, c),
    do: [
      %E.MarkChanged{
        actor: c.actor,
        at: c.at,
        id: c.id,
        task: c.task,
        question: nil,
        marker: nil,
        marked_at: nil,
        concerns: nil,
        merges: nil,
        referral: nil,
        answerer: m.answerer,
        what: "closed by drop",
        note: c.note,
        previous: nil,
        outcome: nil
      }
    ]

  defp mark_closed(_task, _c), do: []

  defp questions_withdrawn(s, c, how) do
    for q <- Enum.sort_by(Map.values(s.questions), &{&1.asks, &1.n}),
        q.status == "open",
        do: %E.QuestionWithdrawn{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          question: q.citation,
          by: "platform",
          note: "Withdrawn by the platform: task ##{c.task} was #{how}."
        }
  end

  defp folded(_s, task, act, owing, c) do
    line = String.trim(c.line)
    outcome = String.trim(task.outcome) <> "\n\n" <> line
    waits = List.wrap(c.waits)
    current = List.wrap(Map.get(task, :waits_on))

    new_waits =
      for w <- waits,
          on = get(w, :on),
          on != task.number,
          on not in current or get(w, :again) == true,
          uniq: true do
        reason = String.slice(String.trim(get(w, :reason) || "from folded ##{c.filing}"), 0, 500)

        %E.TaskWaitSet{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          on: on,
          reason: reason,
          spin_off: get(w, :spin_off) == true,
          note: reason
        }
      end

    own_wait =
      if c.filing in current,
        do: [
          %E.TaskWaitCleared{
            actor: c.actor,
            at: c.at,
            id: c.id,
            task: c.task,
            on: c.filing,
            how: "folded",
            note:
              "Task ##{c.filing} was folded into task ##{c.task}, so task ##{c.task} no longer waits on it."
          }
        ],
        else: []

    [
      %E.TaskFolded{
        actor: c.actor,
        at: c.at,
        id: c.id,
        task: c.task,
        filing: c.filing,
        act: act.id,
        owing: owing.id,
        line: line,
        previous: task.outcome,
        outcome: outcome,
        needs: for(w <- waits, on = get(w, :on), on != task.number, uniq: true, do: on),
        note: c.note
      }
    ] ++ own_wait ++ new_waits
  end

  # ---- apply ----

  def apply(%{} = s, %E.TaskFiled{} = e) do
    triage = %{
      state: e.state,
      conversation: e.conversation,
      surface: e.surface,
      filer: e.filer,
      attached: attached(e.attached),
      named: e.named,
      batch: e.batch,
      labels: List.wrap(e.labels),
      source_waits: e.source_waits == true,
      decided: nil
    }

    put_task(s, e.task, &Map.put(&1, :triage, triage))
  end

  def apply(%{} = s, %E.StepHeld{} = e),
    do:
      put_task(
        s,
        e.task,
        &Map.put(
          &1,
          :holds,
          Map.update(holds(&1), e.act, [e.filing], fn l -> Enum.uniq(l ++ [e.filing]) end)
        )
      )

  def apply(%{} = s, %E.StepReleased{} = e) do
    put_task(s, e.task, fn t ->
      left = List.delete(Map.get(holds(t), e.act, []), e.filing)

      Map.put(
        t,
        :holds,
        if(left == [], do: Map.delete(holds(t), e.act), else: Map.put(holds(t), e.act, left))
      )
    end)
  end

  def apply(%{} = s, %E.FilingUnattached{} = e),
    do:
      put_task(s, e.task, fn t ->
        Map.update!(t, :triage, &%{&1 | attached: nil, named: e.note})
      end)

  def apply(%{} = s, %E.CloseHeld{} = e) do
    # As written in a snapshot (sunna#123): the command as its JSON, the
    # instant as text.
    held = %{
      why: e.why,
      command: Jason.encode!(e.command),
      by: e.by,
      folds: e.folds,
      at: DateTime.to_iso8601(e.at)
    }

    put_task(s, e.task, &Map.put(&1, :held_closes, Map.put(held_closes(&1), e.act, held)))
  end

  def apply(%{} = s, %E.HeldCloseEnded{} = e),
    do: put_task(s, e.task, &Map.put(&1, :held_closes, Map.delete(held_closes(&1), e.act)))

  def apply(%{} = s, %E.TriageDecided{} = e) do
    s =
      put_task(s, e.task, fn t ->
        decided = %{
          what: e.what,
          by: Acts.me(e.actor),
          at: DateTime.to_iso8601(e.at),
          conversation: e.conversation
        }

        triage = Map.get(t, :triage) || %{attached: nil}
        t = Map.put(t, :triage, Map.merge(triage, %{state: e.what, decided: decided}))
        if e.what == "folded", do: %{t | status: "folded"}, else: t
      end)

    if e.what == "folded" do
      ids = List.flatten(s.tasks[e.task].layers)
      Enum.reduce(ids, s, &Acts.put_act(&2, &1, status: "withdrawn"))
    else
      s
    end
  end

  def apply(%{} = s, %E.TaskFolded{} = e) do
    put_task(s, e.task, fn t ->
      needs =
        Enum.reduce(List.wrap(e.needs), needs(t), fn on, acc ->
          Map.update(acc, on, [e.filing], &Enum.uniq(&1 ++ [e.filing]))
        end)

      t
      |> Map.put(:outcome, e.outcome)
      |> Map.put(:owes, Map.update(owes(t), e.owing, [e.filing], &Enum.uniq(&1 ++ [e.filing])))
      |> Map.put(:needs, needs)
      |> Map.put(:folds, Map.update(fold_counts(t), e.act, 1, &(&1 + 1)))
      |> Map.put(
        :fold_lines,
        Map.update(Map.get(t, :fold_lines) || %{}, e.act, [e.line], &(&1 ++ [e.line]))
      )
    end)
  end

  def apply(%{} = s, %E.OwedWorkDone{} = e) do
    put_task(s, e.task, fn t ->
      filings = List.wrap(e.filings)
      owes = if e.act, do: Map.delete(owes(t), e.act), else: %{}

      needs =
        for {on, l} <- needs(t), left = l -- filings, left != [], into: %{}, do: {on, left}

      t |> Map.put(:owes, owes) |> Map.put(:needs, needs)
    end)
  end

  # ---- reads ----

  @doc "The filings holding a step (sunna/queue#7)."
  def held_by(task, act), do: Map.get(holds(task), act, [])

  @doc "Every held step and its filings."
  def all_holds(nil), do: []
  def all_holds(task), do: Enum.sort(holds(task))

  @doc "A step's held close, or nil."
  def held_close(task, act), do: Map.get(held_closes(task), act)

  @doc "The steps owing folded work, each with the filings it owes (sunna/queue#10)."
  def owes(task), do: Map.get(task, :owes) || %{}

  @doc "The waits owed work needs: task waited on to the filings needing it."
  def needs(task), do: Map.get(task, :needs) || %{}

  @doc "The task's spin-off waits standing (sunna/queue#11)."
  def spin_waits(nil), do: []

  def spin_waits(task) do
    waits = List.wrap(Map.get(task, :waits_on))
    Enum.filter(List.wrap(Map.get(task, :spin_waits)), &(&1 in waits))
  end

  defp holds(task), do: Map.get(task, :holds) || %{}
  defp held_closes(task), do: Map.get(task, :held_closes) || %{}
  defp fold_counts(task), do: Map.get(task, :folds) || %{}

  defp put_task(s, n, fun), do: %{s | tasks: Map.update!(s.tasks, n, fun)}

  defp source_of(%{triage: %{attached: %{task: n}}}), do: n
  defp source_of(_), do: nil

  defp attached(%{} = a), do: %{task: get(a, :task), act: get(a, :act)}
  defp attached(_), do: nil

  defp get(map, key), do: Rules.get(map, key)

  # ---- the checks ----

  defp holdable(_task, act) do
    if act.status in ~w(done skipped withdrawn),
      do:
        {:error,
         Error.new(:sunna_queue_triage_refused, :sunna_triage_hold_finished,
           named: "#{act.id} is #{act.status}, so a filing naming it is not attached"
         )},
      else: :ok
  end

  defp not_held(act),
    do:
      {:error,
       Error.new(:sunna_queue_triage_refused, :sunna_triage_not_held,
         named: "#{act.id} has no close waiting"
       )}

  defp holder(held, act, actor) do
    me = Acts.me(actor)

    if me == held.by or me == act.assignee or actor.kind == :witness,
      do: :ok,
      else:
        {:error,
         Error.new(:sunna_queue_not_yours, :sunna_triage_not_yours,
           named: "#{act.id}'s waiting close is #{held.by}'s to withdraw"
         )}
  end

  defp in_triage(s, n) do
    case s.tasks[n] do
      %{triage: %{state: "open"}} = t ->
        {:ok, t}

      %{triage: %{decided: %{} = d}} ->
        {:error,
         Error.new(:sunna_queue_triage_decided, :sunna_triage_triage_decided,
           named: "task ##{n} was #{d.what} by #{d.by} at #{d.at}"
         )}

      %{} ->
        {:error,
         Error.new(:sunna_queue_triage_refused, :sunna_triage_not_in_triage,
           named: "task ##{n} is not in triage"
         )}

      nil ->
        {:error, Error.new(:sunna_queue_no_such_task, :sunna_triage_task_absent)}
    end
  end

  defp what_ok(what) when what in ~w(accepted dropped folded), do: :ok

  defp what_ok(what),
    do:
      {:error,
       Error.new(:sunna_queue_invalid, :sunna_triage_invalid,
         named: "a triage decision is accepted, folded or dropped, not #{inspect(what)}"
       )}

  defp unmarked(%{mark: %{} = m} = t, what) when what in ~w(accepted folded),
    do:
      {:error,
       Error.new(:sunna_queue_invalid, :sunna_triage_questionable,
         named:
           "task ##{t.number} is questionable (#{m.marker} asked #{m.question}): it cannot be #{what} until the mark ends"
       )}

  defp unmarked(_t, _what), do: :ok

  defp reason("dropped", note) do
    case Rules.words_fault(note, Rules.words()) do
      nil ->
        :ok

      :blank ->
        {:error,
         Error.new(:sunna_queue_invalid, :sunna_triage_invalid_2,
           named: "a drop from triage needs a reason"
         )}

      {:long, n} ->
        {:error,
         Error.new(:sunna_queue_invalid, :sunna_triage_drop_reason_long,
           named: Rules.too_long_words("a drop's reason", n, Rules.words())
         )}
    end
  end

  defp reason(_what, _note), do: :ok

  defp source_unmarked(%{mark: %{} = m} = t),
    do:
      {:error,
       Error.new(:sunna_queue_invalid, :sunna_triage_questionable_2,
         named:
           "the source, task ##{t.number}, is questionable (#{m.marker} asked #{m.question}): nothing is folded into it until the mark ends"
       )}

  defp source_unmarked(_t), do: :ok

  defp unmerged(task) do
    if Map.get(task, :merged),
      do:
        {:error,
         Error.new(:sunna_queue_fold_refused, :sunna_triage_fold_merged,
           named:
             "task ##{task.number}'s pull request has merged, after which its outcome does not change"
         )},
      else: :ok
  end

  defp outcome_unchanged(task, read) do
    if is_nil(read) or String.trim(read) == String.trim(task.outcome),
      do: :ok,
      else:
        {:error,
         Error.new(:sunna_queue_fold_refused, :sunna_triage_fold_stale,
           named:
             "task ##{task.number}'s outcome has changed since it was read; read it again before folding"
         )}
  end

  defp held_step(s, task, act, filing) do
    case s.acts[act] do
      %{task: n} = a when n == task.number ->
        if filing in held_by(task, act),
          do: {:ok, a},
          else:
            {:error,
             Error.new(:sunna_queue_fold_refused, :sunna_triage_fold_unattached,
               named: "##{filing} does not hold #{act}, so it cannot be folded into it"
             )}

      _ ->
        {:error, Acts.absent(task, act)}
    end
  end

  # The step that owes the work: the held step itself when it is a work
  # step; for a review, its throwback when that is a work step, or the
  # earlier work step the decider picked (sunna/queue#9).
  defp owing_step(_s, _task, %{type: type} = act, _picked) when type in @work_types,
    do: {:ok, act}

  defp owing_step(s, task, %{type: "review"} = act, picked) do
    i = Rules.graph_layer_of(task, act.id)

    earlier =
      for layer <- Enum.take(task.layers, i), id <- layer, s.acts[id].type in @work_types, do: id

    pick = Rules.blank_nil(picked) || (act.throwback in earlier && act.throwback)

    cond do
      earlier == [] ->
        {:error,
         Error.new(:sunna_queue_fold_refused, :sunna_triage_fold_no_step,
           named: "no work step can take it: #{act.id} has no earlier work step"
         )}

      pick in earlier ->
        {:ok, s.acts[pick]}

      is_nil(pick) or pick == false ->
        {:error,
         Error.new(:sunna_queue_fold_refused, :sunna_triage_fold_pick,
           named:
             "#{act.id} has no throwback: name the earlier work step that takes the work (#{Enum.join(earlier, ", ")})"
         )}

      true ->
        {:error,
         Error.new(:sunna_queue_fold_refused, :sunna_triage_fold_pick_2,
           named:
             "#{pick} is no earlier work step of #{act.id}; it can go to #{Enum.join(earlier, ", ")}"
         )}
    end
  end

  defp owing_step(_s, _task, act, _picked),
    do:
      {:error,
       Error.new(:sunna_queue_fold_refused, :sunna_triage_fold_no_step_2,
         named: "no work step can take it: #{act.id} is a #{act.type}, which takes no work"
       )}

  defp no_loop(task, waits, %{known: known, waits: house}) do
    Enum.reduce_while(List.wrap(waits), :ok, fn w, :ok ->
      on = get(w, :on)

      cond do
        on == task.number ->
          {:cont, :ok}

        Rules.graph_block_verdict(known, house, task.number, on) == :cycle ->
          {:halt,
           {:error,
            Error.new(:sunna_queue_fold_refused, :sunna_triage_fold_loop,
              named:
                "folding would make task ##{task.number} wait on task ##{on}, which already waits on it"
            )}}

        true ->
          {:cont, :ok}
      end
    end)
  end

  defp no_loop(_task, _waits, _house), do: :ok

  # ---- a held close, as recorded ----

  defp encode(%type{} = c) do
    name = type |> Module.split() |> List.last()

    fields =
      c
      |> Map.from_struct()
      |> Map.drop([:actor, :at, :id])
      |> Map.new(fn {k, v} -> {Atom.to_string(k), v} end)

    %{"type" => name, "actor" => Map.from_struct(c.actor), "fields" => fields}
  end

  defp decode(command, c) when is_binary(command), do: decode(Jason.decode!(command), c)

  defp decode(command, c) do
    command = Map.new(command, fn {k, v} -> {to_string(k), v} end)
    module = Map.fetch!(@replayable, command["type"])
    fields = Map.new(command["fields"] || %{}, fn {k, v} -> {to_string(k), v} end)

    kv =
      for {k, _} <- Map.from_struct(module.__struct__()),
          k not in [:__struct__, :actor, :at, :id],
          do: {k, Map.get(fields, Atom.to_string(k))}

    struct(module, [actor: Actor.from_map(command["actor"]), at: c.at, id: c.id] ++ kv)
  end
end

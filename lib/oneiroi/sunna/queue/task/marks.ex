defmodule Oneiroi.Sunna.Queue.Task.Marks do
  @moduledoc "A task's one open doubt and the settlement it holds (sunna#230, #231)."
  alias Oneiroi.Actor
  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Queue.Task.Acts
  alias Oneiroi.Sunna.Queue.Task.Closing
  alias Oneiroi.Sunna.Queue.Task.Review
  alias Oneiroi.Sunna.Rules

  def handles, do: [C.ChangeMark]
  def folds, do: [E.MarkChanged, E.OutcomeChanged]

  @held [
    C.TakeActivity,
    C.FinishActivity,
    C.SkipActivity,
    C.HandOffActivity,
    C.ListenActivity,
    C.DecideReview,
    C.StandWaiver,
    C.ReturnPr,
    C.RecordRerun,
    C.LapseApprovals,
    C.HoldMergePass,
    C.HoldAutoMerge
  ]

  def around(s, c, run, fold) do
    case s.tasks[Map.get(c, :task)] do
      %{mark: %{} = m} -> held(s, c, m, run, fold)
      _ -> run.()
    end
  end

  defp held(_, %type{}, m, _, _) when type in @held, do: refused(m)

  defp held(s, %type{} = c, m, run, _)
       when type in [C.SettleMerge, C.SettleRelease, C.SettleAutoMerge] do
    case run.() do
      {:error, _} = error -> error
      _ -> record(s, c, m)
    end
  end

  defp held(s, %C.EditLayers{} = c, m, run, fold) do
    with events when is_list(events) <- run.() do
      after_edit = Enum.reduce(events, s, &fold.(&2, &1))

      if Rules.graph_complete?(after_edit.tasks[c.task], after_edit.acts),
        do: refused(m),
        else: events
    end
  end

  defp held(_, %type{} = c, m, run, _) when type in [C.DropTask, C.ArchiveTask] do
    case run.() do
      {:error, _} = error ->
        error

      events ->
        [
          change(
            c,
            nil,
            if(type == C.DropTask, do: "closed by drop", else: "closed by archive"),
            c.note,
            m.answerer
          )
          | List.wrap(events)
        ]
    end
  end

  defp held(s, %C.ChangeMark{} = c, m, run, fold) do
    case run.() do
      %E.MarkChanged{question: nil} = e ->
        resume(fold.(s, e), c, m, fold, [e])

      [%E.MarkChanged{question: nil} = e | rest] when e.what != "answered drop" ->
        resume(Enum.reduce([e | rest], s, &fold.(&2, &1)), c, m, fold, [e | rest])

      result ->
        result
    end
  end

  defp held(_, _, m, run, _) do
    events = run.()

    closes =
      Enum.any?(List.wrap(events), fn
        %type{} when type in [E.ActivityDone, E.ReviewWaived, E.TaskCompleted] -> true
        _ -> false
      end)

    if closes, do: refused(m), else: events
  end

  defp record(s, c, m) do
    pr = s.acts[c.act].artifact

    fact = %{
      act: c.act,
      pr: pr,
      sha: c.sha,
      base: Map.get(c, :base),
      witness: Map.get(c, :witness),
      auto: is_struct(c, C.SettleAutoMerge),
      gate: Map.get(c, :gate),
      release: is_struct(c, C.SettleRelease)
    }

    if Enum.any?(m.merges, &(&1.act == c.act and &1.pr == pr)) do
      []
    else
      change(
        c,
        %{m | merges: m.merges ++ [fact]},
        "merged while questionable",
        "#{pr} at #{c.sha} into #{fact.base || s.acts[c.act].destination}"
      )
    end
  end

  defp resume(s, c, m, fold, events) do
    {after_merges, result} =
      Enum.reduce(m.merges, {s, events}, fn f, {state, acc} ->
        extra = settlement(state, c, f)
        {Enum.reduce(extra, state, &fold.(&2, &1)), acc ++ extra}
      end)

    if result == events, do: result ++ Acts.completing(after_merges, [], c, fold), else: result
  end

  defp settlement(s, c, f) do
    attrs = [actor: Actor.platform(), id: c.id, task: c.task, at: c.at, act: f.act, sha: f.sha]

    command =
      cond do
        f.release -> struct!(C.SettleRelease, attrs)
        f.auto -> struct!(C.SettleAutoMerge, attrs ++ [gate: f.gate])
        true -> struct!(C.SettleMerge, attrs ++ [base: f.base, witness: f.witness])
      end

    with %{artifact: pr} when pr == f.pr <- s.acts[f.act],
         events when not is_tuple(events) <- Review.execute(s, command) do
      List.wrap(events)
    else
      _ -> []
    end
  end

  def execute(s, c) do
    with {:ok, t} <- Acts.open_task(s, c.task) do
      decide(c.action, Map.get(t, :mark), s, t, c, Acts.me(c.actor))
    end
  end

  defp decide("mark", nil, _, _, c, me) do
    answerer = c.args["answerer"] || c.witness

    if answerer in c.members do
      m = %{
        question: c.args["question"],
        marker: me,
        answerer: answerer,
        at: DateTime.to_iso8601(c.at),
        concerns: [],
        merges: [],
        referral: nil
      }

      change(c, m, "marked questionable", "#{m.question} — #{answerer}")
    else
      error(:member, "Name a member as answerer")
    end
  end

  defp decide("mark", m, _, _, _, _), do: refused(m)
  defp decide(_, nil, _, _, _, _), do: error(:open, "Mark the task questionable first")

  defp decide("mark_concern", m, _, _, c, me) do
    entry = %{by: me, at: DateTime.to_iso8601(c.at), concern: c.args["concern"]}
    change(c, %{m | concerns: m.concerns ++ [entry]}, "concern", entry.concern)
  end

  defp decide("mark_withdraw", m, _, _, c, me) do
    if me == m.marker,
      do: change(c, nil, "mark withdrawn", c.args["reason"]),
      else: error(:marker, "Only the marker #{m.marker} may withdraw")
  end

  defp decide(_, m, _, _, _, me) when m.answerer != me,
    do: error(:answerer, "Only #{m.answerer} may answer or refer")

  defp decide("mark_refer", m, _, _, c, me) do
    rec = c.args["recommendation"]

    cond do
      rec not in ["revise", "drop", "fold_back"] ->
        error(:recommendation, "recommendation must be revise, drop or fold_back")

      rec == "revise" != is_binary(c.args["outcome"]) ->
        error(:proposed_wording, "Supply outcome only and always for revise")

      is_nil(c.witness) ->
        error(:witness, "No witness to refer to")

      true ->
        ref = %{by: me, recommendation: rec, outcome: c.args["outcome"], note: c.args["note"]}

        change(
          c,
          %{m | answerer: c.witness, referral: ref},
          "mark referred",
          "#{rec} #{ref.outcome} — #{ref.note}"
        )
    end
  end

  defp decide("mark_answer", m, s, t, c, _) do
    a = c.args

    cond do
      a["answer"] != "proceed_revised" and (is_binary(a["outcome"]) or is_binary(a["class"])) ->
        error(:answer_fields, "outcome and class require proceed_revised")

      a["answer"] == "proceed" ->
        change(c, nil, "proceed", a["note"])

      a["answer"] not in ["proceed_revised", "drop"] ->
        error(:answer_kind, "answer must be proceed, proceed_revised or drop")

      Acts.may_edit(t, c.actor) != :ok ->
        error(:editor, "Only the owner or a witness may revise or drop. Use mark_refer")

      a["answer"] == "drop" ->
        drop = %C.DropTask{actor: c.actor, at: c.at, id: c.id, task: c.task, note: a["note"]}

        with events when is_list(events) <- Closing.execute(s, drop),
             do: [change(c, nil, "answered drop", a["note"]) | events]

      true ->
        revise(s, t, m, c)
    end
  end

  defp revise(s, t, m, c) do
    a = c.args
    old = Map.get(t, :outcome) || c.previous
    merged = List.first(m.merges) || Map.get(t, :merged) || c.merged

    cond do
      a["class"] not in ["clarification", "change"] ->
        error(:revision_class, "Say whether class is clarification or change")

      !a["outcome"] ->
        error(:outcome, "Supply the revised outcome")

      a["class"] == "clarification" ->
        %{
          change(c, nil, "clarification", a["note"])
          | previous: old,
            outcome: a["outcome"],
            proposer: proposer(m, a["outcome"])
        }

      merged ->
        error(:merged, "Cannot change the outcome after #{merged.pr} merged")

      true ->
        reset(s, t, c, old)
    end
  end

  defp reset(s, t, c, old) do
    acts = Enum.map(List.flatten(t.layers), &s.acts[&1])
    reason = "Outcome changed at #{DateTime.to_iso8601(c.at)} — #{c.args["note"]}"

    cancelled =
      for a <- acts,
          a.status == "active",
          do: %E.StepCancelled{
            actor: c.actor,
            at: c.at,
            id: c.id,
            task: c.task,
            act: a.id,
            holder: a.assignee,
            reason: reason
          }

    closed =
      for {_, q} <- Enum.sort(s.questions),
          q.status == "open",
          do: %E.QuestionWithdrawn{
            actor: c.actor,
            at: c.at,
            id: c.id,
            task: c.task,
            question: q.citation,
            by: "platform",
            note: reason
          }

    cancelled ++
      closed ++
      [
        %E.OutcomeChanged{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          class: "change",
          previous: old,
          outcome: c.args["outcome"],
          note: c.args["note"],
          activities:
            Enum.map(
              acts,
              &Map.take(
                &1,
                ~w(id type assignee status artifact pin approved_pin approved_base result note awaiting_merge awaiting_release)a
              )
            ),
          questions:
            for(
              {_, q} <- Enum.sort(s.questions),
              do: Map.take(q, ~w(citation asks status decision answerer answer lean note)a)
            ),
          documents:
            Enum.sort(Map.get(t, :documents, %{}))
            |> Enum.map(fn {citation, role} -> %{citation: citation, role: role} end),
          marked_at: marked_at(t.mark),
          question: t.mark.question,
          marker: t.mark.marker,
          answerer: t.mark.answerer,
          concerns: t.mark.concerns,
          referral: t.mark.referral,
          proposer: proposer(t.mark, c.args["outcome"]),
          pins: c.pins || [],
          cancelled: Enum.map(cancelled, & &1.act),
          closed:
            Enum.map(
              closed,
              &%{question: &1.question, answerer: s.questions[&1.question].answerer}
            )
        }
      ]
  end

  defp proposer(%{referral: %{outcome: words, by: by}}, words), do: by
  defp proposer(_, _), do: nil

  defp change(c, m, what, note, answerer \\ nil),
    do: %E.MarkChanged{
      actor: c.actor,
      at: c.at,
      id: c.id,
      task: c.task,
      question: m && m.question,
      marker: m && m.marker,
      marked_at: m && marked_at(m),
      concerns: m && m.concerns,
      merges: m && m.merges,
      referral: m && m.referral,
      answerer: answerer || (m && m.answerer),
      what: what,
      note: note,
      previous: nil,
      outcome: nil
    }

  defp marked_at(m) do
    {:ok, at, _} = DateTime.from_iso8601(m.at)
    at
  end

  def mark(%{question: nil}), do: nil

  def mark(e),
    do: %{
      question: e.question,
      marker: e.marker,
      answerer: e.answerer,
      at: DateTime.to_iso8601(e.marked_at),
      concerns: e.concerns,
      merges: e.merges,
      referral: e.referral
    }

  def apply(s, %E.MarkChanged{} = e) do
    m = mark(e)

    update_in(s.tasks[e.task], fn t ->
      t = Map.put(t, :mark, m)
      t = if m && m.merges != [], do: Map.put(t, :merged, hd(m.merges)), else: t
      if e.outcome, do: Map.put(t, :outcome, e.outcome), else: t
    end)
  end

  def apply(s, %E.OutcomeChanged{} = e) do
    t = s.tasks[e.task]

    acts =
      Map.new(List.flatten(t.layers), fn id ->
        {id, Acts.activity_from(s.acts[id], e.task, false)}
      end)

    pins =
      e.pins ++
        Enum.flat_map(e.activities, &List.wrap(Acts.get(&1, :approved_pin)))

    task =
      Map.merge(t, %{
        outcome: e.outcome,
        mark: nil,
        held: nil,
        escalation: nil,
        bounces: 0,
        reruns: [],
        old_pins: pins ++ Map.get(t, :old_pins, [])
      })

    %{s | tasks: Map.put(s.tasks, e.task, task), acts: acts}
  end

  defp refused(m),
    do:
      {:error,
       Error.new(:sunna_queue_questionable_held, :sunna_questionable,
         check: :held,
         named: "Questionable — #{m.marker} asked #{m.question}"
       )}

  defp error(check, msg),
    do:
      {:error, Error.new(:sunna_queue_invalid, :sunna_queue_mark_move, check: check, named: msg)}
end

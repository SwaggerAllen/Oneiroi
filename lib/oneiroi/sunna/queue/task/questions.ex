defmodule Oneiroi.Sunna.Queue.Task.Questions do
  @moduledoc """
  A question, a part of a task's aggregate (`Oneiroi.Sunna.Queue.Task`,
  sunna#136, sunna#197): its own object attached to one step of the task,
  the asking step, never an activity. It takes no step number and sits
  in no layer; it is cited `<asking step>/q<n>`, numbered per asking step
  from 1 and never reused, a withdrawn one included.

  - **Asked** by the asking step's holder (her Claude Code's counting as
    hers, recorded as itself), the task's owner or a witness, on a step
    of the open layer, naming its answerer, the decision and a required
    lean; optionally a subject and a discussion; or as a supersession of
    an open question beside the same step.
  - **Answered** by its answerer alone (`queue_answer`).
  - **Withdrawn** by its asker, the task's owner or a witness, with a
    note; by the platform when its task is dropped or archived
    (`QueueTask.Closing`).
  - **Routed** by a resident answerer to a witness (sunna#178): he is its
    answerer then.

  Answered, withdrawn and superseded are final. While a question is open
  its step's close waits (`QueueTask.Acts.close_waits/2`) and its step's
  layer cannot close (the task's `asking`, read by `QueueGraph`).

  Every activity move naming a question, by citation or by an old alias,
  is refused here by name before any part decides it (`refuse_move/2`).

  Before sunna#197 a question was an activity (sunna#157). Its old
  events still replay, and none is rewritten: `before_fold/2` folds an
  old `QuestionAdded` as a question with its activity id as a permanent
  alias, and routes every later event naming that alias to the question
  rather than to the activities (`ActivityDone` → answered, `ActivitySkipped`
  → withdrawn, a refusal returning it → open again, as it read then;
  anything else on it nothing), filtering aliases out of the lists other
  events carry.

  Writes `questions`, `aliases`, and the task's `next_k` (an old
  question still takes its number) and `asking`.
  """

  import Kernel, except: [apply: 2]

  import Oneiroi.Sunna.Queue.Task.Acts,
    only: [
      asking: 1,
      coder_of: 1,
      completing: 4,
      get: 2,
      me: 1,
      open_task: 2,
      question: 2
    ]

  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Queue.Task.Returns
  alias Oneiroi.Sunna.Rules
  alias Oneiroi.Sunna.Rules.Assignee

  @doc "The commands this part decides."
  @spec handles() :: [module()]
  def handles, do: [C.AddQuestion, C.AnswerQuestion, C.WithdrawQuestion, C.RouteQuestion]

  @doc "The events this part folds."
  @spec folds() :: [module()]
  def folds,
    do: [
      E.QuestionAdded,
      E.QuestionAsked,
      E.QuestionAnswered,
      E.QuestionWithdrawn,
      E.QuestionRouted
    ]

  # The activity moves a question refuses by name (sunna#197), each with
  # the move that fits instead.
  @moves %{
    C.FinishActivity => :finish,
    C.SkipActivity => :close,
    C.BlockActivity => :close,
    C.FailActivity => :close,
    C.TakeActivity => :close,
    C.ReopenActivity => :close,
    C.MoveToOwnLayer => :close,
    C.DecideReview => :close,
    C.AssignActivity => :route,
    C.HandOffActivity => :close,
    C.AttachPr => :close
  }

  # ---- execute: a move naming a question, refused ----

  @doc """
  An activity move naming a question, by its citation or an old alias,
  refused by name, saying which question move fits (sunna#197); `:ok`
  for any other command.
  """
  @spec refuse_move(map(), struct()) :: :ok | {:error, Error.t()}
  def refuse_move(s, %command{} = c) do
    with fits when fits in [:finish, :route, :close] <- Map.get(@moves, command),
         %{} = q <- question(s, Map.get(c, :act)) do
      {:error,
       Error.new(:sunna_queue_question_refused, :sunna_queue_move_on_question,
         question: q.citation,
         named:
           "#{Map.get(c, :act)} is #{alias_words(q)}a question, not an activity: #{fits(fits)}"
       )}
    else
      _none -> :ok
    end
  end

  defp alias_words(%{alias: a, citation: c}) when is_binary(a), do: "the old id of #{c}, "
  defp alias_words(_q), do: ""

  defp fits(:finish),
    do:
      "its answerer answers it with queue_answer; its asker, the task's owner or a witness withdraws it (queue_question_withdraw) or supersedes it (queue_question with supersedes)"

  defp fits(:route),
    do:
      "a resident answerer passes it to a witness with the route move; otherwise it is answered with queue_answer, or withdrawn or superseded"

  defp fits(:close),
    do:
      "it is answered with queue_answer, by its answerer, or withdrawn (queue_question_withdraw) or superseded (queue_question with supersedes) by its asker, the task's owner or a witness"

  # ---- execute ----

  def execute(%{} = s, %C.AddQuestion{} = c) do
    asks = Rules.blank_nil(c.asks)
    answerer = Rules.blank_nil(c.answerer)
    decision = Rules.blank_nil(c.decision)
    lean = Rules.blank_nil(c.lean)
    supersedes = Rules.blank_nil(c.supersedes)

    with {:ok, task} <- open_task(s, c.task),
         :ok <- named(asks, :step),
         :ok <- named(answerer, :answerer),
         :ok <- named(decision, :decision),
         :ok <- named(lean, :lean),
         {:ok, step} <- asking_step(s, task, asks),
         :ok <- may_ask(task, step, c.actor),
         :ok <- answerer_ok(answerer, c.members),
         :ok <- words_ok(decision, :decision),
         :ok <- words_ok(lean, :lean),
         :ok <- optional_ok(c.subject, :subject),
         :ok <- optional_ok(c.discussion, :discussion),
         {:ok, replaced} <- superseded(s, task, step, supersedes, c.actor) do
      n = next_n(s, step.id)

      %E.QuestionAsked{
        actor: c.actor,
        at: c.at,
        id: c.id,
        task: c.task,
        question: "#{step.id}/q#{n}",
        n: n,
        asks: step.id,
        asker: asker(step, c.actor),
        answerer: answerer,
        owner: if(answerer != task.owner, do: task.owner),
        decision: decision,
        lean: lean,
        subject: Rules.blank_nil(c.subject),
        discussion: Rules.blank_nil(c.discussion),
        supersedes: replaced
      }
    end
  end

  # Its answerer's alone (sunna#197): the answer names the maintained
  # documents it changes, or says it changes none. The step's layer may
  # close on it (sunna#197, #157).
  def execute(%{} = s, %C.AnswerQuestion{} = c) do
    with {:ok, _task} <- open_task(s, c.task),
         {:ok, q} <- found(s, c.question),
         :ok <- still_open(q),
         :ok <- the_answerer(q, c.actor, :answer),
         :ok <- answer_ok(q, c.answer) do
      answered = %E.QuestionAnswered{
        actor: c.actor,
        at: c.at,
        id: c.id,
        task: c.task,
        act: nil,
        question: q.citation,
        asks: q.asks,
        answer: String.trim(c.answer)
      }

      completing(s, [answered | released(s, q, c)], c, &apply/2)
    end
  end

  # Its asker's, the task's owner's or a witness's, with a note; the lean
  # stands as the decision (sunna#197, U8 a), which the history says.
  def execute(%{} = s, %C.WithdrawQuestion{} = c) do
    with {:ok, task} <- open_task(s, c.task),
         {:ok, q} <- found(s, c.question),
         :ok <- still_open(q),
         :ok <- may_close(task, q, c.actor, :withdraw),
         :ok <- withdraw_note(q, c.note) do
      withdrawn = %E.QuestionWithdrawn{
        actor: c.actor,
        at: c.at,
        id: c.id,
        task: c.task,
        question: q.citation,
        by: me(c.actor),
        note: String.trim(c.note)
      }

      completing(s, [withdrawn], c, &apply/2)
    end
  end

  # A question passed to a witness by its resident answerer (sunna#178):
  # open, hers alone to pass, to a witness of the house, with her note.
  def execute(%{} = s, %C.RouteQuestion{} = c) do
    to = Rules.blank_nil(c.assignee)

    with {:ok, _task} <- open_task(s, c.task),
         {:ok, q} <- routed_question(s, c.act),
         :ok <- route_open(q),
         :ok <- the_answerer(q, c.actor, :route),
         :ok <- resident_answerer(q),
         :ok <- witness_ok(to, c.members),
         :ok <- route_note(q, c.note) do
      %E.QuestionRouted{
        actor: c.actor,
        at: c.at,
        id: c.id,
        task: c.task,
        act: nil,
        question: q.citation,
        from: q.answerer,
        to: to,
        note: String.trim(c.note)
      }
    end
  end

  # The witness's answer to an escalation releases it for another try
  # (sunna#203): the count reset, and a return to resolve-conflicts made
  # by his answer (sunna#202). Withdrawn, it stays his to handle by hand.
  defp released(s, q, c) do
    task = s.tasks[c.task]

    with %{question: citation} = esc when citation == q.citation <- Map.get(task, :escalation),
         %{} = review <- s.acts[esc.act],
         %{} = rc <- Returns.resolve_step(s, task, review) do
      Returns.events(s, task, review, rc, Map.put(esc, :witness, nil), c, true)
    else
      _not_one -> []
    end
  end

  # ---- apply ----

  # A question asked as an activity, before sunna#197: the question on its
  # asking step, numbered in the order asked, its activity id its alias
  # and still the task's, so it is never given again; its lean not
  # recorded.
  def apply(%{} = s, %E.QuestionAdded{} = e) do
    n = next_n(s, e.asks)
    citation = "#{e.asks}/q#{n}"
    k = e.act |> String.split(".") |> List.last() |> String.to_integer()

    q =
      question_from(e, citation, n,
        alias: e.act,
        asker: me(e.actor),
        lean: nil,
        lean_recorded: false
      )

    s
    |> put_question(q)
    |> Map.update!(:aliases, &Map.put(&1, e.act, citation))
    |> update_task(e.task, &Map.put(&1, :next_k, max(Map.get(&1, :next_k) || 0, k + 1)))
  end

  def apply(%{} = s, %E.QuestionAsked{} = e) do
    q =
      question_from(e, e.question, e.n,
        alias: nil,
        asker: e.asker,
        lean: e.lean,
        lean_recorded: true
      )

    s = put_question(s, q)

    case e.supersedes do
      nil -> refresh(s, e.task)
      old -> s |> set_question(old, status: "superseded") |> refresh(e.task)
    end
  end

  def apply(%{} = s, %E.QuestionAnswered{} = e) do
    case question(s, get(e, :question) || e.act) do
      nil -> s
      q -> s |> set_question(q.citation, status: "answered") |> refresh(e.task)
    end
  end

  # A release of an escalation, made with the answer (sunna#203).
  def apply(%{} = s, %E.PrReturned{} = e), do: Returns.fold(s, e)

  def apply(%{} = s, %E.QuestionWithdrawn{} = e),
    do: s |> set_question(e.question, status: "withdrawn") |> refresh(e.task)

  # The witness answers it now (sunna#178).
  def apply(%{} = s, %E.QuestionRouted{} = e) do
    case question(s, get(e, :question) || e.act) do
      nil -> s
      q -> set_question(s, q.citation, answerer: e.to)
    end
  end

  # ---- the old record (sunna#197's migration) ----

  @doc """
  An event before its part folds it (sunna#197): `{:folded, state}` when
  it named an old question activity and is folded onto its question
  here, `{:fold, state, event}` otherwise, the event with every alias
  taken out of the lists it carries. A question removed by a layer edit
  is marked so, and stays citable.
  """
  @spec before_fold(map(), struct()) :: {:folded, map()} | {:fold, map(), struct()}
  def before_fold(s, e) do
    if map_size(Map.get(s, :aliases) || %{}) == 0,
      do: removing(s, e),
      else: old_fold(s, e)
  end

  defp old_fold(s, %E.ActivityDone{act: id} = e) when is_binary(id),
    do: on_alias(s, e, id, &set_question(&1, &2, status: "answered"))

  defp old_fold(s, %E.ActivitySkipped{act: id} = e) when is_binary(id),
    do: on_alias(s, e, id, &set_question(&1, &2, status: "withdrawn"))

  # An old refusal that returned an answered question (before sunna#195)
  # put it back to waiting on the record: it reads open again, as it did
  # then, so what the record did with it next decides what it is now.
  defp old_fold(s, %E.ReviewDecided{} = e) do
    {returned, ours} = split(s, e.returned)
    {skipped, _none} = split(s, e.skipped)

    s =
      ours
      |> Enum.reduce(s, &set_question(&2, &1, status: "open"))
      |> refresh(e.task)

    {:fold, s, %{e | returned: returned, skipped: skipped}}
  end

  defp old_fold(s, %E.ActivitiesReturned{} = e),
    do: {:fold, s, %{e | acts: elem(split(s, e.acts), 0)}}

  defp old_fold(s, %E.ArtifactRepointed{} = e),
    do: {:fold, s, %{e | acts: elem(split(s, e.acts), 0)}}

  defp old_fold(s, %E.ActivityLayerMoved{} = e),
    do: {:fold, s, %{e | layers: without_aliases(s, e.layers, & &1)}}

  defp old_fold(s, %E.LayersEdited{} = e) do
    {removed, ours} = split(s, e.removed)
    s = Enum.reduce(ours, s, &set_question(&2, &1, removed: true))
    removing(s, %{e | layers: without_aliases(s, e.layers, &get(&1, :id)), removed: removed})
  end

  # Anything else naming an alias (taken, blocked, failed, reopened,
  # assigned, handed off) does nothing to the question.
  defp old_fold(s, %{act: id} = e) when is_binary(id) do
    if Map.has_key?(s.aliases, id) and not question_event?(e),
      do: {:folded, s},
      else: {:fold, s, e}
  end

  defp old_fold(s, e), do: {:fold, s, e}

  defp question_event?(%E.QuestionAnswered{}), do: true
  defp question_event?(%E.QuestionRouted{}), do: true
  defp question_event?(_e), do: false

  defp on_alias(s, e, id, fold) do
    case s.aliases[id] do
      nil -> {:fold, s, e}
      citation -> {:folded, s |> fold.(citation) |> refresh(e.task)}
    end
  end

  # A layer edit removing a step marks its questions removed (sunna#197,
  # U7 a): they stay citable under the step's id.
  defp removing(s, %E.LayersEdited{removed: [_ | _] = removed} = e) do
    s =
      for q <- Map.values(s.questions), q.asks in removed, reduce: s do
        s -> set_question(s, q.citation, removed: true)
      end

    {:fold, s, e}
  end

  defp removing(s, e), do: {:fold, s, e}

  defp split(_s, nil), do: {nil, []}

  defp split(s, ids) do
    {ours, rest} = Enum.split_with(List.wrap(ids), &Map.has_key?(s.aliases, &1))
    {rest, Enum.map(ours, &s.aliases[&1])}
  end

  defp without_aliases(s, layers, id_of) do
    layers
    |> Enum.map(fn layer -> Enum.reject(layer, &Map.has_key?(s.aliases, id_of.(&1))) end)
    |> Enum.reject(&(&1 == []))
  end

  # ---- the state ----

  defp question_from(e, citation, n, kv) do
    Map.merge(
      %{
        citation: citation,
        task: e.task,
        asks: e.asks,
        n: n,
        answerer: e.answerer,
        owner: e.owner,
        decision: e.decision,
        status: "open",
        removed: false
      },
      Map.new(kv)
    )
  end

  defp put_question(s, q),
    do: s |> Map.update!(:questions, &Map.put(&1, q.citation, q)) |> refresh(q.task)

  defp set_question(s, citation, kv) do
    case s.questions[citation] do
      nil -> s
      q -> Map.update!(s, :questions, &Map.put(&1, citation, Enum.into(kv, q)))
    end
  end

  # The task's steps holding their layer open (sunna#197).
  defp refresh(s, n) do
    case s.tasks[n] do
      nil -> s
      _task -> update_task(s, n, &Map.put(&1, :asking, asking(s)))
    end
  end

  defp update_task(s, n, fun), do: %{s | tasks: Map.update!(s.tasks, n, fun)}

  # The next number on a step: one past every question it has had,
  # withdrawn and superseded ones included.
  defp next_n(s, step),
    do: Enum.count(Map.values(Map.get(s, :questions) || %{}), &(&1.asks == step)) + 1

  # Her Claude Code asking on the step it holds is recorded as itself
  # (sunna#197), counting as her wherever "her" is read.
  defp asker(step, actor) do
    mine = me(actor)

    if not is_nil(mine) and coder_of(step.assignee) == mine,
      do: step.assignee,
      else: mine
  end

  # ---- the checks, each refusal naming its own (sunna#149, #197) ----

  defp named(nil, :step),
    do:
      {:error,
       Error.new(:sunna_queue_question_refused, :sunna_queue_question_no_step,
         named: "a question names the step that asks it"
       )}

  defp named(nil, :answerer),
    do:
      {:error,
       Error.new(:sunna_queue_question_refused, :sunna_queue_question_no_answerer,
         named: "a question names its answerer"
       )}

  defp named(nil, :decision),
    do:
      {:error,
       Error.new(:sunna_queue_question_refused, :sunna_queue_question_no_decision,
         named: "a question names the decision needed"
       )}

  defp named(nil, :lean),
    do:
      {:error,
       Error.new(:sunna_queue_question_refused, :sunna_queue_question_no_lean,
         named: "a question names its lean: what the decision will be if it goes unanswered"
       )}

  defp named(_given, _part), do: :ok

  # The asking step: an activity of this task in the task's open layer.
  # A question is asked by a step, never by another question.
  defp asking_step(s, task, asks) do
    open = Rules.graph_open_layer(task, s.acts)

    cond do
      question(s, asks) ->
        {:error,
         Error.new(:sunna_queue_question_refused, :sunna_queue_question_on_question,
           named:
             "#{asks} is a question; a question is asked on the step whose work uses its answer"
         )}

      match?(%{task: n} when n == task.number, s.acts[asks]) and
          Rules.graph_layer_of(task, asks) != open ->
        {:error,
         Error.new(:sunna_queue_question_refused, :sunna_queue_question_step_not_open,
           named:
             "#{asks} is in layer #{Rules.graph_layer_of(task, asks) + 1} and the open layer is #{if open, do: open + 1, else: "none"}: a question is asked on a step of the open layer"
         )}

      match?(%{task: n} when n == task.number, s.acts[asks]) ->
        {:ok, s.acts[asks]}

      true ->
        {:error,
         Error.new(:sunna_queue_question_refused, :sunna_queue_question_step_absent,
           named: "task ##{task.number} has no activity #{asks}"
         )}
    end
  end

  # The asking step's holder (her Claude Code's counting as hers), the
  # task's owner or a witness (sunna#157, #197).
  defp may_ask(task, step, actor) do
    mine = me(actor)

    if actor.kind == :witness or
         (not is_nil(mine) and
            (mine in [task.owner, step.assignee] or mine == coder_of(step.assignee))),
       do: :ok,
       else:
         {:error,
          Error.new(:sunna_queue_not_yours, :sunna_queue_question_not_yours,
            named:
              "a question on #{step.id} is asked by its holder, task ##{task.number}'s owner or a witness"
          )}
  end

  # A member answers: a resident or a witness of the house, as the caller
  # read them; never a Claude Code or nobody.
  defp answerer_ok(answerer, members) do
    member? =
      Rules.assignee_member?(answerer) and
        (not is_list(members) or answerer in members)

    if member?,
      do: :ok,
      else:
        {:error,
         Error.new(:sunna_queue_question_refused, :sunna_queue_question_answerer,
           named: "#{answerer} is not a member of the house who can answer"
         )}
  end

  # Blank and too long are two checks, each refused in its own words
  # (sunna#130).
  defp words_ok(text, part) do
    case Rules.words_fault(text, Rules.words()) do
      nil -> :ok
      :blank -> named(nil, part)
      {:long, n} -> too_long(part, Rules.too_long_words("the #{part}", n, Rules.words()))
    end
  end

  defp optional_ok(nil, _part), do: :ok

  defp optional_ok(text, part) do
    if Rules.short?(text, 300),
      do: :ok,
      else: too_long(part, "the #{part} is a citation, at most 300 characters")
  end

  defp too_long(:decision, named),
    do:
      {:error,
       Error.new(:sunna_queue_question_refused, :sunna_queue_question_decision_long, named: named)}

  defp too_long(:lean, named),
    do:
      {:error,
       Error.new(:sunna_queue_question_refused, :sunna_queue_question_lean_long, named: named)}

  defp too_long(:subject, named),
    do:
      {:error,
       Error.new(:sunna_queue_question_refused, :sunna_queue_question_subject_long, named: named)}

  defp too_long(:discussion, named),
    do:
      {:error,
       Error.new(:sunna_queue_question_refused, :sunna_queue_question_discussion_long,
         named: named
       )}

  # A supersession (sunna#197): an open question beside the same step,
  # closed by its asker, the task's owner or a witness.
  defp superseded(_s, _task, _step, nil, _actor), do: {:ok, nil}

  defp superseded(s, task, step, ref, actor) do
    with {:ok, q} <- found(s, ref),
         :ok <- same_step(q, step),
         :ok <- still_open(q),
         :ok <- may_close(task, q, actor, :supersede) do
      {:ok, q.citation}
    end
  end

  defp same_step(%{asks: asks}, %{id: asks}), do: :ok

  defp same_step(q, step),
    do:
      {:error,
       Error.new(:sunna_queue_question_refused, :sunna_queue_question_supersede_other_step,
         named:
           "#{q.citation} is on #{q.asks}, not #{step.id}: a question supersedes one beside the same step"
       )}

  defp found(s, ref) do
    case question(s, Rules.blank_nil(ref)) do
      nil ->
        {:error,
         Error.new(:sunna_queue_no_such_activity, :sunna_queue_question_absent,
           named: "#{ref || "nothing"} is not a question of this task"
         )}

      q ->
        {:ok, q}
    end
  end

  # Answered, withdrawn and superseded are final (sunna#197).
  defp still_open(%{status: "open"}), do: :ok

  defp still_open(q),
    do:
      {:error,
       Error.new(:sunna_queue_not_ready, :sunna_queue_question_closed,
         named:
           "#{q.citation} is #{q.status}, and nothing reopens a question: a correction is a new question that cites it"
       )}

  defp the_answerer(q, actor, move) do
    if me(actor) == q.answerer, do: :ok, else: not_answerer(q, move)
  end

  defp not_answerer(q, :answer),
    do:
      {:error,
       Error.new(:sunna_queue_not_yours, :sunna_queue_question_not_answerer,
         named: "#{q.citation} is answered by its answerer, #{q.answerer}, alone"
       )}

  defp not_answerer(q, :route),
    do:
      {:error,
       Error.new(:sunna_queue_not_yours, :sunna_queue_question_route_not_answerer,
         named: "#{q.citation} is routed by its answerer, #{q.answerer}, alone"
       )}

  defp answer_ok(q, answer) do
    case Rules.words_fault(answer, Rules.words()) do
      nil ->
        :ok

      :blank ->
        {:error,
         Error.new(:sunna_queue_question_refused, :sunna_queue_question_answer_required,
           named:
             "#{q.citation}'s answer: the decision, and the maintained documents it changes or that it changes none"
         )}

      {:long, n} ->
        {:error,
         Error.new(:sunna_queue_question_refused, :sunna_queue_question_answer_long,
           named: Rules.too_long_words("#{q.citation}'s answer", n, Rules.words())
         )}
    end
  end

  # Its asker (her Claude Code's counting as hers), the task's owner or a
  # witness.
  defp may_close(task, q, actor, move) do
    mine = me(actor)

    if actor.kind == :witness or
         (not is_nil(mine) and
            (mine in [task.owner, q.asker] or mine == coder_of(q.asker))),
       do: :ok,
       else: not_closer(task, q, move)
  end

  defp not_closer(task, q, :withdraw),
    do:
      {:error,
       Error.new(:sunna_queue_not_yours, :sunna_queue_question_withdraw_not_yours,
         named:
           "#{q.citation} is withdrawn by its asker, task ##{task.number}'s owner or a witness"
       )}

  defp not_closer(task, q, :supersede),
    do:
      {:error,
       Error.new(:sunna_queue_not_yours, :sunna_queue_question_supersede_not_yours,
         named:
           "#{q.citation} is superseded by its asker, task ##{task.number}'s owner or a witness"
       )}

  defp withdraw_note(q, note) do
    case Rules.words_fault(note, Rules.words()) do
      nil ->
        :ok

      :blank ->
        {:error,
         Error.new(:sunna_queue_question_refused, :sunna_queue_question_withdraw_no_note,
           named:
             "#{q.citation} is withdrawn with a note of at most #{Rules.words()} characters: why, the lean then standing as the decision"
         )}

      {:long, n} ->
        {:error,
         Error.new(:sunna_queue_question_refused, :sunna_queue_question_withdraw_note_long,
           named: Rules.too_long_words("#{q.citation}'s withdrawal note", n, Rules.words())
         )}
    end
  end

  # ---- routing to a witness, each refusal naming its own (sunna#178) ----

  defp routed_question(s, ref) do
    case question(s, ref) do
      nil ->
        {:error,
         Error.new(:sunna_queue_question_refused, :sunna_queue_question_route_not_question,
           named: "#{ref || "nothing"} is not a question: only a question is routed"
         )}

      q ->
        {:ok, q}
    end
  end

  defp route_open(%{status: "open"}), do: :ok

  defp route_open(q),
    do:
      {:error,
       Error.new(:sunna_queue_not_ready, :sunna_queue_question_route_not_open,
         named: "#{q.citation} is #{q.status}: only an open question is routed"
       )}

  defp resident_answerer(q) do
    case Rules.assignee_parse(q.answerer) do
      {:ok, %Assignee{kind: :resident}} ->
        :ok

      _other ->
        {:error,
         Error.new(:sunna_queue_question_refused, :sunna_queue_question_route_not_resident,
           named:
             "#{q.citation} is #{q.answerer}'s: a question is routed by a resident answerer, to a witness"
         )}
    end
  end

  defp witness_ok(to, members) do
    witness? =
      match?({:ok, %Assignee{kind: :witness}}, Rules.assignee_parse(to)) and
        Rules.assignee_member?(to) and
        (not is_list(members) or to in members)

    if witness?,
      do: :ok,
      else:
        {:error,
         Error.new(:sunna_queue_question_refused, :sunna_queue_question_route_not_witness,
           named: "#{to || "nobody"} is not a witness of the house: a question is routed to one"
         )}
  end

  defp route_note(q, note) do
    case Rules.words_fault(note, Rules.words()) do
      nil ->
        :ok

      :blank ->
        {:error,
         Error.new(:sunna_queue_question_refused, :sunna_queue_question_route_no_note,
           named:
             "#{q.citation} is routed with a note of at most #{Rules.words()} characters: why it is the witness's decision, and what you recommend"
         )}

      {:long, n} ->
        {:error,
         Error.new(:sunna_queue_question_refused, :sunna_queue_question_route_note_long,
           named: Rules.too_long_words("#{q.citation}'s routing note", n, Rules.words())
         )}
    end
  end
end

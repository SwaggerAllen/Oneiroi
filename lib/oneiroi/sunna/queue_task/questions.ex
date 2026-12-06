defmodule Oneiroi.Sunna.QueueTask.Questions do
  @moduledoc """
  A question beside the step that asks it, a part of a task's aggregate
  (`Oneiroi.Sunna.QueueTask`, sunna#136, sunna#157): added to the asking
  step's layer by that step's holder (her Claude Code's counting as
  hers), the task's owner or a witness, the one addition to a task's
  layers that is not the owner's or a witness's edit (sunna#85). It names
  the asking step, its answerer and the exact decision needed, and the
  task's owner when the answerer is someone else.

  Asking changes nothing on the asking step: it is never blocked by its
  question. The layer cannot close while the question is open, since a
  layer closes when every activity in it is done or skipped. The answer
  is the question's finish, by the answerer alone (`QueueTask.Work`).

  Writes the task's `layers` and `next_k`, and the question's activity.
  """

  import Kernel, except: [apply: 2]

  import Oneiroi.Sunna.QueueTask.Acts,
    only: [activity_from: 3, claude_code_of: 1, me: 1, open_task: 2]

  alias Oneiroi.Sunna.Assignee
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.QueueCommands, as: C
  alias Oneiroi.Sunna.QueueGraph, as: G
  alias Oneiroi.Sunna.QueueRules, as: R

  @doc "The commands this part decides."
  @spec handles() :: [module()]
  def handles, do: [C.AddQuestion]

  @doc "The events this part folds."
  @spec folds() :: [module()]
  def folds, do: [E.QuestionAdded]

  # ---- execute ----

  def execute(%{} = s, %C.AddQuestion{} = c) do
    asks = R.blank_nil(c.asks)
    answerer = R.blank_nil(c.answerer)
    decision = R.blank_nil(c.decision)

    with {:ok, task} <- open_task(s, c.task),
         :ok <- named(asks, :step),
         :ok <- named(answerer, :answerer),
         :ok <- named(decision, :decision),
         {:ok, step} <- asking_step(s, task, asks),
         :ok <- may_ask(task, step, c.actor),
         :ok <- answerer_ok(answerer, c.members),
         :ok <- decision_ok(decision) do
      k = Map.get(task, :next_k) || 1

      %E.QuestionAdded{
        actor: c.actor,
        at: c.at,
        id: c.id,
        task: c.task,
        act: "#{c.task}.#{k}",
        asks: step.id,
        answerer: answerer,
        decision: decision,
        owner: if(answerer != task.owner, do: task.owner),
        name: "Question from #{step.id}"
      }
    end
  end

  # ---- apply ----

  def apply(%{} = s, %E.QuestionAdded{} = e) do
    task = s.tasks[e.task]
    i = G.layer_of(task, e.asks)

    act =
      activity_from(
        %{
          id: e.act,
          name: e.name,
          type: "question",
          assignee: e.answerer,
          asks: e.asks,
          decision: e.decision
        },
        e.task,
        false
      )

    k = e.act |> String.split(".") |> List.last() |> String.to_integer()

    task =
      task
      |> Map.put(:layers, List.update_at(task.layers, i, &(&1 ++ [e.act])))
      |> Map.put(:next_k, max(Map.get(task, :next_k) || 0, k + 1))

    %{s | tasks: Map.put(s.tasks, e.task, task), acts: Map.put(s.acts, e.act, act)}
  end

  # ---- the checks, each refusal naming its own (sunna#149) ----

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

  defp named(_given, _part), do: :ok

  # The asking step: an activity of this task, no question itself, in the
  # task's open layer, so the question sits beside it there.
  defp asking_step(s, task, asks) do
    open = G.open_layer(task, s.acts)

    case s.acts[asks] do
      %{task: n} = step when n == task.number ->
        cond do
          step.type == "question" ->
            {:error,
             Error.new(:sunna_queue_question_refused, :sunna_queue_question_on_question,
               named: "#{asks} is a question; a question is asked by the step it is beside"
             )}

          G.layer_of(task, asks) != open ->
            {:error,
             Error.new(:sunna_queue_question_refused, :sunna_queue_question_step_not_open,
               named:
                 "#{asks} is in layer #{G.layer_of(task, asks) + 1} and the open layer is #{if open, do: open + 1, else: "none"}: a question sits beside a step of the open layer"
             )}

          true ->
            {:ok, step}
        end

      _none ->
        {:error,
         Error.new(:sunna_queue_question_refused, :sunna_queue_question_step_absent,
           named: "task ##{task.number} has no activity #{asks}"
         )}
    end
  end

  # The asking step's holder (her Claude Code's counting as hers), the
  # task's owner or a witness (sunna#157, amending sunna#85 for this one
  # addition).
  defp may_ask(task, step, actor) do
    mine = me(actor)

    if actor.kind == :witness or
         (not is_nil(mine) and
            (mine in [task.owner, step.assignee] or mine == claude_code_of(step.assignee))),
       do: :ok,
       else:
         {:error,
          Error.new(:sunna_queue_not_yours, :sunna_queue_question_not_yours,
            named:
              "a question beside #{step.id} is added by its holder, task ##{task.number}'s owner or a witness"
          )}
  end

  # A member answers: a resident or a witness of the house, as the caller
  # read them; never a Claude Code or nobody.
  defp answerer_ok(answerer, members) do
    member? =
      Assignee.member?(answerer) and
        (not is_list(members) or answerer in members)

    if member?,
      do: :ok,
      else:
        {:error,
         Error.new(:sunna_queue_question_refused, :sunna_queue_question_answerer,
           named: "#{answerer} is not a member of the house who can answer"
         )}
  end

  defp decision_ok(decision) do
    if R.words?(decision, R.words()),
      do: :ok,
      else:
        {:error,
         Error.new(:sunna_queue_question_refused, :sunna_queue_question_decision_long,
           named: "the decision needed is at most #{R.words()} characters"
         )}
  end
end

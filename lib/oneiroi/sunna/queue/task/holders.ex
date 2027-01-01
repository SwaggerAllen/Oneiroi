defmodule Oneiroi.Sunna.Queue.Task.Holders do
  @moduledoc """
  Who holds an activity, a part of a task's aggregate
  (`Oneiroi.Sunna.Queue.Task`, sunna#136): an activity given to another
  holder by the task's owner, its holder or a witness, an implement only
  to an attached Claude Code (`QueueRules.builder_ok?/3`), the handoff
  starting over for the new holder; and a Claude Code activity handed
  off to it once, while it is ready (sunna#117).

  Writes each activity's `assignee` and `handed_off`.
  """

  import Kernel, except: [apply: 2]

  import Oneiroi.Sunna.Queue.Task.Acts,
    only: [
      activity: 3,
      coder_of: 1,
      completing: 4,
      me: 1,
      optional_words: 1,
      put_act: 3,
      ready: 3,
      standing_waiver: 5,
      unfinished: 1,
      waived: 2
    ]

  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Queue.Task.Guards
  alias Oneiroi.Sunna.Rules

  @doc "The commands this part decides."
  @spec handles() :: [module()]
  def handles, do: [C.AssignActivity, C.HandOffActivity]

  @doc "The events this part folds."
  @spec folds() :: [module()]
  def folds, do: [E.ActivityAssigned, E.ActivityHandedOff]

  # ---- execute ----

  def execute(%{} = s, %C.AssignActivity{} = c) do
    with {:ok, task, act} <- activity(s, c.task, c.act),
         :ok <- unfinished(act),
         :ok <- may_assign(task, act, c.actor),
         :ok <- assignee_ok(act, c.assignee, c.builders),
         :ok <- not_the_holder(act, c.assignee),
         :ok <-
           Rules.fault_ok(
             Rules.bound_fault([Map.put(act, :assignee, c.assignee)], c.bound),
             &Error.new(:sunna_queue_bound_refused, :sunna_queue_assign_bound, named: &1)
           ),
         :ok <- optional_words(c.note) do
      [
        %E.ActivityAssigned{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          act: c.act,
          assignee: c.assignee,
          note: c.note && String.trim(c.note)
        }
        | waived_on_assign(s, task, act, c)
      ]
    end
  end

  def execute(%{} = s, %C.HandOffActivity{} = c) do
    with {:ok, task, act} <- activity(s, c.task, c.act),
         :ok <- hand_off_ok(s, task, act, c.actor) do
      handed = %E.ActivityHandedOff{
        actor: c.actor,
        at: c.at,
        id: c.id,
        task: c.task,
        act: c.act,
        note: c.note
      }

      # The handoff binds the step to her primary's conversation
      # (sunna#219); a handoff the edge gave no runtime binds nothing.
      if is_binary(c.runtime),
        do: [
          handed,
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
        else: handed
    end
  end

  # ---- apply ----

  def apply(%{} = s, %E.ActivityHandedOff{} = e),
    do: put_act(s, e.act, handed_off: true)

  # A new holder starts from her own handoff (sunna#117).
  def apply(%{} = s, %E.ActivityAssigned{} = e),
    do: put_act(s, e.act, assignee: e.assignee, handed_off: false)

  # A ready review given to a reviewer holding a standing waiver on the
  # task is waived under it at once (sunna#181); one given away from her
  # is not. A waiver may open the next layer, so completion is read after.
  defp waived_on_assign(_, %{mark: %{}}, _, _), do: []

  # While the task waits it is assigned and not waived; the reconciliation
  # waives it at the clear if it is still hers then (sunna/queue#57, #59).
  defp waived_on_assign(_, %{waits_on: [_ | _]}, _, _), do: []

  defp waived_on_assign(s, task, act, c) do
    s = put_act(s, act.id, assignee: c.assignee)
    act = s.acts[act.id]
    from = Map.get(Map.get(task, :waivers) || %{}, c.assignee)

    if act.type == "review" and is_binary(from) and Rules.graph_view(act, task, s.acts) == :ready and
         Guards.waivable(s, task, act) == :ok,
       do: completing(s, [standing_waiver(s, task, act, from, c)], c, &waived/2),
       else: []
  end

  # ---- the checks ----

  # A Claude Code activity is handed off once, while it is ready, by the
  # resident whose Claude Code it is or a witness (sunna#117).
  defp hand_off_ok(s, task, act, actor) do
    hers = coder_of(act.assignee)

    cond do
      is_nil(hers) ->
        {:error, Error.new(:sunna_queue_invalid, :sunna_queue_hand_off_not_claude_code)}

      Map.get(act, :handed_off) == true ->
        {:error, Error.new(:sunna_queue_not_ready, :sunna_queue_hand_off_done)}

      not (actor.kind == :witness or me(actor) == hers) ->
        {:error, Error.new(:sunna_queue_not_yours, :sunna_queue_hand_off_not_yours)}

      true ->
        ready(s, task, act)
    end
  end

  defp may_assign(task, act, actor) do
    mine = me(actor)

    if actor.kind == :witness or (not is_nil(mine) and mine in [task.owner, act.assignee]),
      do: :ok,
      else: {:error, Error.new(:sunna_queue_not_yours, :sunna_queue_assign_not_yours)}
  end

  # A step is never assigned to whoever already holds it (sunna/queue#24):
  # nothing is recorded, and a Claude Code step's hand-off and the
  # conversation it is bound to stand.
  defp not_the_holder(%{assignee: holder}, holder),
    do:
      {:error,
       Error.new(:sunna_queue_already_holder, :sunna_queue_assign_already_holder,
         named: "It is already #{holder}'s.",
         whole: true,
         shown: %{holder: holder}
       )}

  defp not_the_holder(_act, _assignee), do: :ok

  defp assignee_ok(act, assignee, builders) do
    cond do
      not Rules.assignee_valid?(assignee) ->
        {:error, Error.new(:sunna_queue_invalid, :sunna_queue_assign_assignee)}

      not Rules.builder_ok?(act, assignee, builders) ->
        {:error, Error.new(:sunna_queue_builder_required, :sunna_queue_assign_builder)}

      # Who its plugin names among its eligible holders (sunna/queue#43).
      Rules.holder_fault([Map.put(act, :assignee, assignee)]) ->
        Rules.fault_ok(
          Rules.holder_fault([Map.put(act, :assignee, assignee)]),
          &Error.new(:sunna_queue_holder_refused, :sunna_queue_assign_holder, named: &1)
        )

      true ->
        :ok
    end
  end
end

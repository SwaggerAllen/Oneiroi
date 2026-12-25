defmodule Oneiroi.Sunna.Queue.Task.Listening do
  @moduledoc """
  A step listening for named arrivals, a part of a task's aggregate
  (`Oneiroi.Sunna.Queue.Task`, sunna#136, sunna#216): her own active
  step set listening, and the listen's one end.

  The step's `status` is `listening` while it listens, and its `listen`
  the open listen (`id`, `resident`, `events`, `deadline_at`), nil
  otherwise. Only its holder, a resident acting herself and never her
  Claude Code, sets it, on her own active step; the events are checked by
  the caller, who reads what this stream cannot (sunna#216's refusals).

  **Exactly one end.** An arrival or the deadline is the platform's
  `EndListen`, naming the listen: once it has ended, by any cause, a
  second is nothing. Every other move on a listening step (`around/4`)
  first ends the listen with cause `move`, then applies as it would to an
  active step; the task's close (complete, dropped or archived) ends it
  with cause `close`.
  """

  import Kernel, except: [apply: 2]

  import Oneiroi.Sunna.Queue.Task.Acts, only: [activity: 3, me: 1, put_act: 3]

  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Rules.Graph, as: G
  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Rules.QueueRules, as: R

  # A listen names an hour to a week (sunna#216).
  @shortest 3_600
  @longest 7 * 24 * 3_600

  @closes [E.TaskCompleted, E.TaskDropped, E.TaskArchived]

  @doc "The commands this part decides."
  @spec handles() :: [module()]
  def handles, do: [C.ListenActivity, C.EndListen]

  @doc "The events this part folds."
  @spec folds() :: [module()]
  def folds, do: [E.ActivityListening, E.ListenEnded]

  @doc "The shortest and longest a listen may name, in seconds (sunna#216)."
  @spec bounds() :: {pos_integer(), pos_integer()}
  def bounds, do: {@shortest, @longest}

  # ---- execute ----

  def execute(%{} = s, %C.ListenActivity{} = c) do
    with {:ok, _task, act} <- activity(s, c.task, c.act),
         :ok <- hers(act, c.actor),
         :ok <- active(act),
         :ok <- events_ok(c.events),
         :ok <- deadline_ok(c.at, c.deadline_at) do
      %E.ActivityListening{
        actor: c.actor,
        at: c.at,
        id: c.id,
        task: c.task,
        act: c.act,
        listen: c.listen,
        resident: c.actor.id,
        events: c.events,
        deadline_at: c.deadline_at
      }
    end
  end

  # The first end recorded wins; any other is nothing.
  def execute(%{} = s, %C.EndListen{} = c) do
    case s.acts[c.act] do
      %{status: "listening", listen: %{id: id} = listen} when id == c.listen ->
        ended(c, listen)

      _ended_or_none ->
        []
    end
  end

  defp ended(%{cause: "arrival"} = c, listen) when is_integer(c.letter),
    do: [end_event(c, listen, "arrival", c.letter)]

  defp ended(%{cause: "deadline"} = c, listen) do
    [
      end_event(c, listen, "deadline", nil),
      %E.ActivityBlocked{
        actor: c.actor,
        at: c.at,
        id: c.id,
        task: c.task,
        act: c.act,
        reason: c.reason,
        waits_on: nil
      }
    ]
  end

  defp ended(_c, _listen),
    do: {:error, Error.new(:sunna_queue_invalid, :sunna_queue_listen_end_invalid)}

  defp end_event(c, listen, cause, letter),
    do: %E.ListenEnded{
      actor: c.actor,
      at: c.at,
      id: c.id,
      task: c.task,
      act: c.act,
      listen: listen.id,
      resident: listen.resident,
      cause: cause,
      letter: letter
    }

  # Her own step, and she herself: never her Claude Code, a witness or
  # the task's owner on her behalf.
  defp hers(act, %{kind: :resident} = actor) do
    if act.assignee == me(actor),
      do: :ok,
      else: not_hers()
  end

  defp hers(_act, _actor), do: not_hers()

  defp not_hers,
    do: {:error, Error.new(:sunna_queue_listen_not_hers, :sunna_queue_listen_not_hers)}

  defp active(%{status: "active"}), do: :ok

  defp active(act),
    do:
      {:error,
       Error.new(:sunna_queue_listen_not_active, :sunna_queue_listen_not_active,
         named: "#{act.id} is #{act.status}, not active"
       )}

  defp events_ok([_ | _] = events) do
    if Enum.all?(events, &event?/1),
      do: :ok,
      else: {:error, Error.new(:sunna_queue_listen_event, :sunna_queue_listen_events_malformed)}
  end

  defp events_ok(_none),
    do: {:error, Error.new(:sunna_queue_listen_event, :sunna_queue_listen_no_events)}

  defp event?(e) when is_map(e),
    do: R.get(e, :kind) in ~w(research oracle external reply) and is_integer(R.get(e, :number))

  defp event?(_e), do: false

  defp deadline_ok(%DateTime{} = at, %DateTime{} = deadline) do
    seconds = DateTime.diff(deadline, at, :second)

    if seconds >= @shortest and seconds <= @longest,
      do: :ok,
      else: {:error, Error.new(:sunna_queue_listen_deadline, :sunna_queue_listen_deadline)}
  end

  defp deadline_ok(_at, _deadline),
    do: {:error, Error.new(:sunna_queue_listen_deadline, :sunna_queue_listen_deadline_missing)}

  # ---- apply ----

  def apply(%{} = s, %E.ActivityListening{} = e),
    do:
      put_act(s, e.act,
        status: "listening",
        listen: %{
          id: e.listen,
          resident: e.resident,
          events: e.events,
          deadline_at: e.deadline_at
        }
      )

  def apply(%{} = s, %E.ListenEnded{} = e), do: put_act(s, e.act, status: "active", listen: nil)

  # ---- every other move on a listening step ----

  @doc """
  Runs `decide` on a state in which every listening step reads as the
  active step it is underneath, then puts a `ListenEnded` in front of its
  events for each listening step the move changes (its status, holder,
  hand-off or layer, or its removal), cause `move`, or for each listening
  step at all when the move closes the task, cause `close`. A refusal
  stays a refusal; a move that leaves every listening step as it was
  leaves its listen open. `fold` folds an event as the aggregate does.
  """
  @spec around(map(), struct(), (map(), struct() -> term()), (map(), struct() -> map())) ::
          term()
  def around(%{} = s, c, decide, fold) do
    listening = for {id, %{status: "listening"}} <- s.acts, do: id

    if listening == [] do
      decide.(s, c)
    else
      as_active = Enum.reduce(listening, s, &put_act(&2, &1, status: "active"))

      case decide.(as_active, c) do
        {:error, _} = refused -> refused
        decided -> ends(s, as_active, listening, List.wrap(decided), c, fold)
      end
    end
  end

  defp ends(s, as_active, listening, events, c, fold) do
    after_moves = Enum.reduce(events, as_active, &fold.(&2, &1))
    closes? = Enum.any?(events, &(&1.__struct__ in @closes))

    ended =
      for id <- listening,
          closes? or moved?(as_active, after_moves, id),
          do: end_event(c_of(c), s.acts[id], if(closes?, do: "close", else: "move"))

    ended ++ events
  end

  defp c_of(c), do: %{actor: c.actor, at: c.at, id: c.id}

  defp end_event(c, act, cause),
    do: %E.ListenEnded{
      actor: c.actor,
      at: c.at,
      id: c.id,
      task: act.task,
      act: act.id,
      listen: act.listen.id,
      resident: act.listen.resident,
      cause: cause,
      letter: nil
    }

  defp moved?(before, later, id) do
    case {before.acts[id], later.acts[id]} do
      {a, %{} = b} ->
        Map.take(a, [:status, :assignee, :handed_off]) !=
          Map.take(b, [:status, :assignee, :handed_off]) or
          layer(before, a) != layer(later, b)

      {_a, nil} ->
        true
    end
  end

  defp layer(s, act) do
    case s.tasks[act.task] do
      %{} = task -> G.layer_of(task, act.id)
      nil -> nil
    end
  end
end

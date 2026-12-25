defmodule Oneiroi.Janus.Steps.Transport do
  @moduledoc """
  The steps' transport (janus#75, #76, #80): how what a declared step
  sends goes out. A wake queued in her main conversation, a thread
  named by its key, her sealed packet thread or a judge's sealed
  judging thread, or run now and answered; a timer as a job; a command
  dispatched with its events followed through the declared steps and
  the system's followers (`followers`, Rites' consents among them,
  janus#119).

  Workers are named as atoms (`@timer`, `@wake`): they call the steps,
  so an alias here would be the cycle `mix xref graph --format cycles`
  refuses.
  """

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Janus.BrainPort
  alias Oneiroi.Janus.Commands
  alias Oneiroi.Janus.Error
  alias Oneiroi.Janus.Events
  alias Oneiroi.Janus.Steps.Engine
  alias Oneiroi.Janus.Store
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Scope
  alias Oneiroi.Subsystem.Registry

  @actor Actor.new(:job, "janus")
  @timer :"Elixir.Oneiroi.Janus.Steps.TimerWorker"
  @wake :"Elixir.Oneiroi.Janus.Steps.WakeWorker"
  @dry "[A dry run: everything is real but the replacement, which is rehearsed on a copy and never touches her.] "
  # The system, as an atom: naming the parent here would close the file
  # cycle janus.ex -> the facade -> here -> janus.ex.
  @system :"Elixir.Oneiroi.Janus"

  @doc "The engine's transport, as `Engine` takes it: `wake`, `schedule`, `act` and `dispatch`."
  @spec opts() :: keyword()
  def opts,
    do: [
      wake: &step_wake/1,
      schedule: &schedule/6,
      act: &act/2,
      dispatch: &Commands.dispatch/1
    ]

  @doc "A command a declared step or a service dispatches (janus#80), its events followed."
  @spec act(String.t(), struct()) :: :ok | {:error, term()}
  def act(resident_id, command) do
    with {:ok, _events} <- run(resident_id, command), do: :ok
  end

  @doc "A command dispatched and its events followed (janus#80); answers the events."
  @spec run(String.t(), struct()) :: {:ok, [struct()]} | {:error, term()}
  def run(resident_id, command),
    do: Commands.dispatch(command, &follow_all(resident_id, &1))

  @doc """
  What events bring with them (janus#75, #80): their declared steps'
  wakes, timers and handlers, through this transport, then every
  follower the system's subsystems declare (`followers`): a consent of
  hers among them is filed with the rest of hers (janus#119).
  """
  @spec follow_all(String.t(), [struct()]) :: :ok
  def follow_all(id, events) do
    Enum.each(events, &Engine.follow(id, &1, opts()))
    followers_after(id, events)
  end

  @doc """
  A service call's dispatch (janus#48): once it succeeds, the judges
  whose marks it lapsed are asked to look again, the residents in the
  house, by a wake. Answers the events.
  """
  @spec dispatch(struct()) :: {:ok, [struct()]} | {:error, term()}
  def dispatch(command), do: Commands.dispatch(command, &lapsed(command.id, &1))

  defp lapsed(resident_id, events) do
    for %Events.MarksLapsed{} = e <- events do
      judges = for "resident:" <> judge <- e.parties, do: judge

      Engine.after_act(
        resident_id,
        :lapsed,
        %{judges: judges, action: e.action, why: e.why},
        opts()
      )
    end
  end

  @doc "The system's followers alone over `events` (janus#119)."
  @spec followers_after(String.t(), [struct()]) :: :ok
  def followers_after(id, events) do
    Enum.each(followers(), & &1.(id, events))
    :ok
  end

  # The system's followers (janus#119), read once from its subsystems'
  # facades (apsu#93) and kept: the facades are the release's.
  defp followers do
    case :persistent_term.get({__MODULE__, :followers}, nil) do
      nil ->
        found = for {_facade, follower} <- Registry.registry(@system, :followers), do: follower
        :persistent_term.put({__MODULE__, :followers}, found)
        found

      found ->
        found
    end
  end

  # A timer may carry an epoch (janus#83): the schedule it belongs to,
  # checked when it fires; one with none carries none.
  defp schedule(id, episode, kind, attempt, seconds, epoch) do
    due = DateTime.add(Clock.now(), seconds, :second)

    # Its due time in its args: a timer set for now and one set for the
    # 24th hour are two timers, never one deduplicated job.
    args = %{
      "resident_id" => id,
      "episode" => episode,
      "kind" => kind,
      "attempt" => attempt,
      "due" => DateTime.to_iso8601(due)
    }

    args = if epoch, do: Map.put(args, "epoch", epoch), else: args

    opts = if seconds > 0, do: [scheduled_at: due], else: []

    case Jobs.enqueue(@timer, args, opts) do
      {:ok, _} -> :ok
      {:error, _} = failed -> failed
    end
  end

  # Her judging thread: the one her last judging wake opened, or a new one.
  defp judging_session(_judge, key) when is_binary(key), do: {:ok, key}

  defp judging_session(judge, nil) do
    case AgathosDaimon.fetch(judge) do
      {:ok, row} ->
        Kumbukumbu.open_session(
          judge,
          "judging",
          "brain",
          List.wrap(row.account_id),
          @actor,
          private: true
        )

      :error ->
        {:error, Error.new(:janus_stage, :janus_judging_no_resident)}
    end
  end

  defp packet_session(resident_id) do
    case AgathosDaimon.fetch(resident_id) do
      {:ok, row} ->
        Kumbukumbu.open_session(
          resident_id,
          "packet",
          "brain",
          List.wrap(row.account_id),
          @actor,
          private: true
        )

      :error ->
        {:error, Error.new(:janus_stage, :janus_packet_no_resident)}
    end
  end

  @doc """
  A declared step's wake (janus#75, #76, #80), the engine's transport:
  her succession its owner for the dry run's mark unless the wake goes
  unmarked, queued in her main conversation, a thread named by its key,
  her sealed packet thread or a judge's sealed judging thread, or run now and answered in a side's
  encounter thread or her main conversation.
  """
  @spec step_wake(map()) :: :ok | {:error, term()}
  def step_wake(%{owner: owner, to: to, note: note, for: for, session: session} = wake) do
    # The succession the dry run's mark is read from: hers, unless the
    # wake goes unmarked.
    of = if wake.marked, do: owner

    case session do
      :main -> wake(to, note, for, of, Map.get(wake, :args) || %{})
      :thread -> wake(to, note, for, of, threaded(wake))
      :packet -> sealed_wake(to, note, of)
      :judging -> judging_wake(wake, of)
      :encounter -> encounter_wake(to, note, Map.get(wake, :session_key), of)
      :now -> brain().succession_wake(to, marked(note, of))
    end
  end

  # Queued in the thread its key names (janus#148), her main
  # conversation when it names none.
  defp threaded(wake) do
    extra = Map.get(wake, :args) || %{}

    case Map.get(wake, :session_key) do
      key when is_binary(key) -> Map.put(extra, "session", key)
      _none -> extra
    end
  end

  # A side's turn in its encounter thread (janus#19), run in the relay's
  # job and answered: its reply is what the relay carries over.
  defp encounter_wake(to, note, nil, of), do: brain().succession_wake(to, marked(note, of))
  defp encounter_wake(to, note, key, of), do: brain().succession_wake(to, marked(note, of), key)

  # A judge's turn in her sealed judging thread (janus#59, #60, #67,
  # #79): the one her last judging wake opened (`session_key`) or a new
  # one, its words hers, never her main chat; what it hands her rides in
  # `args` for the turn's end to read.
  defp judging_wake(%{owner: owner, to: judge, note: note, for: for} = wake, of) do
    with {:ok, key} <- judging_session(judge, Map.get(wake, :session_key)) do
      args =
        Map.merge(
          %{
            "resident_id" => judge,
            "session" => key,
            "note" => marked(note, of),
            "for" => for,
            "of" => owner
          },
          Map.get(wake, :args) || %{}
        )

      case Jobs.enqueue(@wake, args) do
        {:ok, _} -> :ok
        {:error, _} = failed -> failed
      end
    end
  end

  # Her packet's turn (janus#44, the witness, 2026-11-27: "another sealed
  # turn for the handoff packet which needs to be sealed, it shouldn't
  # need to be a free time turn"): a thread of its own (`packet`),
  # private as to its words as the encounter's is.
  defp sealed_wake(resident_id, note, of) do
    with {:ok, key} <- packet_session(resident_id) do
      args = %{"resident_id" => resident_id, "session" => key, "note" => marked(note, of)}

      case Jobs.enqueue(@wake, args) do
        {:ok, _} -> :ok
        {:error, _} = failed -> failed
      end
    end
  end

  # A wake may name what it is for (janus#56): the worker checks, when it
  # runs, that her succession still stands where the wake was sent for,
  # and drops it otherwise; a wake queued behind her own act is never a
  # stale ask.
  #
  # `of` is the succession the wake is sent on, read for the dry run's
  # mark and named beside `for`; nil for a wake that goes unmarked.
  # `extra` is what the wake's own job carries besides (a witness's turn
  # given, janus#144, #145, so a second ask within the unique window is
  # still a job of its own).
  defp wake(resident_id, note, for, of, extra) do
    args = Map.merge(extra, %{"resident_id" => resident_id, "note" => marked(note, of)})

    args =
      case {for, of} do
        {nil, _} -> args
        {_for, nil} -> args
        {for, of} -> Map.merge(args, %{"for" => for, "of" => of})
      end

    case Jobs.enqueue(@wake, args) do
      {:ok, _} -> :ok
      {:error, _} = failed -> failed
    end
  end

  defp current(id), do: Scope.resident(id, &Store.succession/0)

  # The dry run's mark on every wake a succession sends, a housemate's
  # included (the witness, 2026-11-25: every reply and wake says it is
  # a dry run): read from `of`, the succession the wake is sent on,
  # passed by the caller (janus#90), never left in the process.
  defp marked(note, nil), do: note

  defp marked(note, of),
    do: if(match?(%{dry_run: true}, current(of)), do: @dry <> note, else: note)

  defp brain, do: BrainPort.impl()
end

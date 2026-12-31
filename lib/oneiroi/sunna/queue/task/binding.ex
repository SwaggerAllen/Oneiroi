defmodule Oneiroi.Sunna.Queue.Task.Binding do
  @moduledoc """
  A step's binding to her primary coder's conversation, a part of a
  task's aggregate (`Oneiroi.Sunna.Queue.Task`, sunna#219). One binding at
  a time, its session key, runtime and state, `live`, `ended` or
  `pending`, changed only by transitions recorded on the
  step's own stream: a handoff binds it (`StepBound`, decided with the
  handoff in `QueueTask.Holders`); the bound conversation's end marks it
  ended; a resume of the same session makes it live again, only while
  the binding is still to that key; and a reopen clears it (any move
  that clears the handoff, `Acts.put_act/3`). A pending binding settles
  on the conversation that answered its wake. A slot-taking moves a
  live binding directly from its superseded key to the holder, and
  a take-back from a holder that has ended moves its ended binding
  there too, live (kumbukumbu/coders#2).

  And her primary's usage limit blocking a bound step once: idempotent on
  the step and the turn, a step no longer live recorded as refused, never
  retried as a batch.

  Writes each activity's `binding` and `limit_turns`.
  """

  import Kernel, except: [apply: 2]

  import Oneiroi.Sunna.Queue.Task.Acts, only: [activity: 3, put_act: 3]

  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Events.Queue, as: E

  @doc "The commands this part decides."
  @spec handles() :: [module()]
  def handles,
    do: [C.EndBinding, C.ResumeBinding, C.MoveBinding, C.SettleBinding, C.BlockForLimit]

  @doc "The events this part folds."
  @spec folds() :: [module()]
  def folds,
    do: [
      E.StepBound,
      E.BindingSettled,
      E.BindingEnded,
      E.BindingResumed,
      E.BindingMoved,
      E.LimitBlockRefused
    ]

  # ---- execute ----

  # Each transition applies only to the binding it names; anything else
  # is no change, so a late or repeated delivery moves nothing.
  def execute(%{} = s, %C.EndBinding{} = c) do
    case bound(s, c) do
      %{state: "live", session_key: key} when key == c.session_key ->
        %E.BindingEnded{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          act: c.act,
          session_key: key,
          reason: c.reason
        }

      _other ->
        []
    end
  end

  def execute(%{} = s, %C.ResumeBinding{} = c) do
    case bound(s, c) do
      %{state: "ended", session_key: key} when key == c.session_key ->
        %E.BindingResumed{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          act: c.act,
          session_key: key
        }

      _other ->
        []
    end
  end

  def execute(%{} = s, %C.MoveBinding{} = c) do
    case bound(s, c) do
      %{state: state, session_key: key}
      when state in ["live", "ended"] and key == c.from_key and key != c.session_key ->
        %E.BindingMoved{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          act: c.act,
          from_key: c.from_key,
          session_key: c.session_key,
          title: c.title,
          cause_id: c.cause_id
        }

      _other ->
        []
    end
  end

  def execute(%{} = s, %C.SettleBinding{} = c) do
    case bound(s, c) do
      %{state: "pending"} when is_binary(c.session_key) ->
        %E.BindingSettled{
          actor: c.actor,
          at: c.at,
          id: c.id,
          task: c.task,
          act: c.act,
          session_key: c.session_key,
          title: c.title,
          wake_id: c.wake_id,
          letters: c.letters || []
        }

      _other ->
        []
    end
  end

  def execute(%{} = s, %C.BlockForLimit{} = c) do
    turn = c.source["turn_ref"]

    case activity(s, c.task, c.act) do
      {:ok, _task, act} ->
        cond do
          turn in Map.get(act, :limit_turns, []) ->
            []

          act.status in ~w(pending active) ->
            %E.ActivityBlocked{
              actor: c.actor,
              at: c.at,
              id: c.id,
              task: c.task,
              act: c.act,
              reason: c.reason,
              waits_on: nil,
              source: c.source
            }

          true ->
            refused(c, turn, "the step is #{act.status}")
        end

      {:error, error} ->
        if Map.has_key?(s.acts, c.act),
          do: refused(c, turn, error.meaning),
          else: {:error, error}
    end
  end

  defp refused(c, turn, reason),
    do: %E.LimitBlockRefused{
      actor: c.actor,
      at: c.at,
      id: c.id,
      task: c.task,
      act: c.act,
      turn_ref: turn,
      reason: reason
    }

  defp bound(s, c) do
    case s.acts[c.act] do
      %{task: n} = act when n == c.task -> Map.get(act, :binding)
      _none -> nil
    end
  end

  # ---- apply ----

  def apply(%{} = s, %E.StepBound{} = e),
    do:
      put_act(s, e.act,
        binding: %{
          state: if(is_nil(e.session_key), do: "pending", else: "live"),
          session_key: e.session_key,
          runtime: e.runtime,
          resident_id: e.resident_id,
          title: e.title,
          letters: e.letters || []
        }
      )

  def apply(%{} = s, %E.BindingSettled{} = e),
    do:
      rebind(s, e.act,
        state: "live",
        session_key: e.session_key,
        title: e.title,
        letters: e.letters || []
      )

  def apply(%{} = s, %E.BindingMoved{} = e),
    do: rebind(s, e.act, state: "live", session_key: e.session_key, title: e.title)

  def apply(%{} = s, %E.BindingEnded{} = e), do: rebind(s, e.act, state: "ended")
  def apply(%{} = s, %E.BindingResumed{} = e), do: rebind(s, e.act, state: "live")

  def apply(%{} = s, %E.LimitBlockRefused{} = e), do: limit_turn(s, e.act, e.turn_ref)

  @doc "A limit's block recorded on its step, so a repeat blocks nothing (folded by `QueueTask.Work`)."
  @spec limit_turn(map(), String.t(), String.t() | nil) :: map()
  def limit_turn(s, act, turn) when is_binary(turn) do
    case s.acts[act] do
      nil -> s
      a -> put_act(s, act, limit_turns: [turn | Map.get(a, :limit_turns, [])])
    end
  end

  def limit_turn(s, _act, _turn), do: s

  defp rebind(s, act, kv) do
    case s.acts[act] do
      %{binding: %{} = b} -> put_act(s, act, binding: Enum.into(kv, b))
      _none -> s
    end
  end
end

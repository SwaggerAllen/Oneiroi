defmodule Oneiroi.Brain.Queue.Sessions do
  @moduledoc """
  The fire of a delegated session (brain#223): work too long for a turn,
  handed to a run of her own on the house queue, answered at once with
  its task's number.
  """

  alias Oneiroi.Brain.Tools.Sessions
  alias Oneiroi.Brain.Toolkit.Spec
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Sunna

  import Oneiroi.Brain.Toolkit.Args
  import Oneiroi.Brain.Toolkit.Common

  @doc "The specs of its tools (brain#136)."
  @spec specs() :: [Spec.t()]
  def specs do
    [
      Spec.new(
        "session_fire",
        "Fire a delegated session (brain#223): work too long for a turn, run by you on the house queue ahead of everything else, while this conversation goes on. It answers at once with its task's number, and a letter comes to this conversation when it ends (finished, blocked, failed, dropped). outcome: what done looks like. scope: the objects it may write, each a house task by number (12), a document of your library by path (one not written yet is frozen as that path) or a house thread (thread:<path>); nothing else it writes, besides its own task, found work it files from it and letters inside the house. prompt: its instructions to you. tools: \"default\" or a list of actions (queue move, document write; default in the list stands for the default set): what it may call, intersected with what you hold; the default leaves out the writes that cannot be taken back. turns: its total turn ceiling. A session never fires another, never sends outside the house, never decides a review, edits your identity or your agreement.",
        %{
          outcome: %{type: "string"},
          scope: %{type: "array", items: %{type: "string"}},
          prompt: %{type: "string"},
          tools: %{type: "array", items: %{type: "string"}},
          turns: %{type: "integer", minimum: 1}
        },
        [:outcome, :scope, :prompt],
        kind: :write,
        holds: :house,
        audience: :house,
        switch: "delegated_sessions",
        coerce: %{"scope" => :wrap, "tools" => :wrap}
      )
    ]
  end

  @doc "Runs one of its tools for the turn's resident."
  def call("session_fire", args, turn) do
    id = turn.resident_id

    with {:ok, h} <- household(id),
         {:ok, tools} <- Sessions.toolset(args["tools"], tools_module().offered_keys(turn)),
         {:ok, scope} <- Sessions.scope(List.wrap(args["scope"]), h),
         {:ok, n} <-
           Sunna.fire_session(id, Map.get(turn, :session_key), %{
             outcome: to_string(args["outcome"]),
             prompt: to_string(args["prompt"]),
             scope: scope,
             tools: tools,
             turns: args["turns"],
             from: from(turn)
           }) do
      "Fired: task ##{n}, its one step #{n}.1 yours, first in the house queue. It runs on its own; " <>
        "a letter comes to this conversation when it ends. Its record is on the task's index document."
    else
      {:refused, words} -> not_done() <> words
      other -> other
    end
  end

  @doc "A trial's answer to one of its writes: as on success, with nothing run."
  def answered(_name, _args, turn), do: {text(:ok), turn}

  defp household(id) do
    case Gaia.resident_household(id) do
      %{id: h} ->
        {:ok, h}

      nil ->
        {:refused, "you are in no household, so there is no house queue to fire a session into."}
    end
  end

  # The conversation it was fired from (sunna#268): a work run's, by its
  # task and step; a free-time pass; or her chat.
  defp from(turn) do
    case Map.get(turn, :wake_refs, %{}) do
      %{task: task, act: act} when is_integer(task) ->
        %{"kind" => "work", "task" => task, "act" => act}

      _ ->
        case Kumbukumbu.session_kind(turn.resident_id, Map.get(turn, :session_key) || "") do
          "free_time" -> %{"kind" => "free_time"}
          _ -> %{"kind" => "chat"}
        end
    end
  end

  # The tools' module, named at the call: it lists this family, and an
  # alias would close a cycle.
  defp tools_module, do: Module.concat([Oneiroi, Brain, Tools])
end

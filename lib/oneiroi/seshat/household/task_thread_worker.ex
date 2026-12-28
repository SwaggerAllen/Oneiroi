defmodule Oneiroi.Seshat.Household.TaskThreadWorker do
  @moduledoc """
  A house queue task's thread (seshat#128, #131), written a moment after
  the queue event that asked: `open` opens the task's one thread at its
  opening; `line` writes one platform line into it under its key, once;
  `gate` writes a gate act's line (sunna/queue#29), `<actor> dropped
  gate <id>: <note>` or added, the actor by the name the house knows.
  A succession's queue has no task threads, and nothing is written.
  """
  use Oneiroi.Worker, queue: :seshat_household

  alias Oneiroi.Actor
  alias Oneiroi.Seshat.Household.TaskThreads
  alias Oneiroi.Seshat.Workspace

  def run(%{"op" => "open", "household_id" => h, "task" => n}), do: done(TaskThreads.open(h, n))

  def run(%{"op" => "line", "household_id" => h, "task" => n, "key" => key, "text" => text}),
    do: done(TaskThreads.line(h, n, key, text))

  def run(%{"op" => "gate", "household_id" => h, "task" => n, "key" => key} = args),
    do: done(TaskThreads.line(h, n, key, gate_words(h, args)))

  @doc false
  def gate_words(h, args) do
    who = who(h, args["actor_kind"], args["actor_id"]) || "a member"
    verb = if args["change"] == "drop", do: "dropped", else: "added"
    "#{who} #{verb} gate #{args["review"]}: #{args["note"]}"
  end

  defp who(h, kind, id) when kind in ["witness", "resident"] and is_binary(id),
    do: Workspace.member_name(Workspace.keyed(h), Actor.new(String.to_existing_atom(kind), id))

  defp who(_h, _kind, _id), do: nil

  defp done({:error, _} = failed), do: failed
  defp done(_written_or_none), do: :ok
end

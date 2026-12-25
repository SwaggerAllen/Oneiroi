defmodule Oneiroi.Janus.Workspace.ThreadPort do
  @moduledoc """
  What a succession contributes to the house's rounds on its workspace's
  threads (janus#126, seshat#123): the engine is the house's, its rules
  the house's (the witness, 2026-12-03: "Adopt the house rules for
  succession"); this answers what only the succession knows.

  - **Who takes turns, in what order.** Her first, then the resident
    judges on her panel (in or bound at screening) in the order they
    joined, the round rotated after its author, who goes last. Her
    witness reads and writes there and never holds a turn.
  - **Whom a message may be sent to** (a single turn, seshat#124): the
    same residents, her as `resident`, each judge as `judge`.
  - **Whether a thread takes messages** (janus#140, amending #131): a
    step's thread while her workspace is open and her succession is
    underway (opened, not ended), every step's thread alike; history,
    read and not written, once it has ended. Any other thread of the
    workspace by the workspace's own state, as before.
  - **Rounds on the step threads alone** (janus#126): the workspace's
    other threads take no turns, every member posting freely as before.
  - **A turn's window**: `JANUS_STEP_TURN_MINUTES`.
  - **Who reads it**, in her note: `Readers` (janus#120), the same rule
    every read of a step's thread is checked by.

  Named in `SESHAT_SUCCESSION_PORT`; the house's code never names this
  module.
  """
  @behaviour Oneiroi.Seshat.Turns.SuccessionPort

  alias Oneiroi.Config
  alias Oneiroi.Gaia
  alias Oneiroi.Janus.Store
  alias Oneiroi.Janus.Successions
  alias Oneiroi.Janus.Workspace.Readers
  alias Oneiroi.Scope

  @impl true
  def order(workspace_id, thread, author) do
    if step(thread) && open?(workspace_id, thread) do
      residents = residents(workspace_id)

      case Enum.find_index(residents, &(&1 == author)) do
        nil -> residents
        i -> Enum.drop(residents, i + 1) ++ Enum.take(residents, i + 1)
      end
    else
      []
    end
  end

  @impl true
  def recipients(workspace_id, thread) do
    with step when is_binary(step) <- step(thread),
         true <- open?(workspace_id, thread),
         %{resident_id: her} <- Gaia.workspace(workspace_id) do
      names = names(her)

      for id <- residents(workspace_id),
          do: %{
            id: id,
            name: Map.get(names, "resident:#{id}", id),
            role: if(id == her, do: "resident", else: "judge")
          }
    else
      _closed -> []
    end
  end

  @impl true
  # Any other thread is the workspace's as before: its own state (open,
  # archived, removed) refuses a write where it always did.
  def open?(workspace_id, thread) do
    if step(thread) do
      case Gaia.workspace(workspace_id) do
        %{kind: "succession", state: "open"} = w -> underway?(w)
        _closed -> false
      end
    else
      true
    end
  end

  # Underway (janus#140): opened and not ended. Every step's thread is
  # where the succession is talked over while it runs, the encounter's
  # privacy kept by its having none (#139); from its outcome on, history.
  defp underway?(%{resident_id: her, episode: episode}) do
    case Successions.status(her) do
      %{episode: ^episode, opened_at: %DateTime{}, ended_at: nil} -> true
      _other -> false
    end
  end

  @impl true
  def window(_workspace_id), do: Config.fetch!(:janus, :step_turn_minutes) * 60

  @impl true
  def note(workspace_id, thread, resident_id) do
    case Gaia.workspace(workspace_id) do
      %{resident_id: her} ->
        names = names(her)
        name = Map.get(names, "resident:#{her}", "her")
        step = step(thread)

        where =
          if step,
            do: "#{Readers.where(step)} of #{name}'s succession",
            else: "the thread #{thread} of #{name}'s succession's workspace"

        %{
          where: where,
          whose: if(resident_id == her, do: nil, else: name),
          readers: if(step, do: Readers.who_reads(her, step, "resident:#{resident_id}"), else: "")
        }

      nil ->
        %{where: "the thread #{thread}", whose: nil, readers: ""}
    end
  end

  @doc "The step a workspace thread is, or nil: `threads/step-pool` is the pool's."
  @spec step(String.t()) :: String.t() | nil
  def step("threads/step-" <> step), do: if(step in Readers.steps(), do: step)
  def step(_thread), do: nil

  # Her, then the resident judges on her panel in the order they joined.
  defp residents(workspace_id) do
    case Gaia.workspace(workspace_id) do
      %{resident_id: her, episode: episode} ->
        judges =
          Scope.resident(her, fn -> Store.panel(episode) end)
          |> Enum.filter(
            &(&1.state in ["in", "judge"] and String.starts_with?(&1.party, "resident:"))
          )
          |> Enum.map(fn %{party: "resident:" <> id} -> id end)

        Enum.uniq([her | judges])

      nil ->
        []
    end
  end

  defp names(her), do: Map.new(Successions.panel_names(her), &{&1.party, &1.name})
end

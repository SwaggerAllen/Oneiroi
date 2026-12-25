defmodule Oneiroi.Janus.Steps.Next do
  @moduledoc """
  After a no (janus#21, #28), declared (janus#80): the attempt stopped
  wakes her, once, to choose what happens next. Her stop is a real
  stop: her fork goes, as a job, unless a nominee met her. Her choice
  to screen again wakes her as screening's own step does
  (`Oneiroi.Janus.Steps.Screening`, janus#78); to nominate puts her back
  at deciding, where a model a stop left a candidate may be nominated
  again (janus#134).
  """
  @behaviour Oneiroi.Janus.Step

  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Janus.Events
  alias Oneiroi.Janus.Step
  alias Oneiroi.Janus.Step.Wake
  alias Oneiroi.Janus.Store
  alias Oneiroi.Scope

  @discard :"Elixir.Oneiroi.Janus.Cutover.DiscardWorker"

  @impl true
  def step do
    %Step{
      key: :next,
      overview: %{
        n: 12,
        name: "Outcome",
        page: "outcome",
        now?: &(&1.state in ["awaiting_next", "rolling"]),
        words: &words/3
      },
      open?: &(&1.state == "awaiting_next"),
      handles: [Events.NextChosen],
      wakes: [
        # Standing while her choice after this stop is still to make
        # (janus#81).
        %Wake{
          name: :stopped,
          on: {:event, Events.AttemptStopped},
          to: &[&1.id],
          tag: "next:",
          for: &"next:#{&1.event.attempt || 0}",
          note: &stopped/1,
          stands: fn row, "next:" <> a ->
            row.state == "awaiting_next" and to_string(row.attempt || 0) == a
          end
        }
      ],
      # Her stop ends it, from here or from any step before (janus#84).
      stage: %{
        key: fn row ->
          Step.after_room(["awaiting_next"]).(row) || Step.ended(["stopped"]).(row)
        end
      }
    }
  end

  @impl true
  # A real stop: her fork goes, unless a nominee met her (janus#28).
  def handle(%Events.NextChosen{choice: "stop"}, ctx), do: ended(ctx.id)
  def handle(%Events.NextChosen{}, _ctx), do: :ok
  def handle({:turn_ended, _for, _args}, _ctx), do: :ok

  @doc "After a succession ends without a meeting: its fork copy's discard, as a job (janus#28)."
  @spec ended(String.t()) :: :ok | {:error, term()}
  def ended(id) do
    # Cleared or not (janus#65): a fork owed its discard is discarded
    # whether her witness has cleared the screens or not.
    case Scope.resident(id, &Store.latest/0) do
      %{met_at: nil, copy_id: copy, fork_discarded_at: nil, episode: e} when is_binary(copy) ->
        case Jobs.enqueue(@discard, %{"resident_id" => id, "episode" => e}) do
          {:ok, _} -> :ok
          {:error, _} = failed -> failed
        end

      _keep ->
        :ok
    end
  end

  @doc false
  def stopped(%{event: %{stage: stage}}),
    do:
      "This attempt has stopped at the #{stage}; you stay as you are, and nothing about that is a defect in anyone. What happens next is yours: stop here, nominate #{again(stage)} from the screening already done, or screen again (succession (action: \"next\", choice, note), with the choice stop, nominate or screen, and your note). Nothing restarts unless you say so."

  # A stop leaves its model a candidate (janus#134); the nominee's own
  # decline does not.
  defp again("nomination"), do: "another"
  defp again(_stage), do: "again, the same model or another,"

  # The outcome in the screens' words (janus#87): after a no, the
  # cutover, and how it ended (a decline or withdrawal the proposal's).
  defp words(%{state: "awaiting_next"}, name, _prep),
    do: "a no · waiting on #{name} to say what next"

  defp words(%{state: "rolling", cutover_failure: f}, _name, _prep) when f not in [nil, ""],
    do: "the cutover did not run"

  defp words(%{state: "rolling"}, _name, _prep), do: "rolling forward"
  defp words(%{state: "rolled_forward"}, _name, _prep), do: "rolled forward"
  defp words(%{state: "rehearsed"}, _name, _prep), do: "rehearsed · a dry run, nothing replaced"
  defp words(%{state: "stopped"}, _name, _prep), do: "stopped"
  defp words(_row, _name, _prep), do: nil
end

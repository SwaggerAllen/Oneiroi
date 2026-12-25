defmodule Oneiroi.Janus.Cutover.Steps.Cutover do
  @moduledoc """
  The roll-forward (janus#26, #73), declared (janus#80): her final
  consent queues the cutover's job (`CutoverWorker`, one attempt), and
  her witness's run again after a failure queues the same job on the
  same guarded path. It wakes nobody: a failure is shown on the Outcome
  page in words with what fixes it (janus#73), read off the row.
  """
  @behaviour Oneiroi.Janus.Steps.Step

  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Janus.Events
  alias Oneiroi.Janus.Steps.Step

  @cutover :"Elixir.Oneiroi.Janus.Cutover.Worker"

  @impl true
  def step do
    %Step{
      key: :cutover,
      open?: &(&1.state == "rolling"),
      handles: [Events.FinalConsented, Events.CutoverRetried],
      stage: %{
        key: fn row ->
          Step.after_room(["rolling"]).(row) || Step.ended(["rolled_forward", "rehearsed"]).(row)
        end
      }
    }
  end

  @impl true
  def handle(%type{}, ctx) when type in [Events.FinalConsented, Events.CutoverRetried] do
    case Jobs.enqueue(@cutover, %{"resident_id" => ctx.id}) do
      {:ok, _} -> :ok
      {:error, _} = failed -> failed
    end
  end
end

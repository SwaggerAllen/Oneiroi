defmodule Oneiroi.Brain.Queue.MergePassWorker do
  @moduledoc """
  One household's merge pass run (sunna#199): it claims the pass, its
  running marker written and its dirty flag cleared as it starts; walks
  the eligible pull requests; clears the marker; and runs again when a
  trigger set the flag meanwhile. A trigger while another pass runs only
  sets the flag, so one runs at a time and none is lost. Replay-safe: a
  merged pull request is no longer eligible, and a refusal the same as
  the last records nothing. Off with `SUNNA_AUTO_MERGE_STAGING`.
  """
  use Oneiroi.Worker, queue: :brain_merge_pass, unique: [period: 30]

  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Brain.Queue.MergePass
  alias Oneiroi.Brain.Queue.MergePassRetryWorker
  alias Oneiroi.Sunna

  @doc "A trigger (sunna#199): the household's dirty flag set and a pass asked for."
  @spec trigger(String.t()) :: :ok
  def trigger(household_id) do
    if Sunna.queue_auto_merge?() do
      :ok = Sunna.queue_merge_pass_dirty(household_id)
      ask(household_id)
    end

    :ok
  end

  @doc "Asks for a pass of the household, one waiting at a time."
  @spec ask(String.t()) :: :ok
  def ask(household_id) do
    _ =
      Jobs.enqueue(__MODULE__, %{"household_id" => household_id},
        unique: [period: :infinity, keys: [:household_id], states: [:available, :scheduled]]
      )

    :ok
  end

  def run(%{"household_id" => household_id}) do
    _ = pass(household_id)
    :ok
  end

  @doc "Claims and runs the household's pass, and again while triggers came during it; `:busy` when another runs."
  @spec pass(String.t()) :: :busy | [term()]
  def pass(household_id) do
    case Sunna.queue_merge_pass_claim(household_id) do
      :busy ->
        :busy

      :ok ->
        results =
          try do
            MergePass.run(household_id, retry: &MergePassRetryWorker.first/1)
          after
            if Sunna.queue_merge_pass_finish(household_id) == :again, do: ask(household_id)
          end

        results
    end
  end
end

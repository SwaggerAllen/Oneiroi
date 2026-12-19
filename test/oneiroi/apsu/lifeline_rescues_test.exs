defmodule Oneiroi.Apsu.LifelineRescuesTest do
  @moduledoc """
  A job its node keeps dying under is discarded after
  `APSU_LIFELINE_RESCUES_MAX` rescues, before it runs again (apsu#75):
  the nightly backup was rescued and rerun until it had killed the
  service twenty times.
  """
  use Oneiroi.DataCase, async: true

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Scope

  defmodule Heavy do
    @moduledoc false
    use Oneiroi.Worker, queue: :apsu_jobs

    def run(%{"to" => to}) do
      to |> String.to_charlist() |> :erlang.list_to_pid() |> send(:ran)
      :ok
    end
  end

  defp insert! do
    to = self() |> :erlang.pid_to_list() |> List.to_string()
    {:ok, job} = Jobs.enqueue(Heavy, %{"to" => to})
    job.id
  end

  defp job(id), do: Scope.platform(fn -> Repo.get!(Oban.Job, id) end)

  # The job was fetched (an attempt counted) and its node stopped
  # mid-run: it is left executing, attempted long ago, and Lifeline's own
  # query puts it back.
  defp orphan_and_rescue(id) do
    long_ago = DateTime.add(DateTime.utc_now(), -10 * 3600, :second)

    Scope.platform(fn ->
      {1, _} =
        Repo.update_all(from(j in Oban.Job, where: j.id == ^id),
          set: [state: "executing", attempted_at: long_ago],
          inc: [attempt: 1]
        )
    end)

    rescue_after = Oneiroi.Config.fetch!(:apsu, :lifeline_rescue_after_minutes) * 60_000
    {:ok, rescued} = Oban.Engine.rescue_jobs(Oban.config(), Oban.Job, rescue_after: rescue_after)
    assert %{state: "available"} = Enum.find(rescued, &(&1.id == id))
  end

  defp run_queue do
    result = Oban.drain_queue(queue: :apsu_jobs, with_safety: false)
    Process.delete(:oneiroi_scope)
    result
  end

  test "a job rescued once runs again" do
    id = insert!()
    orphan_and_rescue(id)
    assert %{success: 1} = run_queue()
    assert_received :ran
    assert %{state: "completed", attempt: 2} = job(id)
    assert Jobs.rescues(job(id)) == 1
  end

  test "a job rescued twice is discarded at its next start, without running, and raises an operator item" do
    assert Oneiroi.Config.fetch!(:apsu, :lifeline_rescues_max) == 2
    id = insert!()

    # Two runs die with their node, as the nightly backup's did.
    orphan_and_rescue(id)
    orphan_and_rescue(id)

    log =
      ExUnit.CaptureLog.capture_log(fn ->
        assert %{discard: 1, success: 0} = run_queue()
      end)

    refute_received :ran
    discarded = job(id)
    assert discarded.state == "discarded"
    assert discarded.attempt == 3
    assert [%{"error" => error}] = discarded.errors
    assert error =~ "orphaned by its node 2 times"
    assert log =~ "Oneiroi.Apsu.LifelineRescuesTest.Heavy"
    assert log =~ "queue apsu_jobs"

    assert [item] =
             Enum.filter(
               Oneiroi.Apsu.operator_queue().open,
               &(&1.key == "apsu-job-orphaned-Oneiroi.Apsu.LifelineRescuesTest.Heavy")
             )

    assert item.what =~ "died with its node 2 times"
  end

  test "attempts that failed on their own, or were snoozed, are not rescues" do
    failed = %Oban.Job{attempt: 4, errors: [%{}, %{}, %{}], max_attempts: 20}
    assert Jobs.rescues(failed) == 0
    assert Jobs.orphaned(failed) == :run

    # One failure and two attempts that left nothing: two rescues.
    rescued = %Oban.Job{attempt: 4, errors: [%{}], max_attempts: 20}
    assert Jobs.rescues(rescued) == 2

    assert Jobs.rescues(%Oban.Job{attempt: 1, errors: []}) == 0
    assert Jobs.orphaned(%Oban.Job{attempt: 2, errors: []}) == :run
  end
end

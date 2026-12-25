defmodule Oneiroi.Apsu.JobsTest do
  @moduledoc """
  `Oneiroi.Apsu.Jobs` under the suite (apsu#47, conventions §17): a
  subscription's insert for a sync test that ends under it lands in no
  later test's sandbox. Oban retried the transaction the owner's exit
  broke, after a sleep, and in shared mode a checkout reads no
  `$callers`: the retry took the next sync test's connection, and a
  question's wake for one household showed up in another test's queue
  beside its own (`QuestionsObjectTest`, 2026-12-11).
  """
  # Sync, and its own sandbox owners rather than `Oneiroi.DataCase`'s:
  # it plays two sync tests in turn, each owner shared while it lives.
  use ExUnit.Case, async: false

  alias Ecto.Adapters.SQL.Sandbox
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.SandboxCallers
  alias Oneiroi.Sunna.Questions.QuestionWorker

  defp process do
    spawn(fn ->
      receive do
        :stop -> :ok
      end
    end)
  end

  defp stop(pid) do
    ref = Process.monitor(pid)
    send(pid, :stop)

    receive do
      {:DOWN, ^ref, :process, ^pid, _} -> :ok
    end
  end

  # Stops a sandbox owner and waits for the proxy lending its connection
  # to go too, so the connection is gone before the fold's next query.
  defp stop_owner(owner) do
    {:monitored_by, watchers} = Process.info(owner, :monitored_by)

    proxies =
      for pid <- watchers,
          is_pid(pid),
          match?({DBConnection.Ownership.Proxy, _, _}, :proc_lib.initial_call(pid)),
          do: {pid, Process.monitor(pid)}

    Sandbox.stop_owner(owner)

    for {pid, ref} <- proxies do
      receive do
        {:DOWN, ^ref, :process, ^pid, _} -> :ok
      end
    end

    :ok
  end

  test "an insert whose sync test ends mid-transaction is passed over, never written into the next one's sandbox" do
    # The test that ends: its process and its shared owner, as
    # `Oneiroi.DataCase` sets up a sync test.
    ended = process()
    ended_owner = Sandbox.start_owner!(Oneiroi.Repo, shared: true)

    act = "jobs-test/#{System.unique_integer([:positive])}"
    handler = "oneiroi-jobs-test-#{act}"
    test = self()

    # Inside the insert's transaction, right after its uniqueness read,
    # the test ends and the next sync test starts: the window a handler
    # lagging its test's events folds in.
    :ok =
      :telemetry.attach(
        handler,
        [:oneiroi, :apsu, :repo, :query],
        fn _event, _measurements, meta, _config ->
          if Process.get(:jobs_test_fold) == true and meta.source == "oban_jobs" do
            Process.delete(:jobs_test_fold)
            stop(ended)
            :ok = stop_owner(ended_owner)
            send(test, {:next_owner, Sandbox.start_owner!(Oneiroi.Repo, shared: true)})
          end
        end,
        nil
      )

    on_exit(fn -> :telemetry.detach(handler) end)

    metadata = %{SandboxCallers.key() => [ended |> :erlang.pid_to_list() |> to_string()]}

    spawn(fn ->
      result =
        SandboxCallers.run(metadata, fn ->
          Oneiroi.Scope.put(:platform)
          Process.put(:jobs_test_fold, true)

          Jobs.enqueue(QuestionWorker, %{"direction" => "asked", "act" => act},
            unique: [period: :infinity, keys: [:direction, :act]]
          )
        end)

      send(test, {:folded, result})
    end)

    assert_receive {:next_owner, next_owner}, 5_000
    on_exit(fn -> Sandbox.stop_owner(next_owner) end)

    # The fold ends without a retry and without crashing its
    # subscription, and the next test's sandbox holds no job of the
    # ended test's.
    assert_receive {:folded, :ok}, 5_000
    Oneiroi.Scope.put(:platform)
    assert Jobs.states(QuestionWorker, %{"act" => act}) == []
  end
end

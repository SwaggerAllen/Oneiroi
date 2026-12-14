defmodule Oneiroi.SandboxCallersTest do
  @moduledoc """
  A subscription folding an event on its test's connection
  (`Oneiroi.SandboxCallers.run/2`, apsu#47): what it does when the test
  has ended, before the fold or during it.
  """
  use ExUnit.Case, async: true

  alias Oneiroi.SandboxCallers

  defp metadata(pid), do: %{SandboxCallers.key() => [pid |> :erlang.pid_to_list() |> to_string()]}

  defp test_process do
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

  test "an event whose test has ended is passed over, never folded" do
    pid = test_process()
    stop(pid)

    assert SandboxCallers.run(metadata(pid), fn -> flunk("folded") end) == :ok
  end

  test "while the test lives, the fold's error is the subscription's, as in production" do
    pid = test_process()

    assert SandboxCallers.run(metadata(pid), fn -> {:error, :refused} end) == {:error, :refused}

    stop(pid)
  end

  test "an error returned once the test has ended mid-fold is passed over (Oban's rollback, 2026-12-03)" do
    pid = test_process()

    assert SandboxCallers.run(metadata(pid), fn ->
             stop(pid)
             {:error, :rollback}
           end) == :ok
  end

  test "the connection's error raised once the test has ended mid-fold is passed over (Oban's insert, 2026-12-11)" do
    pid = test_process()

    assert SandboxCallers.run(metadata(pid), fn ->
             stop(pid)
             raise DBConnection.ConnectionError, "owner exited"
           end) == :ok
  end

  test "while the test lives, the connection's error is the fold's" do
    pid = test_process()

    assert_raise DBConnection.ConnectionError, fn ->
      SandboxCallers.run(metadata(pid), fn -> raise DBConnection.ConnectionError, "lost" end)
    end

    stop(pid)
  end

  @noproc {:noproc, {DBConnection.Holder, :checkout, [self(), [pool: DBConnection.Ownership]]}}

  for {name, reason} <- [
        noproc: Macro.escape(@noproc),
        owner_shutdown: {:shutdown, "owner #PID<0.1.0> exited"},
        wrapped: {:shutdown, {:noproc, :x}}
      ] do
    test "the pool's #{name} exit once the test has ended mid-fold is passed over (CI 49151245302)" do
      pid = test_process()

      assert SandboxCallers.run(metadata(pid), fn ->
               stop(pid)
               exit(unquote(reason))
             end) == :ok
    end

    test "while the test lives, the pool's #{name} exit is the fold's" do
      pid = test_process()

      assert catch_exit(SandboxCallers.run(metadata(pid), fn -> exit(unquote(reason)) end)) ==
               unquote(reason)

      stop(pid)
    end
  end
end

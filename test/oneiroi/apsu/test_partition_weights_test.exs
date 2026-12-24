defmodule Oneiroi.Apsu.TestPartitionWeightsTest do
  @moduledoc """
  apsu#88: the weights file is read off a CI job's `--slowest-modules` lines.
  """
  use ExUnit.Case, async: true

  alias Mix.Tasks.Oneiroi.Test, as: Partitions
  alias Mix.Tasks.Oneiroi.Test.Weights

  @log """
  2026-12-24T03:40:31.7774794Z Finished in 400.0 seconds (213.1s async, 175.3s sync)
  2026-12-24T03:40:31.7786646Z
  2026-12-24T03:40:31.7786646Z Top 2 slowest (30.0s), 7.5% of total time:
  2026-12-24T03:40:31.7787004Z
  2026-12-24T03:40:31.7787348Z Oneiroi.AThing.ATest (20000.0ms)
  2026-12-24T03:40:31.7787782Z  [test/a_test.exs]
  2026-12-24T03:40:31.7788244Z Oneiroi.BTest (10000.0ms)
  2026-12-24T03:40:31.7788659Z  [test/b_test.exs]
  """

  test "a job's log gives its wall time, its slowest total and each named file" do
    assert Weights.parse(@log) == %{
             wall: 400.0,
             top: 30.0,
             files: %{"test/a_test.exs" => 20.0, "test/b_test.exs" => 10.0}
           }

    assert Weights.parse("no tests ran") == nil
  end

  test "a file is the median of its runs; the others share what the wall time leaves" do
    job = fn a ->
      %{wall: 400.0, top: 30.0, files: %{"test/a_test.exs" => a, "test/b_test.exs" => 10.0}}
    end

    all = for l <- ~w(a b c d e), do: "test/#{l}_test.exs"

    {weights, default} = Weights.combine([[job.(10.0), nil], [job.(20.0)], [job.(60.0)]], all)
    assert weights == %{"test/a_test.exs" => 20.0, "test/b_test.exs" => 10.0}
    # 370 s over the 3 files no list names.
    assert default == 123.3
  end

  test "the rendered file reads back the same" do
    text =
      Weights.render(%{"test/a_test.exs" => 20.0, "test/b_test.exs" => 10.0}, 1.8, ["1", "2"])

    assert Partitions.weights(text) ==
             %{default: 1.8, files: %{"test/a_test.exs" => 20.0, "test/b_test.exs" => 10.0}}

    assert text =~ "mix oneiroi.test.weights"
  end
end

defmodule Oneiroi.Apsu.TestPartitionsTest do
  @moduledoc """
  apsu#58: CI's partitions take their heavy files from
  `test/partitions.txt`; every other file is dealt round-robin over the
  `rest` partitions, and `mix test` is unchanged when unsplit or given
  files of its own.
  """
  use ExUnit.Case, async: true

  alias Mix.Tasks.Oneiroi.Test, as: Partitions

  @all ~w(test/a_test.exs test/b_test.exs test/c_test.exs test/d_test.exs test/e_test.exs)

  test "pinned files go where the map says, the rest dealt round-robin over the rest partitions" do
    map = Partitions.map("rest 2 3\n1 test/c_test.exs # heavy\n3 test/e_test.exs\n", 3)
    assert map == %{pins: %{"test/c_test.exs" => 1, "test/e_test.exs" => 3}, rest: [2, 3]}

    assert Partitions.assign(@all, map, 1) == ["test/c_test.exs"]
    assert Partitions.assign(@all, map, 2) == ["test/a_test.exs", "test/d_test.exs"]
    assert Partitions.assign(@all, map, 3) == ["test/b_test.exs", "test/e_test.exs"]
  end

  test "with no rest line every partition is dealt to, as Mix deals" do
    map = Partitions.map("", 2)
    assert map.rest == [1, 2]
    assert Partitions.assign(@all, map, 1) == ~w(test/a_test.exs test/c_test.exs test/e_test.exs)
  end

  test "a malformed map stops the run, naming the line" do
    assert_raise Mix.Error, ~r/not a partition of 1..4/, fn ->
      Partitions.map("5 test/a_test.exs", 4)
    end

    assert_raise Mix.Error, ~r/is not `partition path`/, fn -> Partitions.map("1", 4) end
    assert_raise Mix.Error, ~r/one `rest` line/, fn -> Partitions.map("rest", 4) end
  end

  test "unsplit, or given files, mix test runs with its arguments unchanged" do
    assert Partitions.args(["--slowest-modules", "15"], nil) == ["--slowest-modules", "15"]

    assert Partitions.args(["--partitions", "1", "--slowest-modules", "15"], nil) ==
             ["--partitions", "1", "--slowest-modules", "15"]

    named = ["test/oneiroi/apsu/test_partitions_test.exs:12", "--partitions", "4"]
    assert Partitions.args(named, "2") == named
  end

  test "the checked-in map names only files of the suite and leaves no partition empty" do
    all = Path.wildcard("test/**/*_test.exs")
    map = Partitions.map(File.read!("test/partitions.txt"), 4)

    for {path, _p} <- map.pins, do: assert(path in all, "#{path} is pinned but not in the suite")

    split = for p <- 1..4, do: Partitions.assign(all, map, p)
    assert Enum.all?(split, &(&1 != []))
    assert split |> List.flatten() |> Enum.sort() == Enum.sort(all)

    # Split, the switch gives way to this partition's files by name.
    args = Partitions.args(["--partitions", "4", "--slowest-modules", "15"], "1")
    assert Enum.take(args, -2) == ["--slowest-modules", "15"]
    refute "--partitions" in args
    assert args -- ["--slowest-modules", "15"] == Enum.at(split, 0)
  end
end

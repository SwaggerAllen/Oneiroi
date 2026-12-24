defmodule Oneiroi.Apsu.TestPartitionsTest do
  @moduledoc """
  apsu#58: CI's partitions take their pins from
  `test/partitions.txt` and deal every other file over the `rest`
  partitions by `test/partition_weights.txt` (apsu#88), and `mix test` is unchanged when unsplit or given
  files of its own.
  """
  use ExUnit.Case, async: true

  alias Mix.Tasks.Oneiroi.Test, as: Partitions

  @all ~w(test/a_test.exs test/b_test.exs test/c_test.exs test/d_test.exs test/e_test.exs)
  @flat %{default: 1.0, files: %{}}

  test "pinned files go where the map says, the rest dealt over the rest partitions" do
    map = Partitions.map("rest 2 3\n1 test/c_test.exs # heavy\n3 test/e_test.exs\n", 3)
    assert map == %{pins: %{"test/c_test.exs" => 1, "test/e_test.exs" => 3}, rest: [2, 3]}

    # Equal weights: a pin's weight counts, so 3 (holding e) starts a file behind.
    assert Partitions.assign(@all, map, @flat, 1) == ["test/c_test.exs"]
    assert Partitions.assign(@all, map, @flat, 2) == ["test/a_test.exs", "test/b_test.exs"]
    assert Partitions.assign(@all, map, @flat, 3) == ["test/d_test.exs", "test/e_test.exs"]
  end

  test "with no rest line every partition is dealt to" do
    map = Partitions.map("", 2)
    assert map.rest == [1, 2]

    assert Partitions.assign(@all, map, @flat, 1) ==
             ~w(test/a_test.exs test/c_test.exs test/e_test.exs)
  end

  test "weights are read, a file unlisted taking the default" do
    w = Partitions.weights("# c\ndefault 2.5\n10.0 test/a_test.exs\n3 test/b_test.exs # x\n")
    assert w == %{default: 2.5, files: %{"test/a_test.exs" => 10.0, "test/b_test.exs" => 3.0}}
    assert Partitions.weights("").default == 1.0
    assert_raise Mix.Error, ~r/is not `seconds path`/, fn -> Partitions.weights("1 a b") end
    assert_raise Mix.Error, ~r/not a number of seconds/, fn -> Partitions.weights("x test/a") end
  end

  describe "the weighted deal" do
    # 60 files, weights 1..60 (a tail of heavy ones), over partitions 2..8.
    setup do
      all = for i <- 1..60, do: "test/f#{String.pad_leading("#{i}", 2, "0")}_test.exs"
      files = for {f, i} <- Enum.with_index(all, 1), into: %{}, do: {f, i * 1.0}
      map = Partitions.map("rest 2 3 4 5 6 7 8\n1 test/f60_test.exs\n2 test/f59_test.exs\n", 8)
      %{all: all, weights: %{default: 1.0, files: files}, map: map}
    end

    test "every file lands in exactly one partition, and the same tree deals the same", c do
      dealt = Partitions.deal(c.all, c.map, c.weights)
      assert dealt |> Map.values() |> List.flatten() |> Enum.sort() == c.all
      assert dealt == Partitions.deal(Enum.reverse(c.all), c.map, c.weights)
    end

    test "pins are kept, partition 1 takes only its pins, and a pin counts in its load", c do
      dealt = Partitions.deal(c.all, c.map, c.weights)
      assert dealt[1] == ["test/f60_test.exs"]
      assert "test/f59_test.exs" in dealt[2]

      load = fn p -> dealt[p] |> Enum.map(&c.weights.files[&1]) |> Enum.sum() end
      # Partition 2 holds f59 (59) and so gets little else.
      assert load.(2) < load.(3) + 59
    end

    test "loads of the rest partitions differ by no more than the heaviest file", c do
      dealt = Partitions.deal(c.all, c.map, c.weights)
      loads = for p <- 2..8, do: dealt[p] |> Enum.map(&c.weights.files[&1]) |> Enum.sum()
      assert Enum.max(loads) - Enum.min(loads) <= 59
    end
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
    map = Partitions.map(File.read!("test/partitions.txt"), 8)
    weights = Partitions.weights(File.read!("test/partition_weights.txt"))

    for {path, _p} <- map.pins, do: assert(path in all, "#{path} is pinned but not in the suite")

    split = for p <- 1..8, do: Partitions.assign(all, map, weights, p)
    assert Enum.all?(split, &(&1 != []))
    assert split |> List.flatten() |> Enum.sort() == Enum.sort(all)

    # Split, the switch gives way to this partition's files by name.
    args = Partitions.args(["--partitions", "8", "--slowest-modules", "15"], "1")
    assert Enum.take(args, -2) == ["--slowest-modules", "15"]
    refute "--partitions" in args
    assert args -- ["--slowest-modules", "15"] == Enum.at(split, 0)
  end
end

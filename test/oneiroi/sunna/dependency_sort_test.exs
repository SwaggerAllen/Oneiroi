defmodule Oneiroi.Sunna.DependencySortTest do
  @moduledoc """
  The preview's ordering, cycles and leftover waits (sunna#244 to #246).
  """
  use ExUnit.Case, async: true

  import Oneiroi.Sunna.Backlog.DependencySort, only: [preview: 3]

  test "2. Already sorted" do
    result = preview([1, 2, 3], [{3, 1}], %{})
    assert result.proposed == result.members
    assert result.reasons == []
    assert result.waits == [[3, 1]]
  end

  test "3. The rule, and a task passed" do
    [y, x, z] = [2, 1, 3]
    result = preview([y, x, z], [{y, z}], %{})
    assert result.proposed == [z, y, x]
    assert result.reasons == [[y, z]]
  end

  test "4. A task sinks" do
    result = preview([4, 3, 2, 1], [{4, 3}, {3, 2}, {2, 1}], %{})
    assert result.proposed == [1, 2, 3, 4]
    assert result.reasons == [[2, 1], [3, 2], [4, 3]]
  end

  test "5. Through an outside task" do
    result = preview([1, 2], [{1, 24}, {24, 2}], %{})
    assert result.proposed == [2, 1]
    assert result.reasons == [[1, 24, 2]]
    assert result.waits == [[1, 24], [24, 2]]
  end

  test "6. One cycle" do
    result = preview([160, 161, 162, 163], [{160, 161}, {161, 162}, {162, 160}], %{})
    assert result.proposed == nil
    assert result.cycles == [[160, 161, 162, 160]]
    assert result.waits == [[160, 161], [161, 162], [162, 160]]
  end

  test "7. Two cycles in one tangle" do
    result = preview([10, 11, 12, 13], [{11, 12}, {11, 10}, {12, 10}, {10, 11}], %{})
    assert result.proposed == nil
    assert result.cycles == [[10, 11, 10], [10, 11, 12, 10]]
  end

  test "8. Separate cycles" do
    result = preview([1, 2, 3, 4, 5], [{1, 2}, {2, 1}, {3, 4}, {4, 5}, {5, 3}], %{})
    assert result.proposed == nil
    assert result.cycles == [[1, 2, 1], [3, 4, 5, 3]]
  end

  test "12. A leftover wait" do
    result = preview([151, 150], [{151, 130}], %{130 => "complete"})
    assert result.proposed == [151, 150]
    assert result.waits == []
    assert result.leftovers == [%{task: 151, on: 130, reason: "complete"}]
  end

  test "13. At its release" do
    result = preview([151, 150], [{151, 150}], %{150 => "release"})
    assert result.proposed == [151, 150]
    assert result.waits == []
    assert result.leftovers == [%{task: 151, on: 150, reason: "release"}]
  end

  test "an outside cycle cannot hide a prerequisite or stop the walk" do
    edges = [{1, 20}, {20, 21}, {21, 20}, {21, 2}, {20, 17}, {18, 17}, {1, 40}]
    result = preview([1, 2], edges, %{17 => "dropped"})
    assert result.cycles == []
    assert result.proposed == [2, 1]
    assert result.reasons == [[1, 20, 21, 2]]
    assert result.leftovers == [%{task: 20, on: 17, reason: "dropped"}]
    refute [1, 40] in result.waits
  end

  test "member rank orders prerequisites across outside paths and every path matters to Apply" do
    edges = [{1, 2}, {1, 6}, {6, 3}, {1, 5}, {5, 3}, {3, 4}]
    result = preview([1, 3, 2, 4], edges, %{})
    assert result.proposed == [4, 3, 2, 1]
    assert result.waits == [[1, 2], [1, 5], [1, 6], [3, 4], [5, 3], [6, 3]]
    assert result == preview(result.members, Enum.reverse(edges), %{})
  end

  test "all cycles in rank order, members before outsiders, including more than ten" do
    outsiders = Enum.to_list(1..12)
    edges = Enum.flat_map([40, 30 | outsiders], &[{50, &1}, {&1, 50}])
    result = preview([50, 40, 30], Enum.reverse(edges), %{})
    assert result.cycles == Enum.map([40, 30 | outsiders], &[50, &1, 50])
    assert length(result.cycles) == 14
  end
end

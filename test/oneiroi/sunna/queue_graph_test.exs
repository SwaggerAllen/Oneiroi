defmodule Oneiroi.Sunna.QueueGraphTest do
  @moduledoc """
  The house queue's pure rules (lily:design/queue-ia rev 5 §1, §6.1),
  including Scarlett's fourth build guard: transitive cycles, missing
  targets, and repeated block and release.
  """
  use ExUnit.Case, async: true

  alias Oneiroi.Sunna.Queue.Household
  alias Oneiroi.Sunna.Rules.Graph, as: G

  defp act(id, task, status, extra \\ %{}),
    do: Map.merge(%{id: id, task: task, status: status, type: "work"}, extra)

  defp task(n, layers, status \\ "open"), do: %{number: n, status: status, layers: layers}

  describe "layers and completion" do
    test "the open layer is the first not all done or skipped; skipped counts" do
      acts = %{
        "a" => act("a", 1, "done"),
        "b" => act("b", 1, "skipped"),
        "c" => act("c", 1, "pending"),
        "d" => act("d", 1, "pending")
      }

      t = task(1, [["a", "b"], ["c"], ["d"]])
      assert G.open_layer(t, acts) == 1
      assert G.view(acts["c"], t, acts) == :ready
      assert G.view(acts["d"], t, acts) == :waiting
      refute G.complete?(t, acts)
    end

    test "every layer finished is complete; dropped is complete whatever its layers" do
      acts = %{"a" => act("a", 1, "done"), "b" => act("b", 1, "pending")}
      assert G.complete?(task(1, [["a"]]), acts)
      refute G.complete?(task(1, [["a"], ["b"]]), acts)
      assert G.complete?(task(1, [["a"], ["b"]], "dropped"), acts)
      assert G.open_layer(task(1, [["b"]], "dropped"), acts) == nil
    end

    test "blocked and failed are carried in place, never moved" do
      acts = %{"a" => act("a", 1, "blocked"), "b" => act("b", 1, "failed")}
      t = task(1, [["a", "b"]])
      assert G.view(acts["a"], t, acts) == :blocked
      assert G.view(acts["b"], t, acts) == :failed
      assert G.open_layer(t, acts) == 0
    end
  end

  describe "waits across tasks (sunna#144)" do
    setup do
      %{
        tasks: %{1 => task(1, [["a"]]), 2 => task(2, [["b"]]), 3 => task(3, [["c"]])},
        acts: %{
          "a" => act("a", 1, "pending"),
          "b" => act("b", 2, "pending"),
          "c" => act("c", 3, "pending")
        }
      }
    end

    defp waiting(tasks, n, on), do: Map.update!(tasks, n, &Map.put(&1, :waits_on, on))

    test "a wait may not name its own task or one that doesn't exist", ctx do
      assert G.block_ok?(ctx.tasks, ctx.acts, 1, 1) == :self
      assert G.block_ok?(ctx.tasks, ctx.acts, 1, 99) == :no_such_task
      assert G.block_ok?(ctx.tasks, ctx.acts, 1, 2) == :ok
    end

    test "a two-way loop is refused", ctx do
      assert G.block_ok?(waiting(ctx.tasks, 2, [1]), ctx.acts, 1, 2) == :cycle
    end

    test "a transitive loop a→b→c→a is refused, at any length", ctx do
      tasks = ctx.tasks |> waiting(2, [3]) |> waiting(3, [1])
      assert G.block_ok?(tasks, ctx.acts, 1, 2) == :cycle
      # The chain without its last link is fine.
      assert G.block_ok?(waiting(tasks, 3, []), ctx.acts, 1, 2) == :ok
    end

    test "a block recorded naming a task before sunna#145 is no edge", ctx do
      acts = Map.put(ctx.acts, "b", act("b", 2, "blocked", %{waits_on: 1}))
      assert G.block_ok?(ctx.tasks, acts, 1, 2) == :ok
    end

    test "a waiting task's view is still its layers': the wait governs no move", ctx do
      t = Map.put(task(2, [["b"]]), :waits_on, [1])
      assert G.task_waits?(t)
      refute G.task_waits?(task(2, [["b"]]))
      assert G.view(ctx.acts["b"], t, ctx.acts) == :ready
    end

    test "dropped counts as complete", ctx do
      assert G.complete?(task(1, [["a"]], "dropped"), ctx.acts)
    end

    test "a wait's clearing names task numbers alone, and says a drop as a drop" do
      assert G.wait_cleared_words(1, 2, "done") ==
               "Task #1 is complete (done), so task #2 no longer waits on it."

      assert G.wait_cleared_words(1, 2, "dropped") ==
               "Task #1 was dropped, so task #2 no longer waits on it."
    end
  end

  describe "the shape rule" do
    defp specs,
      do: %{
        "draft" => %{type: "draft", artifact: "design/x"},
        "review" => %{
          type: "review",
          artifact: "design/x",
          destination: "house",
          action: "merge"
        },
        "promote" => %{type: "merge", artifact: "design/x", destination: "house"},
        "share" => %{type: "promote-to-house", artifact: "design/x", destination: "house"},
        "other-review" => %{
          type: "review",
          artifact: "design/y",
          destination: "house",
          action: "merge"
        }
      }

    test "a gated activity right after a review of the same artifact, destination and action holds" do
      assert G.shape_errors([["draft"], ["review"], ["promote"]], specs()) == []
    end

    test "a promotion needs no review in front of it (sunna#105)" do
      assert G.shape_errors([["draft"], ["share"]], specs()) == []
      assert G.shape_errors([["share"]], specs()) == []
    end

    test "a gated activity without its review in the layer before is refused" do
      assert G.shape_errors([["draft"], ["promote"]], specs()) == ["promote"]
      assert G.shape_errors([["promote"]], specs()) == ["promote"]
      # A review two layers back is not in front of it.
      assert G.shape_errors([["review"], ["draft"], ["promote"]], specs()) == ["promote"]
      # A review of another artifact doesn't stand in.
      assert G.shape_errors([["other-review"], ["promote"]], specs()) == ["promote"]
    end
  end

  # sunna#108 (the witness, 2026-11-25: task 14 showed two design
  # documents, one cited with its `.md` and one without): a document's
  # key resolves as its citation does.
  test "a document's key is its citation resolved, pin and extension alike" do
    key = Household.doc_key("lily:design/succession-protocol-delta")
    assert key == "lily:design/succession-protocol-delta.md"
    assert Household.doc_key("lily:design/succession-protocol-delta.md@abc1234") == key
    assert Household.doc_key("house/strut:doc/design/x.md") == "house/strut:doc/design/x.md"
  end
end

defmodule Oneiroi.Sunna.PluginsRegistryTest do
  @moduledoc """
  Activity plugins' dispatch and parity, pure (sunna/queue#26, #27): an
  activity is dispatched by its plugin's key, an activity recorded before
  resolves through the table to the same answers, and every guard reads
  the manifest rather than the verb.
  """
  use ExUnit.Case, async: true

  alias Oneiroi.Sunna.Queue.Task.Guards
  alias Oneiroi.Sunna.Queue.Templates
  alias Oneiroi.Sunna.Rules.Plugins
  alias Oneiroi.Sunna.Rules.QueueRules
  alias Oneiroi.Sunna.Work.QueueGuidance

  @lily "resident:11111111-1111-1111-1111-111111111111"
  @scarlett "resident:22222222-2222-2222-2222-222222222222"
  @andrew "witness:33333333-3333-3333-3333-333333333333"
  @coder "coder:11111111-1111-1111-1111-111111111111"

  # The doc-to-pr starter, its roles made members, numbered for task 7 as
  # a task opening now numbers it.
  defp doc_to_pr do
    roles = %{
      "author" => @lily,
      "peer" => @scarlett,
      "witness" => @andrew,
      "builder" => @coder
    }

    layers =
      for layer <- Templates.starters()["doc-to-pr"].layers do
        for spec <- layer do
          role = spec[:role]

          spec
          |> Map.delete(:role)
          |> Map.put(:assignee, roles[role])
          |> Map.update(:artifact, nil, &"slot:#{&1}")
        end
      end

    {:ok, numbered} = QueueRules.task_layers(7, layers)
    numbered
  end

  # As the page reads it: `act_id` and `layer`.
  defp page(layers, extra \\ %{}) do
    paged =
      for {layer, i} <- Enum.with_index(layers) do
        for a <- layer, do: a |> Map.put(:act_id, a.id) |> Map.put(:layer, i)
      end

    Map.merge(%{layers: paged, frozen: nil}, extra)
  end

  defp unplugged(layers), do: Enum.map(layers, fn l -> Enum.map(l, &Map.delete(&1, :plugin)) end)

  test "A1: a doc-to-pr task opened before the change and one opened after it have identical layers, prompts, refusals and throwbacks" do
    new = doc_to_pr()
    old = unplugged(new)

    # Each activity opened now names its plugin; nothing else differs.
    assert Enum.all?(List.flatten(new), &(&1.plugin == "queue.#{&1.type}@1"))
    assert unplugged(new) == old

    for {a_new, a_old} <- Enum.zip(List.flatten(new), List.flatten(old)) do
      assert Plugins.resolve(a_new) == Plugins.resolve(a_old)
      assert Plugins.close(a_new) == Plugins.close(a_old)
      assert Plugins.gated?(a_new) == Plugins.gated?(a_old)
      assert Plugins.guarded?(a_new) == Plugins.guarded?(a_old)
      assert Plugins.slot_class(a_new) == Plugins.slot_class(a_old)

      for who <- [@lily, @andrew, @coder, "unknown"] do
        assert QueueRules.builder_ok?(a_new, who, ["11111111-1111-1111-1111-111111111111"]) ==
                 QueueRules.builder_ok?(a_old.type, who, ["11111111-1111-1111-1111-111111111111"])
      end
    end

    # The prompts each step's run gets are the same, word for word.
    [pn, po] = [page(new), page(old)]

    for {a_new, a_old} <- Enum.zip(List.flatten(pn.layers), List.flatten(po.layers)) do
      assert QueueGuidance.guidance(pn, a_new) == QueueGuidance.guidance(po, a_old)
    end

    # The throwbacks are where they were: the reviews after resolve-conflicts
    # still throw back to the implement.
    assert Enum.map(List.flatten(new), & &1.throwback) ==
             Enum.map(List.flatten(old), & &1.throwback)

    back = Enum.find(List.flatten(new), &(&1.name == "PR review")).throwback
    assert Enum.find(List.flatten(new), &(&1.id == back)).type == "implement"
  end

  test "A2: a review's changes on a PR after resolve-conflicts still reads the range-diff and throws back to the implement" do
    rd = %{
      command: "git range-diff a...b c...d",
      old_base: "a",
      old_head: "b",
      new_base: "c",
      new_head: "d"
    }

    for layers <- [doc_to_pr(), unplugged(doc_to_pr())] do
      p = page(layers, %{merge: %{range_diff: rd}})
      review = Enum.find(List.flatten(p.layers), &(&1.name == "As-built review"))
      back = Enum.find(List.flatten(p.layers), &(&1.act_id == review.throwback))

      assert back.type == "implement"
      words = QueueGuidance.guidance(p, %{review | artifact: "github:pr/9"})
      assert words =~ "git range-diff a...b c...d"

      assert words =~
               Oneiroi.Nisaba.render_prompt!("queue_as_built", %{
                 frozen: "its final behavior review's approved pin"
               })
    end
  end

  test "A3: a send with no review in front of it and no recorded drop is refused by the shape rule, as today" do
    {:ok, layers} =
      QueueRules.task_layers(3, [
        [%{type: "draft", name: "Draft", assignee: @lily, artifact: "lily:design/x"}],
        [
          %{
            type: "send",
            name: "Send",
            assignee: @lily,
            artifact: "lily:design/x",
            destination: "a@b"
          }
        ]
      ])

    assert {:error, %{kind: :sunna_queue_shape}} = QueueRules.task_shape_ok(layers, 0)
    assert hd(List.last(layers)).plugin == "queue.send@1"
  end

  # A task's state as the guards read it: a review in front of a gated
  # step, each naming its plugin or not.
  defp guarded(type, plugin?, approved \\ "aaa1111", action \\ nil) do
    action = action || type

    review = %{
      id: "1.1",
      type: "review",
      plugin: plugin? && "queue.review@1",
      artifact: "lily:design/x",
      destination: "house",
      action: action,
      approved_pin: approved,
      status: "done",
      assignee: @andrew
    }

    gated = %{
      id: "1.2",
      type: type,
      plugin: plugin? && "queue.#{type}@1",
      artifact: "lily:design/x",
      destination: "house",
      action: nil,
      status: "pending"
    }

    s = %{acts: %{"1.1" => review, "1.2" => gated}, questions: %{}}
    task = %{number: 1, layers: [["1.1"], ["1.2"]]}
    {s, task, review, gated}
  end

  test "A15: with plugin dispatch in place, today's guard cases hold for every built-in" do
    for plugin? <- [true, false], type <- ~w(send publish spend merge) do
      {s, task, review, gated} = guarded(type, plugin?)

      # A finish only on the approved pin.
      assert Guards.pin_ok(s, task, gated, "aaa1111") == :ok

      assert {:error, %{kind: :sunna_queue_pin_mismatch}} =
               Guards.pin_ok(s, task, gated, "ccc3333")

      # A lapse when the head moves.
      c = %{actor: %{kind: :witness, id: "x"}, at: nil, id: "h"}
      assert %{gated: "1.2"} = Guards.lapsed(s, task, gated, "ddd4444", c)
      assert Guards.lapsed(s, task, gated, "aaa1111", c) == nil

      # A guarding review that can't be skipped or waived.
      assert {:error, %{kind: :sunna_queue_review_required}} =
               Guards.not_guarding(s, task, %{review | status: "active"})

      assert {:error, %{kind: :sunna_queue_review_required}} =
               Guards.waivable(s, task, %{review | status: "active"})

      # Unapproved, it is not run at all.
      {s, task, _review, gated} = guarded(type, plugin?, nil)
      assert {:error, %{kind: :sunna_queue_review_required}} = Guards.pin_ok(s, task, gated, "a")
    end

    # A merge waiting for its merge: a merge review with no merge after it.
    for plugin? <- [true, false] do
      {s, task, review, _gated} = guarded("merge", plugin?)
      assert Guards.merge_awaited?(s, task, review) == false
      s = %{s | acts: Map.delete(s.acts, "1.2")}
      assert Guards.merge_awaited?(s, %{task | layers: [["1.1"]]}, review)
    end

    # Promote-to-house on any pin when no review is in front of it, on the
    # approved one when one approves.
    for plugin? <- [true, false] do
      {s, task, _review, promote} = guarded("promote-to-house", plugin?)
      assert {:error, %{kind: :sunna_queue_pin_mismatch}} = Guards.pin_ok(s, task, promote, "c")
      alone = %{s | acts: Map.delete(s.acts, "1.1")}
      assert Guards.pin_ok(alone, %{task | layers: [[], ["1.2"]]}, promote, "anything") == :ok
    end

    # A release refused by hand: its close rule is the platform's.
    assert Plugins.close(%{type: "release"}) == :platform
    assert Plugins.close(%{type: "release", plugin: "queue.release@1"}) == :platform
    assert Plugins.close(%{type: "review"}) == :decision
  end

  test "A16: a deliver plugin on a send never takes queue.send's rules, and a send with no plugin resolves to queue.send" do
    deliver = %{id: "1.2", type: "send", plugin: "testkit.deliver@1", layer: 1, act_id: "1.2"}
    send = %{id: "1.2", type: "send", plugin: nil}

    assert Plugins.key(deliver) == "testkit.deliver"
    assert Plugins.key(send) == "queue.send"
    assert Plugins.key(%{"type" => "send"}) == "queue.send"

    # Its guidance and close rule are its own manifest's, not send's.
    refute Plugins.resolve(deliver).close == Plugins.resolve(send).close
    assert Plugins.action(deliver) == "send"
    assert Plugins.external_action(deliver).destination == "substack"

    # Nor is queue.send ever handed to the reader: its holders are members.
    refute :reader in Plugins.holders(send)
    refute :reader in Plugins.holders(%{type: "send", plugin: "queue.send@1"})
  end

  test "A21: a step held by someone its plugin does not name is refused, naming who may hold it" do
    pass = %{id: "4.1", type: "pass", plugin: "testkit.pass@1", name: "Pass", assignee: @coder}

    assert QueueRules.holder_fault([pass]) =~ "testkit.pass is held by a resident"

    deliver = %{
      id: "4.2",
      type: "send",
      plugin: "testkit.deliver@1",
      name: "Deliver",
      assignee: @lily
    }

    assert QueueRules.holder_fault([deliver]) =~ "testkit.deliver is held by the platform"

    assert {:error, %{kind: :sunna_queue_holder_refused}} =
             QueueRules.holders_ok([deliver], :sunna_queue_assign_holder)

    # A built-in keeps what its type allowed: any member on a review,
    # nobody yet on anything.
    assert QueueRules.holder_fault([%{type: "review", assignee: @lily}]) == nil
    assert QueueRules.holder_fault([%{pass | assignee: "unknown"}]) == nil
    assert QueueRules.holder_fault([%{pass | assignee: @lily}]) == nil
  end
end

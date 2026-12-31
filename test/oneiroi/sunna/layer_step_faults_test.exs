defmodule Oneiroi.Sunna.LayerStepFaultsTest do
  @moduledoc """
  A malformed step inside a task's or a template's layers is refused
  naming its position (layer.index), the field at fault and what it
  takes (sunna#130), where it was the catch-all "a queue entry is well
  formed…" for the whole layer list.
  """
  use Oneiroi.DataCase, async: true
  use ExUnitProperties

  alias Oneiroi.Actor
  alias Oneiroi.Fixtures
  alias Oneiroi.Sunna.Queue.Service
  alias Oneiroi.Sunna.Rules.QueueRules

  @ok %{"name" => "Draft", "type" => "draft", "assignee" => "unknown"}

  # Each fault kind of a task's step: the step, and the words naming it.
  @task_faults [
    {%{"type" => " "}, "step 2.1: type is required: the step's verb"},
    {%{"type" => String.duplicate("t", 41)},
     "step 2.1: type is 41 characters; at most 40: shorten it"},
    {%{"assignee" => "nobody"}, "step 2.1: assignee is a member (resident:<id>, witness:<id>)"},
    {%{"name" => String.duplicate("n", 81)}, "step 2.1: name is 81 characters; at most 80"},
    {%{"artifact" => String.duplicate("a", 301)},
     "step 2.1: artifact is 301 characters; at most 300"},
    {%{"destination" => String.duplicate("d", 121)},
     "step 2.1: destination is 121 characters; at most 120"},
    {%{"action" => String.duplicate("c", 41)}, "step 2.1: action is 41 characters; at most 40"},
    {%{"slot" => String.duplicate("s", 65)}, "step 2.1: slot is 65 characters; at most 64"},
    {%{"artifact" => 12}, "step 2.1: artifact is text, at most 300 characters"},
    {%{"surface_additions" => ["ok", " "]},
     "step 2.1: surface_additions is a list of labels, none blank"}
  ]

  @template_faults [
    {%{"name" => " "}, "step 2.1: name is required: every template step names itself"},
    {%{"name" => String.duplicate("n", 81)}, "step 2.1: name is 81 characters; at most 80"},
    {%{"type" => nil}, "step 2.1: type is required"},
    {%{"assignee" => "nobody"}, "step 2.1: assignee is a member"},
    {%{"assignee" => nil, "role" => "boss"}, "step 2.1: role is one of author, witness, peer"},
    {%{"artifact" => String.duplicate("a", 65)},
     "step 2.1: artifact is 65 characters; at most 64"},
    {%{"destination" => String.duplicate("d", 121)},
     "step 2.1: destination is 121 characters; at most 120"},
    {%{"action" => String.duplicate("c", 41)}, "step 2.1: action is 41 characters; at most 40"},
    {%{"throwback" => String.duplicate("1", 17)},
     "step 2.1: throwback is 17 characters; at most 16"}
  ]

  defp named({:error, %{details: details}}), do: Keyword.get(details, :named)

  describe "a task's layers" do
    test "each fault kind of a step names its position, its field and what it takes" do
      for {change, words} <- @task_faults do
        refused = QueueRules.task_layers(7, [[@ok], [Map.merge(@ok, change)]])
        assert {:error, %{site: :sunna_queue_task_layers}} = refused
        assert named(refused) =~ words, inspect(change)
      end
    end

    test "a layer that is no list of steps, a step that is no object, and a throwback that names nothing" do
      assert named(QueueRules.task_layers(7, [[@ok], []])) ==
               "layer 2 is a non-empty list of steps"

      assert named(QueueRules.task_layers(7, [[@ok], ["draft"]])) =~
               "step 2.1: a step is an object"

      assert named(QueueRules.task_layers(7, [])) =~ "layers is a list of layers"

      back = QueueRules.task_layers(7, [[@ok], [@ok, Map.put(@ok, "throwback", "9.9")]])
      assert named(back) =~ ~s{step 2.2: throwback "9.9" names no step}
      assert {:ok, _} = QueueRules.task_layers(7, [[@ok], [Map.put(@ok, "throwback", "1.1")]])
    end

    property "a step is refused exactly when it is malformed, and the refusal names it" do
      check all(
              {change, _words} <- member_of([{%{}, nil} | @task_faults]),
              at <- integer(1..3),
              max_runs: 100
            ) do
        bad = Map.merge(@ok, change)
        layers = List.duplicate([@ok], at - 1) ++ [[@ok, bad]]
        result = QueueRules.task_layers(7, layers)

        if QueueRules.spec_of(bad, "7.1") do
          assert {:ok, _} = result
        else
          assert named(result) =~ "step #{at}.2: "
        end
      end
    end
  end

  describe "a template's layers" do
    test "each fault kind of a step names its position, its field and what it takes" do
      for {change, words} <- @template_faults do
        assert {:malformed, named} = QueueRules.template_layers([[@ok], [Map.merge(@ok, change)]])
        assert named =~ words, inspect(change)
      end

      assert {:ok, _} = QueueRules.template_layers([[@ok], [@ok]])

      assert {:malformed, "layer 1 is a non-empty list of steps"} =
               QueueRules.template_layers([[], [@ok]])
    end
  end

  describe "through the queue" do
    setup do
      witness = Fixtures.account!()
      andrew = Actor.new(:witness, witness.id)
      :ok = Service.open_project(witness.id, %{slug: "q", name: "Q"}, andrew)
      %{h: witness.id, andrew: andrew}
    end

    test "opening a task with a malformed step names the step", ctx do
      refused =
        Fixtures.queue_open_task(
          ctx.h,
          %{
            project: "q",
            slug: "steps",
            title: "Steps",
            outcome: "named",
            layers: [[%{name: "Draft", type: "draft"}], [%{name: "Review", type: " "}]]
          },
          ctx.andrew
        )

      assert {:error, %{site: :sunna_queue_task_layers}} = refused
      assert named(refused) =~ "step 2.1: type is required"
    end

    test "defining a template with a malformed step names the step", ctx do
      refused =
        Service.define_template(
          ctx.h,
          "steps",
          %{
            title: "Steps",
            layers: [[%{name: "Draft", type: "draft"}], [%{type: "review", role: "boss"}]]
          },
          ctx.andrew
        )

      assert {:error, %{site: :sunna_queue_template_layers}} = refused
      assert named(refused) =~ "step 2.1: name is required"
    end
  end
end

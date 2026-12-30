defmodule Oneiroi.Sunna.PluginsGatesTest do
  @moduledoc """
  The gate act and its drops on the task's and the household's
  aggregates alone (sunna/queue#28 to #33, brain/queue#3): a gate added or
  dropped only by its own act, the drop's record read by the guards in
  the missing review's place, the edit and template paths refused, the
  gate sheet decided by the act's own checks, and returns and reopens
  refused by a plugin's return rule. The examples are sunna/queue#41's.
  """
  use ExUnit.Case, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Queue.Household
  alias Oneiroi.Sunna.Queue.Task, as: QueueTask
  alias Oneiroi.Sunna.Queue.Task.Gates
  alias Oneiroi.Sunna.Rules
  alias Oneiroi.Sunna.Rules.Graph, as: G

  @h "00000000-0000-4000-8000-0000000000a1"
  @a "00000000-0000-4000-8000-0000000000b1"
  @b "00000000-0000-4000-8000-0000000000c1"
  @at ~U[2026-12-27 12:00:00.000000Z]
  @pr "github:pr/151"

  defp witness, do: Actor.new(:witness, @h)
  defp a, do: Actor.new(:resident, @a)
  defp b, do: Actor.new(:resident, @b)
  defp ra, do: "resident:#{@a}"
  defp rb, do: "resident:#{@b}"

  defp opened(n, layers, owner \\ nil) do
    %E.TaskOpened{
      actor: witness(),
      at: @at,
      id: @h,
      number: n,
      project: "p",
      slug: "gates-#{n}",
      title: "Gates",
      outcome: "built",
      owner: owner || ra(),
      index: "tasks/p/gates.md",
      template: nil,
      layers: layers,
      start_layer: 0,
      links: []
    }
  end

  defp fold(s, events), do: Enum.reduce(List.wrap(events), s, &QueueTask.apply(&2, &1))

  defp run(s, command) do
    case QueueTask.execute(s, command) do
      {:error, _} = refused -> {refused, s}
      events -> {List.wrap(events), fold(s, events)}
    end
  end

  defp ok(s, command) do
    {events, s} = run(s, command)
    assert is_list(events), "refused: #{inspect(events)}"
    {events, s}
  end

  defp c(mod, n, fields), do: struct(mod, [actor: witness(), at: @at, id: @h, task: n] ++ fields)

  defp gate(n, by, fields), do: c(C.ChangeGate, n, [actor: by] ++ fields)
  defp take(n, act, by \\ nil), do: c(C.TakeActivity, n, act: act, actor: by || witness())

  defp finish(n, act, pin, by \\ nil),
    do: c(C.FinishActivity, n, act: act, pin: pin, head: pin, actor: by || witness())

  defp decide(n, act, by, outcome, extra \\ []),
    do:
      c(
        C.DecideReview,
        n,
        [act: act, actor: by, outcome: outcome, pin: "feed151", note: outcome] ++ extra
      )

  defp view(s, n, id), do: G.view(s.acts[id], s.tasks[n], s.acts)

  defp draft(id), do: %{id: id, name: "Draft", type: "draft", assignee: ra(), artifact: "design"}

  defp review(id, assignee, extra \\ %{}),
    do:
      Map.merge(
        %{id: id, name: "Review #{id}", type: "review", assignee: assignee, artifact: "design"},
        extra
      )

  defp pr_review(id, assignee),
    do: review(id, assignee, %{artifact: @pr, destination: "staging", action: "merge"})

  defp merge(id),
    do: %{
      id: id,
      name: "Merge",
      type: "merge",
      assignee: ra(),
      artifact: @pr,
      destination: "staging"
    }

  # 151: a draft, B's review, the PR review, then the merge.
  defp task151 do
    fold(
      %QueueTask{},
      opened(151, [
        [draft("151.1")],
        [review("151.2", rb())],
        [pr_review("151.3", rb())],
        [merge("151.4")]
      ])
    )
  end

  defp to_review(s) do
    {_, s} = ok(s, finish(151, "151.1", "d1"))
    {_, s} = ok(s, decide(151, "151.2", b(), "approved"))
    s
  end

  defp drop(s, review, note \\ "trivial"),
    do: run(s, gate(151, witness(), change: "drop", review: review, note: note))

  # ---- the shape rule with a drop (A3) ----

  test "A3: a send with no review in front of it and no recorded drop is refused by the shape rule" do
    send = %{name: "Send", type: "send", artifact: "letter", assignee: ra()}

    open = %{
      layers: [[%{name: "Draft", type: "draft", artifact: "letter"}], [send]],
      start_layer: 0,
      builders: [],
      template: nil
    }

    assert {:error, %{site: :sunna_queue_task_shape}} = Rules.opening(open, 9)

    carried = [
      %{
        id: "drop1",
        gated_signature: %{"type" => "send", "slot" => "letter", "destination" => nil},
        note: "n"
      }
    ]

    assert {:ok, _layers} = Rules.opening(Map.put(open, :drops, carried), 9)
  end

  # ---- dropping (A4, A5, A6, A13) ----

  test "A4: the witness drops a review: one act, its words, the review gone from the layers" do
    s =
      fold(
        %QueueTask{},
        opened(151, [[draft("151.1")], [review("151.3", rb())], [draft("151.5")]])
      )

    assert {[%E.GateDropped{} = e], s} = drop(s, "151.3", "peer review waived for this one")
    assert e.review.assignee == rb()
    assert e.drop == "151/drop1"

    assert Rules.gates_act_words(e.actor, "drop", "151.3", e.note) ==
             "the witness dropped gate 151.3: peer review waived for this one"

    assert s.tasks[151].layers == [["151.1"], ["151.5"]]
    refute Map.has_key?(s.acts, "151.3")

    assert %{id: "151/drop1", note: "peer review waived for this one"} =
             s.tasks[151].drops["151/drop1"]
  end

  test "A5: under a drop a merge finishes on the pin it names, recorded with the drop's id; without one it is refused" do
    s = to_review(task151())
    {refused, _} = run(s, finish(151, "151.4", "abc123"))
    assert {{:error, %{site: :sunna_queue_activity_not_live}}, _} = {refused, nil}

    {_, s} = drop(s, "151.3")
    {_, s} = ok(s, take(151, "151.4"))
    {events, s} = ok(s, finish(151, "151.4", "abc123"))

    assert %E.DropFinishRecorded{pin: "abc123", drop: "151/drop1", act: "151.4"} =
             Enum.find(events, &match?(%E.DropFinishRecorded{}, &1))

    assert [%{pin: "abc123"}] = s.tasks[151].drops["151/drop1"].finishes

    # The same finish with the review dropped but no drop recorded: refused.
    bare = fold(%QueueTask{}, opened(152, [[draft("152.1")], [merge("152.4")]]))
    {_, bare} = ok(bare, finish(152, "152.1", "d1"))

    assert {{:error, %{site: :sunna_queue_finish_unreviewed}}, _} =
             run(bare, finish(152, "152.4", "abc123"))
  end

  test "A6: a decided review is not dropped" do
    s =
      fold(
        %QueueTask{},
        opened(150, [[draft("150.1")], [review("150.3", rb())], [draft("150.5")]])
      )

    {_, s} = ok(s, finish(150, "150.1", "d1"))
    {_, s} = ok(s, decide(150, "150.3", b(), "approved"))

    assert {{:error, %{kind: :sunna_queue_gate_drop_decided, details: [named: named]}}, _} =
             run(s, gate(150, witness(), change: "drop", review: "150.3", note: "n"))

    assert named == "150.3 already approved; reopen it to change it"
  end

  test "A13: a resident's drop is refused, saying it is the witness's and how to ask him" do
    assert {{:error, %{site: :sunna_queue_gate_drop_witness_only, details: [named: named]}}, _} =
             run(task151(), gate(151, b(), change: "drop", review: "151.2", note: "please"))

    assert named =~ "witness's alone"
    assert named =~ ~s|queue (action: "question")|
  end

  test "a review being reviewed may be dropped; a decision on it after is refused, naming the drop" do
    s = task151()
    {_, s} = ok(s, finish(151, "151.1", "d1"))
    {_, s} = ok(s, take(151, "151.2", b()))
    {_, s} = drop(s, "151.2", "not needed")

    assert {{:error, %{kind: :sunna_queue_step_cancelled, details: [named: named]}}, _} =
             run(s, decide(151, "151.2", b(), "approved"))

    assert named =~ "dropped by the gate act"
  end

  test "a waived or skipped review is out of force: no drop" do
    s =
      fold(
        %QueueTask{},
        opened(153, [[review("153.1", rb())], [review("153.2", rb(), %{optional: true})]])
      )

    {_, s} = ok(s, decide(153, "153.1", b(), "waived"))

    assert {{:error, %{kind: :sunna_queue_gate_drop_out_of_force}}, _} =
             run(s, gate(153, witness(), change: "drop", review: "153.1", note: "n"))
  end

  # ---- every other path refused (A7) ----

  test "A7: a layer edit leaving out a review is refused naming the gate act; kept, it succeeds" do
    s = task151()
    edit = fn layers -> c(C.EditLayers, 151, layers: layers, note: "tidy", builders: []) end

    assert {{:error, %{kind: :sunna_queue_gate_act_required, details: [named: named]}}, _} =
             run(s, edit.([[%{id: "151.1"}], [%{id: "151.3"}], [%{id: "151.4"}]]))

    assert named =~ ~s|queue (action: "gate")|

    assert {{:error, %{kind: :sunna_queue_gate_act_required}}, _} =
             run(
               s,
               edit.([
                 [%{id: "151.1"}],
                 [%{id: "151.2", artifact: "other"}],
                 [%{id: "151.3"}],
                 [%{id: "151.4"}]
               ])
             )

    # A review's holder still changes by an edit.
    assert {[%E.LayersEdited{}], _} =
             ok(
               s,
               edit.([
                 [%{id: "151.1"}],
                 [%{id: "151.2", assignee: ra()}],
                 [%{id: "151.3"}],
                 [%{id: "151.4"}]
               ])
             )
  end

  test "a template reset whose result would change the task's reviews is refused, naming the gate act" do
    s = %{
      task151()
      | tasks: Map.update!(task151().tasks, 151, &Map.put(&1, :template, "doc-to-pr"))
    }

    reset = fn layers ->
      c(C.ResetTask, 151,
        kind: "template",
        template: nil,
        layers: layers,
        version: 2,
        builders: []
      )
    end

    without = [
      [%{name: "Draft", type: "draft", artifact: "design"}],
      [%{name: "Merge", type: "merge", artifact: @pr, destination: "staging"}]
    ]

    assert {{:error, %{site: :sunna_queue_reset_gates}}, _} = run(s, reset.(without))
  end

  # ---- adding, ending a drop (A17, A18, A19, A31) ----

  test "A17: a gate added in front of an active merge under a drop ends the drop; the merge waits for its approved pin" do
    s = to_review(task151())
    {_, s} = drop(s, "151.3")
    {_, s} = ok(s, take(151, "151.4"))
    assert view(s, 151, "151.4") == :active

    {events, s} =
      ok(
        s,
        gate(151, witness(),
          change: "add",
          guards: "151.4",
          spec: %{assignee: rb()},
          note: "after all"
        )
      )

    assert [%E.GateAdded{act: new, ends: "151/drop1"}, %E.ActivitiesReturned{acts: ["151.4"]}] =
             events

    assert view(s, 151, "151.4") == :waiting
    assert %{by: ^new} = s.tasks[151].drops["151/drop1"].ended

    {_, s} = ok(s, decide(151, new, b(), "approved", pin: "feed151"))
    {_, s} = ok(s, take(151, "151.4"))
    # A head moved past the approved pin lapses it; a finish naming another pin is refused.
    assert {[%E.ApprovalLapsed{}], _} = run(s, finish(151, "151.4", "abc123"))

    assert {{:error, %{site: :sunna_queue_finish_pin}}, _} =
             run(s, %{finish(151, "151.4", "abc123") | head: nil})

    assert {_, _} = ok(s, finish(151, "151.4", "feed151"))
  end

  test "A18: a gate in front of a merge that finished under a drop is refused: it already ran" do
    s = to_review(task151())
    {_, s} = drop(s, "151.3")
    {_, s} = ok(s, finish(151, "151.4", "abc123"))

    assert {{:error, %{kind: :sunna_queue_gate_add_ran, details: [named: named]}}, _} =
             run(s, gate(151, witness(), change: "add", guards: "151.4", note: "late"))

    assert named == "151.4 already ran; there is nothing in front of it to guard"
  end

  test "A19: reopened, a merge finished under a drop finishes again under the same drop, both finishes listed" do
    s = to_review(task151())
    {_, s} = drop(s, "151.3")
    {_, s} = ok(s, finish(151, "151.4", "abc123"))
    {_, s} = ok(s, c(C.ReopenActivity, 151, act: "151.4", note: "again"))
    assert s.tasks[151].drops["151/drop1"].ended == nil
    {_, s} = ok(s, finish(151, "151.4", "def456"))

    assert [%{pin: "abc123"}, %{pin: "def456"}] = s.tasks[151].drops["151/drop1"].finishes
  end

  test "A31: a dropped review is in the sheet's Dropped list offering an add; using it ends the drop, two acts" do
    s = to_review(task151())
    {[dropped], s} = drop(s, "151.3", "trivial")
    sheet = Gates.sheet(s, 151, witness())

    assert [%{id: "151/drop1", note: "trivial", gated: ["151.4"], add: :offered}] = sheet.dropped

    {[added | _], s} =
      ok(s, gate(151, witness(), change: "add", guards: "151.4", note: "back"))

    assert %E.GateDropped{} = dropped
    assert %E.GateAdded{ends: "151/drop1"} = added
    assert [%{add: {:refused, _}, ended: %{}}] = Gates.sheet(s, 151, witness()).dropped
  end

  # ---- the sheet (A30, A32) ----

  test "A30: a review waived by waive_rest shows waived, offers no drop, and offers add" do
    s =
      fold(
        %QueueTask{},
        opened(30, [[review("30.1", rb())], [review("30.2", rb())], [draft("30.3")]])
      )

    {_, s} = ok(s, decide(30, "30.1", b(), "approved", waive_rest: true))

    entries = Gates.sheet(s, 30, witness()).reviews

    assert %{state: "waived", drop: {:refused, _}, add: :offered} =
             Enum.find(entries, &(&1.id == "30.2"))
  end

  test "A32: the sheet carries the plugin's words for a drop; the drop itself is not refused without them" do
    deliver = %{
      id: "32.3",
      name: "Deliver",
      type: "test-deliver",
      plugin: "test.deliver@1",
      assignee: ra(),
      artifact: "day"
    }

    rv = review("32.2", ra(), %{artifact: "day", destination: "outside", action: "send"})
    s = fold(%QueueTask{}, opened(32, [[draft("32.1")], [rv], [deliver]]))

    assert %{drop_words: words, guards: ["32.3"]} =
             Enum.find(Gates.sheet(s, 32, witness()).reviews, &(&1.id == "32.2"))

    assert words =~ "each one still needs your own approval"

    assert {[%E.GateDropped{gated: ["32.3"]}], _} =
             run(s, gate(32, witness(), change: "drop", review: "32.2", note: "n"))
  end

  test "a review that is the merge carries the words for dropping the merge; one guarding a merge step or naming another action does not" do
    merge = %{type: "review", artifact: @pr, destination: "staging", action: "merge"}
    assert Rules.gates_review_drop_words(merge, []) =~ "will not merge this pull request"

    # On an older task the merge step after it is the merge, not the review.
    step = %{type: "merge", artifact: @pr, destination: "staging"}
    assert Rules.gates_review_drop_words(merge, [step]) == nil

    send = %{merge | action: "send", destination: "outside"}
    assert Rules.gates_review_drop_words(send, []) == nil
    assert Rules.gates_review_drop_words(%{type: "review", artifact: @pr}, []) == nil
  end

  test "A9: a plugin's suggested review is advice: no layer appears until the gate act applies it" do
    act = %{
      id: "9.1",
      name: "Write",
      type: "test-suggest",
      plugin: "test.suggest@1",
      assignee: ra(),
      artifact: "x"
    }

    s = fold(%QueueTask{}, opened(9, [[act]]))

    assert [%{name: "a review of what it wrote"}] = Rules.gates_suggested(s.acts["9.1"])
    assert s.tasks[9].layers == [["9.1"]]

    {_, s} =
      ok(
        s,
        gate(9, a(),
          change: "add",
          position: 2,
          spec: %{name: "Look", assignee: rb(), artifact: "x"},
          note: "as suggested"
        )
      )

    assert [["9.1"], [_review]] = s.tasks[9].layers
  end

  # ---- templates (A14, A47) ----

  defp define(s, name, layers, extra \\ []) do
    Household.execute(
      s,
      struct(
        C.DefineTemplate,
        [actor: witness(), at: @at, id: @h, name: name, title: "T", layers: layers, builders: []] ++
          extra
      )
    )
  end

  defp tfold(s, events), do: Enum.reduce(List.wrap(events), s, &Household.apply(&2, &1))

  defp day_layers,
    do: [
      [%{name: "Pass", type: "draft", role: "author", artifact: "day"}],
      [
        %{
          name: "Review",
          type: "review",
          role: "witness",
          artifact: "day",
          destination: "outside",
          action: "send"
        }
      ],
      [%{name: "Deliver", type: "send", role: "author", artifact: "day", destination: "outside"}]
    ]

  defp open_from(layers, drops) do
    resolved =
      for layer <- layers do
        for spec <- layer do
          slot = Rules.get(spec, :artifact)

          %{
            name: Rules.get(spec, :name),
            type: Rules.get(spec, :type),
            slot: slot,
            artifact: "slot:#{slot}",
            destination: Rules.get(spec, :destination),
            action: Rules.get(spec, :action),
            assignee: ra()
          }
        end
      end

    %C.OpenTask{
      actor: witness(),
      at: @at,
      id: @h,
      task: 70,
      project: "p",
      slug: "day",
      title: "Day",
      outcome: "sent",
      owner: ra(),
      layers: resolved,
      start_layer: 0,
      links: [],
      builders: [],
      template: "day",
      drops: drops
    }
  end

  test "A14 and A47: a template's gate dropped by the gate act: tasks opened after carry the drop; before keep the review" do
    e1 = define(%Household{}, "day", day_layers())
    s = tfold(%Household{}, e1)
    before = open_from(Rules.get(e1, :layers), [])

    {:ok, layers, drops, gate} =
      Rules.gates_template_change(
        e1.layers,
        [],
        %{change: "drop", review: "2.1", note: "trusted"},
        "witness:#{@h}",
        "2026-12-27T12:00:00Z"
      )

    assert length(layers) == 2

    %E.TemplateDefined{drops: [%{"id" => "drop1"}]} =
      e2 = define(s, "day", layers, gate: gate, drops: drops)

    s = tfold(s, e2)

    # Opened before: three layers, the review kept.
    assert [%E.TaskOpened{layers: [_, [%{type: "review"}], _]}] =
             QueueTask.execute(%QueueTask{}, before)

    # Opened after: two steps, the drop carried and naming the delivery.
    after_open = open_from(e2.layers, e2.drops)

    assert [%E.TaskOpened{layers: [_, _]}, %E.DropsCarried{drops: [%{"gated" => ["70.2"]}]}] =
             QueueTask.execute(%QueueTask{}, after_open)

    # A47: any other path taking a review out is refused, naming the gate act.
    s2 = tfold(%Household{}, define(%Household{}, "day", day_layers()))

    assert {:error, %{site: :sunna_queue_template_gates, details: [named: named]}} =
             define(s2, "day", [hd(day_layers()), List.last(day_layers())])

    assert named =~ "gate act"
    _ = s
  end

  test "a template's gate is dropped by the witness alone" do
    s = tfold(%Household{}, define(%Household{}, "day", day_layers()))

    {:ok, layers, drops, gate} =
      Rules.gates_template_change(
        day_layers(),
        [],
        %{change: "drop", review: "2.1", note: "n"},
        ra(),
        "t"
      )

    assert {:error, %{site: :sunna_queue_template_gate_witness_only}} =
             define(s, "day", layers, gate: gate, drops: drops, actor: a())
  end

  # ---- returns and reopens (A54, A71, sunna/queue#33) ----

  defp once_task do
    once = %{
      id: "71.1",
      name: "Pass",
      type: "test-once",
      plugin: "test.once@1",
      assignee: ra(),
      artifact: "day"
    }

    s =
      fold(
        %QueueTask{},
        opened(71, [
          [once],
          [review("71.2", rb(), %{artifact: "day", throwback: "71.1"})],
          [draft("71.3")]
        ])
      )

    {_, s} = ok(s, finish(71, "71.1", "p1"))
    s
  end

  test "A71: changes naming a step whose plugin refuses a reopen are refused; she blocks her review instead" do
    s = once_task()

    assert {{:error, %{kind: :sunna_queue_return_refused, details: [named: named]}}, s2} =
             run(s, decide(71, "71.2", b(), "changes", return_to: "71.1"))

    assert named =~ "its work cannot be done twice"
    assert s2 == s

    assert {[%E.ActivityBlocked{}], _} =
             ok(s, c(C.BlockActivity, 71, act: "71.2", actor: b(), reason: "the pass is wrong"))
  end

  test "A54: a review's changes through its throwback onto a done step that refuses a reopen are refused" do
    assert {{:error, %{site: :sunna_queue_decide_return_reopen_refused}}, _} =
             run(once_task(), decide(71, "71.2", b(), "changes"))
  end

  test "a done step whose plugin refuses a reopen refuses it, saying why" do
    assert {{:error, %{kind: :sunna_queue_reopen_refused, details: [named: named]}}, _} =
             run(once_task(), c(C.ReopenActivity, 71, act: "71.1", note: "again"))

    assert named =~ "cannot be reopened: its work cannot be done twice"
  end

  # ---- only its own review guards a step whose plugin names it (xenia#29) ----

  @pass %{
    "id" => "p",
    "type" => "influencer-pass",
    "plugin" => "influencer.pass@1",
    "artifact" => "day"
  }
  @deliver %{
    "id" => "d",
    "name" => "Send",
    "type" => "influencer-deliver",
    "plugin" => "influencer.deliver@1",
    "artifact" => "day",
    "destination" => "substack"
  }
  @his %{
    "id" => "r",
    "type" => "review",
    "plugin" => "influencer.review@1",
    "artifact" => "day",
    "destination" => "substack",
    "action" => "send"
  }
  @plain %{
    "id" => "x",
    "type" => "review",
    "artifact" => "day",
    "destination" => "substack",
    "action" => "send"
  }

  defp shape(layers, excused \\ []),
    do:
      Rules.shape_fault(
        Enum.map(layers, fn l ->
          Enum.map(l, &Map.new(&1, fn {k, v} -> {String.to_atom(k), v} end))
        end),
        excused
      )

  test "B9a: only influencer.review guards influencer.deliver; another review, wherever it sits, guards nothing there" do
    assert Rules.gates_guards?(@his, @deliver)
    refute Rules.gates_guards?(@plain, @deliver)
    # A review naming no guard still guards a step whose plugin names none.
    assert Rules.gates_guards?(%{@plain | "action" => "send"}, %{
             "type" => "send",
             "artifact" => "day",
             "destination" => "substack"
           })

    assert shape([[@pass], [@his], [@plain], [@deliver]]) == nil
    assert {:review, _} = shape([[@pass], [@plain], [@deliver]])

    assert {:review, _} =
             shape([[@pass], [@his], [%{"id" => "n", "type" => "draft"}], [@deliver]])

    assert shape([[@pass], [@plain], [@deliver]], ["d"]) == nil
  end

  test "B9a: the template's add in front of the delivery restores influencer.review only where none guards it; the drop names the delivery past another review" do
    stand = [[@pass], [@his], [@deliver]]

    {:ok, layers, [], _gate} =
      Rules.gates_template_change(
        stand,
        [],
        %{change: "add", guards: "3.1", note: "B", spec: %{}},
        "w",
        nil
      )

    assert [[_], [@his], [added], [@deliver]] = layers
    refute Map.has_key?(added, "plugin")
    refute Rules.gates_guards?(added, @deliver)

    {:ok, dropped, [drop], _gate} =
      Rules.gates_template_change(
        layers,
        [],
        %{change: "drop", review: "2.1", note: "t"},
        "w",
        nil
      )

    assert drop["gated_signature"] == Rules.gates_signature(@deliver)

    {:ok, back, [ended], _gate} =
      Rules.gates_template_change(
        dropped,
        [drop],
        %{change: "add", guards: "3.1", note: "b", spec: %{}},
        "w",
        nil
      )

    assert [[_], [^added], [restored], [@deliver]] = back
    assert restored["plugin"] == "influencer.review@1"
    assert Rules.gates_guards?(restored, @deliver)
    assert is_map(ended["ended"])
  end
end

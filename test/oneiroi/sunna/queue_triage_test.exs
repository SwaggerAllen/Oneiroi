defmodule Oneiroi.Sunna.QueueTriageTest do
  @moduledoc """
  Triage on the task's aggregate alone (sunna/queue#5 to #11): the hold a
  filing in triage puts on its source step, the close it holds, a fold's
  owed work, and the spin-off wait. Each test names the sunna/queue#15
  examples it runs, by number.
  """
  use ExUnit.Case, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Queue.Task, as: QueueTask
  @h "household"
  @at ~U[2026-12-27 12:00:00.000000Z]

  defp witness, do: Actor.new(:witness, @h)

  defp fold(s \\ %QueueTask{}, events),
    do: Enum.reduce(List.wrap(events), s, &QueueTask.apply(&2, &1))

  # Task 196: 196.1 a draft, 196.2 its review (throwback 196.1), 196.3 a
  # second review.
  defp opened(n, opts \\ []) do
    layers =
      opts[:layers] ||
        [
          [%{id: "#{n}.1", name: "Draft", type: "implement", assignee: "witness:#{@h}"}],
          [
            %{
              id: "#{n}.2",
              name: "Review",
              type: "review",
              assignee: "witness:#{@h}",
              throwback: "#{n}.1"
            }
          ],
          [%{id: "#{n}.3", name: "Last review", type: "review", assignee: "witness:#{@h}"}]
        ]

    %E.TaskOpened{
      actor: witness(),
      at: @at,
      id: @h,
      number: n,
      project: "p",
      slug: "t#{n}",
      title: "task #{n}",
      outcome: opts[:outcome] || "the outcome",
      owner: opts[:owner] || "witness:#{@h}",
      index: nil,
      template: nil,
      layers: layers,
      start_layer: 0,
      links: []
    }
  end

  defp filed(n, attached),
    do: %E.TaskFiled{
      actor: witness(),
      at: @at,
      id: @h,
      task: n,
      state: "open",
      filer: "witness:#{@h}",
      attached: attached,
      labels: [],
      source_waits: false
    }

  defp cmd(mod, attrs), do: struct(mod, Map.merge(%{actor: witness(), at: @at, id: @h}, attrs))

  defp run(s, command) do
    case QueueTask.execute(s, command) do
      {:error, _} = error -> {s, error}
      events -> {fold(s, events), List.wrap(events)}
    end
  end

  defp run!(s, command) do
    {s, events} = run(s, command)
    if match?({:error, _}, events), do: flunk("refused: #{inspect(events)}")
    {s, events}
  end

  # 196 open, 196.1 taken, held by 207 in triage.
  defp held_source do
    s = fold([opened(196), opened(207), filed(207, %{task: 196, act: "196.1"})])
    {s, _} = run!(s, cmd(C.TakeActivity, %{task: 196, act: "196.1"}))
    {s, _} = run!(s, cmd(C.HoldStep, %{task: 196, act: "196.1", filing: 207}))
    s
  end

  defp finish(n, act, note \\ "done"),
    do: cmd(C.FinishActivity, %{task: n, act: act, note: note, result: "r"})

  defp release(filing, how, act \\ "196.1"),
    do:
      cmd(C.ReleaseHold, %{
        task: 196,
        act: act,
        filing: filing,
        how: how,
        note: "##{filing} #{how}"
      })

  defp kinds(events), do: Enum.map(events, & &1.__struct__)

  defp error_named({:error, %{details: %{named: named}}}), do: named
  defp error_named(other), do: inspect(other)

  test "9: a task in triage is worked by no one" do
    s = held_source()
    {_s, result} = run(s, cmd(C.TakeActivity, %{task: 207, act: "207.1"}))
    assert {:error, %{kind: :sunna_queue_in_triage}} = result
    assert error_named(result) =~ "task #207 is in triage"
  end

  test "15, 16: the close waits for triage, and takes effect when the filing is accepted" do
    s = held_source()
    {s, events} = run!(s, finish(196, "196.1"))
    assert [%E.CloseHeld{act: "196.1", why: "triage"}] = events
    assert s.acts["196.1"].status == "active"
    assert s.acts["196.2"].status == "pending"

    {s, events} = run!(s, release(207, "accepted"))
    assert E.StepReleased in kinds(events)
    assert %E.HeldCloseEnded{how: "took"} = Enum.find(events, &match?(%E.HeldCloseEnded{}, &1))
    assert E.ActivityDone in kinds(events)
    assert s.acts["196.1"].status == "done"
  end

  @answerer "resident:0b5f0c2e-6a52-4d8e-9a43-3f1d4f3c9e10"
  defp ask(act),
    do:
      cmd(C.AddQuestion, %{
        task: 196,
        asks: act,
        answerer: @answerer,
        decision: "which way",
        lean: "this way",
        members: [@answerer]
      })

  test "19: an open question refuses the finish first, and nothing is recorded as held" do
    s = held_source()
    {s, _} = run!(s, ask("196.1"))
    {s, result} = run(s, finish(196, "196.1"))
    assert {:error, _} = result
    assert error_named(result) =~ "196.1/q1"
    assert s.acts["196.1"].status == "active"
    assert Map.get(s, :held_closes, %{}) |> Map.get("196.1") |> is_nil()

    {s, _} =
      run!(
        s,
        cmd(C.AnswerQuestion, %{
          task: 196,
          question: "196.1/q1",
          answer: "that way",
          actor: Actor.new(:resident, "0b5f0c2e-6a52-4d8e-9a43-3f1d4f3c9e10")
        })
      )

    {_s, events} = run!(s, finish(196, "196.1"))
    assert [%E.CloseHeld{act: "196.1", why: "triage"}] = events
  end

  test "20: a question asked after the hold returns the close when it is taken up" do
    s = held_source()
    {s, [%E.CloseHeld{}]} = run!(s, finish(196, "196.1"))
    {s, _} = run!(s, ask("196.1"))
    {s, events} = run!(s, release(207, "accepted"))

    assert %E.HeldCloseEnded{how: "returned"} =
             Enum.find(events, &match?(%E.HeldCloseEnded{}, &1))

    refute E.ActivityDone in kinds(events)
    assert s.acts["196.1"].status == "active"
  end

  test "17: accepted before her finish, the finish closes at once" do
    s = held_source()
    {s, _} = run!(s, release(207, "accepted"))
    {s, events} = run!(s, finish(196, "196.1"))
    assert E.ActivityDone in kinds(events)
    assert s.acts["196.1"].status == "done"
  end

  test "18: several filings hold until the last is decided" do
    s = fold(held_source(), [opened(211), filed(211, %{task: 196, act: "196.1"})])
    {s, _} = run!(s, cmd(C.HoldStep, %{task: 196, act: "196.1", filing: 211}))
    {s, [%E.CloseHeld{}]} = run!(s, finish(196, "196.1"))
    {s, events} = run!(s, release(207, "accepted"))
    refute E.ActivityDone in kinds(events)
    {s, events} = run!(s, release(211, "dropped"))
    assert E.ActivityDone in kinds(events)
    assert s.acts["196.1"].status == "done"
  end

  test "22: a held step is neither skipped nor reset under its filing" do
    s = held_source()
    {_s, result} = run(s, cmd(C.SkipActivity, %{task: 196, act: "196.1", note: "skip"}))
    assert {:error, %{kind: :sunna_queue_step_held}} = result
    assert error_named(result) =~ "196.1 is held by #207"

    {_s, result} =
      run(s, cmd(C.ResetTask, %{task: 196, kind: "documents", reason: "again", note: "again"}))

    assert {:error, %{kind: :sunna_queue_step_held}} = result

    # An edit leaving the held step out is refused, naming its filing.
    kept = [[%{id: "196.2", name: "Review", type: "review", assignee: "witness:#{@h}"}]]
    {_s, result} = run(s, cmd(C.EditLayers, %{task: 196, layers: kept, note: "trim"}))
    assert {:error, %{kind: :sunna_queue_step_held}} = result
    assert error_named(result) =~ "196.1 is held by, or owes the work of, #207"
  end

  test "54: an edit removing the owing step is refused, saying what it owes" do
    s = fold_210(review_folded())
    kept = [[%{id: "196.2", name: "Review", type: "review", assignee: "witness:#{@h}"}]]
    {_s, result} = run(s, cmd(C.EditLayers, %{task: 196, layers: kept, note: "trim"}))
    assert {:error, %{kind: :sunna_queue_step_held}} = result
    assert error_named(result) =~ "#210"
  end

  test "43: her own drop of her filing is a withdrawal" do
    s = held_source()
    {s, events} = run!(s, cmd(C.DropTask, %{task: 207, note: "a duplicate"}))
    assert %E.TriageDecided{what: "withdrawn", source: 196} = List.last(events)
    assert s.tasks[207].triage.state == "withdrawn"
  end

  test "24: a fold returns the held finish and gives the outcome its line" do
    s = held_source()
    {s, [%E.CloseHeld{}]} = run!(s, finish(196, "196.1"))

    {s, events} =
      run!(
        s,
        cmd(C.FoldIn, %{
          task: 196,
          filing: 207,
          act: "196.1",
          line: "Also: the fold's work.",
          read: "the outcome",
          note: "fold it"
        })
      )

    assert [%E.TaskFolded{owing: "196.1"}] = events
    assert s.tasks[196].outcome == "the outcome\n\nAlso: the fold's work."

    {s, events} = run!(s, release(207, "folded"))

    assert %E.HeldCloseEnded{how: "returned"} =
             Enum.find(events, &match?(%E.HeldCloseEnded{}, &1))

    refute E.ActivityDone in kinds(events)
    assert s.acts["196.1"].status == "active"
  end

  test "36: a fold on an outcome read before it changed is refused" do
    s = held_source()

    {_s, result} =
      run(
        s,
        cmd(C.FoldIn, %{task: 196, filing: 207, act: "196.1", line: "x", read: "old", note: "n"})
      )

    assert {:error, %{kind: :sunna_queue_fold_refused}} = result
    assert error_named(result) =~ "has changed since it was read"
  end

  # 196.1 done, 196.2 active, held by 210; 210 folded into it, so 196.1 owes.
  defp review_folded do
    s = fold([opened(196), opened(210), filed(210, %{task: 196, act: "196.2"})])
    {s, _} = run!(s, cmd(C.TakeActivity, %{task: 196, act: "196.1"}))
    {s, _} = run!(s, finish(196, "196.1"))
    {s, _} = run!(s, cmd(C.TakeActivity, %{task: 196, act: "196.2"}))
    {s, _} = run!(s, cmd(C.HoldStep, %{task: 196, act: "196.2", filing: 210}))
    s
  end

  defp fold_210(s) do
    {s, _} =
      run!(
        s,
        cmd(C.FoldIn, %{
          task: 196,
          filing: 210,
          act: "196.2",
          line: "Also: 210's work.",
          read: "the outcome",
          note: "fold"
        })
      )

    {s, _} = run!(s, release(210, "folded", "196.2"))
    s
  end

  defp review(outcome, attrs \\ %{}),
    do:
      cmd(
        C.DecideReview,
        Map.merge(%{task: 196, act: "196.2", outcome: outcome, note: "her note"}, attrs)
      )

  test "29, 21: a held approval takes effect when accepted, or lapses if the head has moved" do
    s = review_folded()
    {s, [%E.CloseHeld{}]} = run!(s, review("approved", %{pin: "abc1234", head: "abc1234"}))

    accepted = %{release(210, "accepted", "196.2") | head: "abc1234"}
    {_s, events} = run!(s, accepted)
    assert %E.HeldCloseEnded{how: "took"} = Enum.find(events, &match?(%E.HeldCloseEnded{}, &1))

    moved = %{release(210, "accepted", "196.2") | head: "def5678"}
    {s2, events} = run!(s, moved)
    assert %E.HeldCloseEnded{how: how} = Enum.find(events, &match?(%E.HeldCloseEnded{}, &1))
    assert how != "took"
    assert s2.acts["196.2"].status == "active"
  end

  test "28: an approval held over a fold is thrown back as changes" do
    s = review_folded()
    {s, [%E.CloseHeld{}]} = run!(s, review("approved", %{pin: "abc1234"}))

    {s, _} =
      run!(
        s,
        cmd(C.FoldIn, %{
          task: 196,
          filing: 210,
          act: "196.2",
          line: "Also: 210.",
          read: "the outcome",
          note: "f"
        })
      )

    {s, events} = run!(s, release(210, "folded", "196.2"))

    assert %E.HeldCloseEnded{how: "thrown_back"} =
             Enum.find(events, &match?(%E.HeldCloseEnded{}, &1))

    assert %E.ReviewDecided{outcome: "changes", note: note} =
             Enum.find(events, &match?(%E.ReviewDecided{}, &1))

    assert note =~ "approved at abc1234 was submitted"
    assert s.acts["196.1"].status in ["pending", "active"]
    refute s.acts["196.2"].status == "done"
  end

  test "51, 54: owed work refuses an approval, a waiver and a skip of the review after it" do
    s = fold_210(review_folded())
    {_s, result} = run(s, review("approved", %{pin: "abc"}))
    assert {:error, %{kind: :sunna_queue_owed_work}} = result
    assert error_named(result) =~ "196.1 owes #210"
    {_s, result} = run(s, cmd(C.SkipActivity, %{task: 196, act: "196.2", note: "skip"}))
    assert {:error, %{kind: :sunna_queue_owed_work}} = result
  end

  test "52: the send-back goes to the owing step" do
    s = fold_210(review_folded())
    {s, events} = run!(s, review("changes"))

    assert %E.ReviewDecided{outcome: "changes", return_to: "196.1"} =
             Enum.find(events, &match?(%E.ReviewDecided{}, &1))

    assert s.acts["196.1"].status == "pending"
  end

  test "53: the owing step's next finish ends what it owes, and the review then approves" do
    s = fold_210(review_folded())
    {s, _} = run!(s, review("changes"))
    {s, _} = run!(s, cmd(C.TakeActivity, %{task: 196, act: "196.1"}))
    {s, events} = run!(s, finish(196, "196.1", "did 210's work"))
    assert %E.OwedWorkDone{act: "196.1", filings: [210]} = List.last(events)
    assert s.tasks[196].owes == %{}
    {s, _} = run!(s, cmd(C.TakeActivity, %{task: 196, act: "196.2"}))
    {_s, events} = run!(s, review("approved", %{pin: "def"}))
    assert E.ReviewDecided in kinds(events)
  end

  test "63, 70: owed work waiting on a task refuses the owing step's finish until the wait goes" do
    s = fold([opened(150), opened(196), opened(207), filed(207, %{task: 196, act: "196.1"})])
    {s, _} = run!(s, cmd(C.TakeActivity, %{task: 196, act: "196.1"}))
    {s, _} = run!(s, cmd(C.HoldStep, %{task: 196, act: "196.1", filing: 207}))

    {s, events} =
      run!(
        s,
        cmd(C.FoldIn, %{
          task: 196,
          filing: 207,
          act: "196.1",
          line: "Also: 207.",
          read: "the outcome",
          waits: [%{on: 150, reason: "207 needs 150"}],
          note: "fold"
        })
      )

    assert %E.TaskWaitSet{on: 150} = Enum.find(events, &match?(%E.TaskWaitSet{}, &1))
    {s, _} = run!(s, release(207, "folded"))
    {_s, result} = run(s, finish(196, "196.1"))
    assert {:error, %{kind: :sunna_queue_owed_work}} = result
    assert error_named(result) =~ "waits on task #150"

    {s, events} =
      run!(s, cmd(C.ClearTaskWait, %{task: 196, on: 150, how: "removed", note: "not needed"}))

    assert %E.TaskWaitCleared{note: note} = hd(events)
    assert note =~ "Folded work for #207 needed this wait."
    {_s, events} = run!(s, finish(196, "196.1"))
    assert E.ActivityDone in kinds(events)
  end

  # sunna/queue#55, #58: every wait holds a last close alike, a spin-off's
  # or an ordinary one, and the clearing takes it up and completes.
  test "80: a last close waits on the task's wait, of either kind, and completes when the wait clears" do
    for spin_off <- [true, false] do
      layers = [[%{id: "196.1", name: "Review", type: "review", assignee: "witness:#{@h}"}]]
      s = fold([opened(196, layers: layers), opened(207)])

      {s, _} =
        run!(
          s,
          cmd(C.SetTaskWait, %{
            task: 196,
            on: 207,
            reason: "196 needs 207",
            spin_off: spin_off,
            waits: %{known: [196, 207], waits: %{}}
          })
        )

      {s, _} = run!(s, cmd(C.TakeActivity, %{task: 196, act: "196.1"}))
      {s, events} = run!(s, review("approved", %{act: "196.1", pin: "p"}))
      assert [%E.CloseHeld{why: "wait"}] = events
      {s, events} = run!(s, cmd(C.ClearTaskWait, %{task: 196, on: 207, how: "done", note: nil}))
      assert E.TaskCompleted in kinds(events)
      assert s.acts["196.1"].status == "done"
    end
  end

  # sunna/queue#59, #61: the last clearing's reconciliation, in the
  # clearing's own command and as its actor: the held close first, then
  # the standing waivers' pass, then the completion, once.
  test "61: the reconciliation runs in order, as the clearing's actor, once" do
    her = Actor.new(:resident, "r")

    layers = [
      [%{id: "300.1", name: "Review", type: "review", assignee: "witness:#{@h}"}],
      [
        %{id: "300.2", name: "Hers", type: "review", assignee: "resident:r"},
        %{id: "300.3", name: "Last", type: "review", assignee: "witness:#{@h}"}
      ]
    ]

    s = fold([opened(300, layers: layers), opened(301)])
    {s, _} = run!(s, cmd(C.StandWaiver, %{task: 300, note: "all mine", actor: her}))

    {s, _} =
      run!(
        s,
        cmd(C.SetTaskWait, %{
          task: 300,
          on: 301,
          reason: "needs it",
          spin_off: false,
          waits: %{known: [300, 301], waits: %{}}
        })
      )

    {s, _} = run!(s, cmd(C.TakeActivity, %{task: 300, act: "300.1"}))
    {s, events} = run!(s, review("approved", %{task: 300, act: "300.1", pin: "p"}))
    # Recorded, the next layer open, her review not waived while it waits.
    refute E.ReviewWaived in kinds(events)
    {s, _} = run!(s, cmd(C.TakeActivity, %{task: 300, act: "300.3"}))
    # Approved, it ends nothing while her review is open: recorded.
    {s, _} = run!(s, review("approved", %{task: 300, act: "300.3", pin: "p"}))

    platform = Actor.platform()

    {s, events} =
      run!(
        s,
        cmd(C.ClearTaskWait, %{task: 300, on: 301, how: "done", note: nil, actor: platform})
      )

    k = kinds(events)
    assert hd(k) == E.TaskWaitCleared
    assert List.last(k) == E.TaskCompleted
    assert Enum.count(k, &(&1 == E.TaskCompleted)) == 1
    assert Enum.find_index(k, &(&1 == E.ReviewWaived)) < length(k) - 1
    assert Enum.all?(events, &(&1.actor == platform))
    assert s.acts["300.2"].waived_by == "resident:r"

    # Nothing more: a second clearing writes nothing, and nothing completes twice.
    {_s, again} = run(s, cmd(C.ClearTaskWait, %{task: 300, on: 301, how: "done", note: nil}))
    refute is_list(again) and E.TaskCompleted in kinds(again)

    # A held close: taken up first, then the completion.
    one = [[%{id: "302.1", name: "Review", type: "review", assignee: "witness:#{@h}"}]]
    s = fold([opened(302, layers: one), opened(303)])

    {s, _} =
      run!(
        s,
        cmd(C.SetTaskWait, %{
          task: 302,
          on: 303,
          reason: "needs it",
          spin_off: false,
          waits: %{known: [302, 303], waits: %{}}
        })
      )

    {s, _} = run!(s, cmd(C.TakeActivity, %{task: 302, act: "302.1"}))

    {s, [%E.CloseHeld{why: "wait"}]} =
      run!(s, review("approved", %{task: 302, act: "302.1", pin: "p"}))

    {_s, events} =
      run!(
        s,
        cmd(C.ClearTaskWait, %{task: 302, on: 303, how: "done", note: nil, actor: platform})
      )

    k = kinds(events)
    assert hd(k) == E.TaskWaitCleared
    assert List.last(k) == E.TaskCompleted

    assert Enum.find_index(k, &(&1 == E.HeldCloseEnded)) <
             Enum.find_index(k, &(&1 == E.TaskCompleted))

    assert Enum.count(k, &(&1 == E.TaskCompleted)) == 1

    assert [%E.HeldCloseEnded{note: "Taken up: the wait on #303 cleared."}] =
             Enum.filter(events, &match?(%E.HeldCloseEnded{}, &1))

    # The decision taken up, and what it completes in its own pass, stay
    # its decider's (sunna/queue#7); the clearing and the take-up are the
    # clearing's.
    {decided, rest} =
      Enum.split_with(events, &(match?(%E.ReviewDecided{}, &1) or match?(%E.TaskCompleted{}, &1)))

    assert Enum.all?(decided, &(&1.actor == witness()))
    assert Enum.all?(rest, &(&1.actor == platform))
  end

  # sunna/queue#56: the platform's nothing-to-do skip reads the wait as it
  # acts, in the aggregate itself, whatever its caller read.
  test "56: the nothing-to-do skip skips nothing of a waiting task, and skips once it clears" do
    s = fold([opened(310), opened(311)])

    {s, _} =
      run!(
        s,
        cmd(C.SetTaskWait, %{
          task: 310,
          on: 311,
          reason: "needs it",
          spin_off: false,
          waits: %{known: [310, 311], waits: %{}}
        })
      )

    skip =
      cmd(C.SkipNothingToDo, %{
        actor: Actor.new(:job, "plugins"),
        task: 310,
        skips: [%{"act" => "310.1", "words" => "nothing today"}],
        note: "Nothing to do"
      })

    assert {_s, []} = run(s, skip)

    {s, _} = run!(s, cmd(C.ClearTaskWait, %{task: 310, on: 311, how: "done", note: nil}))
    {_s, events} = run!(s, skip)
    assert events != []
  end

  # sunna/queue#61 example 29 (sunna/queue#59): a standing waiver across a
  # mark and a wait waives its review once, when the last of the two lifts,
  # in either order.
  test "61 example 29: a standing waiver across a mark and a wait waives once, whichever lifts last" do
    her = Actor.new(:resident, "r")

    layers = [
      [%{id: "320.1", name: "Draft", type: "implement", assignee: "witness:#{@h}"}],
      [
        %{id: "320.2", name: "Hers", type: "review", assignee: "resident:r"},
        %{id: "320.3", name: "Last", type: "review", assignee: "witness:#{@h}"}
      ]
    ]

    mark = fn s, action, args ->
      run!(s, %C.ChangeMark{
        actor: witness(),
        id: @h,
        at: @at,
        task: 320,
        action: action,
        args: args,
        witness: "witness:#{@h}",
        members: ["witness:#{@h}"]
      })
    end

    wait = fn s ->
      run!(
        s,
        cmd(C.SetTaskWait, %{
          task: 320,
          on: 321,
          reason: "needs it",
          spin_off: false,
          waits: %{known: [320, 321], waits: %{}}
        })
      )
    end

    clear = fn s ->
      run!(s, cmd(C.ClearTaskWait, %{task: 320, on: 321, how: "done", note: nil}))
    end

    proceed = fn s -> mark.(s, "mark_answer", %{"answer" => "proceed", "note" => "yes"}) end
    waived = fn events -> Enum.count(events, &match?(%E.ReviewWaived{act: "320.2"}, &1)) end

    start = fn ->
      s = fold([opened(320, layers: layers), opened(321)])
      {s, _} = run!(s, cmd(C.StandWaiver, %{task: 320, note: "all mine", actor: her}))
      {s, _} = wait.(s)
      {s, _} = run!(s, cmd(C.TakeActivity, %{task: 320, act: "320.1"}))
      {s, events} = run!(s, finish(320, "320.1"))
      assert waived.(events) == 0
      {s, _} = mark.(s, "mark", %{"question" => "Why?"})
      s
    end

    # The wait clears first: the clearing only; the mark's answer waives.
    s = start.()
    {s, events} = clear.(s)
    assert waived.(events) == 0
    {s, events} = proceed.(s)
    assert waived.(events) == 1
    assert s.acts["320.2"].waived_by == "resident:r"

    # The mark is answered first: nothing waived; the clearing waives, once.
    s = start.()
    {s, events} = proceed.(s)
    assert waived.(events) == 0
    {s, events} = clear.(s)
    assert waived.(events) == 1
    assert s.acts["320.2"].waived_by == "resident:r"
  end

  # sunna/queue#61 example 13 (sunna/queue#55): a run that can't go on
  # without the task waited on ends unfinished and its step rests, on an
  # ordinary wait as on a spin-off's; one clearing of two lifts nothing,
  # the last lifts it.
  test "61 example 13: a step whose run can't go on rests on any wait, lifted by the last clearing" do
    s = fold([opened(330), opened(331), opened(332)])

    set = fn s, on ->
      run!(
        s,
        cmd(C.SetTaskWait, %{
          task: 330,
          on: on,
          reason: "needs it",
          spin_off: false,
          waits: %{known: [330, 331, 332], waits: %{}}
        })
      )
    end

    {s, _} = set.(s, 331)
    {s, _} = set.(s, 332)
    {s, _} = run!(s, cmd(C.TakeActivity, %{task: 330, act: "330.1"}))

    {s, [%E.StepRested{act: "330.1", questions: []}]} =
      run!(s, cmd(C.RestStep, %{task: 330, act: "330.1", run: "run-1"}))

    assert s.acts["330.1"].status == "active"

    {s, events} = run!(s, cmd(C.ClearTaskWait, %{task: 330, on: 331, how: "done", note: nil}))
    refute Enum.any?(events, &match?(%E.RestLifted{}, &1))

    {s, events} = run!(s, cmd(C.ClearTaskWait, %{task: 330, on: 332, how: "done", note: nil}))

    assert [%E.RestLifted{act: "330.1", cause: "wait cleared"}] =
             Enum.filter(events, &match?(%E.RestLifted{}, &1))

    assert s.acts["330.1"].rested == nil
  end

  test "21: a waiver in front of a gated step is refused as before, naming it, and nothing is held" do
    layers = [
      [
        %{
          id: "197.7",
          name: "Review",
          type: "review",
          assignee: "witness:#{@h}",
          artifact: "design",
          destination: "house",
          action: "publish"
        }
      ],
      [
        %{
          id: "197.8",
          name: "Publish",
          type: "publish",
          assignee: "witness:#{@h}",
          artifact: "design",
          destination: "house"
        }
      ]
    ]

    s = fold([opened(197, layers: layers), opened(212), filed(212, %{task: 197, act: "197.7"})])
    {s, _} = run!(s, cmd(C.TakeActivity, %{task: 197, act: "197.7"}))
    {s, _} = run!(s, cmd(C.HoldStep, %{task: 197, act: "197.7", filing: 212}))

    {s, result} =
      run(s, cmd(C.DecideReview, %{task: 197, act: "197.7", outcome: "waived", note: "waive"}))

    assert {:error, %{site: :sunna_queue_waive_gated}} = result
    assert error_named(result) =~ "197.8"
    assert Map.get(s, :held_closes, %{}) |> Map.get("197.7") |> is_nil()
  end

  defp fold_207(s, act \\ "196.1") do
    {s, _} =
      run!(
        s,
        cmd(C.FoldIn, %{
          task: 196,
          filing: 207,
          act: act,
          line: "Also: 207's work.",
          read: "the outcome",
          note: "fold"
        })
      )

    {s, _} = run!(s, release(207, "folded", act))
    s
  end

  test "25: folded mid-run with nothing submitted, her finish then closes the step" do
    s = fold_207(held_source())
    assert s.tasks[196].owes == %{"196.1" => [207]}
    {s, events} = run!(s, finish(196, "196.1", "did 207's work too"))
    assert E.ActivityDone in kinds(events)
    assert %E.OwedWorkDone{filings: [207]} = Enum.find(events, &match?(%E.OwedWorkDone{}, &1))
    assert s.acts["196.1"].status == "done"
  end

  # 196.5 a transfer, or 196.9 a conflict resolution, its reviews after.
  defp step_then_reviews(type, id, reviews) do
    layers = [
      [%{id: id, name: "Step", type: type, assignee: "witness:#{@h}", artifact: "pr"}],
      for(
        r <- reviews,
        do: %{id: r, name: "Review #{r}", type: "review", assignee: "witness:#{@h}"}
      )
    ]

    s = fold([opened(196, layers: layers), opened(207), filed(207, %{task: 196, act: id})])
    {s, _} = run!(s, cmd(C.TakeActivity, %{task: 196, act: id}))
    {s, _} = run!(s, cmd(C.HoldStep, %{task: 196, act: id, filing: 207}))
    s
  end

  test "26, 27: folded into a transfer or a conflict resolution, it is done there and its reviews read it" do
    for {type, id, reviews} <- [
          {"decision-transfer", "196.5", ["196.6", "196.7"]},
          {"resolve-conflicts", "196.9", ["196.10", "196.11"]}
        ] do
      s = fold_207(step_then_reviews(type, id, reviews), id)
      assert s.tasks[196].owes == %{id => [207]}
      assert s.tasks[196].outcome =~ "Also: 207's work."
      {s, events} = run!(s, finish(196, id, "added 207"))
      assert %E.OwedWorkDone{act: ^id} = Enum.find(events, &match?(%E.OwedWorkDone{}, &1))
      assert s.acts[id].status == "done"
      for r <- reviews, do: run!(s, cmd(C.TakeActivity, %{task: 196, act: r}))
    end
  end

  test "30: a review folded with nothing submitted: the earlier step owes, and the review stays open" do
    s = fold_210(review_folded())
    assert s.tasks[196].owes == %{"196.1" => [210]}
    assert s.acts["196.2"].status == "active"
    assert s.acts["196.1"].status == "done"
  end

  test "56: two filings from a review, one folded: her changes wait for the other, then take effect" do
    s = fold(review_folded(), [opened(212), filed(212, %{task: 196, act: "196.2"})])
    {s, _} = run!(s, cmd(C.HoldStep, %{task: 196, act: "196.2", filing: 212}))
    s = fold_210(s)
    {s, events} = run!(s, review("changes"))
    assert [%E.CloseHeld{why: "triage"}] = events
    {s, events} = run!(s, release(212, "accepted", "196.2"))
    assert %E.HeldCloseEnded{how: "took"} = Enum.find(events, &match?(%E.HeldCloseEnded{}, &1))

    assert %E.ReviewDecided{outcome: "changes", return_to: "196.1"} =
             Enum.find(events, &match?(%E.ReviewDecided{}, &1))

    assert s.acts["196.1"].status == "pending"
  end

  test "57: two filings from a draft, one folded: her finish waits for the other; folded too, it is returned" do
    base = fold(held_source(), [opened(211), filed(211, %{task: 196, act: "196.1"})])
    {base, _} = run!(base, cmd(C.HoldStep, %{task: 196, act: "196.1", filing: 211}))
    base = fold_207(base)
    {base, [%E.CloseHeld{}]} = run!(base, finish(196, "196.1", "did 207's work"))

    {s, events} = run!(base, release(211, "accepted"))
    assert %E.HeldCloseEnded{how: "took"} = Enum.find(events, &match?(%E.HeldCloseEnded{}, &1))
    assert E.ActivityDone in kinds(events)
    assert s.tasks[196].owes == %{}

    {s, _} =
      run!(
        base,
        cmd(C.FoldIn, %{
          task: 196,
          filing: 211,
          act: "196.1",
          line: "Also: 211's work.",
          read: "the outcome\n\nAlso: 207's work.",
          note: "fold"
        })
      )

    {s, events} = run!(s, release(211, "folded"))

    assert %E.HeldCloseEnded{how: "returned"} =
             Enum.find(events, &match?(%E.HeldCloseEnded{}, &1))

    assert s.acts["196.1"].status == "active"
  end
end

defmodule Oneiroi.Sunna.QueueWaiverTest do
  @moduledoc """
  Review waivers on the task's aggregate alone (sunna#180, #181): a
  reviewer waives her own review, nobody else's; a waiver is never an
  approval (no pin, and a review in front of a gated step is never
  waived); it opens the next layer as a decision does; a merge's review
  waived waits on its merge; and a standing waiver waives her later
  reviews as they become ready, following a reassignment.
  """
  use ExUnit.Case, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Queue.Task, as: QueueTask
  alias Oneiroi.Sunna.Rules.Graph, as: G
  @h "00000000-0000-4000-8000-0000000000a1"
  @lily "00000000-0000-4000-8000-0000000000b1"
  @scarlett "00000000-0000-4000-8000-0000000000c1"
  @at ~U[2026-12-06 12:00:00.000000Z]
  @pr "github:pr/601"

  defp andrew, do: Actor.new(:witness, @h)
  defp lily, do: Actor.new(:resident, @lily)
  defp scarlett, do: Actor.new(:resident, @scarlett)

  defp review(id, assignee, extra \\ %{}),
    do:
      Map.merge(
        %{id: id, name: "Review #{id}", type: "review", assignee: assignee, artifact: "design"},
        extra
      )

  defp opened(layers) do
    %E.TaskOpened{
      actor: andrew(),
      at: @at,
      id: @h,
      number: 30,
      project: "p",
      slug: "waivers",
      title: "Waivers",
      outcome: "built",
      owner: "resident:#{@lily}",
      index: "tasks/p/waivers.md",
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

  defp decide(s, act, by, outcome, extra \\ []),
    do:
      run(
        s,
        struct(
          C.DecideReview,
          [
            actor: by,
            at: @at,
            id: @h,
            task: 30,
            act: act,
            outcome: outcome,
            pin: "feed601",
            note: outcome
          ] ++ extra
        )
      )

  defp view(s, id), do: G.view(s.acts[id], s.tasks[30], s.acts)

  # Three layers of reviews: Lily's, then Scarlett's and Lily's, then Lily's.
  defp reviews do
    fold(
      %QueueTask{},
      opened([
        [review("30.1", "resident:#{@lily}")],
        [review("30.2", "resident:#{@scarlett}"), review("30.3", "resident:#{@lily}")],
        [review("30.4", "resident:#{@lily}")]
      ])
    )
  end

  test "the assignee waives her own review: done, waived by her, nothing approved, and the next layer opens" do
    {events, s} = decide(reviews(), "30.1", lily(), "waived", note: "nothing to add")

    assert [%E.ReviewWaived{by: "resident:" <> @lily, from: nil, awaiting: false}] = events
    assert %{status: "done", approved_pin: nil, waived_by: "resident:" <> @lily} = s.acts["30.1"]
    assert view(s, "30.2") == :ready
    assert view(s, "30.3") == :ready
  end

  test "nobody else waives it: not the task's owner, not a witness, not another resident" do
    s = reviews()
    {_e, s} = decide(s, "30.1", lily(), "approved")

    for {who, act} <- [{lily(), "30.2"}, {andrew(), "30.2"}, {scarlett(), "30.3"}] do
      assert {{:error, %{kind: :sunna_queue_not_yours, site: :sunna_queue_waive_not_reviewer}},
              _s} = decide(s, act, who, "waived")
    end
  end

  test "a decided review is not waived again" do
    {_e, s} = decide(reviews(), "30.1", lily(), "approved")

    assert {{:error, %{site: :sunna_queue_waive_decided}}, _} =
             decide(s, "30.1", lily(), "waived")
  end

  test "a review in front of a gated step is never waived, and the refusal names the step" do
    s =
      fold(
        %QueueTask{},
        opened([
          [review("30.1", "resident:#{@lily}", %{destination: "house", action: "publish"})],
          [
            %{
              id: "30.2",
              name: "Publish",
              type: "publish",
              assignee: "resident:#{@lily}",
              artifact: "design",
              destination: "house"
            }
          ]
        ])
      )

    assert {{:error, %{kind: :sunna_queue_review_required, site: :sunna_queue_waive_gated} = e},
            _} = decide(s, "30.1", lily(), "waived")

    assert e.details[:named] =~ "30.2"
  end

  test "a refusal sets no standing waiver" do
    s =
      fold(
        %QueueTask{},
        opened([
          [%{id: "30.1", name: "Draft", type: "draft", assignee: "resident:#{@lily}"}],
          [review("30.2", "resident:#{@lily}", %{throwback: "30.1"})]
        ])
      )

    {_e, s} =
      run(s, %C.FinishActivity{
        actor: lily(),
        at: @at,
        id: @h,
        task: 30,
        act: "30.1",
        note: "drafted"
      })

    assert {{:error, %{site: :sunna_queue_waive_rest_on_refusal}}, _} =
             decide(s, "30.2", lily(), "changes", waive_rest: true)
  end

  test "review once, waive the rest: her later reviews are waived as they become ready" do
    {events, s} = decide(reviews(), "30.1", lily(), "approved", waive_rest: true)

    assert Enum.any?(events, &match?(%E.WaiverStood{by: "resident:" <> @lily, act: "30.1"}, &1))
    # 30.3 is hers and became ready with this decision: waived under it.
    assert %E.ReviewWaived{act: "30.3", by: "resident:" <> @lily, from: "30.1"} =
             Enum.find(events, &match?(%E.ReviewWaived{}, &1))

    assert s.acts["30.3"].waived_from == "30.1"
    # Scarlett's is hers to decide.
    assert view(s, "30.2") == :ready

    {events, s} = decide(s, "30.2", scarlett(), "approved")

    assert %E.ReviewWaived{act: "30.4", from: "30.1"} =
             Enum.find(events, &match?(%E.ReviewWaived{}, &1))

    assert %E.TaskCompleted{} = List.last(events)
    assert s.acts["30.4"].approved_pin == nil
  end

  test "a waiver can set the standing waiver too" do
    {events, _s} = decide(reviews(), "30.1", lily(), "waived", waive_rest: true)
    assert Enum.any?(events, &match?(%E.WaiverStood{by: "resident:" <> @lily}, &1))
    assert Enum.any?(events, &match?(%E.ReviewWaived{act: "30.3", from: "30.1"}, &1))
  end

  defp mark_move(s, action, args) do
    run(s, %C.ChangeMark{
      actor: andrew(),
      id: @h,
      at: @at,
      task: 30,
      action: action,
      args: args,
      witness: "witness:#{@h}",
      members: ["witness:#{@h}"]
    })
  end

  test "assignment to a standing reviewer cannot waive or finish the last review while marked" do
    s =
      fold(
        %QueueTask{},
        opened([[review("30.1", "resident:#{@lily}")], [review("30.2", "resident:#{@scarlett}")]])
      )

    {_, s} = decide(s, "30.1", lily(), "approved", waive_rest: true)
    {_, s} = mark_move(s, "mark", %{"question" => "Why?"})

    assert {[%E.ActivityAssigned{}], assigned} =
             run(s, %C.AssignActivity{
               actor: andrew(),
               id: @h,
               at: @at,
               task: 30,
               act: "30.2",
               assignee: "resident:#{@lily}",
               builders: []
             })

    assert view(assigned, "30.2") == :ready

    assert {[%E.MarkChanged{}, %E.ReviewWaived{}, %E.TaskCompleted{}], _} =
             mark_move(assigned, "mark_answer", %{"answer" => "proceed", "note" => "yes"})
  end

  test "17: changing the outcome preserves the reviewer's standing instruction" do
    s =
      fold(
        %QueueTask{},
        opened([[review("30.1", "resident:#{@lily}")], [review("30.2", "resident:#{@scarlett}")]])
      )

    {_, s} = decide(s, "30.1", lily(), "approved", waive_rest: true)
    {_, s} = mark_move(s, "mark", %{"question" => "Why?"})

    {[%E.OutcomeChanged{}], after_change} =
      mark_move(s, "mark_answer", %{
        "answer" => "proceed_revised",
        "outcome" => "another",
        "class" => "change",
        "note" => "new scope"
      })

    assert after_change.tasks[30].waivers == s.tasks[30].waivers

    assert Reads.waivers([
             %{what: "standing waiver", outcome: "resident:#{@lily}"},
             %{what: "outcome changed"}
           ]) == ["resident:#{@lily}"]
  end

  test "a standing waiver follows a reassignment: given to her while ready, it is waived; taken from her, it is not" do
    s =
      fold(
        %QueueTask{},
        opened([
          [review("30.1", "resident:#{@lily}")],
          [review("30.2", "resident:#{@scarlett}"), review("30.3", "resident:#{@scarlett}")],
          [review("30.4", "resident:#{@lily}")]
        ])
      )

    {_e, s} = decide(s, "30.1", lily(), "approved", waive_rest: true)
    assert view(s, "30.2") == :ready

    assign = fn s, act, to ->
      run(s, %C.AssignActivity{
        actor: andrew(),
        at: @at,
        id: @h,
        task: 30,
        act: act,
        assignee: to,
        note: nil,
        builders: []
      })
    end

    {events, s} = assign.(s, "30.2", "resident:#{@lily}")

    assert [%E.ActivityAssigned{}, %E.ReviewWaived{act: "30.2", from: "30.1"}] =
             Enum.take(events, 2)

    # 30.4 is taken from her before it is ready: not waived when it opens.
    {_e, s} = assign.(s, "30.4", "resident:#{@scarlett}")
    {events, s} = decide(s, "30.3", scarlett(), "approved")
    refute Enum.any?(events, &match?(%E.ReviewWaived{}, &1))
    assert view(s, "30.4") == :ready
  end

  describe "a merge's review" do
    defp merge_task do
      fold(
        %QueueTask{},
        opened([
          [review("30.1", "resident:#{@scarlett}", %{artifact: @pr})],
          [
            review("30.2", "witness:#{@h}", %{
              artifact: @pr,
              destination: "staging",
              action: "merge"
            })
          ],
          [
            %{
              id: "30.3",
              name: "Release",
              type: "release",
              assignee: "witness:#{@h}",
              artifact: @pr,
              destination: "main"
            }
          ]
        ])
      )
    end

    test "waived, it waits on its merge with no pin, and whatever merges into staging settles it" do
      {_e, s} = decide(merge_task(), "30.1", scarlett(), "approved")
      {events, s} = decide(s, "30.2", andrew(), "waived")

      assert [%E.ReviewWaived{awaiting: true}] = events

      assert %{
               status: "active",
               awaiting_merge: true,
               approved_pin: nil,
               waived_by: "witness:" <> _
             } =
               s.acts["30.2"]

      # The release has not opened: the merge has not happened.
      assert s.acts["30.3"].status == "pending"

      settle = %C.SettleMerge{
        actor: Actor.new(:job, "brain_merge_watch"),
        at: @at,
        id: @h,
        task: 30,
        act: "30.2",
        sha: "abc0001",
        base: "staging"
      }

      assert {[%E.MergeSettled{}, %E.ReleaseAwaited{act: "30.3"}], _s} = run(s, settle)
    end

    test "platform settlement refuses an undecided review and accepts its own waiver" do
      {_e, s} = decide(merge_task(), "30.1", scarlett(), "approved")

      settle = %C.SettleAutoMerge{
        actor: Actor.new(:job, "brain_auto_merge"),
        at: @at,
        id: @h,
        task: 30,
        act: "30.2",
        sha: "feed601",
        gate: "signed off by 30.2, waived by the witness"
      }

      assert {{:error, %{site: :sunna_queue_merge_not_awaited}}, ^s} = run(s, settle)
      {_events, s} = decide(s, "30.2", andrew(), "waived")

      assert {[
                %E.MergedByPlatform{gate: "signed off by 30.2, waived by the witness", pr: @pr},
                %E.ReleaseAwaited{}
              ], s2} =
               run(s, settle)

      {_, marked} = mark_move(s, "mark", %{"question" => "Why?"})
      {[%E.MarkChanged{}], held} = run(marked, settle)

      assert {[%E.MarkChanged{}, %E.MergedByPlatform{gate: gate}, %E.ReleaseAwaited{}], _} =
               mark_move(held, "mark_answer", %{"answer" => "proceed", "note" => "yes"})

      assert gate == settle.gate

      assert s2.acts["30.2"].status == "done"

      assert {{:error, %{site: :sunna_queue_auto_merge_not_yours}}, _} =
               run(s, %{settle | actor: andrew()})
    end

    # sunna/queue#61 example 28 (sunna/queue#59): a merge a mark kept, on a
    # task that also waits, settles at the mark's answer; what follows it
    # happens once, when the last of the two lifts, in either order.
    test "61 example 28: a mark and a wait: the merge settles at the answer, and the release waits on both, once" do
      other = %{opened([[review("31.1", "witness:#{@h}")]]) | number: 31, slug: "other"}
      {_e, s} = decide(fold(merge_task(), other), "30.1", scarlett(), "approved")
      {_e, s} = decide(s, "30.2", andrew(), "waived")

      wait = %C.SetTaskWait{
        actor: andrew(),
        at: @at,
        id: @h,
        task: 30,
        on: 31,
        reason: "needs it",
        spin_off: false,
        waits: %{known: [30, 31], waits: %{}}
      }

      clear = %C.ClearTaskWait{
        actor: andrew(),
        at: @at,
        id: @h,
        task: 30,
        on: 31,
        how: "done",
        note: nil
      }

      settle = %C.SettleMerge{
        actor: Actor.new(:job, "brain_merge_watch"),
        at: @at,
        id: @h,
        task: 30,
        act: "30.2",
        sha: "abc0001",
        base: "staging"
      }

      proceed = &mark_move(&1, "mark_answer", %{"answer" => "proceed", "note" => "yes"})
      kinds = fn events -> Enum.map(events, & &1.__struct__) end

      {_e, s} = run(s, wait)
      {_e, s} = mark_move(s, "mark", %{"question" => "Why?"})
      {[%E.MarkChanged{}], kept} = run(s, settle)

      # The wait clears first: the clearing only; the answer settles the
      # merge and opens the release, once.
      {events, s1} = run(kept, clear)
      assert kinds.(events) == [E.TaskWaitCleared]
      {events, s1} = proceed.(s1)
      assert Enum.count(events, &match?(%E.MergeSettled{}, &1)) == 1
      assert Enum.count(events, &match?(%E.ReleaseAwaited{act: "30.3"}, &1)) == 1
      assert s1.acts["30.2"].status == "done"

      # The mark is answered first: the merge settles, the release waits on
      # the wait; the clearing then opens it, once.
      {events, s2} = proceed.(kept)
      assert Enum.count(events, &match?(%E.MergeSettled{}, &1)) == 1
      refute Enum.any?(events, &match?(%E.ReleaseAwaited{}, &1))
      assert s2.acts["30.3"].status == "pending"
      {events, _s2} = run(s2, clear)
      assert Enum.count(events, &match?(%E.ReleaseAwaited{act: "30.3"}, &1)) == 1
    end

    test "a held line is recorded once while it stays the same" do
      {_e, s} = decide(merge_task(), "30.1", scarlett(), "approved")

      hold = %C.HoldAutoMerge{
        actor: Actor.new(:job, "brain_auto_merge"),
        at: @at,
        id: @h,
        task: 30,
        act: "30.2",
        kind: "ci_pending",
        line: "Waiting on CI: 1 pending, 0 failed."
      }

      assert {[%E.AutoMergeHeld{}], s} = run(s, hold)
      assert {[], _s} = run(s, hold)
    end
  end

  describe "waived ahead, from the task, and taken back (sunna#184)" do
    defp stand(s, by),
      do: run(s, %C.StandWaiver{actor: by, at: @at, id: @h, task: 30, note: nil})

    defp unwaive(s, act, by),
      do: run(s, %C.WithdrawWaiver{actor: by, at: @at, id: @h, task: 30, act: act, note: nil})

    test "a review still pending is waived ahead: her standing waiver stands from it, her ready ones go now and it goes when ready" do
      {events, s} = decide(reviews(), "30.4", lily(), "waived")

      assert [%E.WaiverStood{act: "30.4", by: "resident:" <> @lily} | waived] = events
      assert Enum.map(waived, & &1.act) == ["30.1", "30.3"]
      assert Enum.all?(waived, &(&1.from == "30.4"))
      assert view(s, "30.4") == :waiting
      assert %{("resident:" <> @lily) => "30.4"} = s.tasks[30].waivers

      {_e, s} = decide(s, "30.2", scarlett(), "approved")
      assert %{status: "done", waived_from: "30.4"} = s.acts["30.4"]
    end

    test "waived ahead is refused in front of a gated step, and for another's review" do
      s =
        fold(
          %QueueTask{},
          opened([
            [review("30.1", "resident:#{@scarlett}")],
            [review("30.2", "resident:#{@lily}", %{destination: "house", action: "publish"})],
            [
              %{
                id: "30.3",
                name: "Publish",
                type: "publish",
                assignee: "resident:#{@lily}",
                artifact: "design",
                destination: "house"
              }
            ]
          ])
        )

      assert {{:error, %{site: :sunna_queue_waive_ahead_gated}}, _} =
               decide(s, "30.2", lily(), "waived")

      assert {{:error, %{site: :sunna_queue_waive_not_reviewer}}, _} =
               decide(s, "30.2", scarlett(), "waived")
    end

    test "waive all my reviews, from the task: hers now and each as it becomes ready; another's wait" do
      {[%E.WaiverStood{act: nil} | waived], s} = stand(reviews(), lily())

      assert Enum.map(waived, & &1.act) == ["30.1", "30.3"]
      assert Enum.all?(waived, &(&1.from == "task"))
      assert view(s, "30.2") == :ready
      assert %{("resident:" <> @lily) => "task"} = s.tasks[30].waivers

      {_e, s} = decide(s, "30.2", scarlett(), "approved")
      assert %{status: "done", waived_from: "task"} = s.acts["30.4"]
    end

    test "unwaive: a waived review opens again for her, and her standing waiver goes with it" do
      {_e, s} = decide(reviews(), "30.1", lily(), "waived", waive_rest: true)
      assert s.acts["30.3"].waived_from == "30.1"

      # 30.3, after it, was waived under it: 30.1 cannot open under it.
      assert {{:error, %{site: :sunna_queue_unwaive_moved_on, details: details}}, _} =
               unwaive(s, "30.1", lily())

      assert details[:moved] == ["30.3"]

      {events, s} = unwaive(s, "30.3", lily())

      assert [%E.WaiverWithdrawn{by: "resident:" <> @lily}, %E.ActivityReopened{act: "30.3"}] =
               events

      assert %{status: "pending", waived_by: nil} = s.acts["30.3"]
      assert view(s, "30.3") == :ready
      assert s.tasks[30].waivers == %{}

      # Waived again, it goes again.
      {[%E.ReviewWaived{act: "30.3"} | _], _s} = decide(s, "30.3", lily(), "waived")
    end

    test "unwaive a review waived ahead withdraws the standing waiver alone" do
      {_e, s} = decide(reviews(), "30.4", lily(), "waived")
      {events, s} = unwaive(s, "30.4", lily())

      assert [%E.WaiverWithdrawn{act: "30.4"}] = events
      assert s.tasks[30].waivers == %{}
      assert view(s, "30.4") == :waiting
    end

    test "unwaive is the reviewer's alone, of a review that is waived" do
      {_e, s} = decide(reviews(), "30.1", lily(), "waived")

      assert {{:error, %{site: :sunna_queue_waive_not_reviewer}}, _} =
               unwaive(s, "30.1", andrew())

      assert {{:error, %{site: :sunna_queue_unwaive_not_waived}}, _} =
               unwaive(s, "30.2", scarlett())
    end

    test "unwaive all, from the task: her standing waiver withdrawn, or refused when she holds none" do
      assert {{:error, %{site: :sunna_queue_unwaive_none}}, _} = unwaive(reviews(), nil, lily())

      {_e, s} = stand(reviews(), lily())
      {[%E.WaiverWithdrawn{act: nil}], s} = unwaive(s, nil, lily())
      assert s.tasks[30].waivers == %{}
      # What it waived stays waived.
      assert s.acts["30.1"].waived_by == "resident:" <> @lily
    end

    test "the page reads who holds one off the history" do
      rows = [
        %{what: "standing waiver", outcome: "resident:a"},
        %{what: "decided", outcome: "approved"},
        %{what: "standing waiver", outcome: "resident:b"},
        %{what: "standing waiver withdrawn", outcome: "resident:a"}
      ]

      assert Reads.waivers(rows) == ["resident:b"]
    end
  end
end

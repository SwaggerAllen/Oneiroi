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
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.QueueCommands, as: C
  alias Oneiroi.Sunna.QueueGraph, as: G
  alias Oneiroi.Sunna.QueueTask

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

  test "a decided review is not waived again, and one not ready is not waived" do
    {_e, s} = decide(reviews(), "30.1", lily(), "approved")

    assert {{:error, %{site: :sunna_queue_activity_not_live}}, _} =
             decide(s, "30.1", lily(), "waived")

    assert {{:error, %{site: :sunna_queue_activity_not_live}}, _} =
             decide(reviews(), "30.4", lily(), "waived")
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

    test "the platform's merge settles it, approved, waived or undecided, naming the gate" do
      {_e, s} = decide(merge_task(), "30.1", scarlett(), "approved")

      settle = %C.SettleAutoMerge{
        actor: Actor.new(:job, "brain_auto_merge"),
        at: @at,
        id: @h,
        task: 30,
        act: "30.2",
        sha: "feed601",
        gate: "approved by Scarlett"
      }

      assert {[%E.MergedByPlatform{gate: "approved by Scarlett", pr: @pr}, %E.ReleaseAwaited{}],
              s2} =
               run(s, settle)

      assert s2.acts["30.2"].status == "done"

      assert {{:error, %{site: :sunna_queue_auto_merge_not_yours}}, _} =
               run(s, %{settle | actor: andrew()})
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
end

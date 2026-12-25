defmodule Oneiroi.Sunna.QueueAsBuiltTest do
  @moduledoc """
  The as-built layer on the task's aggregate alone (sunna#155): the
  author's as-built review beside the witness's PR review naming staging
  (sunna#161). Neither settles the other; a refusal from either sends the
  work back to the implement and reopens the other, an approval waiting
  on its merge included; the release behind them opens only when both
  are done, and is the platform's to settle.
  """
  use ExUnit.Case, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Sunna.Commands.Queue, as: C
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.Queue.Task, as: QueueTask
  @h "household"
  @at ~U[2026-12-05 12:00:00.000000Z]
  @pr "github:pr/501"

  defp andrew, do: Actor.new(:witness, @h)
  defp lily, do: Actor.new(:resident, "lily")

  defp opened do
    %E.TaskOpened{
      actor: andrew(),
      at: @at,
      id: @h,
      number: 23,
      project: "p",
      slug: "flow",
      title: "Flow",
      outcome: "built",
      owner: "resident:lily",
      index: "tasks/p/flow.md",
      template: "doc-to-pr",
      layers: [
        [
          %{
            id: "23.7",
            name: "Implement",
            type: "implement",
            assignee: "coder:lily",
            artifact: @pr
          }
        ],
        [
          %{
            id: "23.8",
            name: "As-built review",
            type: "review",
            assignee: "resident:lily",
            artifact: @pr,
            throwback: "23.7"
          },
          %{
            id: "23.9",
            name: "PR review",
            type: "review",
            assignee: "witness:#{@h}",
            artifact: @pr,
            destination: "staging",
            action: "merge",
            throwback: "23.7"
          }
        ],
        [
          %{
            id: "23.10",
            name: "Release",
            type: "release",
            assignee: "witness:#{@h}",
            artifact: @pr,
            destination: "main"
          }
        ]
      ],
      start_layer: 0,
      links: []
    }
  end

  defp fold(s, events), do: Enum.reduce(List.wrap(events), s, &QueueTask.apply(&2, &1))

  defp run(s, command) do
    case QueueTask.execute(s, command) do
      {:error, _} = refused -> {refused, s}
      events -> {events, fold(s, events)}
    end
  end

  defp built do
    s = fold(%QueueTask{}, opened())

    {_e, s} =
      run(s, %C.FinishActivity{
        actor: lily(),
        at: @at,
        id: @h,
        task: 23,
        act: "23.7",
        result: @pr,
        note: "built"
      })

    s
  end

  defp decide(s, act, by, outcome),
    do:
      run(s, %C.DecideReview{
        actor: by,
        at: @at,
        id: @h,
        task: 23,
        act: act,
        outcome: outcome,
        pin: "feed501",
        note: outcome
      })

  test "the as-built review settles on approval; the PR review waits on its merge; the release opens after both" do
    {events, s} = decide(built(), "23.8", lily(), "approved")
    refute Enum.any?(events, &match?(%E.MergeAwaited{}, &1))
    assert s.acts["23.8"].status == "done"

    {events, s} = decide(s, "23.9", andrew(), "approved")
    assert Enum.any?(events, &match?(%E.MergeAwaited{}, &1))
    refute Enum.any?(events, &match?(%E.ReleaseAwaited{}, &1))
    assert s.acts["23.10"].status == "pending"

    {events, s} =
      run(s, %C.SettleMerge{
        actor: Actor.new(:job, "brain_merge_watch"),
        at: @at,
        id: @h,
        task: 23,
        act: "23.9",
        sha: "feed501"
      })

    assert [%E.MergeSettled{}, %E.ReleaseAwaited{act: "23.10"}] = events
    refute Enum.any?(events, &match?(%E.TaskCompleted{}, &1))
    assert %{status: "active", awaiting_release: true} = s.acts["23.10"]

    # A person never settles it.
    assert {{:error, %{site: :sunna_queue_release_settle_not_yours}}, _s} =
             run(s, %C.SettleRelease{
               actor: andrew(),
               at: @at,
               id: @h,
               task: 23,
               act: "23.10",
               sha: "x"
             })

    {events, _s} =
      run(s, %C.SettleRelease{
        actor: Actor.new(:job, "brain_merge_watch"),
        at: @at,
        id: @h,
        task: 23,
        act: "23.10",
        sha: "5ta9e01"
      })

    assert [%E.ReleaseSettled{sha: "5ta9e01"}, %E.TaskCompleted{}] = events
  end

  test "the PR review's refusal sends the work back to the implement and reopens the as-built review" do
    {_e, s} = decide(built(), "23.8", lily(), "approved")
    {events, s} = decide(s, "23.9", andrew(), "changes")
    assert [%E.ReviewDecided{returned: returned}] = List.wrap(events)
    assert Enum.sort(returned) == ["23.7", "23.8"]
    assert s.acts["23.7"].status == "pending"
    assert s.acts["23.8"].status == "pending"
  end

  test "the as-built review's refusal sends the work back and reopens the PR review waiting on its merge" do
    {_e, s} = decide(built(), "23.9", andrew(), "approved")
    assert s.acts["23.9"].awaiting_merge
    {events, s} = decide(s, "23.8", lily(), "declined")
    assert [%E.ReviewDecided{returned: returned}] = List.wrap(events)
    assert Enum.sort(returned) == ["23.7", "23.9"]
    assert %{status: "pending", awaiting_merge: false, approved_pin: nil} = s.acts["23.9"]
  end
end

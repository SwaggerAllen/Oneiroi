defmodule Oneiroi.Sunna.QueueMergeReviewTest do
  @moduledoc """
  A merge's review on the task's aggregate alone, in the shape task #12
  was left in (2026-12-04): 12.7, a review letting a merge to main, named
  a design document, was approved, and waited on a merge that could never
  come. Approving it again is refused, naming the check (sunna#140); a
  pull request attached settles it at the head read then (sunna#139); a
  refusal goes back to the throwback, or to the activity named, and is
  refused by name only when it has neither (sunna#142).
  """
  use ExUnit.Case, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Sunna.Events.Queue, as: E
  alias Oneiroi.Sunna.QueueCommands, as: C
  alias Oneiroi.Sunna.QueueTask

  @h "household"
  @at ~U[2026-12-04 12:00:00.000000Z]
  @doc_cite "lily:design/db-access-consent.md"

  defp witness, do: Actor.new(:witness, @h)

  defp fold(events), do: Enum.reduce(List.wrap(events), %QueueTask{}, &QueueTask.apply(&2, &1))

  defp opened(review) do
    %E.TaskOpened{
      actor: witness(),
      at: @at,
      id: @h,
      number: 12,
      project: "p",
      slug: "db",
      title: "db-access consent build",
      outcome: "built",
      owner: "witness:#{@h}",
      index: "tasks/p/db.md",
      template: nil,
      layers: [
        [
          %{
            id: "12.6",
            name: "Build it",
            type: "implement",
            assignee: "witness:#{@h}",
            artifact: @doc_cite
          }
        ],
        [
          Map.merge(
            %{
              id: "12.7",
              name: "PR review",
              type: "review",
              slot: "pr",
              assignee: "witness:#{@h}",
              artifact: @doc_cite,
              destination: "main",
              action: "merge"
            },
            review
          )
        ]
      ],
      start_layer: 0,
      links: []
    }
  end

  defp built(review \\ %{throwback: "12.6"}),
    do: [
      opened(review),
      %E.ActivityDone{
        actor: witness(),
        at: @at,
        id: @h,
        task: 12,
        act: "12.6",
        pin: nil,
        result: nil,
        note: nil
      }
    ]

  # 12.7 as production holds it: approved at the document's pin, waiting.
  defp stuck do
    built() ++
      [
        %E.ReviewDecided{
          actor: witness(),
          at: @at,
          id: @h,
          task: 12,
          act: "12.7",
          outcome: "approved",
          pin: "d0c0000",
          return_to: nil,
          withhold: false,
          returned: [],
          skipped: [],
          note: "ship"
        },
        %E.MergeAwaited{actor: witness(), at: @at, id: @h, task: 12, act: "12.7", pin: "d0c0000"}
      ]
  end

  defp decide(s, attrs) do
    QueueTask.execute(
      s,
      struct(
        C.DecideReview,
        Map.merge(
          %{
            actor: witness(),
            at: @at,
            id: @h,
            task: 12,
            act: "12.7",
            pin: "d0c0000",
            head: nil,
            note: "a note"
          },
          attrs
        )
      )
    )
  end

  defp attach(s, artifact, head, actor \\ witness()),
    do:
      QueueTask.execute(s, %C.AttachPr{
        actor: actor,
        at: @at,
        id: @h,
        task: 12,
        act: "12.7",
        artifact: artifact,
        head: head
      })

  test "approving a merge's review that names no pull request is refused before anything is recorded" do
    s = fold(built())

    assert {:error, %{kind: :sunna_queue_pr_required, site: :sunna_queue_decide_not_a_pr} = e} =
             decide(s, %{outcome: "approved"})

    assert e.details[:named] =~ "12.7 lets a pull request merge, and #{@doc_cite} is not one"
    assert e.remedy =~ "attach the PR first"

    # Approved already in the old way, it is refused again, not recorded a fifth time.
    assert {:error, %{kind: :sunna_queue_pr_required}} =
             decide(fold(stuck()), %{outcome: "approved"})
  end

  test "a pull request attached to the stuck review replaces the document and settles at the head read then" do
    s = fold(stuck())
    assert %{awaiting_merge: true, approved_pin: "d0c0000"} = s.acts["12.7"]

    assert {:error, %{kind: :sunna_queue_pr_required, site: :sunna_queue_attach_pr_invalid}} =
             attach(s, "lily:design/other.md", nil)

    assert {:error, %{kind: :sunna_queue_not_a_merge_review}} =
             QueueTask.execute(s, %C.AttachPr{
               actor: witness(),
               at: @at,
               id: @h,
               task: 12,
               act: "12.6",
               artifact: "github:pr/179",
               head: nil
             })

    # Approved, it is the owner's, a witness's or the reviewer's to attach.
    stranger = Actor.new(:resident, "someone")

    assert {:error, %{kind: :sunna_queue_not_yours}} =
             attach(s, "github:pr/179", "abc1234", stranger)

    assert %E.PrAttached{from: @doc_cite, to: "github:pr/179", acts: ["12.7"], pin: "abc1234"} =
             attached = attach(s, "github:pr/179", "abc1234")

    s = QueueTask.apply(s, attached)

    assert %{artifact: "github:pr/179", approved_pin: "abc1234", awaiting_merge: true} =
             s.acts["12.7"]

    # The build keeps the document it read.
    assert s.acts["12.6"].artifact == @doc_cite

    # The same again is nothing.
    assert [] = attach(s, "github:pr/179", "abc1234")

    settle = %C.SettleMerge{
      actor: Actor.new(:job, "brain_merge_watch"),
      at: @at,
      id: @h,
      task: 12,
      act: "12.7",
      sha: "abc1234"
    }

    assert [%E.MergeSettled{}, %E.TaskCompleted{}] = QueueTask.execute(s, settle)
  end

  test "before the decision, the build's holder attaches its pull request, and the open slot goes with it" do
    s =
      fold([
        opened(%{artifact: "slot:pr", throwback: "12.6"})
        |> Map.update!(:layers, fn [[build], [review]] ->
          [
            [%{build | assignee: "claude-code:lily"}],
            [review],
            [
              %{
                id: "12.8",
                name: "Merge",
                type: "merge",
                assignee: "witness:#{@h}",
                artifact: "slot:pr"
              }
            ]
          ]
        end)
      ])

    lily = Actor.new(:resident, "lily")

    assert %E.PrAttached{acts: ["12.7", "12.8"], pin: nil} =
             attach(s, "github:pr/179", "abc1234", lily)
  end

  test "a refusal goes back to the throwback, or to the activity named; with neither it is refused by name" do
    s = fold(stuck())

    assert %E.ReviewDecided{outcome: "declined", return_to: "12.6", returned: ["12.6"]} =
             declined = decide(s, %{outcome: "declined"})

    s = QueueTask.apply(s, declined)
    assert %{status: "pending", approved_pin: nil, awaiting_merge: false} = s.acts["12.7"]
    assert %{status: "pending"} = s.acts["12.6"]

    bare = fold(built(%{throwback: nil}))

    assert {:error, %{kind: :sunna_queue_return_required, site: :sunna_queue_decide_return} = e} =
             decide(bare, %{outcome: "changes"})

    assert e.details[:named] == "12.7 has no throwback and none was named; it can go back to 12.6"

    assert {:error, %{site: :sunna_queue_decide_return_not_earlier}} =
             decide(bare, %{outcome: "changes", return_to: "12.9"})

    assert %E.ReviewDecided{return_to: "12.6", returned: ["12.6"]} =
             decide(bare, %{outcome: "changes", return_to: "12.6"})
  end
end

defmodule Oneiroi.Janus.Projectors.Threads do
  @moduledoc """
  The workspace's threads (janus#54): every event of a step, and every
  word said in one, folded into `janus_thread_entry` in the store's
  order. A step's event is the platform's line (`Workspace.line/2`, each
  party a `{{party}}` named when read), never an artifact's words; a
  remark, a pass and a turn are their speaker's; the room's posts are its
  judges', the judges-only thread. A panel event belongs to the gate
  standing open when it is folded.
  """
  use Oneiroi.Projection, name: "janus_threads"

  import Ecto.Query, only: [from: 2]

  alias Ecto.Multi
  alias Oneiroi.Janus.Events, as: Events
  alias Oneiroi.Janus.Store.{Succession, ThreadEntry}
  alias Oneiroi.Janus.Workspace

  fold(%Events.Forked{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.EnvelopeSet{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.PoolModelAdded{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.PoolModelRemoved{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.StepFinished{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.QuestionAdded{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.QuestionProposed{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.QuestionAccepted{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.QuestionDeclined{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.QuestionRemoved{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.QuestionsOpened{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.QuestionsReopened{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.C0Selected{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.C0Proposed{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.C0Accepted{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.C0Declined{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.C0Removed{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.DayShapeSet{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.C0Frozen{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.C0Unfrozen{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.ScreeningStarted{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.ReadyMarked{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.SeatWaived{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.MarksLapsed{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.JudgeInvited{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.JudgeJoined{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.JudgeLeft{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.JudgeRemoved{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.DeliberationOpened{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.RoundStarted{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.RoomPosted{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.RecommendationDrafted{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.Endorsed{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.CloseCalled{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.DeliberationClosed{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.WorkspaceRemarked{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.WorkspaceSkipped{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.TurnGiven{} = e, metadata, fn multi -> entry(multi, e, metadata) end)

  defp entry(multi, e, metadata) do
    Multi.run(multi, :thread_entry, fn repo, _changes ->
      case row_for(e) do
        nil -> {:ok, :none}
        %{} = attrs -> insert(repo, e, metadata, attrs)
      end
    end)
  end

  defp insert(repo, e, metadata, attrs) do
    step =
      case attrs.step do
        "gate" -> gate(repo, e)
        step -> step
      end

    repo.insert(
      struct(
        ThreadEntry,
        Map.merge(attrs, %{
          resident_id: e.id,
          episode: e.episode,
          step: step,
          seq: Map.get(metadata, :event_number, 0),
          at: e.at
        })
      ),
      on_conflict: :nothing,
      conflict_target: [:resident_id, :seq]
    )
  end

  defp row_for(%Events.WorkspaceRemarked{} = e),
    do: %{
      step: e.step,
      kind: "remark",
      event: "WorkspaceRemarked",
      party: by(e.actor),
      text: e.text
    }

  defp row_for(%Events.WorkspaceSkipped{} = e),
    do: %{
      step: e.step,
      kind: "skip",
      event: "WorkspaceSkipped",
      party: by(e.actor),
      text: "passed"
    }

  defp row_for(%Events.TurnGiven{} = e),
    do: %{
      step: e.step,
      kind: "turn",
      event: "TurnGiven",
      party: by(e.actor),
      text: e.text,
      to_party: e.to,
      private: e.private == true
    }

  defp row_for(%Events.RoomPosted{} = e),
    do: %{
      step: "deliberation",
      kind: "room",
      event: "RoomPosted",
      party: e.party,
      text: e.text || e.act
    }

  defp row_for(e) do
    with step when is_binary(step) <- Workspace.step_of(e, :unread),
         text when is_binary(text) <- Workspace.line(e, &"{{#{&1}}}") do
      %{
        step: step,
        kind: "event",
        event: e.__struct__ |> Module.split() |> List.last(),
        party: by(e.actor),
        text: text
      }
    else
      _none -> nil
    end
  end

  # A panel event's step: the gate standing open as it lands.
  defp gate(repo, e) do
    case repo.one(
           from(s in Succession,
             where: s.resident_id == ^e.id and s.episode == ^e.episode,
             select: s.questions_done_at
           )
         ) do
      %DateTime{} -> "c0"
      _open -> "questions"
    end
  end

  defp by(%{kind: kind, id: id}), do: "#{kind}:#{id}"
  defp by(_actor), do: nil
end

defmodule Oneiroi.Janus.Workspace.Projectors.Threads do
  @moduledoc """
  The workspace's threads (janus#54): every event of a step, and every
  word said in one, folded into `janus_thread_entry` in the store's
  order. A step's event is the platform's line (`Service.line/2`, each
  party a `{{party}}` named when read), never an artifact's words; a
  remark, a pass and a turn are their speaker's; the room's posts are its
  judges', the judges-only thread, with each turn that ended unspent
  (janus#122): closed by its window, or her wake over with nothing done. A panel event belongs to the gate
  standing open when it is folded.
  """
  use Oneiroi.Projection, name: "janus_threads"

  import Ecto.Query, only: [from: 2]

  alias Ecto.Multi
  alias Oneiroi.Gaia
  alias Oneiroi.Janus.Events, as: Events
  alias Oneiroi.Janus.Store.{Succession, ThreadEntry}
  alias Oneiroi.Janus.Workspace.Roster
  alias Oneiroi.Janus.Workspace.Service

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
  fold(%Events.RoomCorrected{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.RoomTurnEnded{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.RecommendationDrafted{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.Endorsed{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.CloseCalled{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.DeliberationClosed{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.WorkspaceRemarked{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.WorkspaceSkipped{} = e, metadata, fn multi -> entry(multi, e, metadata) end)
  fold(%Events.TurnGiven{} = e, metadata, fn multi -> entry(multi, e, metadata) end)

  # A step's entry is its workspace's while that is open (janus#104): the
  # step thread there is written by `Oneiroi.Janus.Workspace.StepThreads`, and this
  # table keeps the room, a succession with no workspace, and what came
  # before, read beside the workspace's entries by their place.
  defp entry(multi, e, metadata) do
    Multi.run(multi, :thread_entry, fn repo, _changes ->
      case row_for(e) do
        nil -> {:ok, :none}
        %{} = attrs -> kept(repo, e, metadata, attrs)
      end
    end)
  end

  defp kept(repo, e, metadata, %{step: "deliberation"} = attrs),
    do: insert(repo, e, metadata, attrs)

  # A private turn's words are the giver's and the named one's alone:
  # never in the repository the roster reads, so kept here (janus#104).
  defp kept(repo, e, metadata, %{kind: "turn", private: true} = attrs),
    do: insert(repo, e, metadata, attrs)

  defp kept(repo, e, metadata, attrs),
    do: if(in_workspace?(e), do: {:ok, :none}, else: insert(repo, e, metadata, attrs))

  defp in_workspace?(e) do
    case Gaia.workspace(Roster.workspace_id(e.id, e.episode)) do
      %{state: "open"} -> true
      _none -> false
    end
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

  @doc false
  # The entry an event makes in its thread, or nil (janus#54): the
  # projection's rows and the workspace's step threads' (janus#104).
  def row_for(%Events.WorkspaceRemarked{} = e),
    do: %{
      step: e.step,
      kind: "remark",
      event: "WorkspaceRemarked",
      party: by(e.actor),
      text: e.text
    }

  def row_for(%Events.WorkspaceSkipped{} = e),
    do: %{
      step: e.step,
      kind: "skip",
      event: "WorkspaceSkipped",
      party: by(e.actor),
      text: "passed"
    }

  def row_for(%Events.TurnGiven{} = e),
    do: %{
      step: e.step,
      kind: "turn",
      event: "TurnGiven",
      party: by(e.actor),
      text: e.text,
      to_party: e.to,
      private: e.private == true
    }

  def row_for(%Events.RoomPosted{} = e),
    do: %{
      step: "deliberation",
      kind: "room",
      event: "RoomPosted",
      party: e.party,
      text: e.text || e.act
    }

  # A correction is the room's own entry (janus#121): what it corrects
  # and its three statements, the original's entry untouched.
  def row_for(%Events.RoomCorrected{} = e),
    do: %{
      step: "deliberation",
      kind: "correction",
      event: "RoomCorrected",
      party: e.party,
      text:
        "Correction (post ##{e.number}) of " <>
          Enum.join(
            Enum.reject(
              [
                e.post && "post ##{e.post}",
                e.draft && "draft #{e.draft}",
                e.run && "their judgment of question #{e.question}, answer #{e.letter}"
              ],
              &is_nil/1
            ),
            " and "
          ) <>
          ". Wrong claim: #{e.claim} Evidence: #{e.evidence} Consequence: #{e.consequence}"
    }

  # A turn that ended unspent (janus#122): `expiry` when its window
  # closed it (a loss), `unspent` when her wake ended with nothing done
  # in the room; a pass is her own `skip` post, never either of these.
  def row_for(%Events.RoomTurnEnded{how: "expired"} = e),
    do: %{
      step: "deliberation",
      kind: "expiry",
      event: "RoomTurnEnded",
      party: e.party,
      text: "turn #{e.turn} (round #{e.round}) closed at its window before anything was posted"
    }

  def row_for(%Events.RoomTurnEnded{} = e),
    do: %{
      step: "deliberation",
      kind: "unspent",
      event: "RoomTurnEnded",
      party: e.party,
      text: "turn #{e.turn} (round #{e.round}) ended with nothing done in the room"
    }

  def row_for(e) do
    with step when is_binary(step) <- Service.step_of(e, :unread),
         text when is_binary(text) <- Service.line(e, &"{{#{&1}}}") do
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
  @doc false
  def gate(repo, e) do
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

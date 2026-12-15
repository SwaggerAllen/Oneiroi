defmodule Oneiroi.Gaia.Projectors.Rounds do
  @moduledoc "Folds a space's round-robin threads (gaia#53, #64) into a row a thread and a row a turn, a single turn's among them (gaia#65)."
  use Oneiroi.Projection, name: "gaia_rounds"

  import Ecto.Query, only: [from: 2]

  alias Ecto.Multi
  alias Oneiroi.Gaia.Events
  alias Oneiroi.Gaia.Store.{RoundFailing, RoundThread, RoundTurn}

  fold(%Events.RoundStarted{} = e, _metadata, fn multi ->
    thread(multi, e,
      round: e.round,
      order: e.order,
      stopped: false,
      live_turn: nil,
      stop_reason: nil
    )
  end)

  fold(%Events.RoundTurnIssued{} = e, _metadata, fn multi ->
    multi
    |> Multi.insert(
      :turn,
      %RoundTurn{
        household_id: e.id,
        turn_id: e.turn_id,
        thread: e.thread,
        round: e.round,
        resident_id: e.resident_id,
        issued_at: e.at,
        expires_at: e.expires_at
      },
      on_conflict: :nothing,
      conflict_target: [:household_id, :turn_id]
    )
    |> thread(e, live_turn: e.turn_id)
  end)

  # A single turn (gaia#65): its row, marked direct; no thread's live
  # turn, which is its round's alone.
  fold(%Events.DirectTurnIssued{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :turn,
      %RoundTurn{
        household_id: e.id,
        turn_id: e.turn_id,
        thread: e.thread,
        round: 0,
        resident_id: e.resident_id,
        issued_at: e.at,
        expires_at: e.expires_at,
        direct: true
      },
      on_conflict: :nothing,
      conflict_target: [:household_id, :turn_id]
    )
  end)

  fold(%Events.RoundTurnSpent{} = e, _metadata, fn multi ->
    multi
    |> Multi.update_all(
      :spent,
      # oneiroi:allow projector_scope: the household's id is unique across the store, and a thread or turn is within it
      from(t in RoundTurn, where: t.household_id == ^e.id and t.turn_id == ^e.turn_id),
      set: [outcome: e.outcome, spent_at: e.at] ++ failed(e.failed)
    )
    |> Multi.update_all(
      :unlive,
      # oneiroi:allow projector_scope: the household's id is unique across the store, and a thread or turn is within it
      from(t in RoundThread,
        where: t.household_id == ^e.id and t.thread == ^e.thread and t.live_turn == ^e.turn_id
      ),
      set: [live_turn: nil, changed_at: e.at]
    )
  end)

  # Her wake's end after the window closed the turn (brain#149): what it
  # composed, kept on the turn.
  fold(%Events.RoundWakeEndedLate{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      :late,
      # oneiroi:allow projector_scope: the household's id is unique across the store, and a thread or turn is within it
      from(t in RoundTurn, where: t.household_id == ^e.id and t.turn_id == ^e.turn_id),
      set: [wake_ended_at: e.at, kept: e.kept, kept_ref: e.ref] ++ failed(e.failed)
    )
  end)

  # A failed round turn of hers counted, and her suspension (gaia#78):
  # a row a resident of the space while anything counts.
  fold(%Events.RoundWakeFailureCounted{} = e, _metadata, fn multi ->
    failing(multi, e, failures: e.failures)
  end)

  fold(%Events.RoundsResidentSuspended{} = e, _metadata, fn multi ->
    failing(multi, e, failures: e.failures, suspended_at: e.at)
  end)

  fold(%Events.RoundFailuresReset{} = e, _metadata, fn multi ->
    Multi.delete_all(
      multi,
      :reset,
      from(f in RoundFailing, where: f.household_id == ^e.id and f.resident_id == ^e.resident_id)
    )
  end)

  fold(%Events.RoundKeptAnswerPosted{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      :kept_posted,
      # oneiroi:allow projector_scope: the household's id is unique across the store, and a thread or turn is within it
      from(t in RoundTurn, where: t.household_id == ^e.id and t.turn_id == ^e.turn_id),
      set: [kept_posted: e.number, kept_posted_at: e.at]
    )
  end)

  fold(%Events.RoundsStopped{} = e, _metadata, fn multi ->
    thread(multi, e, stopped: true, live_turn: nil, stop_reason: e.reason)
  end)

  fold(%Events.RoundsOptedOut{} = e, _metadata, fn multi ->
    multi
    |> thread(e, [])
    |> Multi.update_all(
      :optout,
      # oneiroi:allow projector_scope: the household's id is unique across the store, and a thread or turn is within it
      from(t in RoundThread,
        where: t.household_id == ^e.id and t.thread == ^e.thread,
        update: [
          set: [
            optout: fragment("array_append(?, ?)", t.optout, type(^e.resident_id, :binary_id))
          ]
        ]
      ),
      []
    )
  end)

  fold(%Events.RoundsOptedIn{} = e, _metadata, fn multi ->
    Multi.update_all(
      multi,
      :optin,
      # oneiroi:allow projector_scope: the household's id is unique across the store, and a thread or turn is within it
      from(t in RoundThread,
        where: t.household_id == ^e.id and t.thread == ^e.thread,
        update: [
          set: [
            optout: fragment("array_remove(?, ?)", t.optout, type(^e.resident_id, :binary_id))
          ]
        ]
      ),
      []
    )
  end)

  # A wake's failure on its turn's row (gaia#78): stage, kind, reason.
  defp failed(%{} = f),
    do: [
      failed_stage: f["stage"] || f[:stage],
      failed_kind: f["kind"] || f[:kind],
      failed_reason: f["reason"] || f[:reason]
    ]

  defp failed(_none), do: []

  defp failing(multi, e, set) do
    Multi.insert(
      multi,
      :failing,
      struct(
        RoundFailing,
        [household_id: e.id, resident_id: e.resident_id, changed_at: e.at] ++ set
      ),
      on_conflict: [set: Keyword.put(set, :changed_at, e.at)],
      conflict_target: [:household_id, :resident_id]
    )
  end

  # The thread's row, made on its first event, the given fields set.
  defp thread(multi, e, set) do
    Multi.insert(
      multi,
      {:thread, System.unique_integer()},
      struct(
        RoundThread,
        [
          household_id: e.id,
          thread: e.thread,
          round: 0,
          order: [],
          optout: [],
          stopped: false,
          changed_at: e.at
        ] ++
          set
      ),
      on_conflict: [set: Keyword.put(set, :changed_at, e.at)],
      conflict_target: [:household_id, :thread]
    )
  end
end

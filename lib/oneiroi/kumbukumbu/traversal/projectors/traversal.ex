defmodule Oneiroi.Kumbukumbu.Traversal.Projectors.Traversal do
  @moduledoc "Folds the traversal runs (kumbukumbu#151, #155): each run, its turn, and its record."
  # New to the log (conventions §16, apsu#39): eventual, from :current.
  # The stream is new with it, so there is nothing before to seed.
  use Oneiroi.Projection,
    name: "kumbukumbu_traversal",
    consistency: :eventual,
    start_from: :current

  alias Ecto.Multi
  alias Oneiroi.Kumbukumbu.Events
  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Kumbukumbu.MemoryStore.{SplatDefault, TraversalRun}

  fold(%Events.TraversalRecorded{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :run,
      %TraversalRun{
        resident_id: e.id,
        number: e.number,
        session_key: e.session_key,
        turn_ref: e.turn_ref,
        origin: e.origin,
        expression: e.expression,
        refused: e.refused,
        continues: e.continues,
        record: e.record,
        by: by(e.actor),
        at: e.at
      },
      on_conflict: :nothing
    )
  end)

  # Her default expression (brain/bookmarks#2): the latest she set, with
  # who set it and when; cleared, the row goes.
  fold(%Events.SplatDefaultSet{branches: nil} = e, _metadata, fn multi ->
    Multi.delete_all(
      multi,
      :splat_default,
      from(d in SplatDefault, where: d.resident_id == ^e.id)
    )
  end)

  fold(%Events.SplatDefaultSet{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :splat_default,
      %SplatDefault{resident_id: e.id, branches: e.branches, by: by(e.actor), at: e.at},
      on_conflict: {:replace, [:branches, :by, :at]},
      conflict_target: [:resident_id]
    )
  end)

  defp by(%{kind: kind}), do: to_string(kind)
  defp by(%{"kind" => kind}), do: to_string(kind)
  defp by(_none), do: nil
end

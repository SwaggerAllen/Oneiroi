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
  alias Oneiroi.Kumbukumbu.MemoryStore.TraversalRun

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

  defp by(%{kind: kind}), do: to_string(kind)
  defp by(%{"kind" => kind}), do: to_string(kind)
  defp by(_none), do: nil
end

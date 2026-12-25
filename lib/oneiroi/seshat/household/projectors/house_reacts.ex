defmodule Oneiroi.Seshat.Household.Projectors.HouseReacts do
  @moduledoc "Folds the household's reacts ledger (seshat#160): each react, and each author's told-marker (brain#189)."
  # New to the log (conventions §16, apsu#39): eventual, from :current.
  # The stream is new with it, so there is nothing before to seed.
  use Oneiroi.Projection,
    name: "seshat_house_reacts",
    consistency: :eventual,
    start_from: :current

  alias Ecto.Multi
  alias Oneiroi.Seshat.Events
  alias Oneiroi.Seshat.Store.HouseReact
  alias Oneiroi.Seshat.Store.HouseReactTold

  fold(%Events.HouseReacted{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :react,
      %HouseReact{
        household_id: e.id,
        number: e.number,
        thread: e.thread,
        thread_title: e.thread_title,
        post: to_string(e.post),
        post_by_id: e.post_by_id,
        glyph: e.glyph,
        by_id: e.by_id,
        by_kind: e.by_kind,
        by_name: e.by_name,
        reacted_at: e.at
      },
      on_conflict: :nothing
    )
  end)

  # The marker only rises: an older telling never lowers it.
  fold(%Events.HouseReactsTold{} = e, _metadata, fn multi ->
    Multi.insert(
      multi,
      :told,
      %HouseReactTold{
        household_id: e.id,
        author_id: e.author_id,
        through: e.through,
        told_at: e.at,
        told_in: e.session_key
      },
      on_conflict: [set: [through: e.through, told_at: e.at, told_in: e.session_key]],
      conflict_target: [:household_id, :author_id],
      returning: false
    )
  end)
end

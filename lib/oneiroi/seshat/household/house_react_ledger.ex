defmodule Oneiroi.Seshat.Household.HouseReactLedger do
  @moduledoc """
  A household's reacts on its house threads' posts (seshat#160), on
  `household-reacts-<household_id>`: the household's own ledger, outside
  every resident's stream, so a succession neither forks nor re-appends
  it. Numbers are dense and increasing. A repeat (the same sender,
  thread, post and normalized glyph) records nothing; the service under
  the house's write lock answers it with the first's number, and this is
  the backstop. The told-marker is per author and only rises
  (brain#189).
  """

  alias Oneiroi.Seshat.Commands
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Events

  defstruct next: 1, seen: %{}, told: %{}

  def execute(%__MODULE__{}, %Commands.ReactInHouse{actor: %{kind: k}})
      when k not in [:witness, :resident],
      do: {:error, Error.new(:seshat_house_react_member, :seshat_house_react_ledger_party)}

  def execute(%__MODULE__{} = s, %Commands.ReactInHouse{} = c) do
    if Map.has_key?(s.seen, key(c.actor.id, c)),
      do: [],
      else: %Events.HouseReacted{
        actor: c.actor,
        at: c.at,
        id: c.id,
        number: s.next,
        thread: c.thread,
        thread_title: c.thread_title,
        post: c.post,
        post_by_id: c.post_by_id,
        glyph: c.glyph,
        by_id: c.actor.id,
        by_kind: to_string(c.actor.kind),
        by_name: c.by_name
      }
  end

  def execute(%__MODULE__{} = s, %Commands.TellHouseReacts{} = c) do
    if c.through <= Map.get(s.told, c.author_id, 0),
      do: [],
      else: %Events.HouseReactsTold{
        actor: c.actor,
        at: c.at,
        id: c.id,
        author_id: c.author_id,
        through: c.through,
        session_key: c.session_key
      }
  end

  def apply(%__MODULE__{} = s, %Events.HouseReacted{} = e),
    do: %{s | next: e.number + 1, seen: Map.put(s.seen, key(e.by_id, e), e.number)}

  def apply(%__MODULE__{} = s, %Events.HouseReactsTold{} = e),
    do: %{s | told: Map.update(s.told, e.author_id, e.through, &max(&1, e.through))}

  defp key(by, r), do: Enum.join([by, r.thread, r.post, r.glyph], "\n")
end

defmodule Oneiroi.Brain.NeedsYou.Queue do
  @moduledoc """
  The house queue (sunna#80, brain#161): what needs the witness now,
  sunna#191's first group and nothing that comes later (brain#174): his
  activities ready or active in an open layer, his open questions among
  them, a review only while it can be decided (one approved and awaiting
  its merge is the platform's), in a task that waits on nothing
  (sunna#144), as the bell's backlog section, in the queue's one order
  (sunna#143) with each one's place in words: the scheduled ones, then
  those whose backlog entry is closed, marked not scheduled. A step of a
  later layer is never listed, counted or pushed.

  The first group is read here from the queue's activities
  (`Sunna.queue_first_group/1`); the waiting view's own `now` group
  (sunna#191) is the same set, and this reads it once that read is the
  queue's one.

  The section is the house's: the same on every resident's bell in the
  household. A step rings once (brain#112): `about.rings` is true on the
  bell of the resident who owns its task, or, for a task the witness
  owns, on the household's first resident's, and the push and the
  check-in count read only those.
  """
  @behaviour Oneiroi.Brain.NeedsYou.Source

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Brain.NeedsYou.Entry
  alias Oneiroi.Gaia
  alias Oneiroi.Sunna

  @doc "The entry kind."
  @spec kind() :: String.t()
  def kind, do: "activity"

  @doc "The bell's section these entries make (brain#161)."
  @spec section() :: String.t()
  def section, do: "backlog"

  @impl true
  def stages, do: [%{kind: kind(), screen: "queue"}]

  @impl true
  def entries(resident_id) do
    with {:ok, %{account_id: account_id}} when is_binary(account_id) <-
           AgathosDaimon.fetch(resident_id),
         %{id: household_id, members: members} <- Gaia.resident_household(resident_id) do
      residents = for m <- members, m.kind == "resident", do: "resident:#{m.id}"
      me = "resident:#{resident_id}"
      first? = List.first(residents) == me

      order =
        household_id
        |> Sunna.queue_activities(%{who: "witness:#{account_id}", views: ["ready", "active"]})
        |> Sunna.queue_first_group()
        |> Sunna.queue_order()

      for c <- order.scheduled ++ order.not_scheduled do
        %Entry{
          kind: kind(),
          ref: c.act,
          since: c.ready_at || c.updated_at,
          screen: "queue",
          section: section(),
          about: %{
            task: c.task,
            task_title: c.task_title,
            project: c.project,
            type: c.type,
            artifact: c.artifact,
            # Why the platform has not merged this review's pull request
            # into staging yet (sunna#182), or nil.
            merge_gate: Map.get(c, :merge_gate),
            subject: "#{String.capitalize(c.type)} · #{c.task_title}",
            place: c.explanation,
            rings: c.owner == me or (first? and c.owner not in residents)
          }
        }
      end
    else
      _none -> []
    end
  end

  @doc "Whether an entry rings this resident's bell (brain#112): every entry but a house entry, a backlog step or a task's notice (brain#174), another resident's bell rings for."
  @spec rings?(map()) :: boolean()
  def rings?(%{kind: kind, about: %{rings: false}}) when kind in ["activity", "task_post"],
    do: false

  def rings?(_entry), do: true
end

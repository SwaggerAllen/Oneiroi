defmodule Oneiroi.Brain.NeedsYou.TaskPosts do
  @moduledoc """
  A post or platform line that wakes the witness on a task (sunna#189,
  #190; the witness's answer to 50.18): a notice on his bell, pushed by
  the bell's push like any new entry (brain#77), and never counted toward
  its badge (brain#174). One entry a task, its newest notice, and only
  while he can act on that task now, sunna#191's first group holding a
  step of his there; once he has acted it leaves.

  The section is the house's, as the backlog's is (brain#161): the same
  on every resident's bell in the household, ringing on one (the task
  owner's, or for a task the witness owns, the household's first
  resident's), so the push sends it once.
  """
  @behaviour Oneiroi.Brain.NeedsYou.Source

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Brain.NeedsYou.Entry
  alias Oneiroi.Gaia
  alias Oneiroi.Sunna

  @doc "The entry kind."
  @spec kind() :: String.t()
  def kind, do: "task_post"

  @impl true
  def stages, do: [%{kind: kind(), screen: "work"}]

  @impl true
  def entries(resident_id) do
    with {:ok, %{account_id: account_id}} when is_binary(account_id) <-
           AgathosDaimon.fetch(resident_id),
         %{id: household_id, members: members} <- Gaia.resident_household(resident_id),
         {:ok, ^household_id} <-
           Oneiroi.Seshat.household_participation(Oneiroi.Actor.new(:witness, account_id)) do
      residents = for m <- members, m.kind == "resident", do: "resident:#{m.id}"
      me = "resident:#{resident_id}"
      first? = List.first(residents) == me
      owners = owners(household_id)

      for n <- Sunna.queue_witness_notices(household_id, account_id) do
        owner = Map.get(owners, n.task)

        %Entry{
          kind: kind(),
          ref: "#{n.task}:#{n.ref}",
          since: n.at,
          screen: "work",
          counted: false,
          about:
            %{
              task: n.task,
              kind: n.kind,
              thread: n.about["thread"],
              reply: n.about["reply"],
              poster: n.about["poster"],
              line: n.about["line"],
              act: n.about["act"],
              rings: owner == me or (first? and owner not in residents)
            }
            |> Map.reject(fn {_key, value} -> is_nil(value) end)
        }
      end
    else
      _none -> []
    end
  end

  defp owners(household_id),
    do: Map.new(Sunna.queue_tasks(household_id), &{&1.number, &1.owner})
end

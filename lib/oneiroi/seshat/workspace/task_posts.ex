defmodule Oneiroi.Seshat.Workspace.TaskPosts do
  @moduledoc """
  A house task's posts since an instant, read off the house's read model
  (seshat#162) for the summary at the head of a task session's turn
  (sunna/work#4): how many new posts there are and in which of the
  task's threads, and whether a member posted in a thread since. Reads
  only, under `Scope.platform/1` by name: the caller is the platform's
  work line, which reads no words.
  """

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Store.HousePost
  alias Oneiroi.Seshat.Store.HouseThread

  @space "household"

  @doc "The task's threads with posts after `since`: `[%{thread, count}]`, by thread."
  @spec since(String.t(), pos_integer(), DateTime.t()) :: [
          %{thread: String.t(), count: pos_integer()}
        ]
  def since(household_id, task, %DateTime{} = since) do
    Scope.platform(fn ->
      threads =
        from(t in HouseThread,
          where: t.space_kind == ^@space and t.space_id == ^household_id and t.task == ^task,
          select: t.path
        )

      Repo.all(
        from(p in HousePost,
          where:
            p.space_kind == ^@space and p.space_id == ^household_id and
              p.thread in subquery(threads) and p.at > ^since,
          group_by: p.thread,
          order_by: p.thread,
          select: %{thread: p.thread, count: count(p.path)}
        )
      )
    end)
  end

  @doc "Whether `member` (`<kind>:<id>`) posted in `thread` after `since`."
  @spec posted?(String.t(), String.t(), String.t(), DateTime.t()) :: boolean()
  def posted?(household_id, thread, member, %DateTime{} = since) do
    [kind, id] = String.split(member, ":", parts: 2)

    Scope.platform(fn ->
      Repo.exists?(
        from(p in HousePost,
          where:
            p.space_kind == ^@space and p.space_id == ^household_id and p.thread == ^thread and
              p.at > ^since and (p.by_id == ^id or p.by_id == ^member) and
              (is_nil(p.by_kind) or p.by_kind == ^kind)
        )
      )
    end)
  end
end

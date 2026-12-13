defmodule Oneiroi.Seshat.Household.Writes do
  @moduledoc """
  Every member's write on the house's shelf, read from its files (the
  repository first): each thread's trunk, each reply, each document and
  its last edit, with who, when and what it targets. The gate counts the
  quota from it (seshat#68), the sign-up sheet orders its demands by it
  (gaia#70), and the index reads what changed from it (seshat#154).

  Its public functions are reached through `Oneiroi.Seshat.Household`,
  which carries their docs.
  """

  alias Oneiroi.Seshat.Household.Files

  @doc false
  # A member's posts since an instant: threads and replies, never a vote.
  def posts(writes, member_id, since),
    do:
      Enum.filter(
        writes,
        &(&1.by_id == member_id and &1.kind in ["thread", "reply"] and is_nil(&1.vote) and
            DateTime.compare(&1.at, since) == :gt)
      )

  @doc false
  # Every write on the shelf, read from its files (repo first): each
  # thread's trunk, each reply by a member, each document; who, when,
  # what it targets (the thread, or the document's path), and a vote.
  # The house's alone: a task's threads are Work's (seshat#128), and
  # count in no house unread, quota, beat or mention.
  def writes(view) do
    ids = Files.house_thread_ids(view)
    :ok = Files.warm_threads(view, ids)

    threads =
      for id <- ids,
          thread = "threads/" <> id,
          {:ok, t} <- [Files.load_thread(view, thread)],
          w <- thread_writes(thread, t),
          do: w

    docs = Files.documents(view)

    documents =
      for d <- docs,
          at = instant(d.posted_at),
          at != nil,
          do: %{
            kind: "document",
            target: d.path,
            path: d.path,
            title: d.title,
            by: d.by,
            by_id: d.by_id,
            at: at,
            vote: nil
          }

    # The last edit of each document counts as its editor's write (seshat#82).
    edits =
      for d <- docs,
          at = instant(d.edited_at),
          at != nil,
          do: %{
            kind: "document",
            target: d.path,
            path: d.path,
            title: d.title,
            by: d.edited_by,
            by_id: d.edited_by_id,
            at: at,
            vote: nil
          }

    Enum.filter(threads, & &1.at) ++ documents ++ edits
  end

  @doc false
  # The members' writes in a task's threads and work document threads
  # (seshat#128), which Work's unread counts: each trunk and reply by a
  # member. A platform line and a link line are no member's, so never
  # among them (seshat#130).
  def work_writes(view) do
    ids = Files.work_thread_ids(view)
    :ok = Files.warm_threads(view, ids)

    for id <- ids,
        thread = "threads/" <> id,
        {:ok, t} <- [Files.load_thread(view, thread)],
        w <- thread_writes(thread, t),
        w.at != nil and w.by_id != nil,
        do: w
  end

  defp thread_writes(thread, t) do
    m = t.trunk.meta
    title = m["title"]

    trunk = %{
      kind: "thread",
      target: thread,
      path: thread,
      title: title,
      by: m["by"],
      by_id: m["by_id"],
      at: instant(m["posted_at"]),
      vote: nil
    }

    replies =
      for r <- t.replies, r.meta["by_id"] do
        %{
          kind: "reply",
          target: thread,
          path: r.path,
          title: title,
          by: r.meta["by"],
          by_id: r.meta["by_id"],
          at: instant(r.meta["at"]),
          vote: r.meta["vote"],
          number: r.meta["reply"]
        }
      end

    [trunk | replies]
  end

  defp instant(nil), do: nil

  defp instant(text) do
    case DateTime.from_iso8601(text) do
      {:ok, at, _offset} -> at
      _other -> nil
    end
  end
end

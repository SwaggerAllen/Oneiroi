defmodule Oneiroi.Brain.MergeWatchWorker do
  @moduledoc """
  A pull request's review is its merge (sunna#118; the witness,
  2026-11-27: "the conclusion of the pr review is the merge"). An approved
  review of a PR with no merge step after it waits; each minute this reads
  every one that waits, and settles those whose pull request has merged
  into the branch the review names (brain#164): at the approved head the
  review is done, at another it is blocked. A merge into another branch
  settles nothing.

  Beside them, every release step waiting on main (sunna#161, brain#164):
  once its pull request has merged, this asks GitHub whether the release
  branch contains the commit that merge made, and when it does the step
  is done by the platform with that commit. Not merged, not contained (a
  squashed or rebased release never is) or unreadable, it is left to the
  next minute.

  A poll, with its reason (CLAUDE.md, "pages are pushed to"): the merge
  happens on GitHub, outside Oneiroi, and the platform's token can read
  but not merge, so the platform learns of it only by asking. One read a
  waiting review a minute, two a waiting release, and none when nothing
  waits.

  A cross-tenant job under the platform scope for the lists (conventions
  §12), each settle a command on its own household's queue. Replay-safe:
  a settled review or release no longer waits, and a second settle is
  refused.
  """
  use Oneiroi.Worker, queue: :brain_merge_watch, unique: [period: 30]

  alias Oneiroi.Actor
  alias Oneiroi.Brain.QueueHeads
  alias Oneiroi.Sunna

  @actor Actor.new(:job, "brain_merge_watch")

  def run(_args) do
    Enum.each(Sunna.queue_awaiting_merge(), &settle/1)
    Enum.each(Sunna.queue_awaiting_release(), &release/1)
    :ok
  end

  @doc """
  Settles one waiting review when its pull request has merged into the
  branch the review names; the result of the settle, or
  `:open`/`:unknown`/`{:other_base, base}`.
  """
  def settle(%{household: h, task: task, act: act, artifact: artifact} = review) do
    case QueueHeads.merge(artifact) do
      {:merged, sha, base, _commit} ->
        if into_destination?(Map.get(review, :destination), base),
          do: Sunna.queue_settle_merge(h, task, act, sha, @actor),
          else: {:other_base, base}

      other ->
        other
    end
  end

  @doc """
  Settles one release step when the branch it releases into contains the
  commit that merged its pull request; the result of the settle, or
  `:open`/`:unknown`/`:not_contained`.
  """
  def release(%{household: h, task: task, act: act, artifact: artifact} = step) do
    with {:merged, _head, _base, commit} when is_binary(commit) <- QueueHeads.merge(artifact),
         {:ok, true} <- QueueHeads.contains(artifact, step[:destination] || "main", commit) do
      Sunna.queue_settle_release(h, task, act, commit, @actor)
    else
      {:ok, false} -> :not_contained
      {:merged, _head, _base, nil} -> :unknown
      other -> other
    end
  end

  # A review naming its destination settles only on a merge into that
  # branch; one naming none, or a base that could not be read, as before.
  defp into_destination?(destination, base)
       when is_binary(destination) and is_binary(base),
       do: destination == base

  defp into_destination?(_destination, _base), do: true
end

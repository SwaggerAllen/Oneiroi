defmodule Oneiroi.Seshat.Workspace.HouseCommits do
  @moduledoc """
  A house's or a succession workspace's commit recorded as events
  (seshat#162), the step `Files.commit/4` takes after the commit lands,
  inside the house's lock and before its announce.

  - `bounded/2` refuses, before the commit, a file over
    `SESHAT_HOUSE_FILE_BYTES`, or one that is not UTF-8 text, naming it:
    every event carries one file whole, as JSON, and every subscription
    decodes every event.
  - `parent/1` reads, before the commit, the head it is written on, as
    the space's rows have it; `record/6` carries it, so the aggregate
    moves the head only for a commit written on its head (the head never
    moves back when a late record lands after a later commit).
  - `record/6` dispatches `RecordHouseCommit`, which waits on the read
    model's projection by name (apsu#41). A dispatch that fails leaves the
    commit as the record and asks `HouseCommitWorker` to record it again
    with the same changes; until then the rows are behind the repository,
    never ahead.
  - `redispatch/2` is that job's step, under the house's lock: a file a
    later commit has changed since is left to that commit's own events,
    so a late record never puts an older text over a newer one.

  A resident's own repository (her threads, seshat#106) records nothing.
  It calls no `Household` module, since `Files` calls it.
  """

  import Ecto.Query, only: [from: 2]

  require Logger

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Config
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Commands
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Store.HouseSpace
  alias Oneiroi.Seshat.Workspace.HouseFilesRouter

  # Named as an atom: the worker calls `Files`, which calls this module.
  @worker :"Elixir.Oneiroi.Seshat.Workspace.HouseCommitWorker"

  # A refusal that means the commit's events are there already, or never
  # will be: nothing to record again.
  @settled [:seshat_house_commit_recorded, :seshat_house_files_removed]

  @doc "Whether a repository's commits are recorded: a house's or a succession workspace's."
  @spec recorded?(term()) :: boolean()
  def recorded?({kind, _id}), do: kind in [:household, :workspace]
  def recorded?(_repo), do: false

  @doc """
  `:ok`, or the first file the events cannot carry refused by its path,
  before the commit (seshat#162): one over `SESHAT_HOUSE_FILE_BYTES`, or
  one whose bytes are not UTF-8 text (an event, and the re-record job's
  args, are JSON).
  """
  @spec bounded(term(), list()) :: :ok | {:error, Error.t()}
  def bounded(repo, changes) do
    if recorded?(repo) do
      max = Config.fetch!(:seshat, :house_file_bytes)
      Enum.reduce_while(changes, :ok, fn change, :ok -> carried(change, max) end)
    else
      :ok
    end
  end

  defp carried({:delete, _path, _base}, _max), do: {:cont, :ok}

  defp carried(change, max) do
    path = elem(change, 1)
    text = IO.iodata_to_binary(elem(change, 2))

    cond do
      byte_size(text) > max ->
        {:halt,
         {:error,
          Error.new(:seshat_house_file_too_large, :seshat_house_commits_file_bytes,
            path: path,
            max: max
          )}}

      not String.valid?(text) ->
        {:halt,
         {:error,
          Error.new(:seshat_house_file_not_text, :seshat_house_commits_file_not_text, path: path)}}

      true ->
        {:cont, :ok}
    end
  end

  @doc """
  The head a commit about to land is written on, as the space's rows
  have it (seshat#162): read under the house's lock, before the write,
  so it is the head the aggregate last moved to (or one commit behind
  it, while a record that timed out waiting on the projection still
  folds: that commit then leaves the head, and the next one moves it).
  `nil` for a space with no head, or a repository that records nothing.
  """
  @spec parent(term()) :: String.t() | nil
  def parent({kind, id} = repo) do
    if recorded?(repo) do
      kind = space_kind(kind)

      Scope.platform(fn ->
        Repo.one(
          from(s in HouseSpace,
            where: s.space_kind == ^kind and s.space_id == ^id,
            select: s.head_sha
          )
        )
      end)
    end
  end

  def parent(_repo), do: nil

  @doc """
  Records a landed commit (`sha`) of `changes`, written under the author
  `by` on the head `parent` (`parent/1`), on the space's stream, each path
  in `keep` keeping the revision named there (seshat/workspace#3); `:ok`
  whether it landed now or was handed to the re-dispatch job. Its
  events' actor is the commit's writer, read off its author (`actor/1`).
  """
  @spec record(term(), list(), term(), String.t(), map(), String.t() | nil, map()) :: :ok
  def record(repo, changes, sha, message, by, parent, keep \\ %{})

  def record({kind, id} = repo, changes, sha, message, by, parent, keep) when is_binary(sha) do
    if recorded?(repo) and changes != [] do
      args = %{
        "space_kind" => space_kind(kind),
        "space_id" => id,
        "sha" => sha,
        "parent" => parent,
        "message" => message,
        "actor" => job_actor(actor(by)),
        "changes" => Enum.map(changes, &kept(change(&1), keep))
      }

      case dispatch(args, args["changes"]) do
        :ok -> :ok
        {:error, e} -> again(args, e)
      end
    else
      :ok
    end
  end

  # `{:ok, :nothing}`: no commit landed, nothing to record.
  def record(_repo, _changes, _sha, _message, _by, _parent, _keep), do: :ok

  # A write that keeps its file's revision names it as the file's last
  # commit (seshat/workspace#3); every other write's is the commit's own.
  defp kept(%{"op" => "write", "path" => path} = change, keep) do
    case keep do
      %{^path => rev} when is_binary(rev) -> Map.put(change, "last_commit", rev)
      _moved -> change
    end
  end

  defp kept(change, _keep), do: change

  @doc """
  The actor a commit's author names (seshat#162): a witness's by the id
  in its address, a resident's by the slug in hers
  (`Household.Core.author/2`, `SimaQian.Repos.author/1`); the platform
  for its own renders, and for an author no party is found for.
  """
  @spec actor(map()) :: Actor.t()
  def actor(%{email: email}) when is_binary(email) do
    case String.split(email, "@", parts: 2) do
      [id, "witnesses.oneiroi.invalid"] when id != "" ->
        Actor.new(:witness, id)

      [slug, "residents.oneiroi.invalid"] when slug != "" ->
        case AgathosDaimon.resident_id_by_slug(slug) do
          id when is_binary(id) -> Actor.new(:resident, id)
          nil -> Actor.platform()
        end

      _platform ->
        Actor.platform()
    end
  end

  def actor(_by), do: Actor.platform()

  # The actor as a job's args carry it (JSON), read back by `Actor.from_map/1`.
  defp job_actor(%Actor{kind: kind, id: id}), do: %{"kind" => Atom.to_string(kind), "id" => id}

  defp again(args, e) do
    Logger.warning(
      "seshat: a house commit's events were not recorded; a job records them again",
      Oneiroi.Error.metadata(e)
    )

    case Jobs.enqueue(@worker, args) do
      {:ok, _job} ->
        :ok

      {:error, why} ->
        Logger.error("seshat: a house commit's re-record was not queued: #{inspect(why)}")
        :ok
    end
  end

  @doc """
  The re-dispatch job's step (`args` as `record/6` queued them), given
  the space's files at its head now, `path => blob`: a write still at its
  blob and a removal still absent are recorded; a path changed since is
  the later commit's to record. `:ok` once recorded, or once the space
  has it already.
  """
  @spec redispatch(map(), %{String.t() => String.t()}) :: :ok | {:error, Error.t()}
  def redispatch(args, head) do
    dispatch(args, Enum.filter(args["changes"], &current?(&1, head)))
  end

  defp current?(%{"op" => "write", "path" => p, "blob_sha" => blob}, head),
    do: Map.get(head, p) == blob

  defp current?(%{"op" => "remove", "path" => p}, head), do: not Map.has_key?(head, p)

  defp dispatch(args, changes) do
    %Commands.RecordHouseCommit{
      # The writer's, as `record/6` read it; a job queued before it was
      # carried, the platform's.
      actor: Actor.from_map(args["actor"]) || Actor.platform(),
      at: Clock.now(),
      id: args["space_kind"] <> "-" <> args["space_id"],
      space_kind: args["space_kind"],
      space_id: args["space_id"],
      sha: args["sha"],
      # A job queued before the parent was carried has none: a late
      # record, which never moves the head (unless the space has none).
      parent: args["parent"],
      message: args["message"],
      changes: changes,
      paths: Enum.map(args["changes"], & &1["path"])
    }
    |> HouseFilesRouter.dispatch_sited()
    |> case do
      {:ok, _events} -> :ok
      {:error, %Error{kind: kind}} when kind in @settled -> :ok
      # Recorded, its read copy late: done, and no job records it again
      # (seshat/workspace#2).
      {:error, %Error{cause: :consistency_timeout}} -> :ok
      {:error, _} = failed -> failed
    end
  end

  defp change({:delete, path, _base}), do: %{"op" => "remove", "path" => path}

  defp change(put_or_create) do
    text = IO.iodata_to_binary(elem(put_or_create, 2))

    %{
      "op" => "write",
      "path" => elem(put_or_create, 1),
      "text" => text,
      "blob_sha" => blob_sha(text)
    }
  end

  @doc "A file's git blob sha, as the repository names it (SHA-1, the object format every house repository has)."
  @spec blob_sha(binary()) :: String.t()
  def blob_sha(text),
    do:
      :crypto.hash(:sha, ["blob ", Integer.to_string(byte_size(text)), 0, text])
      |> Base.encode16(case: :lower)

  defp space_kind(:household), do: "household"
  defp space_kind(:workspace), do: "workspace"
end

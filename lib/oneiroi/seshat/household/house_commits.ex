defmodule Oneiroi.Seshat.Household.HouseCommits do
  @moduledoc """
  A house's or a succession workspace's commit recorded as events
  (seshat#162), the step `Files.commit/4` takes after the commit lands,
  inside the house's lock and before its announce.

  - `bounded/2` refuses, before the commit, a file over
    `SESHAT_HOUSE_FILE_BYTES`, or one that is not UTF-8 text, naming it:
    every event carries one file whole, as JSON, and every subscription
    decodes every event.
  - `record/4` dispatches `RecordHouseCommit`, which waits on the read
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

  require Logger

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Config
  alias Oneiroi.Seshat.Commands
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.HouseFilesRouter

  # Named as an atom: the worker calls `Files`, which calls this module.
  @worker :"Elixir.Oneiroi.Seshat.HouseCommitWorker"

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
  Records a landed commit (`sha`) of `changes` on the space's stream;
  `:ok` whether it landed now or was handed to the re-dispatch job.
  """
  @spec record(term(), list(), term(), String.t()) :: :ok
  def record({kind, id} = repo, changes, sha, message) when is_binary(sha) do
    if recorded?(repo) and changes != [] do
      args = %{
        "space_kind" => space_kind(kind),
        "space_id" => id,
        "sha" => sha,
        "message" => message,
        "changes" => Enum.map(changes, &change/1)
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
  def record(_repo, _changes, _sha, _message), do: :ok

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
  The re-dispatch job's step (`args` as `record/4` queued them), given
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
      actor: Actor.platform(),
      at: Clock.now(),
      id: args["space_kind"] <> "-" <> args["space_id"],
      space_kind: args["space_kind"],
      space_id: args["space_id"],
      sha: args["sha"],
      message: args["message"],
      changes: changes,
      paths: Enum.map(args["changes"], & &1["path"])
    }
    |> HouseFilesRouter.dispatch_sited()
    |> case do
      {:ok, _events} -> :ok
      {:error, %Error{kind: kind}} when kind in @settled -> :ok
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

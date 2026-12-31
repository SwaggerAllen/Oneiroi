defmodule Oneiroi.Seshat.Workspace.ModelImport do
  @moduledoc """
  A space's one-time import into the read model (seshat#163), one space
  at a time on the `seshat_house_model` queue, off the boot path and off
  every request.

  - `import_space/1`, under the house's lock, reads the repository's tree
    at its head and its blobs once (in batches, each bounded as
    sima-qian#90 bounds them) and records each file as a
    `HouseFileWritten` event and the import's close as `HouseImported`,
    which the projection folds like any other. An empty repository is
    imported as empty. Each shelf document and post also carries the commit that
    last changed it, one history read per unit at the import, so a
    document thread's draft (seshat#83) is never the import's head.
  - `enqueue_unimported/0` queues an import for every house and every
    succession workspace not removed that has none, and a refold of the
    units of every house whose units were never folded whole
    (`refold_units/1`, seshat/household#5). An import runs once
    per space, ever: the rows persist, and a space imported is never
    queued again. The queue's sweep runs it (`ModelImportWorker`).

  A file the events cannot carry is left out and logged by its path: one
  over `SESHAT_HOUSE_FILE_BYTES` (seshat#162), or one that is not text.
  Never by replaying a log (apsu#39).
  """

  require Logger

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Config
  alias Oneiroi.Gaia
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Commands
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Store.HouseSpace
  alias Oneiroi.Seshat.Words
  alias Oneiroi.Seshat.Workspace.Files
  alias Oneiroi.Seshat.Workspace.Model
  alias Oneiroi.Seshat.Workspace.Space
  alias Oneiroi.SimaQian

  # The worker by name, not alias: it calls back into this module, and an
  # alias would be the runtime cycle the gate refuses.
  @worker :"Elixir.Oneiroi.Seshat.Workspace.ModelImportWorker"

  # How many blobs one read asks for: the adapter fans each batch out
  # under SIMA_QIAN_BLOB_READS, so a big house is read a batch at a time.
  # A bound, not measured.
  @batch 64

  # The router by name, as `Oneiroi.Router` names every one: it reaches
  # the aggregate, whose events the projection this module reads folds.
  @router :"Elixir.Oneiroi.Seshat.Workspace.HouseFilesRouter"

  # Refusals that mean the import is done, or never will be: a second
  # import (one landed, its dispatch timed out or its fold not yet read),
  # or a space removed since it was queued.
  @settled [:seshat_house_imported, :seshat_house_files_removed]

  @typedoc """
  A file found at the head: its path, its blob, its whole text, and the
  commit that last changed it (a shelf document or post, read once at
  import for its draft or citation; nil for any other file).
  """
  @type found :: %{
          path: String.t(),
          blob_sha: String.t(),
          text: String.t(),
          last_commit: String.t() | nil
        }

  @typedoc "What records an import: the space, the head's sha (nil when empty) and the files."
  @type recorder :: (Space.t(), String.t() | nil, [found()] -> :ok | {:error, term()})

  @doc "Imports a space's files at its head as events, once (seshat#163); `record` is the dispatch (a test passes its own)."
  @spec import_space(Space.t(), recorder()) :: :ok | {:error, term()}
  def import_space(%Space{} = w, record \\ &record/3) do
    if Model.imported?(w) do
      :ok
    else
      # The lock orders it with every write to the space, so the tree, the
      # head and the files are one commit's.
      Files.locked(w, fn view -> import_view(w, view, record) end)
    end
  end

  defp import_view(w, view, record) do
    with {:ok, head} <- SimaQian.repo_head(w.repo),
         {:ok, files} <- found(w, head, view),
         {:ok, files} <- drafts(view, files),
         do: record.(w, head, files)
  end

  # Every file at the head with its text, read a batch at a time; one blob
  # unread and nothing is recorded (the job tries again).
  defp found(_w, nil, _view), do: {:ok, []}

  defp found(w, _head, view) do
    entries = Enum.sort(Files.files(view))

    bytes =
      entries
      |> Enum.map(&elem(&1, 1))
      |> Enum.uniq()
      |> Enum.chunk_every(@batch)
      |> Enum.reduce(%{}, fn shas, read ->
        Map.merge(read, SimaQian.repo_blobs(view.repo, shas))
      end)

    case Enum.reject(entries, fn {_path, sha} -> Map.has_key?(bytes, sha) end) do
      [] ->
        files =
          for {path, sha} <- entries,
              text = Map.fetch!(bytes, sha),
              carried?(w, path, text),
              do: %{path: path, blob_sha: sha, text: text, last_commit: nil}

        {:ok, files}

      [{path, _sha} | _] = unread ->
        {:error,
         Error.new(:seshat_house_import_unread, :seshat_house_model_import_unread,
           path: path,
           count: length(unread)
         )}
    end
  end

  # Each document and post's last commit, one history read a unit, once
  # at the import and never per request: a document thread's
  # `doc_commit` names its draft (seshat#83), which the import's own head
  # is not for a document unedited since. A history unread and nothing is
  # recorded (the job tries again).
  defp drafts(view, files) do
    documents = MapSet.new(Files.document_entries(view), &elem(&1, 1))

    files
    |> Enum.reduce_while({:ok, []}, fn f, {:ok, acc} ->
      case draft(view, documents, f) do
        {:ok, f} -> {:cont, {:ok, [f | acc]}}
        {:error, _} = failed -> {:halt, failed}
      end
    end)
    |> case do
      {:ok, found} -> {:ok, Enum.reverse(found)}
      failed -> failed
    end
  end

  defp draft(view, documents, f) do
    if MapSet.member?(documents, f.path) or Words.post_path?(f.path) do
      # Its content's last commit: one that only classified it moved
      # nothing (seshat/workspace#3).
      case stored(view, f.path) || Files.content_commit(view.repo, f.path) do
        {:ok, sha} when is_binary(sha) -> {:ok, %{f | last_commit: sha}}
        {:ok, nil} -> {:ok, f}
        {:error, _} = failed -> failed
      end
    else
      {:ok, f}
    end
  end

  # The file's last commit as the space's rows recorded it for this blob
  # (seshat/workspace#3), when they hold it: the authoritative revision,
  # never rediscovered from the history.
  defp stored(view, path) do
    case Files.stored_commits(view, [path]) do
      %{^path => sha} -> {:ok, sha}
      _none -> nil
    end
  end

  # One file an event, under the bound, and text Postgres holds.
  defp carried?(w, path, text) do
    cond do
      byte_size(text) > Config.fetch!(:seshat, :house_file_bytes) ->
        left_out(w, path, "over SESHAT_HOUSE_FILE_BYTES (#{byte_size(text)} bytes)")

      not String.valid?(text) or String.contains?(text, <<0>>) ->
        left_out(w, path, "not text")

      true ->
        true
    end
  end

  defp left_out(w, path, why) do
    {kind, id} = Model.space(w)

    Logger.error(
      "seshat: the house model's import of #{kind} #{id} left out #{path}: #{why}",
      component: :seshat,
      error_kind: :seshat_house_import_left_out,
      error_site: :seshat_house_model_import
    )

    false
  end

  @doc false
  # The import as `ImportHouse` on the space's stream, `sha` the head and
  # `files` what was found, keyed as the command's changes are. It waits on
  # no projection (a whole house folded would hold the dispatch past its
  # timeout): a dispatch that failed after its events landed is retried by
  # the job, and the aggregate's refusal of a second import is the import
  # done.
  @spec record(Space.t(), String.t() | nil, [found()]) :: :ok | {:error, term()}
  def record(w, sha, files) do
    {kind, id} = Model.space(w)

    %Commands.ImportHouse{
      actor: Actor.platform(),
      at: Clock.now(),
      id: "#{kind}-#{id}",
      space_kind: kind,
      space_id: id,
      sha: sha,
      files: Enum.map(files, &file/1)
    }
    |> @router.dispatch_sited()
    |> case do
      {:ok, _events} -> :ok
      {:error, %Error{kind: kind}} when kind in @settled -> :ok
      # Recorded, its read copy late: the import is done (seshat/workspace#2).
      {:error, %Error{cause: :consistency_timeout}} -> :ok
      {:error, _} = refused -> refused
    end
  end

  # A document or post's own last commit, else the aggregate's default: the
  # import's sha.
  defp file(%{last_commit: nil} = f),
    do: %{"path" => f.path, "blob_sha" => f.blob_sha, "text" => f.text}

  defp file(f),
    do: %{
      "path" => f.path,
      "blob_sha" => f.blob_sha,
      "text" => f.text,
      "last_commit" => f.last_commit
    }

  @doc "Queues an import for every house and succession workspace not removed and not yet imported, one at a time (seshat#163)."
  @spec enqueue_unimported() :: :ok | {:error, term()}
  def enqueue_unimported do
    imported =
      Scope.platform(fn ->
        Repo.all(
          from(s in HouseSpace,
            where: not is_nil(s.imported_at),
            select: {s.space_kind, s.space_id}
          )
        )
      end)
      |> MapSet.new()

    spaces =
      Enum.map(Gaia.household_ids(), &{"household", &1}) ++
        Enum.map(Gaia.succession_workspace_ids(), &{"workspace", &1})

    spaces
    |> Enum.reject(&MapSet.member?(imported, &1))
    |> Enum.map(&{:import, &1})
    |> Kernel.++(Enum.map(unfolded(), &{:refold, &1}))
    |> Enum.reduce_while(:ok, fn job, :ok ->
      case enqueue(job) do
        {:ok, _job} -> {:cont, :ok}
        {:error, _} = refused -> {:halt, refused}
      end
    end)
  end

  # The houses the model holds whose units were never folded whole
  # (seshat/household#5): those modelled before the units were.
  defp unfolded do
    Scope.platform(fn ->
      Repo.all(
        from(s in HouseSpace,
          where: s.space_kind == "household" and is_nil(s.units_at),
          select: s.space_id
        )
      )
    end)
  end

  @doc """
  A house's units folded again from its read model's rows, recorded as
  `HouseUnitsRefolded` on its stream (seshat/household#5); it waits on
  no projection, as the import does not.
  """
  @spec refold_units(String.t()) :: :ok | {:error, term()}
  def refold_units(id) do
    %Commands.RefoldHouseUnits{
      actor: Actor.platform(),
      at: Clock.now(),
      id: "household-#{id}",
      space_kind: "household",
      space_id: id
    }
    |> @router.dispatch_sited()
    |> case do
      {:ok, _events} -> :ok
      {:error, %Error{kind: :seshat_house_files_removed}} -> :ok
      # Recorded, its read copy late: the refold is done (seshat/workspace#2).
      {:error, %Error{cause: :consistency_timeout}} -> :ok
      {:error, _} = refused -> refused
    end
  end

  # One job a space while one waits or runs.
  defp enqueue({:refold, id}),
    do:
      Jobs.enqueue(@worker, %{"refold" => id},
        unique: [
          period: :infinity,
          keys: [:refold],
          states: [:available, :scheduled, :executing, :retryable]
        ]
      )

  defp enqueue({:import, {kind, id}}),
    do:
      Jobs.enqueue(@worker, %{"space_kind" => kind, "space_id" => id},
        unique: [
          period: :infinity,
          keys: [:space_kind, :space_id],
          states: [:available, :scheduled, :executing, :retryable]
        ]
      )

  @doc "The workspace a queued space names: the house's by its household, a succession's by its registry row; nil when it was removed or is gone."
  @spec workspace(String.t(), String.t()) :: Space.t() | nil
  def workspace("household", id), do: Space.house(id, [], nil, %{})

  def workspace("workspace", id) do
    case Space.succession(id) do
      %Space{state: state} = w when state != "removed" -> w
      _removed_or_gone -> nil
    end
  end
end

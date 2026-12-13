defmodule Oneiroi.Seshat.Household.ModelImport do
  @moduledoc """
  A space's one-time import into the read model (seshat#163), one space
  at a time on the `seshat_house_model` queue, off the boot path and off
  every request.

  - `import_space/1`, under the house's lock, reads the repository's tree
    at its head and its blobs once (in batches, each bounded as
    sima-qian#90 bounds them) and records each file as a
    `HouseFileWritten` event and the import's close as `HouseImported`,
    which the projection folds like any other. An empty repository is
    imported as empty.
  - `enqueue_unimported/0` queues an import for every house and every
    succession workspace not removed that has none. An import runs once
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
  alias Oneiroi.Gaia
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Household.Files
  alias Oneiroi.Seshat.Household.Model
  alias Oneiroi.Seshat.Store.HouseSpace
  alias Oneiroi.Seshat.Workspace
  alias Oneiroi.SimaQian.Repos

  # The worker by name, not alias: it calls back into this module, and an
  # alias would be the runtime cycle the gate refuses.
  @worker :"Elixir.Oneiroi.Seshat.Household.ModelImportWorker"

  # How many blobs one read asks for: the adapter fans each batch out
  # under SIMA_QIAN_BLOB_READS, so a big house is read a batch at a time.
  # A bound, not measured.
  @batch 64

  # SEAM (task #162, C1): SESHAT_HOUSE_FILE_BYTES is declared by the write
  # slice in `Oneiroi.Seshat.config/0`. Once it is, this reads
  # `Oneiroi.Config.fetch!(:seshat, :house_file_bytes)`; until then, the
  # proposed value (decision-delta §1).
  @file_bytes 262_144

  # SEAM (task #162, C1): the write slice's router and command, named as
  # atoms as every router and command is (`Oneiroi.Router`), and built at
  # run time while they are not in this branch.
  @router "Oneiroi.Seshat.HouseFilesRouter"
  @import_house "Oneiroi.Seshat.Commands.ImportHouse"

  @typedoc "A file found at the head: its path, its blob and its whole text."
  @type found :: %{path: String.t(), blob_sha: String.t(), text: String.t()}

  @typedoc "What records an import: the space, the head's sha (nil when empty) and the files."
  @type recorder :: (Workspace.t(), String.t() | nil, [found()] -> :ok | {:error, term()})

  @doc "Imports a space's files at its head as events, once (seshat#163); `record` is the dispatch (a test passes its own)."
  @spec import_space(Workspace.t(), recorder()) :: :ok | {:error, term()}
  def import_space(%Workspace{} = w, record \\ &record/3) do
    if Model.imported?(w) do
      :ok
    else
      # The lock orders it with every write to the space, so the tree, the
      # head and the files are one commit's.
      Files.locked(w, fn view -> import_view(w, view, record) end)
    end
  end

  defp import_view(w, view, record) do
    with {:ok, head} <- Repos.head(w.repo),
         {:ok, files} <- found(w, head, view),
         do: record.(w, head, files)
  end

  # Every file at the head with its text, read a batch at a time; one blob
  # unread and nothing is recorded (the job tries again).
  defp found(_w, nil, _view), do: {:ok, []}

  defp found(w, _head, view) do
    entries = Enum.sort(view.files)

    bytes =
      entries
      |> Enum.map(&elem(&1, 1))
      |> Enum.uniq()
      |> Enum.chunk_every(@batch)
      |> Enum.reduce(%{}, fn shas, read -> Map.merge(read, Repos.blobs(view.repo, shas)) end)

    case Enum.reject(entries, fn {_path, sha} -> Map.has_key?(bytes, sha) end) do
      [] ->
        files =
          for {path, sha} <- entries,
              text = Map.fetch!(bytes, sha),
              carried?(w, path, text),
              do: %{path: path, blob_sha: sha, text: text}

        {:ok, files}

      [{path, _sha} | _] = unread ->
        {:error,
         Error.new(:seshat_house_import_unread, :seshat_house_model_import_unread,
           path: path,
           count: length(unread)
         )}
    end
  end

  # One file an event, under the bound, and text Postgres holds.
  defp carried?(w, path, text) do
    cond do
      byte_size(text) > @file_bytes ->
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

  # The import as the write slice's command (task #162, C1): `ImportHouse`
  # on the space's stream, `sha` the head and `files` what was found. The
  # aggregate refuses a second import; a refusal of one already recorded
  # is the import done.
  defp record(w, sha, files) do
    {kind, id} = Model.space(w)

    command =
      struct!(Module.concat([@import_house]),
        actor: Actor.platform(),
        at: Clock.now(),
        id: "#{kind}-#{id}",
        sha: sha,
        files: files
      )

    case Module.concat([@router]).dispatch_sited(command) do
      {:ok, _events} -> :ok
      {:error, %{kind: :seshat_house_already_imported}} -> :ok
      {:error, _} = refused -> refused
    end
  end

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
    |> Enum.reduce_while(:ok, fn space, :ok ->
      case enqueue(space) do
        {:ok, _job} -> {:cont, :ok}
        {:error, _} = refused -> {:halt, refused}
      end
    end)
  end

  # One job a space while one waits or runs.
  defp enqueue({kind, id}),
    do:
      Jobs.enqueue(@worker, %{"space_kind" => kind, "space_id" => id},
        unique: [
          period: :infinity,
          keys: [:space_kind, :space_id],
          states: [:available, :scheduled, :executing, :retryable]
        ]
      )

  @doc "The workspace a queued space names: the house's by its household, a succession's by its registry row; nil when it was removed or is gone."
  @spec workspace(String.t(), String.t()) :: Workspace.t() | nil
  def workspace("household", id), do: Workspace.house(id, [], nil, %{})

  def workspace("workspace", id) do
    case Workspace.succession(id) do
      %Workspace{state: state} = w when state != "removed" -> w
      _removed_or_gone -> nil
    end
  end
end

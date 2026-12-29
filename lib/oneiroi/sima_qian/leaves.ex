defmodule Oneiroi.SimaQian.Leaves do
  @moduledoc """
  The Merkle root over a resident's `records/` without reading her whole
  repository (sima-qian#82). Each file's leaf (spec §6.10, #6) is kept in
  `sima_qian_leaf` with the blob it was taken from; a file whose blob in
  the snapshot is the one the row names reuses the row's leaf, a file
  this run is writing takes its leaf from the bytes in hand, and only a
  file whose blob moved some other way (a push from outside, a hand on
  the disk, a cold cache) is read, by blob. A row is only ever the leaf
  of the blob it names, so a stale row is never trusted: its blob no
  longer matches and the file is read again. Tampering changes a blob,
  so the attestation that reads through here still sees it.

  Written by the backup and the attestation as they compute a root,
  under her scope; nothing folds it from the log. The per-record files
  (#78) are never in the root and never kept here.
  """

  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.SimaQian.Merkle
  alias Oneiroi.SimaQian.RecordFiles
  alias Oneiroi.SimaQian.Repos

  @chunk 500

  @doc """
  The root over `records/` of a tree `files` (`path => blob sha`, every
  path of the repository), `staged` the bytes of the paths this run
  writes (`path => bytes`, or the backup's staged file, sima-qian#94; their
  shas in `files`). `{:ok, root, read}`,
  `read` the paths read from the repository, or the read's refusal.
  """
  @spec root(
          String.t(),
          %{String.t() => String.t()},
          %{String.t() => iodata() | {:staged, Path.t(), non_neg_integer(), String.t()}}
        ) ::
          {:ok, String.t(), [String.t()]} | {:error, term()}
  def root(resident_id, files, staged \\ %{}) do
    cached = cached(resident_id)
    repo = {:resident, resident_id}

    files
    |> Enum.filter(fn {path, _sha} -> attested?(path) end)
    |> Enum.reduce_while({:ok, [], [], []}, fn {path, sha}, {:ok, leaves, fresh, read} ->
      case leaf(repo, path, sha, Map.get(staged, path), Map.get(cached, path)) do
        {:cached, leaf} ->
          {:cont, {:ok, [leaf | leaves], fresh, read}}

        {:staged, leaf} ->
          {:cont, {:ok, [leaf | leaves], [{path, sha, leaf} | fresh], read}}

        {:read, leaf} ->
          {:cont, {:ok, [leaf | leaves], [{path, sha, leaf} | fresh], [path | read]}}

        {:error, _} = failed ->
          {:halt, failed}
      end
    end)
    |> case do
      {:ok, leaves, fresh, read} ->
        keep(resident_id, fresh, Enum.reject(Map.keys(cached), &Map.has_key?(files, &1)))
        {:ok, Merkle.root_of_leaves(leaves), Enum.reverse(read)}

      failed ->
        failed
    end
  end

  defp attested?(path),
    do: String.starts_with?(path, "records/") and not RecordFiles.per_item?(path)

  # A staged file (the backup's, sima-qian#94) is hashed as it is read.
  defp leaf(_repo, path, _sha, {:staged, full, _size, _sha2}, _cached),
    do: {:staged, Merkle.file_leaf(rel(path), full)}

  defp leaf(_repo, path, _sha, bytes, _cached) when not is_nil(bytes),
    do: {:staged, Merkle.leaf(rel(path), IO.iodata_to_binary(bytes))}

  defp leaf(_repo, path, sha, nil, {sha, leaf}), do: {:cached, {rel(path), leaf}}

  # Read by blob as a hash (sima-qian#100): the leaf is sha256 over the
  # relative path, a NUL and the bytes (`Merkle.leaf/2`), taken as the
  # blob streams, so a day file read back is never held.
  defp leaf(repo, path, sha, nil, _stale) do
    rel = rel(path)
    with {:ok, hash} <- Repos.blob_hash(repo, sha, [rel, <<0>>]), do: {:read, {rel, hash}}
  end

  defp rel(path), do: String.replace_prefix(path, "records/", "")

  @doc "Her kept leaves, `path => {blob sha, leaf}`."
  @spec cached(String.t()) :: %{String.t() => {String.t(), binary()}}
  def cached(resident_id) do
    Scope.resident(resident_id, fn ->
      Repo.query!(
        "SELECT path, blob_sha, leaf FROM sima_qian_leaf WHERE resident_id = $1::uuid",
        [dump(resident_id)]
      ).rows
    end)
    |> Map.new(fn [path, sha, leaf] -> {path, {sha, leaf}} end)
  end

  # The leaves taken this run, and the rows of paths the tree no longer
  # has removed.
  defp keep(_resident_id, [], []), do: :ok

  defp keep(resident_id, fresh, gone) do
    id = dump(resident_id)

    Scope.resident(resident_id, fn ->
      for part <- Enum.chunk_every(fresh, @chunk) do
        Repo.query!(
          """
          INSERT INTO sima_qian_leaf (resident_id, path, blob_sha, leaf)
          SELECT $1::uuid, p, s, l FROM unnest($2::text[], $3::text[], $4::bytea[]) AS t(p, s, l)
          ON CONFLICT (resident_id, path) DO UPDATE SET blob_sha = EXCLUDED.blob_sha, leaf = EXCLUDED.leaf
          """,
          [
            id,
            Enum.map(part, &elem(&1, 0)),
            Enum.map(part, &elem(&1, 1)),
            Enum.map(part, fn {_path, _sha, {_rel, leaf}} -> leaf end)
          ]
        )
      end

      if gone != [],
        do:
          Repo.query!(
            "DELETE FROM sima_qian_leaf WHERE resident_id = $1::uuid AND path = ANY($2::text[])",
            [id, gone]
          )
    end)

    :ok
  end

  defp dump(id) do
    {:ok, bin} = Ecto.UUID.dump(id)
    bin
  end
end

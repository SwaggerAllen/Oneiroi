defmodule Oneiroi.SimaQian.Repos do
  @moduledoc """
  Every repository, read and written through one port (sima-qian#57; the
  witness, 2026-11-16: Gitea the source of truth, its API the only way
  in). A repository is a resident's (`{:resident, id}`), a household's
  (`{:household, id}`) or a succession's workspace's (`{:workspace, id}`,
  sima-qian#75), the workspace's id its Gaia registry row's (gaia#61).

  A write is one commit of several file changes under its author, each
  change carrying the condition it holds under, the compare-and-swap
  Gitea itself enforces:

  - `{:create, path, content}`: only if the path is absent (an append,
    such as a thread's reply, can never overwrite another's);
  - `{:put, path, content, base}`: only if the path's blob is still
    `base` (`nil` for absent), or whatever it is with `:any`;
  - `{:delete, path, base}`: likewise.

  A condition that no longer holds is `sima_qian_repos_conflict`, and the
  caller reads again and retries or refuses; nothing is half-written.
  Two adapters: `Repos.Gitea` in every real build, `Repos.Local` (a git
  repository on disk per repository, the same conditions) in test and
  for a self-hoster without Gitea.
  """

  @type repo ::
          {:resident, String.t()} | {:household, String.t()} | {:workspace, String.t()}
  # A content is bytes, or a staged file (`{:file, path}`, sima-qian#100)
  # an adapter reads as it sends.
  @type content :: iodata() | {:file, Path.t()}
  @type change ::
          {:create, String.t(), content()}
          | {:put, String.t(), content(), String.t() | nil | :any}
          | {:delete, String.t(), String.t() | :any}
  @type author :: %{name: String.t(), email: String.t()}

  alias Oneiroi.Config
  alias Oneiroi.SimaQian.Error
  alias Oneiroi.SimaQian.Repos.Cache

  @platform %{name: "Oneiroi", email: "oneiroi@records.invalid"}

  @doc "The platform's own authorship, for what no member wrote."
  def platform, do: @platform

  @doc """
  Who a commit in a resident's repository is by (sima-qian#52, #57): the
  resident under her name, her witness as her witness, anything else the
  platform. Addresses are placeholders under the platform's name, never
  a person's own.
  """
  def author(%Oneiroi.Actor{kind: :resident, id: id}) do
    case Oneiroi.AgathosDaimon.fetch(id) do
      {:ok, r} -> %{name: r.name, email: "#{r.slug}@residents.oneiroi.invalid"}
      _gone -> @platform
    end
  end

  def author(%Oneiroi.Actor{kind: :witness, id: id}),
    do: %{name: "her witness", email: "#{id}@witnesses.oneiroi.invalid"}

  def author(_actor), do: @platform

  @doc "A file's bytes and its blob, or `sima_qian_repos_absent`."
  def read(repo, path), do: client().read(repo, path)

  @doc "A file's bytes, or nil when it is absent."
  def text(repo, path) do
    case read(repo, path) do
      {:ok, content, _sha} -> content
      _absent -> nil
    end
  end

  @doc "Whether a path holds a file."
  def exists?(repo, path), do: match?({:ok, _, _}, read(repo, path))

  @doc "Every file of the repository at its head: `%{path, sha}`."
  def tree(repo), do: client().tree(repo)

  @doc "The files under `prefix` (a folder, no trailing slash needed), at the head."
  def list(repo, prefix) do
    p = String.trim_trailing(prefix, "/") <> "/"

    with {:ok, files} <- tree(repo),
         do: {:ok, Enum.filter(files, &String.starts_with?(&1.path, p))}
  end

  @doc "One commit of `changes` under `author`; `sima_qian_repos_conflict` when a condition no longer holds."
  def write(_repo, [], _message, _author), do: {:ok, :nothing}

  def write(repo, changes, message, author) do
    client = client()
    client.write(repo, loaded(client, changes), message, author)
  end

  # Gitea streams a staged file (sima-qian#100); the disk's adapter takes
  # its bytes. The path is a file the backup staged under its own
  # directory.
  defp loaded(Oneiroi.SimaQian.Repos.Gitea, changes), do: changes

  # sobelow_skip ["Traversal.FileModule"]
  defp loaded(_client, changes) do
    Enum.map(changes, fn
      {:create, path, {:file, full}} -> {:create, path, File.read!(full)}
      {:put, path, {:file, full}, base} -> {:put, path, File.read!(full), base}
      change -> change
    end)
  end

  @doc """
  A blob's sha256 over `prefix` and its bytes (sima-qian#100): streamed
  where the adapter can, so a large file's leaf never holds the file;
  never cached, since nothing keeps its bytes.
  """
  def blob_hash(repo, sha, prefix) do
    client = client()
    Code.ensure_loaded(client)

    if function_exported?(client, :blob_hash, 3) do
      client.blob_hash(repo, sha, prefix)
    else
      with {:ok, bytes} <- blob(repo, sha), do: {:ok, :crypto.hash(:sha256, [prefix, bytes])}
    end
  end

  @doc """
  Deletes a repository: a succession's fork copy's, which the caller has
  checked (sima-qian#70), or a dry run's workspace at its end
  (sima-qian#75). Never a household's.
  """
  def delete({:resident, _id} = repo), do: client().delete(repo)
  def delete({:workspace, _id} = repo), do: client().delete(repo)

  @doc """
  Archives a real succession's workspace at its end (sima-qian#75): kept
  whole and read as it was, written no more.
  """
  def archive({:workspace, _id} = repo), do: client().archive(repo)

  @doc "Copies `from`'s history whole into `to`, a new repository (sima-qian#74): `{:ok, head}` or `{:ok, nil}` when `from` is empty."
  def copy({:resident, _} = from, {:resident, _} = to), do: client().copy(from, to)

  @doc "Puts `source`'s tree on `target`'s main as one commit on its history (sima-qian#74)."
  def graft({:resident, _} = target, {:resident, _} = source, message, author),
    do: client().graft(target, source, message, author)

  @doc "The repository's history, or a path's, newest first: `%{sha, at, author, subject}`."
  def log(repo, path, limit), do: client().log(repo, path, limit)

  @doc "A succession workspace's repository's log (sima-qian#75), for its queue's heads (sunna#135); named here, the port, as every `{:workspace, _}` repository is."
  def workspace_log(workspace_id, path, limit), do: log({:workspace, workspace_id}, path, limit)

  @doc "The commits that changed `path`, newest first: `%{commit, at, subject, blob}`."
  def history(repo, path, limit), do: client().history(repo, path, limit)

  @doc """
  A blob's bytes by its sha, from the cache when it has them (a blob
  never changes). Held under its repository and its sha (apsu#79): a
  blob read for one tenant is never served to another, even where two
  repositories hold the same bytes.
  """
  def blob(repo, sha) do
    case Cache.get({:blob, repo, sha}) do
      nil ->
        with {:ok, bytes} <- client().blob(repo, sha) do
          Cache.put({:blob, repo, sha}, bytes)
          {:ok, bytes}
        end

      bytes ->
        {:ok, bytes}
    end
  end

  @doc """
  Many blobs' bytes by sha, `%{sha => bytes}` (sima-qian#90): the cache's
  first, the rest read together through the adapter and kept. A blob
  that could not be read is left out.
  """
  def blobs(repo, shas) do
    {hits, misses} =
      shas
      |> Enum.uniq()
      |> Enum.reduce({%{}, []}, fn sha, {hits, misses} ->
        case Cache.get({:blob, repo, sha}) do
          nil -> {hits, [sha | misses]}
          bytes -> {Map.put(hits, sha, bytes), misses}
        end
      end)

    read =
      case misses != [] && client().blobs(repo, misses) do
        {:ok, read} -> read
        _none -> %{}
      end

    Enum.each(read, fn {sha, bytes} -> Cache.put({:blob, repo, sha}, bytes) end)
    Map.merge(hits, read)
  end

  @doc "The repository at its head, `%{path => sha}`: one call, then `at/3` reads from it."
  def snapshot(repo) do
    with {:ok, files} <- tree(repo), do: {:ok, Map.new(files, &{&1.path, &1.sha})}
  end

  @doc "One snapshot and the exact head it was read at, empty before the first commit."
  def snapshot_with_head(repo) do
    with {:ok, files, commit} <- tree_with_head(client(), repo),
         do: {:ok, Map.new(files, &{&1.path, &1.sha}), commit}
  end

  # Gitea locates a repository once for both reads (sima-qian#90).
  defp tree_with_head(adapter, repo) do
    Code.ensure_loaded(adapter)

    if function_exported?(adapter, :tree_with_head, 1),
      do: adapter.tree_with_head(repo),
      else: tree_at_head(adapter, repo)
  end

  defp tree_at_head(adapter, repo) do
    with {:ok, commit} <- adapter.head(repo),
         {:ok, files} <- if(commit, do: adapter.tree_at(repo, commit), else: {:ok, []}),
         do: {:ok, files, commit}
  end

  @doc "The commit `main` is at, nil before the first (sima-qian#61): what a citation pins."
  def head(repo), do: client().head(repo)

  @doc """
  The snapshot as it stood at `commit`, full or short (sima-qian#61): a
  pinned citation reads through it as through `snapshot/1`, the blobs
  from the same cache, since a blob's sha names its bytes at any commit.
  """
  def snapshot_at(repo, commit) do
    if is_binary(commit) and Regex.match?(~r/\A[0-9a-f]{7,40}\z/, commit),
      do:
        with(
          {:ok, files} <- client().tree_at(repo, commit),
          do: {:ok, Map.new(files, &{&1.path, &1.sha})}
        ),
      else: {:error, Error.new(:sima_qian_repos_absent, :sima_qian_repos_commit_invalid)}
  end

  @doc """
  The one commit a short sha names (sima-qian#89): `{:ok, full_sha}` for
  a sha of 7 to 40 hex characters, or refused, naming it, as absent
  (`sima_qian_repos_absent`) when no commit of the repository begins
  with it and as ambiguous (`sima_qian_repos_ambiguous`) when more than
  one does, two refusals and never one for both. Anything not 7 to 40
  lower-case hex characters is absent. `snapshot_at/2` is unchanged.
  """
  def resolve(repo, sha) do
    if is_binary(sha) and Regex.match?(~r/\A[0-9a-f]{7,40}\z/, sha),
      do: client().resolve(repo, sha),
      else:
        {:error,
         Error.new(:sima_qian_repos_absent, :sima_qian_repos_resolve_invalid, sha: inspect(sha))}
  end

  @doc "A file's bytes as they stood at `commit`, full or short; nil when the commit or the file is absent."
  def text_at(repo, commit, path) do
    case snapshot_at(repo, commit) do
      {:ok, files} -> at(repo, files, path)
      _absent -> nil
    end
  end

  @doc """
  Several files' bytes as they stood at one `commit` (sima-qian#93):
  `%{path => bytes}`, the tree read once and the blobs together, a path
  the commit lacks or whose blob could not be read left out; `%{}` when
  the commit is absent.
  """
  def texts_at(repo, commit, paths) do
    case snapshot_at(repo, commit) do
      {:ok, files} ->
        wanted = for path <- Enum.uniq(paths), sha = Map.get(files, path), do: {path, sha}
        read = blobs(repo, Enum.map(wanted, &elem(&1, 1)))
        for {path, sha} <- wanted, Map.has_key?(read, sha), into: %{}, do: {path, read[sha]}

      _absent ->
        %{}
    end
  end

  @doc "A file's bytes in a snapshot, through the cache; nil when the snapshot has no such file."
  def at(repo, snapshot, path) do
    case Map.get(snapshot, path) do
      nil ->
        nil

      sha ->
        case blob(repo, sha) do
          {:ok, bytes} -> bytes
          _failed -> nil
        end
    end
  end

  @doc "The paths in a snapshot under `prefix`, sorted."
  def under(snapshot, prefix) do
    p = String.trim_trailing(prefix, "/") <> "/"
    snapshot |> Map.keys() |> Enum.filter(&String.starts_with?(&1, p)) |> Enum.sort()
  end

  @doc """
  Runs `fun` with this process's repository reads and writes on the disk
  (`Repos.Local`), whatever the platform's adapter: an import assembles a
  resident's repository in a working directory of its own (the clone,
  the seeds, the library's adoption, the fresh history), then commits it
  and sends it to Gitea whole (sima-qian#57). Nothing else uses it.
  """
  def locally(fun) do
    previous = Process.put({__MODULE__, :local}, true)

    try do
      fun.()
    after
      if previous, do: :ok, else: Process.delete({__MODULE__, :local})
    end
  end

  @doc "Whether this process is assembling a repository on the disk (`locally/1`)."
  def local?,
    do: Process.get({__MODULE__, :local}) == true or client() == Oneiroi.SimaQian.Repos.Local

  defp client do
    if Process.get({__MODULE__, :local}) == true,
      do: Oneiroi.SimaQian.Repos.Local,
      else: Config.fetch!(:sima_qian, :repos_client)
  end
end

defmodule Oneiroi.SimaQian.Repos.Adapter do
  @moduledoc """
  What an adapter of the repositories' port answers (sima-qian#57):
  `Repos.Gitea` and `Repos.Local`. Its own module so an adapter depends
  on the contract and never on the port that chooses it.
  """

  alias Oneiroi.SimaQian.Error
  alias Oneiroi.SimaQian.Repos

  @callback read(Repos.repo(), String.t()) :: {:ok, binary(), String.t()} | {:error, term()}
  @callback tree(Repos.repo()) :: {:ok, [%{path: String.t(), sha: String.t()}]} | {:error, term()}
  @callback write(Repos.repo(), [Repos.change()], String.t(), Repos.author()) ::
              {:ok, String.t() | :nothing} | {:error, term()}
  @callback log(Repos.repo(), String.t() | nil, pos_integer()) ::
              {:ok, [map()]} | {:error, term()}
  @callback history(Repos.repo(), String.t(), pos_integer()) :: {:ok, [map()]} | {:error, term()}
  @callback blob(Repos.repo(), String.t()) :: {:ok, binary()} | {:error, term()}
  # Many blobs at once (sima-qian#90): those read, by sha; one that failed
  # is left out, for the caller to read alone or go without.
  @callback blobs(Repos.repo(), [String.t()]) ::
              {:ok, %{String.t() => binary()}} | {:error, term()}
  # A blob's sha256 over `prefix` and its bytes, read without holding
  # them (sima-qian#100); an adapter without it is read whole.
  @callback blob_hash(Repos.repo(), String.t(), binary()) :: {:ok, binary()} | {:error, term()}
  # A listing and the branch head read for it, in one lookup when possible.
  @callback tree_with_head(Repos.repo()) ::
              {:ok, [%{path: String.t(), sha: String.t()}], String.t() | nil} | {:error, term()}
  @optional_callbacks blob_hash: 3, tree_with_head: 1
  # The commit `main` is at, nil before the first (sima-qian#61).
  @callback head(Repos.repo()) :: {:ok, String.t() | nil} | {:error, term()}
  # The tree as it stood at a commit, full or short: `sima_qian_repos_absent`
  # for one the repository never had.
  @callback tree_at(Repos.repo(), String.t()) ::
              {:ok, [%{path: String.t(), sha: String.t()}]} | {:error, term()}

  # The one commit a sha of 7 to 40 lower-case hex characters names
  # (sima-qian#89): its full sha; `sima_qian_repos_absent` when no commit
  # begins with it, `sima_qian_repos_ambiguous` when more than one does.
  @callback resolve(Repos.repo(), String.t()) :: {:ok, String.t()} | {:error, term()}

  # The repository gone (sima-qian#70): only a succession's discarded fork
  # copy is ever deleted, and `Repos.delete/1` refuses anything else.
  @callback delete(Repos.repo()) :: :ok | {:error, term()}
  # A succession's workspace archived at its end (sima-qian#75): kept,
  # every write refused from then on.
  @callback archive(Repos.repo()) :: :ok | {:error, term()}
  # A repository's history whole into a new one, and one repository's tree
  # onto another's main as a commit (sima-qian#74): both by git on disk.
  @callback copy(Repos.repo(), Repos.repo()) :: {:ok, String.t() | nil} | {:error, term()}
  @callback graft(Repos.repo(), Repos.repo(), String.t(), Repos.author()) ::
              {:ok, String.t() | nil} | {:error, term()}

  @doc """
  The one commit of `commits` that `sha` begins (sima-qian#89), as both
  adapters answer it: `{:ok, full}`, or refused, naming the sha, as
  absent when none does and as ambiguous when more than one does.
  """
  @spec one_commit(String.t(), [String.t()]) :: {:ok, String.t()} | {:error, Error.t()}
  def one_commit(sha, commits) do
    case commits |> Enum.uniq() |> Enum.filter(&String.starts_with?(&1, sha)) do
      [full] ->
        {:ok, full}

      [] ->
        {:error, Error.new(:sima_qian_repos_absent, :sima_qian_repos_resolve_absent, sha: sha)}

      many ->
        {:error,
         Error.new(:sima_qian_repos_ambiguous, :sima_qian_repos_resolve_ambiguous,
           sha: sha,
           commits: length(many)
         )}
    end
  end
end

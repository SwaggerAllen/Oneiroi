defmodule Oneiroi.Brain.Queue.QueueHeads do
  @moduledoc """
  An artifact's head as the house queue's first guard reads it at
  execution (sunna#80, lily:design/queue-ia §5): the commit that last
  changed what a citation names. Here and not in the queue, since the
  queue sits below the library and the repositories.

  - `house/<slug>:<kind>/<ref>`: the household repository's last commit
    to that path;
  - `succession/<her slug>-<n>:<kind>/<ref>` (sunna#135): in a
    succession workspace's own queue, that workspace's repository's last
    commit to the path (seshat#116); one naming another workspace, or
    read in the house's queue, has no head here;
  - `<resident>:<kind>/<path>`: that member resident's repository's last
    commit to `<kind>/<path>` (`.md` added when it has no extension), as
    the draft it is: a publication's front-matter commit is none
    (seshat/library#20);
  - a pull request of the platform's own repository
    (`https://github.com/<owner>/<repo>/pull/<n>`): its head commit,
    read through the pull requests port (sunna#113), so a merge is
    checked against the revision its review approved;
  - `github:pr/<n>` (sunna#139) and `github/<owner>/<repo>:pr/<n>`
    (sunna#212), read through the grammar: the same, for the platform's own
    repository by number;
  - anything else (another repository's PR, an external page): nil, no
    head the platform can read, so the pin named at approval stands
    alone.

  - `<resident>:folder/<path>/@<commit>` (sunna/queue#40, seshat/citations#2):
    the latest commit that touched the folder in her repository, whatever
    its pin, so an approval at the folder's commit lapses once any file
    in it changes, as a document's does.

  Any other citation already pinned (`@<commit>`) names its pin, not a head.
  """

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Brain.Queue.Pulls
  alias Oneiroi.Ref
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian
  alias Oneiroi.Sunna

  @doc "The head commit of what `citation` names in this household, or nil."
  @spec head(String.t(), String.t() | nil) :: String.t() | nil
  def head(_household_id, nil), do: nil

  def head(household_id, citation) when is_binary(citation) do
    cond do
      String.starts_with?(citation, "slot:") -> nil
      folder = folder_of(citation) -> folder_head(household_id, folder)
      Ref.pin_of(citation) != nil -> nil
      String.starts_with?(citation, "house/") -> house(household_id, citation)
      String.starts_with?(citation, "succession/") -> succession(household_id, citation)
      pr = pull_of(citation) -> pull(pr)
      true -> resident(household_id, citation)
    end
  end

  @doc """
  The head as a held approval is checked against when it is taken up
  (sunna/queue#7): `{:ok, sha}`; `:none` where the platform reads no head
  for what the citation names (none, a slot, a pinned citation, another
  repository's pull request, an external page), so the pin named at
  approval stands alone; `{:unreadable, why}` where it reads one and the
  read failed, which is never taken for an unmoved head.
  """
  @spec read(String.t(), String.t() | nil) ::
          {:ok, String.t()} | :none | {:unreadable, String.t()}
  def read(_household_id, nil), do: :none

  def read(household_id, citation) when is_binary(citation) do
    cond do
      String.starts_with?(citation, "slot:") -> :none
      Ref.pin_of(citation) != nil -> :none
      String.starts_with?(citation, "house/") -> found(house(household_id, citation), citation)
      String.starts_with?(citation, "succession/") -> succession_read(household_id, citation)
      pr = pull_of(citation) -> pull_read(pr)
      resident_slug?(household_id, citation) -> found(resident(household_id, citation), citation)
      true -> :none
    end
  end

  defp found(sha, _citation) when is_binary(sha), do: {:ok, sha}
  defp found(nil, citation), do: {:unreadable, "no commit could be read for #{citation}"}

  defp succession_read(key, citation) do
    case Seshat.queue_workspace(key) do
      %{kind: :succession, cite_prefix: prefix} when is_binary(prefix) ->
        if String.starts_with?(citation, prefix),
          do: found(succession(key, citation), citation),
          else: :none

      _other ->
        :none
    end
  end

  defp pull_read([_all, repo, number] = pr) do
    case Pulls.head(repo, number) do
      {:ok, sha} -> {:ok, sha}
      :other -> :none
      {:error, e} -> {:unreadable, "pull request #{repo}##{number}'s head: " <> said(e, pr)}
    end
  end

  defp said(%{meaning: meaning}, _pr) when is_binary(meaning), do: meaning
  defp said(_e, [citation, _repo, _number]), do: "#{citation} could not be read"

  @doc "Where a citation points: `:house` (the queue's own workspace, a succession's citation in its own queue among them), `:resident` (a member resident's file) or `:other`, which the platform cannot read."
  @spec place(String.t(), String.t()) :: :house | :resident | :other
  def place(household_id, citation) do
    cond do
      String.starts_with?(citation, "slot:") -> :other
      String.starts_with?(citation, "house/") -> :house
      String.starts_with?(citation, "succession/") -> :house
      resident_slug?(household_id, citation) -> :resident
      true -> :other
    end
  end

  defp resident_slug?(household_id, citation) do
    case String.split(citation, ":", parts: 2) do
      [slug, _rest] -> not is_nil(resident_by_slug(household_id, slug))
      _other -> false
    end
  end

  @doc """
  Whether the pull request a citation names has merged, and at which head
  (sunna#118): `{:merged, sha}`, `:open`, or `:unknown` when the platform
  cannot read it.
  """
  @spec merge_state(String.t() | nil) :: {:merged, String.t()} | :open | :unknown
  def merge_state(citation) when is_binary(citation) do
    with [_all, repo, number] <- pull_of(citation),
         {:ok, %{merged: merged, head: sha}} <- Pulls.merged(repo, number) do
      if merged and is_binary(sha), do: {:merged, sha}, else: :open
    else
      _cannot_read -> :unknown
    end
  end

  def merge_state(_none), do: :unknown

  @doc """
  A pull request's merge as the staging flow reads it (sunna#161,
  brain#164): `{:merged, head, base, merge_commit}` once merged, the head
  it merged at, the branch it merged into and the commit its merge made;
  `:open`; or `:unknown` when the platform cannot read it.
  """
  @spec merge(String.t() | nil) ::
          {:merged, String.t(), String.t() | nil, String.t() | nil} | :open | :unknown
  def merge(citation) when is_binary(citation) do
    with [_all, repo, number] <- pull_of(citation),
         {:ok, %{merged: merged, head: sha} = pr} <- Pulls.merged(repo, number) do
      if merged and is_binary(sha),
        do: {:merged, sha, pr[:base], pr[:merge_commit]},
        else: :open
    else
      _cannot_read -> :unknown
    end
  end

  def merge(_none), do: :unknown

  @doc "The branch a pull request goes into (sunna#161), or nil when it cannot be read."
  @spec base(String.t() | nil) :: String.t() | nil
  def base(citation) when is_binary(citation) do
    with [_all, repo, number] <- pull_of(citation),
         {:ok, %{base: base}} when is_binary(base) <- Pulls.merged(repo, number) do
      base
    else
      _cannot_read -> nil
    end
  end

  def base(_none), do: nil

  @doc """
  The base a pull request's `head` was built on (sunna#200, #204), the
  merge base of it and the pull request's base branch, recorded on an
  approval and on resolve-conflicts' finish; nil where none can be read.
  """
  @spec built_on(String.t() | nil, String.t() | nil) :: String.t() | nil
  def built_on(citation, head) when is_binary(citation) and is_binary(head) do
    with [_all, repo, number] <- pull_of(citation),
         {:ok, sha} when is_binary(sha) <- Pulls.merge_base(repo, number, head) do
      sha
    else
      _cannot_read -> nil
    end
  end

  def built_on(_citation, _head), do: nil

  @doc """
  Whether `branch` of the repository a pull request's citation names
  contains `sha` (brain#164): `{:ok, boolean}`, or `:unknown`.
  """
  @spec contains(String.t(), String.t(), String.t()) :: {:ok, boolean()} | :unknown
  def contains(citation, branch, sha) do
    with [_all, repo, _number] <- pull_of(citation),
         {:ok, contained} <- Pulls.contains(repo, branch, sha) do
      {:ok, contained}
    else
      _cannot_read -> :unknown
    end
  end

  # A pull request a citation names, as `[citation, repo, number]`: by its
  # address, or by number in the platform's own repository (sunna#139).
  defp pull_of(citation) do
    case Pulls.pull_request(citation) do
      {:ok, %{repo: repo, number: number}} -> [citation, repo, Integer.to_string(number)]
      :error -> nil
    end
  end

  defp pull([_all, repo, number]) do
    case Pulls.head(repo, number) do
      {:ok, sha} -> sha
      _other -> nil
    end
  end

  defp house(household_id, citation) do
    with {:ok, %{path: path}} <- Seshat.house_citation(citation),
         {:ok, [%{sha: sha} | _]} <- SimaQian.repo_log({:household, household_id}, path, 1) do
      sha
    else
      _ -> nil
    end
  end

  # A succession workspace's own document, in its own queue: the
  # citation names this workspace (its prefix), and its repository's log
  # gives the head.
  defp succession(key, citation) do
    with %{kind: :succession, cite_prefix: prefix} when is_binary(prefix) <-
           Seshat.queue_workspace(key),
         true <- String.starts_with?(citation, prefix),
         {:ok, %{path: path}} <- Seshat.succession_citation(citation),
         {:ok, [%{sha: sha} | _]} <- SimaQian.workspace_log(key, path, 1) do
      sha
    else
      _ -> nil
    end
  end

  defp resident(household_id, citation) do
    with [slug, rest] <- String.split(citation, ":", parts: 2),
         id when is_binary(id) <- resident_by_slug(household_id, slug),
         {:ok, [%{sha: sha} | _]} <- SimaQian.repo_log({:resident, id}, path(rest), 1) do
      # Her draft at that commit: a publication's front-matter commit is
      # no new draft (seshat/library#20), so it moves no review's head.
      # Kept at the log's own length, so a pin compares as it did.
      case Seshat.published_draft_of(id, path(rest), sha) do
        draft when is_binary(draft) -> String.slice(draft, 0, String.length(sha))
        _ -> sha
      end
    else
      _ -> nil
    end
  end

  # A folder's citation (seshat/citations#2), `<slug>:folder/<path>/@<commit>`:
  # its pin names the commit it was finished at, and its head is the
  # latest commit that touched the folder, so a review approving it at
  # its pin lapses once any file in it changes (sunna/queue#40).
  defp folder_of(citation) do
    case Regex.run(~r/\A([^:\/]+):folder\/(.+?)\/?(?:@[0-9A-Za-z]*)?\z/, citation) do
      [_all, slug, path] -> {slug, path}
      nil -> nil
    end
  end

  defp folder_head(household_id, {slug, path}) do
    with id when is_binary(id) <- resident_by_slug(household_id, slug),
         {:ok, [%{sha: sha} | _]} <- SimaQian.repo_log({:resident, id}, path, 1) do
      sha
    else
      _ -> nil
    end
  end

  @doc "The member resident and the file a resident's citation names, `{id, path}` (`.md` added when it has no extension), or nil."
  @spec resident_file(String.t(), String.t()) :: {String.t(), String.t()} | nil
  def resident_file(household_id, citation) do
    with [slug, rest] <- String.split(citation, ":", parts: 2),
         id when is_binary(id) <- resident_by_slug(household_id, slug) do
      {id, path(rest)}
    else
      _ -> nil
    end
  end

  defp path(rest), do: if(Path.extname(rest) == "", do: rest <> ".md", else: rest)

  # A member resident of the queue's workspace (sunna#135): the house's,
  # or a succession workspace's roster.
  defp resident_by_slug(household_id, slug) do
    Enum.find_value(Sunna.queue_roster(household_id), fn
      %{kind: "resident", id: id} ->
        case AgathosDaimon.fetch(id) do
          {:ok, %{slug: ^slug}} -> id
          _other -> nil
        end

      _witness ->
        nil
    end)
  end
end

defmodule Oneiroi.SimaQian.Git do
  @moduledoc """
  The git port (spec §6.10): the one place the `git` binary is called.
  A provider is a remote URL: a local path for tests and self-hosters, or
  GitHub over HTTPS with a fine-grained token in the URL (plan decision
  5), held in an `Oneiroi.Config.Secret` from the request onward; `git`
  is told never to prompt, so a bad token fails rather than hangs.

  The token never reaches git's arguments (`credentialed/2`). On
  2026-11-01 production's git was missing, `System.cmd` raised, and the
  crash report printed its arguments: the clone URL with Lily's read
  token, into the service log. Arguments are what a crash report, `ps`
  and `/proc` all show, so git is given the URL without its userinfo
  and reads the credential from a file only this process can open.

  Gitea and any other remote by URL need nothing new: a URL is a URL.
  """

  alias Oneiroi.Config.Secret
  alias Oneiroi.SimaQian.Error

  @env [{"GIT_TERMINAL_PROMPT", "0"}]
  @binary "git"
  @identity ["-c", "user.name=Oneiroi", "-c", "user.email=oneiroi@records.invalid"]

  @doc "Makes `dir` a repository on `main` if it is not one."
  @spec ensure_repo(Path.t()) :: :ok | {:error, Error.t()}
  # Sobelow reads a `File` call on a built path as a traversal; every path
  # here is the records root (a setting) under a resident id the platform
  # minted, or a clone this code made under the temp dir. No request
  # value reaches a path in this system.
  # sobelow_skip ["Traversal.FileModule"]
  def ensure_repo(dir) do
    File.mkdir_p!(dir)

    if File.dir?(Path.join(dir, ".git")),
      do: :ok,
      else: with({:ok, _} <- git(dir, ["init", "-q", "-b", "main"]), do: :ok)
  end

  @doc "Makes a bare repository at `path`, for tests and local remotes."
  @spec init_bare(Path.t()) :: :ok | {:error, Error.t()}
  # sobelow_skip ["Traversal.FileModule"]
  def init_bare(path) do
    File.mkdir_p!(path)
    with {:ok, _} <- git(path, ["init", "-q", "--bare", "-b", "main"]), do: :ok
  end

  @doc "Stages `pathspecs` and commits them alone; `{:ok, :nothing}` when nothing changed."
  @spec commit(Path.t(), [String.t()], String.t()) ::
          {:ok, String.t() | :nothing} | {:error, Error.t()}
  def commit(dir, pathspecs, message) do
    with {:ok, _} <- git(dir, ["add", "-A", "--"] ++ pathspecs),
         {:ok, staged} <- git(dir, ["diff", "--cached", "--name-only", "--"] ++ pathspecs) do
      if String.trim(staged) == "",
        do: {:ok, :nothing},
        else: commit_staged(dir, pathspecs, message, [])
    end
  end

  @doc """
  As `commit/3`, under the author named rather than the platform's own
  identity (sima-qian#52): a household write carries its member's name
  in the commit. The committer stays the platform, which ran git.
  """
  @spec commit_as(Path.t(), [String.t()], String.t(), %{name: String.t(), email: String.t()}) ::
          {:ok, String.t() | :nothing} | {:error, Error.t()}
  def commit_as(dir, pathspecs, message, %{name: name, email: email}) do
    with {:ok, _} <- git(dir, ["add", "-A", "--"] ++ pathspecs),
         {:ok, staged} <- git(dir, ["diff", "--cached", "--name-only", "--"] ++ pathspecs) do
      if String.trim(staged) == "",
        do: {:ok, :nothing},
        else: commit_staged(dir, pathspecs, message, ["--author", "#{name} <#{email}>"])
    end
  end

  defp commit_staged(dir, pathspecs, message, author) do
    with {:ok, _} <-
           git(
             dir,
             @identity ++
               ["commit", "-q", "--only"] ++ author ++ ["-m", message, "--"] ++ pathspecs
           ),
         {:ok, sha} <- git(dir, ["rev-parse", "HEAD"]) do
      {:ok, String.trim(sha)}
    end
  end

  @doc "Pushes `main` to `remote`."
  @spec push(Path.t(), String.t() | Secret.t()) :: :ok | {:error, Error.t()}
  def push(dir, remote), do: push(dir, remote, "main")

  @doc """
  Pushes `HEAD` to `remote`'s branch `branch`: a succession's former
  self goes to a branch of its own (sima-qian#83), so a remote whose
  `main` holds unrelated history never refuses it as a non-fast-forward.
  """
  @spec push(Path.t(), String.t() | Secret.t(), String.t()) :: :ok | {:error, Error.t()}
  def push(dir, remote, branch) do
    credentialed(remote, fn url, config ->
      with {:ok, _} <- git(dir, config ++ ["push", "-q", url, "HEAD:refs/heads/" <> branch]),
           do: :ok
    end)
  end

  @doc "Clones `remote` into `dir`, shallow enough to read the records and the last commit."
  @spec clone(String.t() | Secret.t(), Path.t()) :: :ok | {:error, Error.t()}
  def clone(remote, dir), do: clone(remote, dir, "main")

  @doc "Clones `remote`'s branch `branch` into `dir`."
  @spec clone(String.t() | Secret.t(), Path.t(), String.t()) :: :ok | {:error, Error.t()}
  def clone(remote, dir, branch) do
    credentialed(remote, fn url, config ->
      with {:ok, _} <-
             git(Path.dirname(dir), config ++ ["clone", "-q", "--branch", branch, url, dir]),
           do: :ok
    end)
  end

  @doc """
  Calls `fun` with the remote as git is told it: the URL without its
  userinfo, and the `-c` arguments pointing git at a credential file
  holding what the userinfo said. A remote with no userinfo (a local
  path, a public URL) passes through with no arguments added.

  The file sits in a directory made for this call, readable by this
  user only, and is removed when `fun` returns or raises. It holds
  scheme, userinfo and host and nothing else: git's credential store
  matches a stored path against the request's, and a request carries no
  path unless `credential.useHttpPath` is set, so a stored URL with a
  path would never match. The empty `credential.helper` first clears any
  helper the machine's own git config names, so the token is offered to
  no other store.
  """
  @spec credentialed(String.t() | Secret.t(), (String.t(), [String.t()] -> result)) :: result
        when result: term()
  # sobelow_skip ["Traversal.FileModule"]
  def credentialed(remote, fun) do
    plain = if is_binary(remote), do: remote, else: Secret.unwrap(remote)
    uri = URI.parse(plain)

    case uri.userinfo do
      nil ->
        fun.(plain, [])

      _userinfo ->
        dir = Path.join(System.tmp_dir!(), "oneiroi-git-#{System.unique_integer([:positive])}")
        File.mkdir_p!(dir)
        File.chmod!(dir, 0o700)
        file = Path.join(dir, "credentials")

        File.write!(
          file,
          URI.to_string(%URI{
            scheme: uri.scheme,
            userinfo: uri.userinfo,
            host: uri.host,
            port: uri.port
          }) <> "\n"
        )

        File.chmod!(file, 0o600)

        try do
          fun.(URI.to_string(%{uri | userinfo: nil}), [
            "-c",
            "credential.helper=",
            "-c",
            "credential.helper=store --file=" <> file
          ])
        after
          File.rm_rf(dir)
        end
    end
  end

  @doc "`remote`'s `main`, read by git: its commit, or nil when it has none (sima-qian#74)."
  @spec remote_head(String.t() | Secret.t()) :: {:ok, String.t() | nil} | {:error, Error.t()}
  def remote_head(remote), do: remote_head(remote, "main")

  @doc "`remote`'s branch `branch`, read by git: its commit, or nil when it has none."
  @spec remote_head(String.t() | Secret.t(), String.t()) ::
          {:ok, String.t() | nil} | {:error, Error.t()}
  def remote_head(remote, branch) do
    credentialed(remote, fn url, config ->
      with {:ok, out} <-
             git(System.tmp_dir!(), config ++ ["ls-remote", url, "refs/heads/" <> branch]),
           do: {:ok, out |> String.trim() |> String.split() |> List.first()}
    end)
  end

  @doc """
  Puts `source`'s tree on `target`'s `main` as one new commit on top of
  its history (sima-qian#74): a fast-forward, so the branch's protection
  holds, made in a bare clone on disk and pushed. A succession's cutover
  makes her repository the fork's this way. `{:ok, commit}`, or the head
  unchanged when the trees are already the same.
  """
  @spec graft(String.t() | Secret.t(), String.t() | Secret.t(), String.t(), map()) ::
          {:ok, String.t() | nil} | {:error, Error.t()}
  def graft(target, source, message, author),
    do: within_tmp(&graft_in(&1, target, source, message, author))

  # Her repository one commit deep: the new commit needs only her head
  # and the fork's tree, never her history.
  defp graft_in(tmp, target, source, message, author) do
    with {:ok, head} when is_binary(head) <- bare_clone(target, tmp),
         {:ok, tree} <- source_tree(tmp, source),
         {:ok, mine} <- rev(tmp, head <> "^{tree}") do
      if tree == mine, do: {:ok, head}, else: commit_on(tmp, target, tree, head, message, author)
    end
  end

  defp commit_on(tmp, target, tree, head, message, %{name: name, email: email}) do
    identity = ["-c", "user.name=" <> name, "-c", "user.email=" <> email]

    with {:ok, out} <- git(tmp, identity ++ ["commit-tree", tree, "-p", head, "-m", message]),
         commit = String.trim(out),
         :ok <- push_ref(tmp, target, commit),
         do: {:ok, commit}
  end

  # The source's main's tree, fetched into `dir`; a source with no main
  # yet is the empty tree (the fork held no files).
  @empty_tree "4b825dc642cb6eb9a060e54bf8d69288fbee4904"
  defp source_tree(dir, source),
    do: credentialed(source, &fetch_tree(dir, &1, &2))

  defp fetch_tree(dir, url, config) do
    case main?(dir, url, config) do
      {:ok, false} ->
        {:ok, @empty_tree}

      {:ok, true} ->
        with {:ok, _} <-
               git(dir, config ++ ["fetch", "-q", "--no-tags", "--depth", "1", url, "main"]),
             do: rev(dir, "FETCH_HEAD^{tree}")

      failed ->
        failed
    end
  end

  # A bare clone of `remote`'s main at `tmp`, one commit deep: its head,
  # or nil when it has no main.
  defp bare_clone(remote, tmp), do: credentialed(remote, &clone_main(tmp, &1, &2))

  defp clone_main(tmp, url, config) do
    parent = Path.dirname(tmp)

    case main?(parent, url, config) do
      {:ok, false} ->
        {:ok, nil}

      {:ok, true} ->
        with {:ok, _} <-
               git(
                 parent,
                 config ++ ["clone", "-q", "--bare", "--depth", "1", "--branch", "main", url, tmp]
               ),
             do: rev(tmp, "refs/heads/main")

      failed ->
        failed
    end
  end

  defp main?(dir, url, config) do
    with {:ok, refs} <- git(dir, config ++ ["ls-remote", url, "refs/heads/main"]),
         do: {:ok, String.trim(refs) != ""}
  end

  defp push_ref(dir, remote, commit) do
    credentialed(remote, fn url, config ->
      with {:ok, _} <- git(dir, config ++ ["push", "-q", url, commit <> ":refs/heads/main"]),
           do: :ok
    end)
  end

  defp rev(dir, ref) do
    with {:ok, out} <- git(dir, ["rev-parse", "--verify", "-q", ref]), do: {:ok, String.trim(out)}
  end

  # A directory of this call's own under the temp dir, removed after.
  # sobelow_skip ["Traversal.FileModule"]
  defp within_tmp(fun) do
    base = Path.join(System.tmp_dir!(), "oneiroi-repo-#{System.unique_integer([:positive])}")
    File.mkdir_p!(base)

    try do
      fun.(Path.join(base, "repo.git"))
    after
      File.rm_rf(base)
    end
  end

  @doc """
  Fetches exactly `commit` of `remote` into a bare repository made at
  `dir`, one commit deep, and checks the commit is there under its full
  name: the originals import's source, read at the commit the witness
  pins and never at a branch's head (sima-qian#40). A remote that
  carries a token goes through `credentialed/2`, as a clone does.
  """
  @spec fetch_commit(String.t() | Secret.t(), String.t(), Path.t()) :: :ok | {:error, Error.t()}
  def fetch_commit(remote, commit, dir) do
    with :ok <- init_bare(dir),
         {:ok, _} <-
           credentialed(remote, fn url, config ->
             git(dir, config ++ ["fetch", "-q", "--no-tags", "--depth=1", url, commit])
           end),
         {:ok, found} <- git(dir, ["rev-parse", "--verify", "-q", commit <> "^{commit}"]) do
      if String.trim(found) == commit,
        do: :ok,
        else:
          {:error,
           Error.new(:sima_qian_git_failed, :sima_qian_git_fetch_commit_other,
             output: "the fetch answered #{String.trim(found)} for #{commit}",
             status: 0
           )}
    end
  end

  @doc "Every commit reachable from any ref of `dir`, as full shas (sima-qian#89); none before the first."
  @spec commits(Path.t()) :: {:ok, [String.t()]} | {:error, Error.t()}
  def commits(dir) do
    if head?(dir) do
      with {:ok, out} <- git(dir, ["rev-list", "--all"]),
           do: {:ok, String.split(out, "\n", trim: true)}
    else
      {:ok, []}
    end
  end

  @doc "Every entry of `commit`'s tree, recursively: `%{mode, type, blob, path}`, the path from the root."
  @spec tree(Path.t(), String.t()) :: {:ok, [map()]} | {:error, Error.t()}
  def tree(dir, commit) do
    with {:ok, out} <- git(dir, ["ls-tree", "-r", "-z", "--full-tree", commit]) do
      {:ok,
       out
       |> String.split(<<0>>, trim: true)
       |> Enum.map(fn line ->
         [meta, path] = String.split(line, "\t", parts: 2)
         [mode, type, blob] = String.split(meta, " ")
         %{mode: mode, type: type, blob: blob, path: path}
       end)}
    end
  end

  @doc """
  The history of `dir`, or of `path` in it, newest first, at most
  `limit` commits: `%{sha, at, author, subject}` (brain#46, the
  resident's own repository read by her). A repository with no commit
  yet has no history.
  """
  @spec log(Path.t(), String.t() | nil, pos_integer()) :: {:ok, [map()]} | {:error, Error.t()}
  def log(dir, path, limit) do
    if head?(dir) do
      args =
        ["log", "-n", Integer.to_string(limit), "--format=%h%x1f%aI%x1f%an%x1f%s"] ++
          if(path, do: ["--", path], else: [])

      with {:ok, out} <- git(dir, args) do
        {:ok,
         out
         |> String.split("\n", trim: true)
         |> Enum.map(fn line ->
           [sha, at, author, subject] = String.split(line, <<31>>, parts: 4)
           %{sha: sha, at: at, author: author, subject: subject}
         end)}
      end
    else
      {:ok, []}
    end
  end

  @doc """
  The commits that changed `path` in `dir`, newest first, at most
  `limit`: `%{commit, at, subject, blob}`, the full commit sha, its
  instant, its subject line and the full sha of the blob the path held
  after it (nil where the commit removed it). Read in one call, so a
  document's versions cost one git process plus one per blob read
  (seshat#54). A repository with no commit yet has no history.
  """
  @spec history(Path.t(), String.t(), pos_integer()) :: {:ok, [map()]} | {:error, Error.t()}
  def history(dir, path, limit) do
    if head?(dir) do
      args = [
        "log",
        "-n",
        Integer.to_string(limit),
        "--raw",
        "--no-abbrev",
        "--no-renames",
        "--format=%x1e%H%x1f%aI%x1f%s",
        "--",
        path
      ]

      with {:ok, out} <- git(dir, args) do
        {:ok,
         out
         |> String.split(<<30>>, trim: true)
         |> Enum.map(&history_entry(&1, path))
         |> Enum.reject(&is_nil/1)}
      end
    else
      {:ok, []}
    end
  end

  defp history_entry(record, path) do
    [head | raw] = String.split(record, "\n", trim: true)

    case String.split(head, <<31>>, parts: 3) do
      [commit, at, subject] ->
        %{commit: commit, at: at, subject: subject, blob: blob_after(raw, path)}

      _other ->
        nil
    end
  end

  # A raw line is `:<mode> <mode> <old blob> <new blob> <status>\t<path>`;
  # an all-zero new blob is the path removed.
  defp blob_after(raw, path), do: Enum.find_value(raw, &raw_blob(&1, path))

  defp raw_blob(line, path) do
    with [meta, ^path] <- String.split(line, "\t", parts: 2),
         [_old_mode, _new_mode, _old, new | _status] <- String.split(meta, " ") do
      if String.trim(new, "0") == "", do: nil, else: new
    else
      _other -> false
    end
  end

  @doc "A blob's bytes exactly, by its sha."
  @spec blob(Path.t(), String.t()) :: {:ok, binary()} | {:error, Error.t()}
  def blob(dir, sha), do: run(@binary, dir, ["cat-file", "blob", sha], false)

  @doc "The git blob sha of a file on disk, in `dir`'s object format, read without any filter: what a copy is verified against."
  @spec blob_sha(Path.t(), Path.t()) :: {:ok, String.t()} | {:error, Error.t()}
  def blob_sha(dir, file) do
    # Expanded, because git runs in `dir` and the records root may be
    # relative (the suite's is).
    with {:ok, out} <- git(dir, ["hash-object", "--no-filters", "--", Path.expand(file)]),
         do: {:ok, String.trim(out)}
  end

  @doc "Whether `dir` has a commit at `HEAD`."
  @spec head?(Path.t()) :: boolean()
  def head?(dir), do: match?({:ok, _}, git(dir, ["rev-parse", "--verify", "-q", "HEAD"]))

  @doc "The commit `HEAD` names, or nil in a repository with none yet."
  @spec head(Path.t()) :: String.t() | nil
  def head(dir) do
    case git(dir, ["rev-parse", "--verify", "-q", "HEAD"]) do
      {:ok, sha} -> String.trim(sha)
      _none -> nil
    end
  end

  @doc """
  The trailers on the history's first commit: where the repository began,
  which a head committed on top of someone else's history does not say.
  """
  @spec root_trailers(Path.t()) :: %{optional(String.t()) => String.t()}
  def root_trailers(dir) do
    with {:ok, roots} <- git(dir, ["rev-list", "--max-parents=0", "HEAD"]),
         [root | _] <- String.split(roots, "\n", trim: true),
         {:ok, out} <- git(dir, ["log", "-1", "--format=%(trailers:only,unfold)", root]) do
      out |> String.split("\n", trim: true) |> Enum.flat_map(&trailer/1) |> Map.new()
    else
      _ -> %{}
    end
  end

  @doc "The trailers on `HEAD`'s message, as `%{\"Oneiroi-Root\" => ...}`."
  @spec head_trailers(Path.t()) :: %{optional(String.t()) => String.t()}
  def head_trailers(dir) do
    case git(dir, ["log", "-1", "--format=%(trailers:only,unfold)"]) do
      {:ok, out} ->
        out |> String.split("\n", trim: true) |> Enum.flat_map(&trailer/1) |> Map.new()

      {:error, _} ->
        %{}
    end
  end

  defp trailer(line) do
    case String.split(line, ":", parts: 2) do
      [key, value] -> [{String.trim(key), String.trim(value)}]
      _ -> []
    end
  end

  @doc "The remote as a record may name it: the URL without its userinfo, where a GitHub token rides."
  @spec public_url(String.t() | Secret.t()) :: String.t()
  def public_url(remote) do
    url = if is_binary(remote), do: remote, else: Secret.unwrap(remote)

    case URI.parse(url) do
      %URI{scheme: scheme} = uri when is_binary(scheme) -> URI.to_string(%{uri | userinfo: nil})
      _bare -> url
    end
  end

  @doc "The GitHub HTTPS URL carrying a fine-grained token, wrapped so nothing but git's credential file sees it."
  @spec github_url(String.t(), String.t()) :: Secret.t()
  def github_url(url, token) do
    uri = URI.parse(url)
    Secret.wrap(URI.to_string(%{uri | userinfo: "x-access-token:" <> token}))
  end

  @doc "The binary this port runs, which the runtime image must carry."
  @spec binary() :: String.t()
  def binary, do: @binary

  defp git(dir, args), do: run(@binary, dir, args)

  @doc false
  # The binary is an argument so a test can name one that is missing or
  # cannot run; every caller in this module passes `@binary`.
  #
  # A failure is `:sima_qian_git_failed` with git's output in `details`,
  # any token in a URL redacted, because git echoes the remote on
  # failure. A git that cannot start is `:sima_qian_git_unstarted`, an
  # error too and never a raise: `System.cmd` raises when the binary is
  # missing, and the crash report prints the call's arguments, which hold
  # the clone URL and its token. The production image shipped without git
  # on 2026-11-01, and the first real import put Lily's read token into
  # the service log that way, under a bare 500. Of that raise, the
  # binary's name and the reason's class are kept (`enoent` is a binary
  # that is missing); the exception's message is not, since it quotes
  # the call.
  #
  # Sobelow reads a variable binary as command injection. No request value
  # reaches it: this module passes `@binary`, and only the port's own test
  # names another.
  # sobelow_skip ["CI.System"]
  #
  # `merge_stderr` false keeps git's stdout as it wrote it, for a read of
  # bytes (a blob) that a warning on stderr would otherwise corrupt.
  @spec run(String.t(), Path.t(), [String.t()], boolean()) ::
          {:ok, String.t()} | {:error, Error.t()}
  def run(binary, dir, args, merge_stderr \\ true) do
    case System.cmd(binary, args, cd: dir, env: env(dir), stderr_to_stdout: merge_stderr) do
      {out, 0} ->
        {:ok, out}

      {out, code} ->
        {:error,
         Error.new(:sima_qian_git_failed, :sima_qian_git_run_failed,
           output: redact(out),
           status: code
         )}
    end
  rescue
    e in ErlangError ->
      {:error,
       Error.caught(:sima_qian_git_unstarted, :sima_qian_git_run_unstarted, e,
         binary: binary,
         reason: Oneiroi.Error.describe(e.original)
       )}
  end

  # Git never looks above `dir` for a repository (sima-qian#85): with
  # `dir`'s parent its ceiling, a command run where there is no `.git`
  # fails, instead of finding a repository that encloses it and acting
  # on that. On CI a test's `git add` in a directory under the project's
  # `tmp/` once climbed into the Oneiroi checkout itself.
  defp env(dir), do: [{"GIT_CEILING_DIRECTORIES", Path.dirname(Path.expand(dir))} | @env]

  # The userinfo of any URL, and the path of the credential file
  # `credentialed/2` points git at, should git ever quote its config.
  defp redact(text) do
    text
    |> then(&Regex.replace(~r|://[^@/\s]+@|, &1, "://[redacted]@"))
    |> then(&Regex.replace(~r|--file=\S+|, &1, "--file=[redacted]"))
  end
end

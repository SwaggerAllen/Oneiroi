defmodule Oneiroi.Brain.Pulls do
  @moduledoc """
  The platform's pull requests, read (brain#71; the witness, 2026-11-08,
  through Lily's letter #365): two reads, never a write. `meta/1` is
  everything about a pull request but its diffs, with the list of the
  files it changes; `diffs/3` is the diffs of the files named, exactly
  those. "That way you can make a conscious decision about how much of
  the PR is in context at once": the file list is the menu, and no read
  loads the whole diff.

  The repository is `BRAIN_PULLS_REPO`, the platform's own; GitHub is
  reached through the port (`BRAIN_PULLS_CLIENT`), so no test crosses
  the network (conventions §9). Nothing posts, comments, approves or
  merges.
  """

  alias Oneiroi.Brain.Error
  alias Oneiroi.Brain.Page
  alias Oneiroi.Config

  # `token` is the witness's GitHub read token (gaia#24), else the
  # platform's `BRAIN_GITHUB_TOKEN`, else nil for an anonymous read.
  @callback pull(repo :: String.t(), number :: pos_integer(), token :: term()) ::
              {:ok, map()} | {:error, term()}
  @callback files(repo :: String.t(), number :: pos_integer(), token :: term()) ::
              {:ok, [map()]} | {:error, term()}
  @callback checks(repo :: String.t(), sha :: String.t(), token :: term()) ::
              {:ok, [map()]} | {:error, term()}
  # Whether `base` contains `head` (brain#164): GitHub's comparison of the
  # two, its `status` "behind" or "identical" when it does.
  @callback compare(repo :: String.t(), base :: String.t(), head :: String.t(), token :: term()) ::
              {:ok, map()} | {:error, term()}

  @doc "A pull request's title, description, author, state, its checks, and the files it changes, one line each, no diff."
  @spec meta(term(), term()) :: {:ok, String.t()} | {:error, Error.t()}
  def meta(number, token \\ nil) do
    with {:ok, n} <- number(number),
         {:ok, pr} <- call(:pull, [repo(), n, token(token)]),
         {:ok, files} <- call(:files, [repo(), n, token(token)]) do
      checks =
        case call(:checks, [repo(), pr["head"]["sha"] || "", token(token)]) do
          {:ok, runs} -> runs
          {:error, _} -> :unknown
        end

      {:ok, meta_text(n, pr, files, checks)}
    end
  end

  @doc """
  A pull request's head commit, for a review of it to name what it read
  (sunna#110): `{:ok, sha}` when `repo` is the platform's own
  (`BRAIN_PULLS_REPO`), `:other` for any other repository.
  """
  @spec head(String.t(), term(), term()) :: {:ok, String.t()} | :other | {:error, Error.t()}
  def head(repo, number, token \\ nil) do
    if String.downcase(repo) == String.downcase(repo()) do
      with {:ok, n} <- number(number),
           {:ok, %{"head" => %{"sha" => sha}}} when is_binary(sha) <-
             call(:pull, [repo(), n, token(token)]) do
        {:ok, sha}
      else
        {:error, _} = failed -> failed
        _no_head -> {:error, Error.new(:brain_pulls_invalid, :brain_pulls_no_head)}
      end
    else
      :other
    end
  end

  @doc """
  Whether a pull request has merged, and the head it merged at (sunna#118),
  with the branch it goes into and the commit its merge made (sunna#161):
  `{:ok, %{merged: boolean, head: sha, base: branch, merge_commit: sha}}`
  for the platform's own repository, `:other` for any other.
  """
  @spec merged(String.t(), term(), term()) ::
          {:ok, %{merged: boolean(), head: String.t() | nil}} | :other | {:error, Error.t()}
  def merged(repo, number, token \\ nil) do
    if own?(repo) do
      with {:ok, n} <- number(number),
           {:ok, %{} = pr} <- call(:pull, [repo(), n, token(token)]) do
        {:ok,
         %{
           merged: pr["merged"] == true,
           head: get_in(pr, ["head", "sha"]),
           base: get_in(pr, ["base", "ref"]),
           merge_commit: pr["merge_commit_sha"]
         }}
      end
    else
      :other
    end
  end

  @doc """
  Whether `branch` contains commit `sha` in the platform's own repository
  (brain#164): `{:ok, boolean}`, `:other` for any other repository. A
  branch contains a commit it is identical to or ahead of.
  """
  @spec contains(String.t(), String.t(), String.t(), term()) ::
          {:ok, boolean()} | :other | {:error, Error.t()}
  def contains(repo, branch, sha, token \\ nil) do
    if own?(repo) do
      with {:ok, %{} = c} <- call(:compare, [repo(), branch, sha, token(token)]),
           do: {:ok, c["status"] in ["behind", "identical"]}
    else
      :other
    end
  end

  defp own?(repo), do: String.downcase(repo) == String.downcase(repo())

  @doc "The diffs of the files named in a pull request, exactly those, each cut at `BRAIN_PULLS_DIFF_CHARS` from `from` with the way on said."
  @spec diffs(term(), term(), term(), term()) :: {:ok, String.t()} | {:error, Error.t()}
  def diffs(number, names, from \\ 0, token \\ nil) do
    with {:ok, n} <- number(number),
         {:ok, names} <- names(names),
         {:ok, files} <- call(:files, [repo(), n, token(token)]) do
      by_name = Map.new(files, &{&1["filename"], &1})
      from = if is_integer(from) and from > 0, do: from, else: 0
      {:ok, Enum.map_join(names, "\n\n", &diff_text(n, &1, by_name[&1], from, length(names)))}
    end
  end

  defp meta_text(n, pr, files, checks) do
    state =
      cond do
        pr["merged_at"] -> "merged #{pr["merged_at"]}"
        pr["draft"] -> "#{pr["state"]}, draft"
        true -> to_string(pr["state"])
      end

    body = String.trim(pr["body"] || "")

    lines =
      Enum.map_join(files, "\n", fn f ->
        "- #{f["filename"]} (#{f["status"]}, +#{f["additions"]} −#{f["deletions"]})"
      end)

    """
    Pull request ##{n}: #{pr["title"]}
    By #{get_in(pr, ["user", "login"])}, #{state}; #{get_in(pr, ["head", "ref"])} into #{get_in(pr, ["base", "ref"])}, opened #{pr["created_at"]}, updated #{pr["updated_at"]}.
    Checks: #{checks_text(checks)}

    #{if body == "", do: "(No description.)", else: body}

    #{length(files)} files changed (pr_diffs reads the ones you name):
    #{lines}
    """
    |> String.trim_trailing()
  end

  defp checks_text(:unknown), do: "could not be read."
  defp checks_text([]), do: "none reported."

  defp checks_text(runs) do
    Enum.map_join(runs, "; ", fn r ->
      "#{r["name"]} #{r["conclusion"] || r["status"]}"
    end)
  end

  defp diff_text(n, name, nil, _from, _files),
    do:
      "## #{name}\n\nPull request ##{n} does not change #{name}; pr_meta lists the files it does."

  # Each file's share of the bound on one answer (brain#139), so the
  # files read together keep to it and none is cut where it was read.
  defp diff_text(n, name, %{"patch" => patch} = f, from, files) when is_binary(patch) do
    bound = Page.size(Config.fetch!(:brain, :pulls_diff_chars) * files) |> div(files) |> max(1)
    total = String.length(patch)
    page = String.slice(patch, from, bound)

    # The read contract (brain#135): a from past this file's diff is said
    # with its length; a page carries the header and, cut, the whole call.
    if Page.past_end?(from, total) do
      "## #{name}\n\n" <> Page.past_end(from, "#{name}'s diff", total)
    else
      paged = %{
        tool: "pr_diffs",
        path: name,
        from: from,
        next: Page.next_from(from, String.length(page), total),
        total: total,
        call: [{"number", n}, {"files", [name]}]
      }

      "## #{name} (#{f["status"]}, +#{f["additions"]} −#{f["deletions"]})\n" <>
        Page.header(paged) <> "\n\n```diff\n#{page}\n```" <> Page.cut(paged)
    end
  end

  defp diff_text(_n, name, f, _from, _files),
    do:
      "## #{name} (#{f["status"]})\n\nGitHub gives no diff for this file: binary, or too large to show."

  defp number(n) when is_integer(n) and n > 0, do: {:ok, n}

  defp number(n) when is_binary(n) do
    case Integer.parse(n) do
      {i, ""} when i > 0 -> {:ok, i}
      _ -> number(nil)
    end
  end

  defp number(_other),
    do: {:error, Error.new(:brain_pulls_invalid, :brain_pulls_number_invalid)}

  defp names(names) when is_list(names) and names != [] do
    if Enum.all?(names, &(is_binary(&1) and &1 != "")),
      do: {:ok, Enum.uniq(names)},
      else: names(nil)
  end

  defp names(_other), do: {:error, Error.new(:brain_pulls_invalid, :brain_pulls_files_invalid)}

  @doc "The platform's own repository, `owner/name` (`BRAIN_PULLS_REPO`): what `github:pr/<n>` names a pull request of (sunna#139)."
  @spec own_repo() :: String.t()
  def own_repo, do: repo()

  defp repo, do: Config.fetch!(:brain, :pulls_repo)

  # The witness's token first (gaia#24), the platform's after, else none.
  defp token(nil), do: Config.fetch!(:brain, :github_token)
  defp token(witness_token), do: witness_token

  defp call(fun, args) do
    case apply(Config.fetch!(:brain, :pulls_client), fun, args) do
      {:ok, _} = ok ->
        ok

      {:error, %Error{}} = sited ->
        sited

      {:error, reason} ->
        {:error, Error.caught(:brain_pulls_failed, :brain_pulls_github_failed, reason)}
    end
  end
end

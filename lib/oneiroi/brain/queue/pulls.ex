defmodule Oneiroi.Brain.Queue.Pulls do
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

  A failed read names what failed (brain#168), and a witness's token
  GitHub refuses is let go for the rest of the call: the read runs once
  more with the platform's token, or anonymously, and says so.
  """

  require Logger

  alias Oneiroi.Brain.Error
  alias Oneiroi.Brain.Queue.Pulls.Diff
  alias Oneiroi.Brain.Toolkit

  alias Oneiroi.Config
  alias Oneiroi.Config.Secret

  # `token` is the witness's GitHub read token (gaia#24), else the
  # platform's `BRAIN_GITHUB_TOKEN`, else nil for an anonymous read.
  @callback pull(repo :: String.t(), number :: pos_integer(), token :: term()) ::
              {:ok, map()} | {:error, term()}
  @callback files(repo :: String.t(), number :: pos_integer(), token :: term()) ::
              {:ok, [map()]} | {:error, term()}
  @callback checks(repo :: String.t(), sha :: String.t(), token :: term()) ::
              {:ok, [map()]} | {:error, term()}
  # A file's words at a commit (brain#181), for a diff GitHub sent none of.
  @callback contents(repo :: String.t(), path :: String.t(), ref :: String.t(), token :: term()) ::
              {:ok, binary()} | {:error, term()}
  # Whether the repository serves a commit (seshat#147's code
  # citation): GitHub's commit by its sha, refused when it has none.
  @callback commit(repo :: String.t(), sha :: String.t(), token :: term()) ::
              {:ok, map()} | {:error, term()}

  # Whether `base` contains `head` (brain#164): GitHub's comparison of the
  # two, its `status` "behind" or "identical" when it does.
  @callback compare(repo :: String.t(), base :: String.t(), head :: String.t(), token :: term()) ::
              {:ok, map()} | {:error, term()}

  # The commits `head` has that `base` lacks (sunna#196), GitHub's
  # comparison's `commits`, each with its `sha` and `parents`.
  @callback commits(repo :: String.t(), base :: String.t(), head :: String.t(), token :: term()) ::
              {:ok, [map()]} | {:error, term()}

  # The files a comparison changes (sunna#200), GitHub's comparison's
  # `files`, each with its `filename`, `status` and blob `sha`; at most
  # GitHub's 300.
  @callback compare_files(
              repo :: String.t(),
              base :: String.t(),
              head :: String.t(),
              token :: term()
            ) ::
              {:ok, [map()]} | {:error, term()}

  # The Actions workflow runs of a head (brain#175), each with its `id`,
  # `status` and `conclusion`.
  @callback runs(repo :: String.t(), head :: String.t(), token :: term()) ::
              {:ok, [map()]} | {:error, term()}

  # The re-run of a workflow run's failed jobs (brain#175), a write with
  # the witness's token alone, which needs write on the repository's
  # Actions (gaia#24).
  @callback rerun_failed(repo :: String.t(), run :: pos_integer(), token :: term()) ::
              {:ok, map()} | {:error, term()}

  # The three writes (brain#169, #170), with the witness's token alone:
  # a merge with a merge commit at `sha`, GitHub refusing when the head
  # moved; a pull request opened; the open ones from `head` into `base`.
  @callback merge(repo :: String.t(), number :: pos_integer(), sha :: String.t(), token :: term()) ::
              {:ok, map()} | {:error, term()}
  @callback create(repo :: String.t(), fields :: map(), token :: term()) ::
              {:ok, map()} | {:error, term()}
  @callback open_pulls(
              repo :: String.t(),
              head :: String.t(),
              base :: String.t(),
              token :: term()
            ) ::
              {:ok, [map()]} | {:error, term()}

  @doc """
  A pull request's title, description, author, state, its checks, and
  the files it changes, one line each, no diff: a page of it from `from`
  by the read contract (brain#135, brain#168).
  """
  @spec meta(term(), non_neg_integer(), term()) :: {:ok, String.t()} | {:error, Error.t()}
  def meta(number, from \\ 0, token \\ nil) do
    with {:ok, n} <- number(number),
         {{:ok, pr}, who} <- read(:pull, [repo(), n], whom(token)),
         {{:ok, files}, who} <- read(:files, [repo(), n], who) do
      {checks, who} =
        case read(:checks, [repo(), get_in(pr, ["head", "sha"]) || ""], who) do
          {{:ok, runs}, who} -> {runs, who}
          {{:error, _}, who} -> {:unknown, who}
        end

      {:ok, meta_page(n, meta_text(n, pr, files, checks), from) <> notice(who)}
    else
      {{:error, _} = failed, _who} -> failed
      {:error, _} = failed -> failed
    end
  end

  # The meta a page at a time (brain#168), as pr_diffs pages a diff: the
  # header, the page, and short of the end the whole call that reads on.
  defp meta_page(n, text, from) do
    total = String.length(text)

    if Toolkit.page_past_end?(from, total) do
      Toolkit.page_past_end(from, "pull request ##{n}'s meta", total)
    else
      page = String.slice(text, from, Toolkit.page_size(Config.fetch!(:brain, :pulls_diff_chars)))

      paged = %{
        tool: "pr_meta",
        from: from,
        next: Toolkit.page_next_from(from, String.length(page), total),
        total: total,
        call: [{"number", n}]
      }

      Toolkit.page_header(paged) <>
        "\n" <> Toolkit.delivery_stored(page) <> Toolkit.page_cut(paged)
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
             fetch(:pull, [repo(), n], token) do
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
           {:ok, %{} = pr} <- fetch(:pull, [repo(), n], token) do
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
  The base a pull request's head was built on (sunna#200, #204): the
  merge base of `head` and the pull request's base branch, GitHub's
  comparison's, in the platform's own repository; `:other` for another.
  """
  @spec merge_base(String.t(), term(), String.t(), term()) ::
          {:ok, String.t() | nil} | :other | {:error, Error.t()}
  def merge_base(repo, number, head, token \\ nil) do
    if own?(repo) do
      with {:ok, n} <- number(number),
           {:ok, %{} = pr} <- fetch(:pull, [repo(), n], token),
           base when is_binary(base) <- get_in(pr, ["base", "ref"]) || {:ok, nil},
           {:ok, %{} = c} <- fetch(:compare, [repo(), base, head], token) do
        {:ok, get_in(c, ["merge_base_commit", "sha"])}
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
      with {:ok, %{} = c} <- fetch(:compare, [repo(), branch, sha], token),
           do: {:ok, c["status"] in ["behind", "identical"]}
    else
      :other
    end
  end

  defp own?(repo), do: String.downcase(repo) == String.downcase(repo())

  # ---- the writes (brain#169, #170) ----

  @doc """
  A pull request of the platform's own repository as the merge gate
  reads it (sunna#182), with the witness's token: its state, head, base
  and whether GitHub says it can merge, and its check runs on that head.
  """
  @spec gate_read(term(), term()) :: {:ok, map()} | {:error, Error.t()}
  def gate_read(number, token) do
    with {:ok, n} <- number(number),
         {:ok, pr} <- call(:pull, [repo(), n, token]),
         head = get_in(pr, ["head", "sha"]),
         {:ok, runs} <- call(:checks, [repo(), head || "", token]) do
      {:ok,
       %{
         number: n,
         state: pr["state"],
         merged: pr["merged"] == true,
         draft: pr["draft"] == true,
         head: head,
         base: get_in(pr, ["base", "ref"]),
         mergeable: pr["mergeable"],
         mergeable_state: pr["mergeable_state"],
         checks: runs
       }}
    end
  end

  @doc "Merges pull request `number` with a merge commit at `sha` (brain#169), with the witness's token."
  @spec merge(term(), String.t(), term()) :: {:ok, map()} | {:error, Error.t()}
  def merge(number, sha, token) do
    with {:ok, n} <- number(number), do: call(:merge, [repo(), n, sha, token])
  end

  @doc """
  Whether `head` moved from `pin` by merges alone (sunna#196): `pin` is
  in `head`'s history, and every commit of the pull request's own that
  `head` has and `pin` had not (those `base` lacks) is a merge commit, a
  merge of staging into it. A commit of its own besides is an edit to
  what was approved.
  """
  @spec merges_only?(String.t(), String.t(), String.t(), term()) ::
          {:ok, boolean()} | {:error, Error.t()}
  def merges_only?(base, pin, head, token) do
    with {:ok, %{} = c} <- call(:compare, [repo(), pin, head, token]),
         true <- c["status"] in ["ahead", "identical"] || {:ok, false},
         {:ok, now} <- call(:commits, [repo(), base, head, token]),
         {:ok, then} <- call(:commits, [repo(), base, pin, token]) do
      seen = MapSet.new(then, & &1["sha"])

      {:ok,
       now
       |> Enum.reject(&MapSet.member?(seen, &1["sha"]))
       |> Enum.all?(&(length(&1["parents"] || []) > 1))}
    end
  end

  @doc """
  Whether `head` moved from `pin` by clean merges of `base` alone
  (sunna#200): `pin` is in `head`'s history, and every commit `head` has
  that `pin` had not is a merge of two parents, its first the pull
  request's side and its second `base`'s, whose result is exactly the
  automatic merge of its parents: what it changes against each parent is
  what the other side changed since their merge base, file for file and
  blob for blob, and no file was changed on both sides. A conflict
  resolved, or any other change in a merge, is not clean; nor is a file
  changed on both sides even when git merged it alone, nor a comparison
  past GitHub's 300 files, so those go back to review.
  """
  @spec clean_merges_only?(String.t(), String.t(), String.t(), term()) ::
          {:ok, boolean()} | {:error, Error.t()}
  def clean_merges_only?(base, pin, head, token) do
    with {:ok, %{} = c} <- call(:compare, [repo(), pin, head, token]),
         true <- c["status"] in ["ahead", "identical"] || {:ok, false},
         {:ok, now} <- call(:commits, [repo(), base, head, token]),
         {:ok, then} <- call(:commits, [repo(), base, pin, token]) do
      seen = MapSet.new(then, & &1["sha"])

      now
      |> Enum.reject(&MapSet.member?(seen, &1["sha"]))
      |> Enum.reduce_while({:ok, true}, &all_clean(&1, &2, token))
    end
  end

  defp all_clean(commit, ok, token) do
    case clean_merge?(commit, token) do
      {:ok, true} -> {:cont, ok}
      other -> {:halt, other}
    end
  end

  @most_files 300

  defp clean_merge?(%{"sha" => m, "parents" => [%{"sha" => own}, %{"sha" => theirs}]}, token) do
    # `a...b` is what b changed since the two parted: each side's own.
    with {:ok, ours_side} <- files(theirs, own, token),
         {:ok, their_side} <- files(own, theirs, token),
         {:ok, against_own} <- files(own, m, token),
         {:ok, against_theirs} <- files(theirs, m, token) do
      {:ok,
       Enum.all?([ours_side, their_side, against_own, against_theirs], &(&1 != :too_many)) and
         MapSet.disjoint?(MapSet.new(Map.keys(ours_side)), MapSet.new(Map.keys(their_side))) and
         against_own == their_side and against_theirs == ours_side}
    end
  end

  defp clean_merge?(_not_a_merge, _token), do: {:ok, false}

  # GitHub's comparison `a...b` is `b` against the merge base of the two:
  # with `b` a descendant of `a` it is `b` against `a` itself. Each file
  # by name, its status and blob.
  defp files(a, b, token) do
    with {:ok, list} <- call(:compare_files, [repo(), a, b, token]) do
      if length(list) >= @most_files,
        do: {:ok, :too_many},
        else: {:ok, Map.new(list, &{&1["filename"], {&1["status"], &1["sha"]}})}
    end
  end

  @doc """
  Whether `head` contains `base`'s tip (sunna#201), read by the platform
  itself: `{:ok, %{contains: boolean, tip: sha}}`, GitHub's comparison of
  `base...head` behind by nothing.
  """
  @spec contains_tip(String.t(), String.t(), term()) :: {:ok, map()} | {:error, Error.t()}
  def contains_tip(base, head, token) do
    with {:ok, %{} = c} <- call(:compare, [repo(), base, head, token]) do
      {:ok,
       %{
         contains: c["status"] in ["ahead", "identical"],
         tip: get_in(c, ["base_commit", "sha"])
       }}
    end
  end

  @doc "A branch's tip in the platform's own repository (sunna#199), read by comparing it with itself."
  @spec tip(String.t(), term()) :: {:ok, String.t() | nil} | {:error, Error.t()}
  def tip(branch, token) do
    with {:ok, %{} = c} <- call(:compare, [repo(), branch, branch, token]),
         do: {:ok, get_in(c, ["base_commit", "sha"])}
  end

  @doc "The Actions runs of `head` that completed with a failure (brain#175), each its id."
  @spec failed_runs(String.t(), term()) :: {:ok, [pos_integer()]} | {:error, Error.t()}
  def failed_runs(head, token) do
    with {:ok, runs} <- call(:runs, [repo(), head, token]) do
      {:ok,
       for(
         r <- runs,
         r["status"] == "completed",
         r["conclusion"] in ~w(failure timed_out cancelled startup_failure),
         do: r["id"]
       )}
    end
  end

  @doc "Re-runs a workflow run's failed jobs (brain#175), with the witness's token."
  @spec rerun_failed(pos_integer(), term()) :: {:ok, map()} | {:error, Error.t()}
  def rerun_failed(run, token), do: call(:rerun_failed, [repo(), run, token])

  @doc "How many commits `head` is ahead of `base` in the platform's own repository (brain#170)."
  @spec ahead_by(String.t(), String.t(), term()) :: {:ok, non_neg_integer()} | {:error, Error.t()}
  def ahead_by(base, head, token) do
    with {:ok, %{} = c} <- call(:compare, [repo(), base, head, token]) do
      case c do
        %{"ahead_by" => n} when is_integer(n) -> {:ok, n}
        %{"status" => status} when status in ["ahead", "diverged"] -> {:ok, 1}
        _behind -> {:ok, 0}
      end
    end
  end

  @doc "The open pull requests from `head` into `base` in the platform's own repository (brain#170)."
  @spec open_pulls(String.t(), String.t(), term()) :: {:ok, [map()]} | {:error, Error.t()}
  def open_pulls(head, base, token), do: call(:open_pulls, [repo(), head, base, token])

  @doc "Opens a pull request from `head` into `base` (brain#170), with the witness's token."
  @spec open_pull(String.t(), String.t(), String.t(), String.t(), term()) ::
          {:ok, map()} | {:error, Error.t()}
  def open_pull(head, base, title, body, token),
    do: call(:create, [repo(), %{head: head, base: base, title: title, body: body}, token])

  @doc """
  The diffs of the files named in a pull request, exactly those, each
  cut at `BRAIN_PULLS_DIFF_CHARS` from `from` with the way on said. A
  changed file GitHub sends no patch for has its diff built here from
  its words at the merge base and the head (brain#181), and says so.
  """
  @spec diffs(term(), term(), term(), term()) :: {:ok, String.t()} | {:error, Error.t()}
  def diffs(number, names, from \\ 0, token \\ nil) do
    with {:ok, n} <- number(number),
         {:ok, names} <- names(names),
         {{:ok, files}, who} <- read(:files, [repo(), n], whom(token)) do
      by_name = Map.new(files, &{&1["filename"], &1})
      from = if is_integer(from) and from > 0, do: from, else: 0

      {texts, {who, _commits}} =
        Enum.map_reduce(names, {who, nil}, fn name, {who, commits} ->
          {patch, who, commits} = patch(n, by_name[name], who, commits)
          {diff_text(n, name, by_name[name], patch, from, length(names)), {who, commits}}
        end)

      {:ok, Enum.join(texts, "\n\n") <> notice(who)}
    else
      {{:error, _} = failed, _who} -> failed
      {:error, _} = failed -> failed
    end
  end

  # ---- a diff GitHub sent none of (brain#181) ----

  @most_bytes 1_000_000
  @built_statuses ~w(modified added removed renamed)

  # A file's patch: GitHub's; built here when GitHub sent none for a
  # file it counts changed lines in; else none. Returns it with whose
  # token the call's later reads carry and the pull request's commits,
  # read once a call.
  defp patch(_n, %{"patch" => patch}, who, commits) when is_binary(patch) and patch != "",
    do: {{:github, patch}, who, commits}

  defp patch(n, %{"status" => status} = f, who, commits) when status in @built_statuses do
    if changes(f) > 0, do: build(n, f, who, commits), else: {:none, who, commits}
  end

  defp patch(_n, _f, who, commits), do: {:none, who, commits}

  defp changes(f) do
    case f["changes"] do
      n when is_integer(n) -> n
      _ -> (f["additions"] || 0) + (f["deletions"] || 0)
    end
  end

  defp build(n, f, who, commits) do
    case commits(n, who, commits) do
      {{:ok, {base, head} = both}, who} ->
        {old, who} = side(f, :base, base, who)
        {new, who} = side(f, :head, head, who)
        {built(f, old, new, base, head), who, both}

      {{:unbuilt, _words} = unbuilt, who} ->
        {unbuilt, who, commits}
    end
  end

  # The merge base and the head: GitHub's file list is the head against
  # the merge base of the two branches, not against the base branch's
  # tip, so the diff built is too.
  defp commits(_n, who, {_base, _head} = both), do: {{:ok, both}, who}

  defp commits(n, who, nil) do
    with {{:ok, pr}, who} <- read(:pull, [repo(), n], who),
         {base, head} when is_binary(base) and is_binary(head) <-
           {get_in(pr, ["base", "sha"]), get_in(pr, ["head", "sha"])},
         {{:ok, c}, who} <- read(:compare, [repo(), base, head], who),
         merge_base when is_binary(merge_base) <- get_in(c, ["merge_base_commit", "sha"]) do
      {{:ok, {merge_base, head}}, who}
    else
      {{:error, e}, who} ->
        {{:unbuilt, "reading the pull request's merge base and head failed: " <> refused(e)}, who}

      _none ->
        {{:unbuilt, "GitHub named no merge base or head commit for the pull request."}, who}
    end
  end

  # One side's words: none for an added file's base or a removed file's
  # head; a renamed file read under its old name at the base.
  defp side(%{"status" => "added"}, :base, _sha, who), do: {{:ok, ""}, who}
  defp side(%{"status" => "removed"}, :head, _sha, who), do: {{:ok, ""}, who}

  defp side(f, which, sha, who) do
    path =
      if which == :base and f["status"] == "renamed",
        do: f["previous_filename"] || f["filename"],
        else: f["filename"]

    case read(:contents, [repo(), path, sha], who) do
      {{:ok, words}, who} when is_binary(words) ->
        {{:ok, words}, who}

      {{:error, %Error{kind: :brain_pulls_absent}}, who} ->
        absent =
          Error.new(:brain_pulls_content_absent, :brain_pulls_content_not_found,
            named: "GitHub has no #{path} at #{short(sha)} (status 404)"
          )

        {{:error, {which, path, sha, absent}}, who}

      {{:error, e}, who} ->
        {{:error, {which, path, sha, e}}, who}
    end
  end

  defp built(_f, {:error, {which, path, sha, e}}, _new, _base, _head),
    do:
      {:unbuilt, "reading #{path} at #{side_name(which)} (#{short(sha)}) failed: " <> refused(e)}

  defp built(_f, _old, {:error, {which, path, sha, e}}, _base, _head),
    do:
      {:unbuilt, "reading #{path} at #{side_name(which)} (#{short(sha)}) failed: " <> refused(e)}

  defp built(f, {:ok, old}, {:ok, new}, base, head) do
    cond do
      byte_size(old) > @most_bytes or byte_size(new) > @most_bytes ->
        {:unbuilt,
         refused(
           Error.new(:brain_pulls_diff_too_large, :brain_pulls_diff_bytes,
             named: "a side of it is past #{@most_bytes} bytes"
           )
         )}

      not text?(old) or not text?(new) ->
        {:unbuilt, refused(Error.new(:brain_pulls_diff_binary, :brain_pulls_diff_not_text))}

      true ->
        diffed(f, Diff.unified(old, new, changes(f)), base, head)
    end
  end

  defp diffed(f, :too_large, _base, _head),
    do:
      {:unbuilt,
       refused(
         Error.new(:brain_pulls_diff_too_large, :brain_pulls_diff_lines,
           named:
             "the lines between its first and last change, times the #{changes(f)} lines GitHub counts changed, are past #{Diff.most_work()}"
         )
       )}

  defp diffed(f, {:ok, patch, {adds, dels}}, base, head) do
    counted =
      if {adds, dels} == {f["additions"], f["deletions"]},
        do: "",
        else:
          " GitHub counts +#{f["additions"]} −#{f["deletions"]}; this diff counts +#{adds} −#{dels}."

    said =
      "(Built here: GitHub sent no diff for this file, as it does when one is too large to show, so this one was built from the file's words at the merge base #{short(base)} and the head #{short(head)}.#{counted})"

    {:built, patch, said}
  end

  # Text: valid UTF-8 with no NUL byte (git's own test for binary is the
  # NUL; a line diff of invalid UTF-8 could not be shown either).
  defp text?(words), do: String.valid?(words) and not String.contains?(words, <<0>>)

  defp side_name(:base), do: "the merge base"
  defp side_name(:head), do: "the head"

  defp short(sha), do: String.slice(sha, 0, 7)

  # A refusal in words, as a tool's refusal reads: what failed, the
  # rule, the remedy.
  defp refused(%Error{} = e) do
    [Keyword.get(e.details, :named), e.meaning, e.remedy]
    |> Enum.reject(&is_nil/1)
    |> Enum.map_join(" ", &sentence/1)
  end

  defp sentence(<<first::utf8, rest::binary>>) do
    text = String.upcase(<<first::utf8>>) <> rest
    if String.ends_with?(text, [".", "?", "!"]), do: text, else: text <> "."
  end

  defp sentence(text), do: text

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

  defp diff_text(n, name, nil, _patch, _from, _files),
    do:
      "## #{name}\n\nPull request ##{n} does not change #{name}; pr_meta lists the files it does."

  defp diff_text(n, name, f, {:github, patch}, from, files),
    do: page(n, name, f, patch, "", from, files)

  defp diff_text(n, name, f, {:built, patch, said}, from, files),
    do: page(n, name, f, patch, said <> "\n", from, files)

  defp diff_text(_n, name, f, {:unbuilt, words}, _from, _files),
    do:
      "## #{name} (#{f["status"]}, +#{f["additions"]} −#{f["deletions"]})\n\nNot built: GitHub sent no diff for this file, as it does when one is too large to show, and none could be built here from its words: " <>
        words

  defp diff_text(_n, name, f, :none, _from, _files),
    do:
      "## #{name} (#{f["status"]})\n\nGitHub gives no diff for this file: binary, or too large to show."

  # Each file's share of the bound on one answer (brain#139), so the
  # files read together keep to it and none is cut where it was read.
  # A built diff says so on every page of it (brain#181).
  defp page(n, name, f, patch, said, from, files) do
    bound =
      Toolkit.page_size(Config.fetch!(:brain, :pulls_diff_chars) * files) |> div(files) |> max(1)

    total = String.length(patch)
    page = String.slice(patch, from, bound)

    # The read contract (brain#135): a from past this file's diff is said
    # with its length; a page carries the header and, cut, the whole call.
    if Toolkit.page_past_end?(from, total) do
      "## #{name}\n\n" <> Toolkit.page_past_end(from, "#{name}'s diff", total)
    else
      paged = %{
        tool: "pr_diffs",
        path: name,
        from: from,
        next: Toolkit.page_next_from(from, String.length(page), total),
        total: total,
        call: [{"number", n}, {"files", [name]}]
      }

      "## #{name} (#{f["status"]}, +#{f["additions"]} −#{f["deletions"]})\n" <>
        said <>
        Toolkit.page_header(paged) <>
        "\n\n```diff\n#{Toolkit.delivery_stored(page)}\n```" <> Toolkit.page_cut(paged)
    end
  end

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

  @doc """
  A file's words at a commit in the platform's own repository, or on its
  default branch when `ref` is nil (seshat#146, #147's code citation),
  read through the port with the token given, as every read here is:
  `{:ok, words}`, `:absent` when the repository serves the commit and
  no file is at that path, `:unreachable_commit` when it does not serve
  the commit, `:unreachable_repository` for any other repository or a
  read that failed. Nothing is cloned or mirrored.
  """
  @spec file_at(String.t(), String.t(), String.t() | nil, term()) ::
          {:ok, binary()} | :absent | :unreachable_commit | :unreachable_repository
  def file_at(repo, path, ref, token \\ nil) do
    cond do
      String.downcase(repo) != String.downcase(repo()) -> :unreachable_repository
      is_binary(ref) and not served?(repo, ref, token) -> :unreachable_commit
      true -> contents_at(repo, path, ref, token)
    end
  end

  @doc """
  The head commit of the platform's own repository's default branch
  (seshat#171): `{:ok, sha}`, `:unreachable_repository` for any other
  repository or a read that failed.
  """
  @spec default_head(String.t(), term()) :: {:ok, String.t()} | :unreachable_repository
  def default_head(repo, token \\ nil) do
    with true <- String.downcase(repo) == String.downcase(repo()),
         {:ok, %{"sha" => sha}} when is_binary(sha) <- fetch(:commit, [repo, "HEAD"], token) do
      {:ok, sha}
    else
      _unreachable -> :unreachable_repository
    end
  end

  defp served?(repo, ref, token), do: match?({:ok, _}, fetch(:commit, [repo, ref], token))

  defp contents_at(repo, path, ref, token) do
    case fetch(:contents, [repo, path, ref], token) do
      {:ok, words} -> {:ok, words}
      {:error, %Error{kind: :brain_pulls_absent}} -> :absent
      _failed -> :unreachable_repository
    end
  end

  @doc "The platform's own repository, `owner/name` (`BRAIN_PULLS_REPO`): what `github:pr/<n>` names a pull request of (sunna#139)."
  @spec own_repo() :: String.t()
  def own_repo, do: repo()

  @doc """
  A pull request's citation in any spelling, through the grammar
  (sunna#212, apsu#63): `{:ok, %{repo, number, full}}`, the legacy
  `github:pr/<n>` naming `BRAIN_PULLS_REPO`'s repository; `:error` for
  anything else.
  """
  @spec pull_request(term()) ::
          {:ok, %{repo: String.t(), number: pos_integer(), full: String.t()}} | :error
  def pull_request(citation), do: Oneiroi.Ref.pull_request(citation, repo())

  @doc "A pull request's citation in the form it is stored in, `github/<owner>/<repo>:pr/<n>` (sunna#212); anything else as it is."
  @spec stored(term()) :: term()
  def stored(citation) do
    case pull_request(citation) do
      {:ok, %{full: full}} -> full
      :error -> citation
    end
  end

  @doc "A pull request's number when it is one of the platform's own repository's, else `:other_repo`."
  @spec own_number(term()) :: {:ok, pos_integer()} | :other_repo
  def own_number(citation) do
    with {:ok, %{repo: r, number: n}} <- pull_request(citation),
         true <- String.downcase(r) == String.downcase(repo()) do
      {:ok, n}
    else
      _other -> :other_repo
    end
  end

  defp repo, do: Config.fetch!(:brain, :pulls_repo)

  # Whose token a read carries: the witness's first (gaia#24), the
  # platform's after, else none (brain#85); once GitHub refuses the
  # witness's, the platform's or none for the rest of the call (brain#168).
  defp whom(nil), do: platform()
  defp whom(witness_token), do: {:witness, witness_token}

  defp platform do
    token = Config.fetch!(:brain, :github_token)
    if present?(token), do: {:platform, token}, else: {:anonymous, nil}
  end

  defp present?(%Secret{} = token), do: present?(Secret.unwrap(token))
  defp present?(token), do: is_binary(token) and token != ""

  defp token_of({:fallback, who}), do: token_of(who)
  defp token_of({_whose, token}), do: token

  # One read with the token `who` carries; a witness's token refused is
  # read again once without it (brain#168). Returns the result and whose
  # token the call's later reads carry.
  defp read(fun, args, who) do
    case call(fun, args ++ [token_of(who)]) do
      {:error, %Error{kind: :brain_pulls_token_refused} = refused}
      when elem(who, 0) == :witness ->
        _ = failed(fun, refused, who)
        fallback = {:fallback, platform()}
        {named(call(fun, args ++ [token_of(fallback)]), fun, fallback), fallback}

      result ->
        {named(result, fun, who), who}
    end
  end

  defp fetch(fun, args, token), do: read(fun, args, whom(token)) |> elem(0)

  @logged ~w(brain_pulls_failed brain_pulls_token_refused brain_pulls_rate_limited brain_pulls_status)a

  # A failure named for the resident and logged once for the platform
  # (brain#168): its status, its site and whose token, never the token.
  defp named({:error, %Error{kind: kind} = e}, fun, who) when kind in @logged,
    do: {:error, failed(fun, e, who)}

  defp named(result, _fun, _who), do: result

  defp failed(fun, %Error{} = e, who) do
    status = Keyword.get(e.details, :status)

    Logger.warning(
      "brain: the pull request read #{fun} failed: #{e.kind} at #{e.site}, status #{status || "none"}, #{whose(who)}",
      error_kind: e.kind,
      error_site: e.site
    )

    case named_words(e, who) do
      nil -> e
      words -> %{e | details: Keyword.put(e.details, :named, words)}
    end
  end

  defp named_words(%Error{kind: :brain_pulls_token_refused}, who),
    do: "GitHub refused #{whose(who)} (status 401)"

  defp named_words(%Error{kind: :brain_pulls_rate_limited, details: d}, who) do
    read = if d[:anonymous], do: "this anonymous read", else: "this read, made with #{whose(who)}"
    until = if d[:reset], do: ", until #{d[:reset]}", else: ""
    "GitHub rate-limited #{read} (status #{d[:status]})#{until}"
  end

  defp named_words(%Error{kind: :brain_pulls_status, details: d}, _who),
    do: "GitHub answered status #{d[:status]}"

  defp named_words(_e, _who), do: nil

  defp whose({:witness, _}), do: "the witness's GitHub read token"
  defp whose({:platform, _}), do: "the platform's BRAIN_GITHUB_TOKEN"
  defp whose({:anonymous, _}), do: "no token"
  defp whose({:fallback, who}), do: whose(who)

  # What the answer says when the witness's token was let go (brain#168).
  defp notice({:fallback, who}) do
    how = if elem(who, 0) == :platform, do: "with the platform's token", else: "anonymously"

    "\n\n(GitHub refused the witness's GitHub read token, so this was read #{how}. He can replace it in settings, under Connections.)"
  end

  defp notice(_who), do: ""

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

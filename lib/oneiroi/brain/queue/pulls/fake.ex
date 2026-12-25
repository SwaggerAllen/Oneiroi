defmodule Oneiroi.Brain.Queue.Pulls.Fake do
  @moduledoc """
  The in-memory pull requests port (conventions §9): a pull request,
  its files and its checks, set by a test; the token each read was
  handed is kept, so a test can say whose it was. GitHub's failures are
  set by a test too (brain#168), and named by the real port's reading of
  them, so the fake refuses as GitHub would.
  """
  @behaviour Oneiroi.Brain.Queue.Pulls

  alias Oneiroi.Brain.Error
  alias Oneiroi.Brain.Queue.Pulls.GitHub
  alias Oneiroi.Config.Secret

  @key {__MODULE__, :pulls}
  @tokens {__MODULE__, :tokens}
  @contained {__MODULE__, :contained}
  @refused {__MODULE__, :refused}
  @failing {__MODULE__, :failing}
  @writes {__MODULE__, :writes}
  @write_refused {__MODULE__, :write_refused}
  @ahead {__MODULE__, :ahead}
  @open {__MODULE__, :open}
  @commits {__MODULE__, :commits}
  @statuses {__MODULE__, :statuses}
  @tips {__MODULE__, :tips}
  @changed {__MODULE__, :changed}
  @runs {__MODULE__, :runs}
  @rerun_refused {__MODULE__, :rerun_refused}
  @contents {__MODULE__, :contents}
  @content_reads {__MODULE__, :content_reads}
  @served {__MODULE__, :served}
  @private {__MODULE__, :private}

  @doc "Sets pull request `number`: its row, its files (with patches) and its check runs."
  def put(number, pull, files, checks \\ []),
    do:
      :persistent_term.put(
        @key,
        Map.put(all(), number, %{pull: pull, files: files, checks: checks})
      )

  @doc "Makes reading pull request `number` raise, as a broken client would (brain#85)."
  def raise_on(number), do: :persistent_term.put(@key, Map.put(all(), number, :raise))

  @doc """
  Sets the words of `path` at commit `ref` (brain#181), or makes reading
  them fail as GitHub would: an answer `%{status: _, headers: _, body: _}`,
  or `:timeout` for none. Unset, GitHub has no such file there (a 404).
  """
  def content(ref, path, words_or_failure),
    do: put_in_term(@contents, {ref, path}, words_or_failure)

  @doc "Makes the repository serve commit `sha` (seshat#147): unset, GitHub has no such commit (a 422)."
  def serve(sha),
    do:
      :persistent_term.put(@served, MapSet.put(:persistent_term.get(@served, MapSet.new()), sha))

  @doc "The file reads made (brain#181), in order: `{path, ref}`."
  def content_reads, do: :persistent_term.get(@content_reads, [])

  @doc "Makes GitHub refuse `token` (a 401), as it does an expired or revoked one (brain#168)."
  def refuse(token),
    do:
      :persistent_term.put(
        @refused,
        MapSet.put(:persistent_term.get(@refused, MapSet.new()), token)
      )

  @doc """
  Makes the repository private (seshat#147): an anonymous read is
  answered as GitHub answers one of a private repository, a 404, until
  `clear/0`; a token not refused still reads it.
  """
  def private, do: :persistent_term.put(@private, true)

  @doc """
  Makes every read of pull request `number` fail as GitHub would
  (brain#168): an answer `%{status: _, headers: _, body: _}`, or
  `:timeout` for none, until `clear/0`.
  """
  def fail(number, failure),
    do:
      :persistent_term.put(
        @failing,
        Map.put(:persistent_term.get(@failing, %{}), number, failure)
      )

  @doc "The tokens the reads were handed, in order, unwrapped (nil for anonymous)."
  def tokens, do: :persistent_term.get(@tokens, [])

  @doc "Makes `branch` contain commit `sha` (brain#164), as a release into it would."
  def contain(branch, sha),
    do:
      :persistent_term.put(
        @contained,
        MapSet.put(:persistent_term.get(@contained, MapSet.new()), {branch, sha})
      )

  @doc "The writes made (brain#169, #170, #175), in order: `{:merge, number, sha, token}`, `{:create, fields, token}` or `{:rerun, run, token}`."
  def writes, do: :persistent_term.get(@writes, [])

  @doc "Makes every write refused as GitHub would with `status` (401, 403, 405, 409, 422), until `clear/0`."
  def refuse_writes(status), do: :persistent_term.put(@write_refused, status)

  @doc "Makes `head` ahead of `base` by `n` commits (brain#170)."
  def ahead(base, head, n),
    do: :persistent_term.put(@ahead, Map.put(:persistent_term.get(@ahead, %{}), {base, head}, n))

  @doc """
  Sets the commits `head` has that `base` lacks (sunna#196), each
  `{sha, parents}`, parents a count or the parents' shas in order (a
  merge's first its own side, sunna#200). Unset, `head` alone, one parent.
  """
  def commits(base, head, list),
    do:
      :persistent_term.put(
        @commits,
        Map.put(
          :persistent_term.get(@commits, %{}),
          {base, head},
          for({sha, parents} <- list, do: %{"sha" => sha, "parents" => parents(parents)})
        )
      )

  defp parents(n) when is_integer(n), do: List.duplicate(%{}, n)
  defp parents(shas) when is_list(shas), do: Enum.map(shas, &%{"sha" => &1})

  @doc ~s|Makes the comparison `base...head` say `status`: "ahead", "behind", "diverged" or "identical".|
  def status(base, head, status), do: put_in_term(@statuses, {base, head}, status)

  @doc "Makes `branch`'s tip `sha`, the comparison's base commit against it (sunna#201)."
  def tip(branch, sha), do: put_in_term(@tips, branch, sha)

  @doc "Sets the files the comparison `base...head` changes (sunna#200), each `{filename, status, blob}`."
  def changed(base, head, files),
    do:
      put_in_term(
        @changed,
        {base, head},
        for({f, st, blob} <- files, do: %{"filename" => f, "status" => st, "sha" => blob})
      )

  @doc "Sets the Actions runs of `head` (brain#175), each `{id, status, conclusion}`."
  def runs(head, runs),
    do:
      put_in_term(
        @runs,
        head,
        for({id, st, c} <- runs, do: %{"id" => id, "status" => st, "conclusion" => c})
      )

  @doc "Makes every re-run refused as GitHub would with `status`, until `clear/0`."
  def refuse_reruns(status), do: :persistent_term.put(@rerun_refused, status)

  defp put_in_term(key, k, v),
    do: :persistent_term.put(key, Map.put(:persistent_term.get(key, %{}), k, v))

  @doc "Opens a pull request from `head` into `base`, as one opened by hand would be (brain#170)."
  def open(head, base),
    do:
      :persistent_term.put(
        @open,
        open_list() ++ [%{"head" => %{"ref" => head}, "base" => %{"ref" => base}}]
      )

  @doc "Forgets every pull request, every commit contained and every token seen."
  def clear do
    :persistent_term.erase(@writes)
    :persistent_term.erase(@write_refused)
    :persistent_term.erase(@ahead)
    :persistent_term.erase(@open)
    :persistent_term.erase(@commits)
    :persistent_term.erase(@statuses)
    :persistent_term.erase(@tips)
    :persistent_term.erase(@changed)
    :persistent_term.erase(@runs)
    :persistent_term.erase(@rerun_refused)
    :persistent_term.erase(@contents)
    :persistent_term.erase(@content_reads)
    :persistent_term.erase(@served)
    :persistent_term.erase(@key)
    :persistent_term.erase(@tokens)
    :persistent_term.erase(@contained)
    :persistent_term.erase(@refused)
    :persistent_term.erase(@failing)
    :persistent_term.erase(@private)
    :ok
  end

  @impl true
  def compare(_repo, base, head, token) do
    seen(token)
    with :ok <- refused(token), do: compared(base, head)
  end

  defp compared(base, head) do
    contained? = MapSet.member?(:persistent_term.get(@contained, MapSet.new()), {base, head})
    tip = %{"sha" => Map.get(:persistent_term.get(@tips, %{}), base, base)}
    under = %{"base_commit" => tip, "merge_base_commit" => tip}

    case {Map.get(:persistent_term.get(@statuses, %{}), {base, head}),
          Map.get(:persistent_term.get(@ahead, %{}), {base, head})} do
      {status, _} when is_binary(status) ->
        {:ok, Map.put(under, "status", status)}

      {nil, n} when is_integer(n) ->
        {:ok,
         Map.merge(under, %{
           "status" => if(n > 0, do: "ahead", else: "identical"),
           "ahead_by" => n
         })}

      {nil, nil} ->
        {:ok, Map.put(under, "status", if(contained?, do: "behind", else: "ahead"))}
    end
  end

  @impl true
  def compare_files(_repo, base, head, token) do
    seen(token)

    with :ok <- refused(token),
         do: {:ok, Map.get(:persistent_term.get(@changed, %{}), {base, head}, [])}
  end

  @impl true
  def runs(_repo, head, token) do
    seen(token)
    with :ok <- refused(token), do: {:ok, Map.get(:persistent_term.get(@runs, %{}), head, [])}
  end

  @impl true
  def rerun_failed(_repo, run, token) do
    seen(token)

    case :persistent_term.get(@rerun_refused, nil) do
      nil ->
        wrote({:rerun, run, unwrap(token)})
        {:ok, %{}}

      status ->
        {:error, GitHub.write_refusal(%{status: status})}
    end
  end

  @impl true
  def commits(_repo, base, head, token) do
    seen(token)

    with :ok <- refused(token),
         do:
           {:ok,
            Map.get(:persistent_term.get(@commits, %{}), {base, head}, [
              %{"sha" => head, "parents" => [%{}]}
            ])}
  end

  @impl true
  def merge(_repo, number, sha, token) do
    seen(token)

    with :ok <- write_refused() do
      wrote({:merge, number, sha, unwrap(token)})

      case Map.get(all(), number) do
        %{pull: %{"head" => %{"sha" => head}}} when is_binary(head) and head != sha ->
          {:error, GitHub.write_refusal(%{status: 409})}

        %{pull: pull} = p ->
          merged =
            Map.merge(pull, %{
              "merged" => true,
              "state" => "closed",
              "merge_commit_sha" => "m" <> sha
            })

          :persistent_term.put(@key, Map.put(all(), number, %{p | pull: merged}))
          {:ok, %{"merged" => true, "sha" => "m" <> sha}}

        _none ->
          {:error, Error.new(:brain_pulls_absent, :brain_pulls_fake_merge_absent)}
      end
    end
  end

  @impl true
  def create(_repo, fields, token) do
    seen(token)

    with :ok <- write_refused() do
      wrote({:create, fields, unwrap(token)})
      open(fields.head, fields.base)
      {:ok, %{"number" => 9000 + length(open_list())}}
    end
  end

  @impl true
  def open_pulls(_repo, head, base, token) do
    seen(token)

    {:ok,
     Enum.filter(
       open_list(),
       &(get_in(&1, ["head", "ref"]) == head and get_in(&1, ["base", "ref"]) == base)
     )}
  end

  defp open_list, do: :persistent_term.get(@open, [])

  defp write_refused do
    case :persistent_term.get(@write_refused, nil) do
      nil -> :ok
      status -> {:error, GitHub.write_refusal(%{status: status})}
    end
  end

  defp wrote(write), do: :persistent_term.put(@writes, writes() ++ [write])

  defp unwrap(nil), do: nil
  defp unwrap(token), do: Secret.unwrap(token)

  @impl true
  def pull(_repo, number, token) do
    seen(token)
    with :ok <- refused(token), :ok <- failing(number, token), do: with_pull(number, & &1.pull)
  end

  @impl true
  def files(_repo, number, token) do
    seen(token)
    with :ok <- refused(token), :ok <- failing(number, token), do: with_pull(number, & &1.files)
  end

  @impl true
  def contents(_repo, path, ref, token) do
    seen(token)
    :persistent_term.put(@content_reads, content_reads() ++ [{path, ref}])

    with :ok <- refused(token) do
      case Map.get(:persistent_term.get(@contents, %{}), {ref, path}) do
        words when is_binary(words) -> {:ok, words}
        nil -> {:error, GitHub.refusal(%{status: 404}, token)}
        :timeout -> {:error, GitHub.unanswered(%Req.TransportError{reason: :timeout})}
        answer -> {:error, GitHub.refusal(answer, token)}
      end
    end
  end

  @impl true
  # The default branch's head (seshat#171): the tip set for "HEAD".
  def commit(_repo, "HEAD", token) do
    seen(token)

    with :ok <- refused(token) do
      case Map.get(:persistent_term.get(@tips, %{}), "HEAD") do
        nil -> {:error, GitHub.refusal(%{status: 422}, token)}
        sha -> {:ok, %{"sha" => sha}}
      end
    end
  end

  def commit(_repo, sha, token) do
    seen(token)

    with :ok <- refused(token) do
      served = :persistent_term.get(@served, MapSet.new())

      if Enum.any?(served, &(String.starts_with?(&1, sha) or String.starts_with?(sha, &1))),
        do: {:ok, %{"sha" => sha}},
        else: {:error, GitHub.refusal(%{status: 422}, token)}
    end
  end

  @impl true
  def checks(_repo, sha, token) do
    seen(token)
    with :ok <- refused(token), do: checked(sha)
  end

  defp checked(sha) do
    case Enum.find(Map.values(all()), &(get_in(&1.pull, ["head", "sha"]) == sha)) do
      nil -> {:ok, []}
      p -> {:ok, p.checks}
    end
  end

  defp refused(nil) do
    if :persistent_term.get(@private, false),
      do: {:error, GitHub.refusal(%{status: 404}, nil)},
      else: :ok
  end

  defp refused(token) do
    if MapSet.member?(:persistent_term.get(@refused, MapSet.new()), Secret.unwrap(token)),
      do: {:error, GitHub.refusal(%{status: 401}, token)},
      else: :ok
  end

  defp failing(number, token) do
    case Map.get(:persistent_term.get(@failing, %{}), number) do
      nil -> :ok
      :timeout -> {:error, GitHub.unanswered(%Req.TransportError{reason: :timeout})}
      answer -> {:error, GitHub.refusal(answer, token)}
    end
  end

  defp seen(nil), do: :persistent_term.put(@tokens, tokens() ++ [nil])
  defp seen(token), do: :persistent_term.put(@tokens, tokens() ++ [Secret.unwrap(token)])

  defp with_pull(number, take) do
    case Map.get(all(), number) do
      nil -> {:error, Error.new(:brain_pulls_absent, :brain_pulls_fake_not_found)}
      :raise -> raise ArgumentError, "a broken pull request client"
      p -> {:ok, take.(p)}
    end
  end

  defp all, do: :persistent_term.get(@key, %{})
end

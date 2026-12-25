defmodule Oneiroi.Brain.Queue.Pulls.GitHub do
  @moduledoc """
  The pull requests port on GitHub's REST API (brain#71): reads only,
  with the token it is handed (the witness's, gaia#24, else `BRAIN_GITHUB_TOKEN`) (a higher rate limit; the platform's
  repository is public, so none is needed). A failed read is refused by
  what GitHub said (brain#168): the token refused, the rate limit with
  its reset, no answer, or the status named.
  """
  @behaviour Oneiroi.Brain.Queue.Pulls

  alias Oneiroi.Brain.Error
  alias Oneiroi.Config.Secret

  @api "https://api.github.com"
  @per_page 100
  @max_pages 30

  @impl true
  def pull(repo, number, token), do: get("/repos/#{repo}/pulls/#{number}", [], token)

  @impl true
  def files(repo, number, token),
    do: pages("/repos/#{repo}/pulls/#{number}/files", 1, [], token)

  # A file's words at a commit (brain#181), GitHub's contents API in its
  # raw media type: the bytes as they are, undecoded.
  @impl true
  def contents(repo, path, ref, token) do
    segments =
      path |> String.split("/") |> Enum.map(fn s -> URI.encode(s, &URI.char_unreserved?/1) end)

    raw = [
      {"accept", "application/vnd.github.raw+json"} | List.keydelete(headers(token), "accept", 0)
    ]

    case Req.get(@api <> "/repos/#{repo}/contents/" <> Enum.join(segments, "/"),
           params: if(ref, do: [ref: ref], else: []),
           headers: raw,
           decode_body: false,
           retry: false,
           receive_timeout: 30_000
         ) do
      {:ok, %{status: 200, body: body}} when is_binary(body) -> {:ok, body}
      {:ok, response} -> {:error, refusal(response, token)}
      {:error, exception} -> {:error, unanswered(exception)}
    end
  end

  # A commit the repository serves (seshat#147), by its sha or a prefix.
  @impl true
  def commit(repo, sha, token), do: get("/repos/#{repo}/commits/#{sha}", [], token)

  @impl true
  def checks(repo, sha, token) do
    with {:ok, %{"check_runs" => runs}} <-
           get("/repos/#{repo}/commits/#{sha}/check-runs", [per_page: @per_page], token),
         do: {:ok, runs}
  end

  @impl true
  def compare(repo, base, head, token),
    do:
      get(
        "/repos/#{repo}/compare/#{URI.encode(base, &URI.char_unreserved?/1)}...#{URI.encode(head, &URI.char_unreserved?/1)}",
        [per_page: 1],
        token
      )

  # GitHub lists at most 250 of a comparison's commits; the gate reads
  # them for a pull request's own since its approval (sunna#196).
  @impl true
  def commits(repo, base, head, token) do
    path =
      "/repos/#{repo}/compare/#{URI.encode(base, &URI.char_unreserved?/1)}...#{URI.encode(head, &URI.char_unreserved?/1)}"

    with {:ok, %{} = c} <- get(path, [per_page: 250], token), do: {:ok, c["commits"] || []}
  end

  @impl true
  def compare_files(repo, base, head, token) do
    path =
      "/repos/#{repo}/compare/#{URI.encode(base, &URI.char_unreserved?/1)}...#{URI.encode(head, &URI.char_unreserved?/1)}"

    with {:ok, %{} = c} <- get(path, [], token), do: {:ok, c["files"] || []}
  end

  @impl true
  def runs(repo, head, token) do
    with {:ok, %{"workflow_runs" => runs}} <-
           get("/repos/#{repo}/actions/runs", [head_sha: head, per_page: @per_page], token),
         do: {:ok, runs}
  end

  @impl true
  def rerun_failed(repo, run, token),
    do: write(:post, "/repos/#{repo}/actions/runs/#{run}/rerun-failed-jobs", %{}, token)

  @impl true
  def merge(repo, number, sha, token),
    do:
      write(
        :put,
        "/repos/#{repo}/pulls/#{number}/merge",
        %{merge_method: "merge", sha: sha},
        token
      )

  @impl true
  def create(repo, fields, token), do: write(:post, "/repos/#{repo}/pulls", fields, token)

  @impl true
  def open_pulls(repo, head, base, token) do
    owner = repo |> String.split("/") |> hd()
    get("/repos/#{repo}/pulls", [state: "open", head: "#{owner}:#{head}", base: base], token)
  end

  # A write (brain#169): refused by what GitHub said, each status its own
  # kind, so the review names it.
  defp write(method, path, body, token) do
    # oneiroi:allow model_port: GitHub's REST API, never a model provider (brain#169)
    case Req.request(
           method: method,
           url: @api <> path,
           json: body,
           headers: headers(token),
           retry: false,
           receive_timeout: 30_000
         ) do
      {:ok, %{status: status, body: body}} when status in 200..201 -> {:ok, body}
      {:ok, response} -> {:error, write_refusal(response)}
      {:error, exception} -> {:error, unanswered(exception)}
    end
  end

  @doc false
  # Public for the fake: a write GitHub refused, named by its status
  # (brain#169).
  def write_refusal(%{status: 401}),
    do:
      Error.new(:brain_github_write_token_refused, :brain_github_write_unauthorized, status: 401)

  def write_refusal(%{status: 403}),
    do: Error.new(:brain_github_write_forbidden, :brain_github_write_forbidden, status: 403)

  def write_refusal(%{status: 405}),
    do: Error.new(:brain_github_write_not_allowed, :brain_github_write_not_allowed, status: 405)

  def write_refusal(%{status: 409}),
    do: Error.new(:brain_github_write_head_moved, :brain_github_write_conflict, status: 409)

  def write_refusal(%{status: 422}),
    do:
      Error.new(:brain_github_write_unprocessable, :brain_github_write_unprocessable, status: 422)

  def write_refusal(%{status: status}),
    do: Error.new(:brain_pulls_status, :brain_github_write_status, status: status)

  defp pages(path, page, acc, token) do
    case get(path, [per_page: @per_page, page: page], token) do
      {:ok, batch} when is_list(batch) and length(batch) == @per_page and page < @max_pages ->
        pages(path, page + 1, acc ++ batch, token)

      {:ok, batch} when is_list(batch) ->
        {:ok, acc ++ batch}

      {:error, _} = failed ->
        failed
    end
  end

  defp get(path, params, token) do
    case Req.get(@api <> path,
           params: params,
           headers: headers(token),
           retry: false,
           receive_timeout: 15_000
         ) do
      {:ok, %{status: 200, body: body}} -> {:ok, body}
      {:ok, response} -> {:error, refusal(response, token)}
      {:error, exception} -> {:error, unanswered(exception)}
    end
  end

  @doc false
  # Public for the fake and the test: what GitHub's answer says failed
  # (brain#168), one kind a check, so the refusal names it.
  def refusal(%{status: 404}, _token),
    do: Error.new(:brain_pulls_absent, :brain_pulls_github_not_found)

  def refusal(%{status: 401}, token) do
    if token?(token),
      do: Error.new(:brain_pulls_token_refused, :brain_pulls_github_unauthorized, status: 401),
      else:
        Error.new(:brain_pulls_status, :brain_pulls_github_unauthorized_anonymous, status: 401)
  end

  def refusal(%{status: status} = response, token) when status in [403, 429] do
    if rate_limited?(response) do
      Error.new(:brain_pulls_rate_limited, :brain_pulls_github_rate_limited,
        status: status,
        reset: reset(response),
        anonymous: not token?(token)
      )
    else
      Error.new(:brain_pulls_status, :brain_pulls_github_forbidden, status: status)
    end
  end

  def refusal(%{status: status}, _token),
    do: Error.new(:brain_pulls_status, :brain_pulls_github_status, status: status)

  @doc false
  # Public for the fake: no answer at all, the connection or the wait.
  def unanswered(exception),
    do: Error.caught(:brain_pulls_failed, :brain_pulls_github_transport, exception)

  # GitHub's primary limit says none remain; its secondary limit says so
  # in its message, sometimes with a retry-after instead.
  defp rate_limited?(response) do
    header(response, "x-ratelimit-remaining") == "0" or
      header(response, "retry-after") != nil or
      String.contains?(String.downcase(message(response)), "rate limit")
  end

  defp reset(response) do
    with value when is_binary(value) <- header(response, "x-ratelimit-reset"),
         {seconds, ""} <- Integer.parse(value),
         {:ok, at} <- DateTime.from_unix(seconds) do
      DateTime.to_iso8601(at)
    else
      _none -> nil
    end
  end

  defp header(%{headers: headers}, name) when is_map(headers),
    do: headers |> Map.get(name, []) |> List.wrap() |> List.first()

  defp header(_response, _name), do: nil

  defp message(%{body: %{"message" => message}}) when is_binary(message), do: message
  defp message(_response), do: ""

  defp token?(token), do: match?(value when is_binary(value) and value != "", unwrapped(token))

  defp unwrapped(%Secret{} = token), do: Secret.unwrap(token)
  defp unwrapped(token) when is_binary(token), do: token
  defp unwrapped(_none), do: nil

  @doc false
  # Public for its test: an unset token reads anonymously (brain#85).
  def headers(token) do
    base = [
      {"accept", "application/vnd.github+json"},
      {"x-github-api-version", "2022-11-28"},
      {"user-agent", "oneiroi"}
    ]

    # An unset optional secret arrives wrapped around nothing: a read with
    # no token is an anonymous read, never a crash (brain#85).
    case unwrapped(token) do
      value when is_binary(value) and value != "" ->
        [{"authorization", "Bearer " <> value} | base]

      _none ->
        base
    end
  end
end

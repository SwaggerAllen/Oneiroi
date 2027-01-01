defmodule Oneiroi.SimaQian.Repos.Gitea do
  @moduledoc """
  The repositories' port on Gitea's API (sima-qian#57), the source of
  truth: a household's repository is `<org>/house`, a resident's is
  `<org>/<slug>` under her household's organization (sima-qian#55). A
  read is one file's contents; a write is one call to Gitea's
  change-files endpoint, one commit, each file held to its condition
  there (a create refused when the path exists, an update refused when
  its sha moved), so Gitea, not this node, orders every write. A
  refusal for a moved file is `sima_qian_repos_conflict`; Gitea not answering
  is `sima_qian_gitea_unavailable`, and the write is refused (the
  witness, 2026-11-16), though one whose answer was lost may have
  landed; one refused before it is sent, while the disk is moving, is
  `sima_qian_repos_moving`. A repository missing on its first write is made
  (its organization, its readers) and the write tried once more.

  A repository takes one write at a time from this node, and a write
  Gitea refused only because its branch moved under it is sent again,
  its files computed anew (sima-qian#87): Gitea pushes each change-files
  call against the head it read as the call began, so two at once raced
  and the slower was refused (2026-12-06).
  """
  @behaviour Oneiroi.SimaQian.Repos.Adapter

  alias Oneiroi.Config
  alias Oneiroi.SimaQian.Error
  alias Oneiroi.SimaQian.Git
  alias Oneiroi.SimaQian.Gitea
  alias Oneiroi.SimaQian.GiteaQueue
  alias Oneiroi.SimaQian.Repos.Adapter
  alias Oneiroi.SimaQian.Repos.Cache
  alias Oneiroi.SimaQian.Repos.Contents
  alias Oneiroi.SimaQian.Repos.WriteLock

  @branch "main"
  @tree_page 1000
  # Gitea's default ceiling on a page of commits.
  @commit_page 50

  @impl true
  def read(repo, path) do
    with {:ok, {inst, org, name}} <- Gitea.locate(repo) do
      case get(inst, "/repos/#{org}/#{name}/contents/#{enc(path)}", ref: @branch) do
        {:ok, 200, %{"type" => "file", "content" => b64, "sha" => sha}} ->
          {:ok, Base.decode64!(b64, ignore: :whitespace), sha}

        {:ok, status, _} when status in [404, 409] ->
          {:error,
           Error.new(:sima_qian_repos_absent, :sima_qian_repos_gitea_read_absent, path: path)}

        # A listing, not a file: a folder by that name, or a repository
        # Gitea still counts as empty just after a push into it
        # (sima-qian#62), which lists nothing for every path. Either way,
        # no file there.
        {:ok, 200, listing} when is_list(listing) ->
          {:error,
           Error.new(:sima_qian_repos_absent, :sima_qian_repos_gitea_read_listing, path: path)}

        other ->
          failed(other)
      end
    end
  end

  @impl true
  # The tree at the branch's head commit, kept by that commit
  # (sima-qian#90): a commit's tree never changes, so while nothing new is
  # written a listing asks for the head alone, never the tree's pages
  # again. With no head to name (an empty or missing repository), the
  # branch's tree as before.
  def tree(repo) do
    with {:ok, {inst, org, name} = located} <- Gitea.locate(repo) do
      case branch_head(inst, org, name) do
        {:ok, commit} when is_binary(commit) -> cached_tree(located, commit)
        _none -> tree_pages(inst, org, name, @branch, 1, [])
      end
    end
  end

  @impl true
  @doc "The cached tree and the branch head naming it, with one repository lookup."
  def tree_with_head(repo) do
    with {:ok, {inst, org, name} = located} <- Gitea.locate(repo),
         {:ok, head} <- branch_head(inst, org, name),
         {:ok, tree} <- if(head, do: cached_tree(located, head), else: {:ok, []}) do
      {:ok, tree, head}
    end
  end

  defp cached_tree({inst, org, name}, commit) do
    key = {:tree, inst, org, name, commit}

    case Cache.get(key) do
      nil ->
        with {:ok, files} <- tree_pages(inst, org, name, commit, 1, []) do
          Cache.put_current({:head_tree, inst, org, name}, key, files)
          {:ok, files}
        end

      files ->
        {:ok, files}
    end
  end

  @impl true
  def tree_at(repo, commit) do
    with {:ok, located} <- Gitea.locate(repo) do
      case pinned_tree(located, commit) do
        # Gitea answers an unknown commit 400, a missing repository 404;
        # the tree of a commit that exists is never empty of its commit.
        {:ok, []} -> absent_commit(commit)
        {:error, %{kind: :sima_qian_gitea_failed}} -> absent_commit(commit)
        other -> other
      end
    end
  end

  # A full commit's tree never changes, so it is kept under that commit
  # as the head's is (sima-qian#90, sima-qian#93); a short sha is read
  # each time, since what it names is the repository's to say. An empty
  # answer is not kept: it is read as an absent commit.
  defp pinned_tree({inst, org, name} = located, commit) do
    if is_binary(commit) and Regex.match?(~r/\A[0-9a-f]{40}\z/, commit),
      do: kept_tree(located, commit, Cache.get({:tree, inst, org, name, commit})),
      else: tree_pages(inst, org, name, commit, 1, [])
  end

  defp kept_tree({inst, org, name}, commit, nil) do
    with {:ok, [_ | _] = files} <- tree_pages(inst, org, name, commit, 1, []) do
      Cache.put({:tree, inst, org, name, commit}, files)
      {:ok, files}
    end
  end

  defp kept_tree(_located, _commit, files), do: {:ok, files}

  @impl true
  # The one commit a short sha names (sima-qian#89). Gitea's own lookup
  # of a commit answers one it can name; it answers an ambiguous prefix
  # as it answers a missing one, so on anything but a commit beginning
  # with the sha, the branch's commits are walked and matched here, and
  # the two refusals told apart.
  def resolve(repo, sha) do
    with {:ok, {inst, org, name}} <- Gitea.locate(repo) do
      case get(inst, "/repos/#{org}/#{name}/git/commits/#{sha}",
             stat: false,
             files: false,
             verification: false
           ) do
        {:ok, 200, %{"sha" => full}} when is_binary(full) ->
          named(inst, org, name, sha, full)

        {:ok, status, _} when status in [400, 404, 409, 422, 500] ->
          walked(inst, org, name, sha)

        other ->
          failed(other)
      end
    end
  end

  # A commit Gitea named by more than the sha (a ref of that name, say)
  # is not the one the sha begins: walked instead.
  defp named(inst, org, name, sha, full) do
    if String.starts_with?(full, sha),
      do: {:ok, full},
      else: walked(inst, org, name, sha)
  end

  defp walked(inst, org, name, sha) do
    with {:ok, commits} <- commit_pages(inst, org, name, 1, []),
         do: Adapter.one_commit(sha, commits)
  end

  defp commit_pages(inst, org, name, page, acc) do
    case get(inst, "/repos/#{org}/#{name}/commits",
           sha: @branch,
           limit: @commit_page,
           page: page,
           stat: false,
           files: false,
           verification: false
         ) do
      {:ok, 200, [_ | _] = commits} ->
        acc = acc ++ for(%{"sha" => s} <- commits, do: s)

        if length(commits) < @commit_page,
          do: {:ok, acc},
          else: commit_pages(inst, org, name, page + 1, acc)

      {:ok, 200, []} ->
        {:ok, acc}

      # An empty repository, or one not made yet: no commits.
      {:ok, status, _} when status in [404, 409] ->
        {:ok, acc}

      other ->
        failed(other)
    end
  end

  defp absent_commit(commit),
    do:
      {:error,
       Error.new(:sima_qian_repos_absent, :sima_qian_repos_gitea_commit_absent, commit: commit)}

  @impl true
  def delete({:workspace, _id} = repo), do: Gitea.delete_repo(repo)

  def delete(repo) do
    with {:ok, {inst, org, name}} <- Gitea.locate(repo) do
      case request(inst, :delete, "/repos/#{org}/#{name}", nil, []) do
        # A fork copy's organization goes with it (sima-qian#74).
        {:ok, status, _} when status in [204, 404] -> Gitea.remove_fork_org(repo)
        other -> failed(other)
      end
    end
  end

  @impl true
  def archive({:workspace, _id} = repo), do: Gitea.archive_repo(repo)

  @impl true
  def head(repo) do
    with {:ok, {inst, org, name}} <- Gitea.locate(repo), do: branch_head(inst, org, name)
  end

  defp branch_head(inst, org, name) do
    case get(inst, "/repos/#{org}/#{name}/branches/#{@branch}", []) do
      {:ok, 200, %{"commit" => %{"id" => id}}} -> {:ok, id}
      # No commit yet, or no repository yet: nothing to pin.
      {:ok, 404, _} -> {:ok, nil}
      other -> failed(other)
    end
  end

  # Gitea pages a recursive tree and says `truncated: true` on its last
  # real page too, then answers the page after with `"tree": null`
  # (measured 2026-11-17 on 1.22.6: 1,500 entries, pages of 1,000, 500,
  # then null). That null crashed every listing of a repository past one
  # page, the resident's own among them (sima-qian#63). A page with no
  # entries, or `total_count` reached, ends the walk.
  defp tree_pages(inst, org, name, ref, page, acc, seen \\ 0) do
    case get(inst, "/repos/#{org}/#{name}/git/trees/#{ref}",
           recursive: true,
           per_page: @tree_page,
           page: page
         ) do
      {:ok, 200, %{} = body} ->
        entries = body["tree"] || []

        files =
          for %{"type" => "blob", "path" => p, "sha" => s} <- entries, do: %{path: p, sha: s}

        acc = acc ++ files
        seen = seen + length(entries)

        if more?(body, entries, seen),
          do: tree_pages(inst, org, name, ref, page + 1, acc, seen),
          else: {:ok, acc}

      # An empty repository, or one not made yet: no files.
      {:ok, status, _} when status in [404, 409] ->
        {:ok, acc}

      other ->
        failed(other)
    end
  end

  defp more?(_body, [], _seen), do: false

  defp more?(body, _entries, seen) do
    body["truncated"] == true and
      not (is_integer(body["total_count"]) and seen >= body["total_count"])
  end

  @impl true
  # Gitea's own fork (sima-qian#74): the copy made on Gitea's disk, her
  # history whole, nothing through ours. A repository with no history yet
  # is no fork, and the copy names no commit.
  def copy(from, to) do
    with :ok <- moved(),
         {:ok, source} <- remote(from),
         {:ok, head} when is_binary(head) <- Git.remote_head(source),
         :ok <- Gitea.fork_repo(from, to),
         {:ok, target} <- remote(to),
         {:ok, ^head} <- Git.remote_head(target) do
      {:ok, head}
    else
      {:ok, nil} ->
        {:ok, nil}

      {:ok, other} when is_binary(other) ->
        {:error, Error.new(:sima_qian_gitea_failed, :sima_qian_repos_gitea_fork_head)}

      failed ->
        failed
    end
  end

  @impl true
  def graft(target, source, message, author) do
    with :ok <- moved(),
         {:ok, located} <- Gitea.locate(target),
         {:ok, into} <- remote(target),
         {:ok, from} <- remote(source),
         do: locked(located, fn -> Git.graft(into, from, message, author) end)
  end

  defp remote(repo), do: Gitea.remote(repo)

  @impl true
  def write(repo, changes, message, author) do
    with :ok <- moved(),
         {:ok, located} <- Gitea.locate(repo),
         do:
           locked(located, fn ->
             write_held(repo, located, {changes, message, author}, 1, false)
           end)
  end

  # One write at a time per repository from this node (sima-qian#87): the
  # reads an `:any` change makes, the call, and a missing repository's
  # making all inside, so the head the call is sent on is the one read.
  defp locked(located, fun) do
    case WriteLock.hold(located, Config.fetch!(:sima_qian, :write_wait_ms), fun) do
      :busy -> {:error, Error.new(:sima_qian_repos_busy, :sima_qian_repos_gitea_write_wait)}
      result -> result
    end
  end

  # Each try computes its files anew: an `:any` change reads the path's
  # sha on the head as it is now; a create or a named blob keeps its
  # condition, which Gitea holds against the new head (sima-qian#87).
  defp write_held(repo, {inst, org, name} = located, {changes, message, author} = w, try, made?) do
    with {:ok, files} <- files(repo, changes) do
      meta = %{branch: @branch, message: message, author: author, committer: author}

      case {committed(change_files(inst, "/repos/#{org}/#{name}/contents", meta, files)), made?} do
        # Not made yet: made, then the write once more.
        {:missing, false} -> again(repo, located, w, try)
        {:missing, true} -> failed(:missing)
        {:head_moved, _} -> head_moved(repo, located, w, try)
        {result, _} -> result
      end
    end
  end

  defp again(repo, located, w, try) do
    with :ok <- Gitea.ensure(repo), do: write_held(repo, located, w, try, true)
  end

  defp head_moved(repo, located, w, try) do
    if try < Config.fetch!(:sima_qian, :head_tries) do
      Process.sleep(Config.fetch!(:sima_qian, :head_backoff_ms) * try)
      write_held(repo, located, w, try + 1, true)
    else
      {:error,
       Error.new(:sima_qian_repos_head_moved, :sima_qian_repos_gitea_head_moved, tries: try)}
    end
  end

  # While the records disk is still being sent (sima-qian#58), no write:
  # one landing first would leave the push no history to join.
  defp moved do
    if GiteaQueue.moving?(),
      do: {:error, Error.new(:sima_qian_repos_moving, :sima_qian_repos_gitea_moving)},
      else: :ok
  end

  defp committed({:ok, 201, %{"commit" => %{"sha" => sha}}}), do: {:ok, sha}
  defp committed({:ok, 404, _}), do: :missing

  defp committed({:ok, 422, %{"message" => why}} = refused),
    do:
      if(conflict?(why),
        do:
          {:error, Error.new(:sima_qian_repos_conflict, :sima_qian_repos_gitea_refused_condition)},
        else: failed(refused)
      )

  # The push Gitea makes was rejected because the branch moved between
  # its read of the head and its push (sima-qian#87): its 500 says so,
  # in the words of git's refusal, to an admin's token. Nothing landed.
  defp committed({:ok, 500, %{"message" => why}} = refused) when is_binary(why),
    do:
      if(why =~ "cannot lock ref" or why =~ "PushRejected",
        do: :head_moved,
        else: failed(refused)
      )

  defp committed(other), do: failed(other)

  # Gitea's words for a condition that no longer holds.
  defp conflict?(why),
    do: why =~ "already exists" or why =~ "sha does not match" or why =~ "does not exist"

  # Each change as Gitea takes it. `:any` reads the path's sha now, so the
  # write is an update when there is a file and a create when there is not;
  # a caller holding the blob already (the backup's snapshot,
  # sima-qian#82) names it, and nothing is read.
  defp files(repo, changes) do
    Enum.reduce_while(changes, {:ok, []}, fn change, {:ok, acc} ->
      case file(repo, change) do
        {:ok, f} -> {:cont, {:ok, acc ++ [f]}}
        other -> {:halt, other}
      end
    end)
  end

  # A change's content stays as it came, bytes or a staged file
  # (`{:file, path}`, sima-qian#100): `Contents.body/2` encodes it as the
  # call is sent.
  defp file(_repo, {:create, path, content}),
    do: {:ok, %{operation: "create", path: path, content: content}}

  defp file(_repo, {:put, path, content, nil}),
    do: {:ok, %{operation: "create", path: path, content: content}}

  defp file(repo, {:put, path, content, :any}) do
    case read(repo, path) do
      {:ok, _, sha} ->
        {:ok, %{operation: "update", path: path, content: content, sha: sha}}

      {:error, %{kind: :sima_qian_repos_absent}} ->
        {:ok, %{operation: "create", path: path, content: content}}

      other ->
        other
    end
  end

  defp file(_repo, {:put, path, content, sha}),
    do: {:ok, %{operation: "update", path: path, content: content, sha: sha}}

  defp file(repo, {:delete, path, :any}) do
    case read(repo, path) do
      {:ok, _, sha} ->
        {:ok, %{operation: "delete", path: path, sha: sha}}

      {:error, %{kind: :sima_qian_repos_absent}} ->
        {:error,
         Error.new(:sima_qian_repos_conflict, :sima_qian_repos_gitea_delete_absent, path: path)}

      other ->
        other
    end
  end

  defp file(_repo, {:delete, path, sha}), do: {:ok, %{operation: "delete", path: path, sha: sha}}

  @impl true
  def log(repo, path, limit) do
    with {:ok, {inst, org, name}} <- Gitea.locate(repo) do
      case get(inst, "/repos/#{org}/#{name}/commits", commits_query(path, limit)) do
        {:ok, 200, commits} when is_list(commits) ->
          {:ok,
           for c <- commits do
             %{
               sha: String.slice(c["sha"], 0, 7),
               at: get_in(c, ["commit", "author", "date"]),
               author: get_in(c, ["commit", "author", "name"]),
               subject: subject(c)
             }
           end}

        {:ok, status, _} when status in [404, 409] ->
          {:ok, []}

        other ->
          failed(other)
      end
    end
  end

  @impl true
  def history(repo, path, limit) do
    with {:ok, {inst, org, name}} <- Gitea.locate(repo) do
      case get(inst, "/repos/#{org}/#{name}/commits", commits_query(path, limit)) do
        {:ok, 200, commits} when is_list(commits) ->
          {:ok,
           for c <- commits do
             %{
               commit: c["sha"],
               at: get_in(c, ["commit", "author", "date"]),
               subject: subject(c),
               blob: blob_at(inst, org, name, path, c["sha"])
             }
           end}

        {:ok, status, _} when status in [404, 409] ->
          {:ok, []}

        other ->
          failed(other)
      end
    end
  end

  defp blob_at(inst, org, name, path, commit) do
    case get(inst, "/repos/#{org}/#{name}/contents/#{enc(path)}", ref: commit) do
      {:ok, 200, %{"sha" => sha}} -> sha
      _removed -> nil
    end
  end

  @impl true
  def blob(repo, sha) do
    with {:ok, located} <- Gitea.locate(repo), do: located_blob(located, sha)
  end

  @impl true
  # Many blobs (sima-qian#90): the repository located once, then
  # `SIMA_QIAN_BLOB_READS` reads in flight at a time. One read one after
  # another was a round trip each, and a cold house listing waited on
  # every one of them (2026-12-13).
  def blobs(repo, shas) do
    with {:ok, located} <- Gitea.locate(repo) do
      {:ok,
       shas
       |> Task.async_stream(&{&1, located_blob(located, &1)},
         max_concurrency: max(Config.fetch!(:sima_qian, :blob_reads), 1),
         timeout: 30_000,
         on_timeout: :kill_task,
         ordered: false
       )
       |> Enum.reduce(%{}, fn
         {:ok, {sha, {:ok, bytes}}}, acc -> Map.put(acc, sha, bytes)
         _failed, acc -> acc
       end)}
    end
  end

  @impl true
  # A blob's leaf without its bytes (sima-qian#100): Gitea's answer
  # streamed, its base64 decoded into the hash as it arrives, so a day
  # file read back for its leaf is never held whole, nor its base64.
  def blob_hash(repo, sha, prefix) do
    with {:ok, {inst, org, name}} <- Gitea.locate(repo) do
      start = {:crypto.hash_update(:crypto.hash_init(:sha256), prefix), "", 0}
      reader = Contents.new(&Contents.hash_fold/2, start)

      inst
      |> request(:get, "/repos/#{org}/#{name}/git/blobs/#{sha}", nil, [], reader)
      |> hashed()
    end
  end

  # The blob's hash once its base64 ended whole and, where Gitea says
  # its size, as many bytes as it says were hashed.
  defp hashed({:ok, 200, %{} = body, acc}) do
    case {Contents.hash_final(acc), body["size"]} do
      {{:ok, hash, _n}, nil} -> {:ok, hash}
      {{:ok, hash, n}, n} -> {:ok, hash}
      _short -> failed(:blob_unread)
    end
  end

  defp hashed({:ok, status, body, _acc}), do: failed({:ok, status, body})
  defp hashed(other), do: failed(other)

  defp located_blob({inst, org, name}, sha) do
    case get(inst, "/repos/#{org}/#{name}/git/blobs/#{sha}", []) do
      {:ok, 200, %{"content" => b64}} -> {:ok, Base.decode64!(b64, ignore: :whitespace)}
      other -> failed(other)
    end
  end

  @doc """
  Her own remote as Gitea's push mirror (sima-qian#16, #57): Gitea pushes
  every commit there itself. Made when missing, remade when the address
  changed; the token is the remote's password and never logged.
  """
  def mirror(repo, url, token) do
    with {:ok, {inst, org, name}} <- Gitea.locate(repo),
         {:ok, 200, mirrors} when is_list(mirrors) <-
           get(inst, "/repos/#{org}/#{name}/push_mirrors", []) do
      if Enum.any?(mirrors, &(&1["remote_address"] == url)),
        do: :ok,
        else: remirror(inst, org, name, mirrors, url, token)
    else
      other -> failed(other)
    end
  end

  defp remirror(inst, org, name, mirrors, url, token) do
    for m <- mirrors,
        do:
          request(
            inst,
            :delete,
            "/repos/#{org}/#{name}/push_mirrors/#{m["remote_name"]}",
            nil,
            []
          )

    body =
      %{remote_address: url, interval: "8h0m0s", sync_on_commit: true}
      |> then(
        &if(token,
          do: Map.merge(&1, %{remote_username: "oauth2", remote_password: token}),
          else: &1
        )
      )

    case post(inst, "/repos/#{org}/#{name}/push_mirrors", body) do
      {:ok, status, _} when status in 200..201 -> :ok
      other -> failed(other)
    end
  end

  defp commits_query(nil, limit), do: [sha: @branch, limit: limit, stat: false, files: false]

  defp commits_query(path, limit),
    do: [sha: @branch, path: path, limit: limit, stat: false, files: false]

  defp subject(c),
    do: c |> get_in(["commit", "message"]) |> to_string() |> String.split("\n") |> hd()

  defp enc(path),
    do:
      path
      |> String.split("/")
      |> Enum.map_join("/", fn seg -> URI.encode(seg, &URI.char_unreserved?/1) end)

  defp failed({:error, _} = e), do: e

  defp failed(other),
    do:
      {:error,
       Error.new(:sima_qian_gitea_failed, :sima_qian_repos_refused,
         reason: inspect(other, limit: 5)
       )}

  defp get(inst, path, query), do: request(inst, :get, path, nil, query)
  defp post(inst, path, body), do: request(inst, :post, path, body, [])

  # The change-files call (sima-qian#100): its body streamed, each staged
  # file read and encoded as it goes, and the answer read with every
  # file's content left out, since Gitea sends each committed file back
  # whole in base64 and the write needs only the commit.
  defp change_files(inst, path, meta, files) do
    {body, bytes} = Contents.body(meta, files)

    case request(inst, :post, path, {:stream, body, bytes}, [], Contents.new()) do
      {:ok, status, body, _acc} -> {:ok, status, body}
      other -> other
    end
  end

  # To the instance the repository's household is routed to (sima-qian#60).
  defp request(inst, method, path, body, query) do
    with {:ok, %{url: url, token: token}} <- GiteaQueue.endpoint(inst) do
      send_request(url, token, method, path, body, query)
    end
  end

  # The same, its answer read through `reader` as it streams
  # (`Repos.Contents`, sima-qian#100): `{:ok, status, decoded, acc}`,
  # the decoded body every content written as null, `acc` the fold's.
  defp request(inst, method, path, body, query, reader) do
    with {:ok, %{url: url, token: token}} <- GiteaQueue.endpoint(inst) do
      streamed_request(url, token, method, path, body, query, reader)
    end
  end

  defp streamed_request(url, token, method, path, body, query, reader) do
    {body_opts, length} =
      case body do
        {:stream, stream, bytes} ->
          {[body: stream], [{"content-length", Integer.to_string(bytes)}]}

        nil ->
          {[], []}
      end

    into = fn {:data, data}, {req, resp} ->
      held = Req.Response.get_private(resp, :contents, reader)
      {:cont, {req, Req.Response.put_private(resp, :contents, Contents.feed(held, data))}}
    end

    # oneiroi:allow model_port
    case Req.request(
           [
             method: method,
             url: url <> "/api/v1" <> path,
             params: query,
             headers:
               [
                 {"authorization", "token " <> (token || "")},
                 {"content-type", "application/json"},
                 {"accept", "application/json"},
                 # The reader reads the bytes as sent: never compressed.
                 {"accept-encoding", "identity"}
               ] ++ length,
             retry: false,
             compressed: false,
             decode_body: false,
             # A commit of a large file is Gitea's to write before it
             # answers; a read streams from the first byte.
             receive_timeout: 120_000,
             into: into
           ] ++ body_opts
         ) do
      {:ok, %Req.Response{status: status} = resp} ->
        {kept, acc} = resp |> Req.Response.get_private(:contents, reader) |> Contents.finish()

        case Jason.decode(kept) do
          {:ok, decoded} -> {:ok, status, decoded, acc}
          {:error, _} -> {:ok, status, kept, acc}
        end

      {:error, exception} ->
        {:error,
         Error.caught(:sima_qian_gitea_unavailable, :sima_qian_repos_stream_transport, exception)}
    end
  end

  defp send_request(url, token, method, path, body, query) do
    # A repository server, not a model provider: the repositories' port
    # (sima-qian#57), registered in the externals with its local adapter.
    # oneiroi:allow model_port
    case Req.request(
           method: method,
           url: url <> "/api/v1" <> path,
           params: query,
           json: body,
           headers: [{"authorization", "token " <> (token || "")}],
           retry: false,
           receive_timeout: 15_000
         ) do
      {:ok, %Req.Response{status: status, body: body}} ->
        {:ok, status, body}

      {:error, exception} ->
        {:error,
         Error.caught(:sima_qian_gitea_unavailable, :sima_qian_repos_transport, exception)}
    end
  end
end

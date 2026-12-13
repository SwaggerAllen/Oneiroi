defmodule Oneiroi.Seshat.HouseholdListingCostTest do
  @moduledoc """
  A cold house listing on Gitea (sima-qian#90): the shelf, the files
  list and the unread count read every thread's trunk and replies and
  every document, and with the blob cache empty (after a deploy, or once
  it has passed its bound) each was a round trip of its own, the
  repository located again in the database for each, one after another:
  about forty seconds a listing in production on 2026-12-13. Read
  together, the reads overlap and the repository is located once a
  batch.

  Once the house is imported (seshat#162, #163) those reads answer from
  the read model's rows and Gitea is asked nothing, but for a pinned read
  of a file changed since its pin (seshat#164).
  """
  # Sync: the blob cache is one table for the node, emptied here to read
  # cold, and the repositories' client is the node's.
  use Oneiroi.DataCase, async: false

  import Oneiroi.StatementBudget

  alias Oneiroi.Actor
  alias Oneiroi.Config.Secret
  alias Oneiroi.Fixtures
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Household.Core
  alias Oneiroi.Seshat.Household.Files
  alias Oneiroi.Seshat.Household.FrontMatter
  alias Oneiroi.Seshat.Household.Model
  alias Oneiroi.Seshat.Kinds
  alias Oneiroi.Seshat.Store.HouseCommit
  alias Oneiroi.Seshat.Store.HouseFile
  alias Oneiroi.Seshat.Store.HousePost
  alias Oneiroi.Seshat.Store.HouseSpace
  alias Oneiroi.SimaQian.Repos
  alias Oneiroi.SimaQian.Repos.Cache

  @threads 30
  @replies 10
  @documents 20
  @delay_ms 5

  defmodule Gitea do
    @moduledoc """
    Gitea's tree and blob reads over a fixed set of files, each blob read
    held a few milliseconds as a round trip is, counting the reads and
    the most in flight at once, and every call of any kind. A tree asked
    for at a commit in `at` is the files as they stood then.
    """
    import Plug.Conn

    def init(state), do: state

    def call(conn, state) do
      Agent.update(state, &%{&1 | calls: &1.calls + 1})
      route(conn, state, conn.method, conn.path_info)
    end

    # The head names the files held, so it moves when they do.
    defp route(conn, state, "GET", ["api", "v1", "repos", _o, _r, "branches", "main"]) do
      json(conn, 200, %{commit: %{id: head(Agent.get(state, & &1.files))}})
    end

    defp route(conn, state, "GET", ["api", "v1", "repos", _o, _r, "git", "trees", ref]) do
      Agent.update(state, &%{&1 | trees: &1.trees + 1})
      held = Agent.get(state, & &1)

      tree =
        for {p, b} <- Map.get(held.at, ref, held.files),
            do: %{type: "blob", path: p, sha: Repos.Local.sha(b)}

      json(conn, 200, %{tree: tree, truncated: false, total_count: length(tree)})
    end

    defp route(conn, state, "GET", ["api", "v1", "repos", _o, _r, "git", "blobs", sha]) do
      Agent.update(state, fn s ->
        n = s.in_flight + 1
        %{s | in_flight: n, peak: max(s.peak, n), reads: s.reads + 1}
      end)

      Process.sleep(Agent.get(state, & &1.delay))
      Agent.update(state, &%{&1 | in_flight: &1.in_flight - 1})

      held = Agent.get(state, & &1)
      every = Enum.concat([held.files | Map.values(held.at)])

      case Enum.find(every, fn {_p, b} -> Repos.Local.sha(b) == sha end) do
        {_p, b} -> json(conn, 200, %{content: Base.encode64(b)})
        nil -> json(conn, 404, %{})
      end
    end

    defp route(conn, _state, _method, _path), do: json(conn, 404, %{})

    @doc "The head the fake names for `files`."
    def head(files),
      do: :crypto.hash(:sha, :erlang.term_to_binary(files)) |> Base.encode16(case: :lower)

    defp json(conn, status, body) do
      conn |> put_resp_content_type("application/json") |> send_resp(status, Jason.encode!(body))
    end
  end

  setup do
    account = Fixtures.account!()
    witness = Actor.new(:witness, account.id)
    {:ok, _} = Seshat.household_propose_contract(witness, "We share this house.", "founding")
    resident = Fixtures.resident!(account)
    Fixtures.agreed!(resident.id, account.id)
    {:ok, w} = Core.workspace(witness)
    on_exit(fn -> File.rm_rf!(Repos.Local.dir(w.repo)) end)

    # The house as the local adapter made it, then seeded, served whole
    # by the fake.
    {:ok, _view} = Core.provision(w)
    seed(w.repo, resident)
    {:ok, tree} = Repos.Local.tree(w.repo)
    files = for %{path: p} <- tree, do: {p, File.read!(Path.join(Repos.Local.dir(w.repo), p))}

    state =
      start_supervised!(
        {Agent,
         fn ->
           %{
             files: files,
             at: %{},
             delay: @delay_ms,
             in_flight: 0,
             peak: 0,
             reads: 0,
             trees: 0,
             calls: 0
           }
         end}
      )

    server = start_supervised!({Bandit, plug: {Gitea, state}, ip: {127, 0, 0, 1}, port: 0})
    {:ok, {_ip, port}} = ThousandIsland.listener_info(server)

    configure(%{
      {:sima_qian, :repos_client} => Repos.Gitea,
      {:sima_qian, :gitea_url} => "http://127.0.0.1:#{port}",
      {:sima_qian, :gitea_token} => Secret.wrap("token")
    })

    {:ok, witness: witness, state: state, blobs: length(files), w: w, files: files}
  end

  defp seed(repo, resident) do
    at = ~U[2026-12-01 00:00:00Z]
    meta = &Map.merge(%{"by" => "Lily", "by_id" => resident.id}, &1)

    threads =
      for t <- 1..@threads,
          id = "2026-12-01-thread-#{t}",
          change <- [
            {:create, "threads/#{id}/trunk.md",
             page(meta.(%{"title" => "Thread #{t}", "posted_at" => iso(at)}))}
            | for(
                r <- 1..@replies,
                do:
                  {:create, "threads/#{id}/replies/#{String.pad_leading("#{r}", 4, "0")}-lily.md",
                   page(meta.(%{"reply" => "#{r}", "at" => iso(DateTime.add(at, t * 100 + r))}))}
              )
          ],
          do: change

    docs =
      for d <- 1..@documents,
          do:
            {:create, "design/doc-#{d}.md",
             page(meta.(%{"title" => "Doc #{d}", "posted_at" => iso(at)}))}

    {:ok, _} =
      Repos.write(repo, threads ++ docs, "seed", %{name: "Oneiroi", email: "o@records.invalid"})
  end

  defp iso(at), do: DateTime.to_iso8601(at)

  defp page(meta) do
    "---\n" <>
      Enum.map_join(meta, "\n", fn {k, v} -> "#{k}: #{v}" end) <>
      "\n---\n\nSome words.\n"
  end

  defp cold(state) do
    Cache.clear()
    Agent.update(state, &%{&1 | peak: 0, reads: 0, trees: 0, calls: 0})
  end

  # Cold: the cache emptied, as after a deploy. Answers the reads made,
  # the most in flight and the statements run.
  defp read_cold(ctx, fun) do
    cold(ctx.state)
    {{:ok, answer}, statements} = count_statements(fun)
    s = Agent.get(ctx.state, & &1)
    assert s.reads <= ctx.blobs, "a file read twice"

    # A locate per blob was a scoped read (three statements) per file; a
    # batch's is one, so the count no longer grows with the files.
    assert statements < 120, "#{statements} statements for #{s.reads} blob reads"
    {answer, s}
  end

  test "a cold shelf reads each thread's trunk and last reply, and the page's documents", ctx do
    {shelf, s} = read_cold(ctx, fn -> Seshat.household_shelf(ctx.witness, 0) end)

    # Every reply was read before; now the trunks, the last replies and
    # the contract, several at a time.
    assert s.reads <= 2 * @threads + min(@documents, 50 - @threads) + 2, "#{s.reads} blob reads"
    assert s.peak > 1, "the blobs were read one at a time"

    # As it was: newest reply first, the replies counted, the documents
    # after the threads.
    assert shelf.total == @threads + @documents
    assert length(shelf.threads) == @threads
    [first | _] = shelf.threads
    assert first.path == "threads/2026-12-01-thread-#{@threads}"
    assert first.replies == @replies

    assert first.last_reply_at ==
             iso(DateTime.add(~U[2026-12-01 00:00:00Z], @threads * 100 + @replies))

    refute Map.has_key?(first, :ids)
    assert length(shelf.documents) == min(@documents, 50 - @threads)
    assert hd(shelf.documents).title == "Doc 1"

    # Warm, and nothing written since: the head asked for, the tree not.
    Agent.update(ctx.state, &%{&1 | reads: 0, trees: 0})
    assert {:ok, ^shelf} = Seshat.household_shelf(ctx.witness, 0)
    assert %{reads: 0, trees: 0} = Agent.get(ctx.state, &Map.take(&1, [:reads, :trees]))
  end

  test "a cold files list reads each thread's trunk and last reply, and every document", ctx do
    {files, s} = read_cold(ctx, fn -> Seshat.household_files(ctx.witness) end)
    assert s.reads <= 2 * @threads + @documents + 2, "#{s.reads} blob reads"
    assert s.peak > 1, "the blobs were read one at a time"

    thread = Enum.find(files.documents, &(&1.path == "threads/2026-12-01-thread-1"))
    assert thread.versions == @replies + 1
    assert Enum.count(files.documents, &(&1.kind == "design")) == @documents
  end

  test "a cold unread count reads the house once, its files together", ctx do
    {%{house: house, work: work}, s} =
      read_cold(ctx, fn -> Seshat.household_unreads(ctx.witness) end)

    assert s.reads > @threads * @replies
    assert s.peak > 1, "the blobs were read one at a time"
    assert s.trees == 1, "the house's tree read #{s.trees} times"
    # Her posts, every one, after the first look's baseline or not.
    assert house.count in [0, @threads * (@replies + 1)]
    assert work == %{count: 0, threads: %{}, seen: %{}}
  end

  describe "an imported house (seshat#162)" do
    # Each house route's read, by the function behind it.
    defp routes(ctx),
      do: [
        shelf: fn -> Seshat.household_shelf(ctx.witness, 0) end,
        files: fn -> Seshat.household_files(ctx.witness) end,
        read_thread: fn -> Seshat.household_read(ctx.witness, "threads/2026-12-01-thread-3") end,
        read_document: fn -> Seshat.household_read(ctx.witness, "design/doc-2.md") end,
        read_contract: fn -> Seshat.household_read(ctx.witness, "CONTRACT.md") end,
        contract: fn -> Seshat.household_contract(ctx.witness) end,
        turns: fn -> Seshat.household_turns(ctx.witness) end,
        unread: fn -> Seshat.household_unreads(ctx.witness) end,
        search: fn -> Seshat.household_search(ctx.witness, "words", "everything") end
      ]

    # Each route read cold: its answer and the calls Gitea had.
    defp answers(ctx) do
      for {route, read} <- routes(ctx) do
        cold(ctx.state)
        assert {:ok, answer} = read.(), "#{route} refused"
        {route, {answer, Agent.get(ctx.state, & &1.calls)}}
      end
    end

    test "every route answers as before with no Gitea call", ctx do
      before = answers(ctx)

      # Not imported yet: read from the repository, as until slice F.
      for {route, {_answer, calls}} <- before,
          do: assert(calls > 0, "#{route} read no Gitea before the import")

      import!(ctx.w, ctx.files)

      for {route, {answer, calls}} <- answers(ctx) do
        assert calls == 0, "#{route} made #{calls} Gitea calls once imported"
        {was, _calls} = before[route]
        assert answer == was, "#{route} answered otherwise from the rows"
      end

      # The files read together from the rows, a few queries however many
      # there are, not one a file.
      for route <- [:shelf, :files, :unread] do
        {{:ok, _}, statements} = count_statements(routes(ctx)[route])
        assert statements < 120, "#{route}: #{statements} statements"
      end

      # A document's draft and the head, from the rows.
      {:ok, view} = Files.view(ctx.w)
      head = Gitea.head(ctx.files)
      assert Files.doc_commit(view, "design/doc-1.md") == head
      assert Files.head(view) == {:ok, head}
      assert Agent.get(ctx.state, & &1.calls) == 0
    end

    test "a pin the rows know reads them; a file changed since is one read at the pin", ctx do
      doc = "design/doc-1.md"
      old = ctx.files
      pin = Gitea.head(old)
      new_text = "---\ntitle: Doc 1\n---\n\nOther words.\n"
      new = List.keystore(old, doc, 0, {doc, new_text})
      head = Gitea.head(new)

      Agent.update(ctx.state, &%{&1 | files: new, at: %{pin => old}})
      import!(ctx.w, old)
      commit!(ctx.w, 2, head, doc, new_text)

      # Unchanged since the pin, a thread and a document: the rows alone.
      cold(ctx.state)

      assert {:ok, thread} =
               Seshat.household_read(ctx.witness, "threads/2026-12-01-thread-3", at: pin)

      assert {:ok, %{content: doc_2}} =
               Seshat.household_read(ctx.witness, "design/doc-2.md", at: pin)

      assert doc_2 =~ "title: Doc 2"

      assert Agent.get(ctx.state, & &1.calls) == 0
      assert length(thread.replies) == @replies
      assert thread.commit == pin

      # Changed since: that one file read at the pin, its tree there and
      # its blob, nothing else.
      cold(ctx.state)
      assert {:ok, read} = Seshat.household_read(ctx.witness, doc, at: pin)
      {^doc, old_text} = List.keyfind(old, doc, 0)
      assert read.content == old_text
      assert read.since =~ "changed since it was cited"

      assert %{trees: 1, reads: 1, calls: 2} =
               Agent.get(ctx.state, &Map.take(&1, [:trees, :reads, :calls]))

      # A commit the rows do not know (from before the import): its tree
      # read once, the blobs the rows hold read from them.
      before_import = String.duplicate("ab", 20)
      Agent.update(ctx.state, &%{&1 | at: %{before_import => old}})
      cold(ctx.state)

      assert {:ok, %{content: ^doc_2}} =
               Seshat.household_read(ctx.witness, "design/doc-2.md", at: before_import)

      assert %{trees: 1, reads: 0, calls: 1} =
               Agent.get(ctx.state, &Map.take(&1, [:trees, :reads, :calls]))
    end
  end

  # The house's files as rows, imported at the commit `files` name, as
  # the projection folds them (built in slice C2; inserted here).
  defp import!(w, files) do
    {kind, id} = Model.space(w)
    sha = Gitea.head(files)
    key = [space_kind: kind, space_id: id]
    now = DateTime.utc_now()

    Scope.platform(fn ->
      Repo.insert!(struct(HouseCommit, key ++ [seq: 1, sha: sha, at: now, paths: []]))
      for {path, text} <- files, do: Repo.insert!(row(key, path, text, 1, sha))

      Repo.insert!(
        struct(HouseSpace, key ++ [head_sha: sha, head_seq: 1, imported_at: now]),
        on_conflict: :replace_all,
        conflict_target: [:space_kind, :space_id]
      )
    end)
  end

  # A later commit, writing one file.
  defp commit!(w, seq, sha, path, text) do
    {kind, id} = Model.space(w)
    key = [space_kind: kind, space_id: id]

    Scope.platform(fn ->
      Repo.insert!(
        struct(HouseCommit, key ++ [seq: seq, sha: sha, at: DateTime.utc_now(), paths: [path]])
      )

      Repo.insert!(row(key, path, text, seq, sha),
        on_conflict: :replace_all,
        conflict_target: [:space_kind, :space_id, :path]
      )

      Repo.insert!(
        struct(
          HouseSpace,
          key ++ [head_sha: sha, head_seq: seq, imported_at: DateTime.utc_now()]
        ),
        on_conflict: :replace_all,
        conflict_target: [:space_kind, :space_id]
      )
    end)
  end

  defp row(key, path, text, seq, sha) do
    {meta, _body} = FrontMatter.parse(text)
    blob = Repos.Local.sha(text)

    case Regex.run(~r{\A(threads/[^/]+)/(trunk\.md|replies/.+)\z}, path) do
      [_, thread, "trunk.md"] ->
        post(key, path, thread, 0, blob, meta, text, seq)

      [_, thread, _reply] ->
        post(key, path, thread, String.to_integer(meta["reply"]), blob, meta, text, seq)

      nil ->
        struct(
          HouseFile,
          key ++
            [
              path: path,
              kind: file_kind(path),
              blob_sha: blob,
              meta: meta,
              text: text,
              title: meta["title"],
              by_id: meta["by_id"],
              last_commit: sha,
              seq: seq
            ]
        )
    end
  end

  defp post(key, path, thread, number, blob, meta, text, seq),
    do:
      struct(
        HousePost,
        key ++
          [
            path: path,
            thread: thread,
            number: number,
            blob_sha: blob,
            meta: meta,
            text: text,
            by: meta["by"],
            by_id: meta["by_id"],
            seq: seq
          ]
      )

  defp file_kind(path) do
    cond do
      Path.basename(path) == Kinds.descriptor_name() -> "descriptor"
      Path.basename(path) == "reacts.md" -> "reacts"
      not String.contains?(path, "/") -> "house"
      true -> Kinds.kind_of(path).kind
    end
  end
end

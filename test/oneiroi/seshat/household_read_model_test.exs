defmodule Oneiroi.Seshat.HouseholdReadModelTest do
  @moduledoc """
  One read from the read model (seshat#162, #164): once a house is
  imported, a thread, a document and `CONTRACT.md` are read from the
  rows by direct queries, as they were from the repository; a pin to a
  commit the rows know reads them alone, and a file changed since its pin
  is one read of the repository at the pin, never more.
  """
  # Sync: the blob cache is one table for the node, emptied here to read
  # cold, and the repositories' client is the node's.
  use Oneiroi.DataCase, async: false

  import Oneiroi.StatementBudget

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Config.Secret
  alias Oneiroi.Fixtures
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Commands
  alias Oneiroi.Seshat.Workspace.Core
  alias Oneiroi.Seshat.Workspace.HouseFilesRouter
  alias Oneiroi.Seshat.Workspace.Model
  alias Oneiroi.Seshat.Workspace.ModelImport
  alias Oneiroi.SimaQian.Repos
  alias Oneiroi.SimaQian.Repos.Cache

  @threads 6
  @replies 5
  @doc_path "design/doc-1.md"
  @doc_thread "threads/2026-12-01-on-doc-1"
  @reacted "threads/2026-12-01-thread-1"
  # The statements a read runs, the workspace's membership beside its
  # own, in one transaction (seshat#166): at most 16 at the head and 17
  # at a pin measured. Read off the whole view they were 113 for a
  # document (every thread loaded for its discussion) and 130 at a pin,
  # and about a hundred while every read was its own transaction.
  @head_bound 17
  @pin_bound 18

  defmodule Gitea do
    @moduledoc """
    Gitea's head, history, tree and blob reads over a fixed set of files,
    counting the tree and blob reads and every call. A tree asked for at a commit
    in `at` is the files as they stood then.
    """
    import Plug.Conn

    def init(state), do: state

    def call(conn, state) do
      Agent.update(state, &%{&1 | calls: &1.calls + 1})
      route(conn, state, conn.method, conn.path_info)
    end

    defp route(conn, state, "GET", ["api", "v1", "repos", _o, _r, "branches", "main"]),
      do: json(conn, 200, %{commit: %{id: head(Agent.get(state, & &1.files))}})

    # A file's history is the head alone, as the import names it.
    defp route(conn, state, "GET", ["api", "v1", "repos", _o, _r, "commits"]),
      do: json(conn, 200, [%{sha: head(Agent.get(state, & &1.files))}])

    defp route(conn, state, "GET", ["api", "v1", "repos", _o, _r, "git", "trees", ref]) do
      Agent.update(state, &%{&1 | trees: &1.trees + 1})
      held = Agent.get(state, & &1)

      tree =
        for {p, b} <- Map.get(held.at, ref, held.files),
            do: %{type: "blob", path: p, sha: Repos.Local.sha(b)}

      json(conn, 200, %{tree: tree, truncated: false, total_count: length(tree)})
    end

    defp route(conn, state, "GET", ["api", "v1", "repos", _o, _r, "git", "blobs", sha]) do
      Agent.update(state, &%{&1 | reads: &1.reads + 1})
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

    {:ok, _view} = Core.read_view(w)
    seed(w.repo, resident)
    {:ok, tree} = Repos.Local.tree(w.repo)
    files = for %{path: p} <- tree, do: {p, File.read!(Path.join(Repos.Local.dir(w.repo), p))}

    state =
      start_supervised!({Agent, fn -> %{files: files, at: %{}, reads: 0, trees: 0, calls: 0} end})

    server = start_supervised!({Bandit, plug: {Gitea, state}, ip: {127, 0, 0, 1}, port: 0})
    {:ok, {_ip, port}} = ThousandIsland.listener_info(server)

    configure(%{
      {:sima_qian, :repos_client} => Repos.Gitea,
      {:sima_qian, :gitea_url} => "http://127.0.0.1:#{port}",
      {:sima_qian, :gitea_token} => Secret.wrap("token")
    })

    {:ok, witness: witness, resident: resident, state: state, w: w, files: files}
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
            | replies("threads/#{id}", meta, at, t)
          ],
          do: change

    docs =
      for d <- 1..3,
          do:
            {:create, "design/doc-#{d}.md",
             page(meta.(%{"title" => "Doc #{d}", "posted_at" => iso(at)}))}

    doc_thread = [
      {:create, "#{@doc_thread}/trunk.md",
       page(meta.(%{"title" => "On Doc 1", "posted_at" => iso(at), "doc" => @doc_path}))}
      | replies(@doc_thread, meta, at, 9)
    ]

    reacts = [{:create, "#{@reacted}/reacts.md", reacts_md("👍")}]

    {:ok, _} =
      Repos.write(repo, threads ++ docs ++ doc_thread ++ reacts, "seed", %{
        name: "Oneiroi",
        email: "o@records.invalid"
      })
  end

  defp replies(thread, meta, at, t) do
    for r <- 1..@replies,
        do:
          {:create, "#{thread}/replies/#{String.pad_leading("#{r}", 4, "0")}-lily.md",
           page(meta.(%{"reply" => "#{r}", "at" => iso(DateTime.add(at, t * 100 + r))}))}
  end

  defp reacts_md(glyph),
    do: "# Reacts\n\n- reply-2 #{glyph} by Andrew (andrew-id) at 2026-12-02T00:00:00Z [#1]\n"

  defp iso(at), do: DateTime.to_iso8601(at)

  defp page(meta) do
    "---\n" <>
      Enum.map_join(meta, "\n", fn {k, v} -> "#{k}: #{v}" end) <>
      "\n---\n\nSome words.\n"
  end

  defp cold(state) do
    Cache.clear()
    Agent.update(state, &%{&1 | reads: 0, trees: 0, calls: 0})
  end

  defp calls(state), do: Agent.get(state, &Map.take(&1, [:trees, :reads, :calls]))

  # Each read, by name.
  defp reads(ctx),
    do: [
      thread: fn -> Seshat.household_read(ctx.witness, @reacted) end,
      doc_thread: fn -> Seshat.household_read(ctx.witness, @doc_thread) end,
      document: fn -> Seshat.household_read(ctx.witness, @doc_path) end,
      contract: fn -> Seshat.household_read(ctx.witness, "CONTRACT.md") end,
      since_reply: fn -> Seshat.household_read(ctx.witness, @reacted, since: {:reply, 2}) end
    ]

  # Each read cold: its answer, Gitea's calls, the statements run.
  defp answers(ctx) do
    for {name, read} <- reads(ctx) do
      cold(ctx.state)
      {{:ok, answer}, statements} = count_statements(read)
      {name, {answer, calls(ctx.state).calls, statements}}
    end
  end

  test "a thread, a document and the contract read the same from the rows, with no Gitea call",
       ctx do
    before = answers(ctx)
    for {name, {_a, calls, _s}} <- before, do: assert(calls > 0, "#{name} read no Gitea")

    import!(ctx)

    for {name, {answer, calls, statements}} <- answers(ctx) do
      assert calls == 0, "#{name} made #{calls} Gitea calls once imported"
      {was, _calls, _statements} = before[name]
      assert answer == was, "#{name} answered otherwise from the rows"
      assert statements <= @head_bound, "#{name}: #{statements} statements"
    end

    {:ok, doc} = Seshat.household_read(ctx.witness, @doc_path)
    assert [%{path: @doc_thread, replies: @replies, thread_kind: "house"}] = doc.discussed

    {:ok, thread} = Seshat.household_read(ctx.witness, @reacted)
    assert [%{glyph: "👍", post: 2}] = thread.reacts
    assert thread.content =~ "(reacts, as of #{String.slice(thread.commit, 0, 12)}: 👍 by Andrew)"
  end

  describe "pinned (seshat#164)" do
    setup ctx do
      old = ctx.files
      pin = Gitea.head(old)
      Agent.update(ctx.state, &%{&1 | at: %{pin => old}})
      import!(ctx)

      # Since the pin: the document edited, a react changed, a reply on
      # the reacted thread and on the document's thread.
      new_doc = "---\ntitle: Doc 1\n---\n\nOther words.\n"
      reply = page(%{"by" => "Lily", "by_id" => ctx.resident.id, "reply" => "6", "at" => "x"})

      new =
        old
        |> List.keystore(@doc_path, 0, {@doc_path, new_doc})
        |> List.keystore("#{@reacted}/reacts.md", 0, {"#{@reacted}/reacts.md", reacts_md("🎉")})
        |> Kernel.++([
          {"#{@reacted}/replies/0006-lily.md", reply},
          {"#{@doc_thread}/replies/0006-lily.md", reply}
        ])

      head = Gitea.head(new)
      Agent.update(ctx.state, &%{&1 | files: new})

      commit!(ctx.w, head, [
        {@doc_path, new_doc},
        {"#{@reacted}/reacts.md", reacts_md("🎉")},
        {"#{@reacted}/replies/0006-lily.md", reply},
        {"#{@doc_thread}/replies/0006-lily.md", reply}
      ])

      {:ok, pin: pin, head: head, old: old}
    end

    test "a pin the rows know: the thread, its reacts and an unchanged document, no Gitea call",
         ctx do
      cold(ctx.state)

      {{:ok, thread}, statements} =
        count_statements(fn -> Seshat.household_read(ctx.witness, @reacted, at: ctx.pin) end)

      assert statements <= @pin_bound, "#{statements} statements for a pinned thread"
      assert thread.commit == ctx.pin
      assert length(thread.replies) == @replies
      assert thread.since == "1 reply since it was cited"
      # Its reacts as they stood at the pin, not the head's.
      assert [%{glyph: "👍"}] = thread.reacts
      refute thread.content =~ "🎉"

      assert {:ok, %{content: doc_2, since: nil}} =
               Seshat.household_read(ctx.witness, "design/doc-2.md", at: ctx.pin)

      assert doc_2 =~ "title: Doc 2"
      assert calls(ctx.state).calls == 0

      # At the head, the react since.
      {:ok, now} = Seshat.household_read(ctx.witness, @reacted)
      assert [%{glyph: "🎉"}] = now.reacts
      assert length(now.replies) == @replies + 1
    end

    test "a document changed since its pin is one read at the pin; its threads as they stood",
         ctx do
      cold(ctx.state)

      {{:ok, read}, statements} =
        count_statements(fn -> Seshat.household_read(ctx.witness, @doc_path, at: ctx.pin) end)

      assert statements <= @pin_bound, "#{statements} statements for a pinned document"
      {@doc_path, old_text} = List.keyfind(ctx.old, @doc_path, 0)
      assert read.content == old_text
      assert read.since =~ "changed since it was cited"
      # Its document thread as it stood at the pin.
      assert [%{path: @doc_thread, replies: @replies}] = read.discussed
      assert %{trees: 1, reads: 1, calls: 2} = calls(ctx.state)

      {:ok, now} = Seshat.household_read(ctx.witness, @doc_path)
      assert [%{path: @doc_thread, replies: 6}] = now.discussed
    end

    test "since a commit: the replies after the pin's last", ctx do
      cold(ctx.state)

      assert {:ok, read} =
               Seshat.household_read(ctx.witness, @reacted, since: {:commit, ctx.pin})

      assert %{after: @replies, count: 1, latest: 6, commit: pin} = read.new
      assert pin == ctx.pin
      assert calls(ctx.state).calls == 0
    end

    test "a commit from before the import is its tree read once", ctx do
      before_import = String.duplicate("ab", 20)
      Agent.update(ctx.state, &%{&1 | at: %{before_import => ctx.old}})
      cold(ctx.state)

      assert {:ok, %{content: "---\n" <> _}} =
               Seshat.household_read(ctx.witness, "design/doc-2.md", at: before_import)

      assert %{trees: 1, reads: 0, calls: 1} = calls(ctx.state)
    end
  end

  defp import!(ctx) do
    assert :ok = ModelImport.import_space(ctx.w)
    assert eventually(fn -> Model.imported?(ctx.w) end)
  end

  # Written on the head the rows have, as `Files.commit/4` records one:
  # a commit with no parent is a late record, which never moves the head
  # (seshat#162).
  defp commit!(w, sha, writes) do
    {kind, id} = Model.space(w)
    {:ok, parent} = Model.head(w)

    assert {:ok, _} =
             HouseFilesRouter.dispatch_sited(%Commands.RecordHouseCommit{
               actor: Actor.platform(),
               at: Clock.now(),
               id: "#{kind}-#{id}",
               space_kind: kind,
               space_id: id,
               sha: sha,
               message: "since the pin",
               parent: parent && parent.sha,
               paths: Enum.map(writes, &elem(&1, 0)),
               changes: Enum.map(writes, &change/1)
             })
  end

  defp change({path, text}),
    do: %{"op" => "write", "path" => path, "text" => text, "blob_sha" => Repos.Local.sha(text)}
end

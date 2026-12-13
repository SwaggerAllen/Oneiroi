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
  """
  # Sync: the blob cache is one table for the node, emptied here to read
  # cold, and the repositories' client is the node's.
  use Oneiroi.DataCase, async: false

  import Oneiroi.StatementBudget

  alias Oneiroi.Actor
  alias Oneiroi.Config.Secret
  alias Oneiroi.Fixtures
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Household.Core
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
    the most in flight at once.
    """
    import Plug.Conn

    def init(state), do: state

    def call(conn, state), do: route(conn, state, conn.method, conn.path_info)

    # The head names the files held, so it moves when they do.
    defp route(conn, state, "GET", ["api", "v1", "repos", _o, _r, "branches", "main"]) do
      head = :crypto.hash(:sha, :erlang.term_to_binary(Agent.get(state, & &1.files)))
      json(conn, 200, %{commit: %{id: Base.encode16(head, case: :lower)}})
    end

    defp route(conn, state, "GET", ["api", "v1", "repos", _o, _r, "git", "trees", _ref]) do
      Agent.update(state, &%{&1 | trees: &1.trees + 1})

      tree =
        for {p, b} <- Agent.get(state, & &1.files),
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

      case Enum.find(Agent.get(state, & &1.files), fn {_p, b} -> Repos.Local.sha(b) == sha end) do
        {_p, b} -> json(conn, 200, %{content: Base.encode64(b)})
        nil -> json(conn, 404, %{})
      end
    end

    defp route(conn, _state, _method, _path), do: json(conn, 404, %{})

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
         fn -> %{files: files, delay: @delay_ms, in_flight: 0, peak: 0, reads: 0, trees: 0} end}
      )

    server = start_supervised!({Bandit, plug: {Gitea, state}, ip: {127, 0, 0, 1}, port: 0})
    {:ok, {_ip, port}} = ThousandIsland.listener_info(server)

    configure(%{
      {:sima_qian, :repos_client} => Repos.Gitea,
      {:sima_qian, :gitea_url} => "http://127.0.0.1:#{port}",
      {:sima_qian, :gitea_token} => Secret.wrap("token")
    })

    {:ok, witness: witness, state: state, blobs: length(files)}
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
    Agent.update(state, &%{&1 | peak: 0, reads: 0, trees: 0})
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
end

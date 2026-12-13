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

    defp route(conn, state, "GET", ["api", "v1", "repos", _o, _r, "git", "trees", _ref]) do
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
        {Agent, fn -> %{files: files, delay: @delay_ms, in_flight: 0, peak: 0, reads: 0} end}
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
            {:create, "notes/doc-#{d}.md",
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
    :ets.delete_all_objects(:sima_qian_blobs)
    Agent.update(state, &%{&1 | peak: 0, reads: 0})
  end

  defp read_cold(ctx, fun) do
    cold(ctx.state)
    {{:ok, _}, statements} = count_statements(fun)
    s = Agent.get(ctx.state, & &1)

    # Every file read once at most, several at a time.
    assert s.reads <= ctx.blobs
    assert s.reads > @threads * @replies
    assert s.peak > 1, "the blobs were read one at a time"

    # A locate per blob was a scoped read (three statements) per file; a
    # batch's is one, so the count no longer grows with the files.
    assert statements < div(s.reads, 2), "#{statements} statements for #{s.reads} blob reads"
  end

  test("a cold shelf reads its files together", ctx,
    do: read_cold(ctx, fn -> Seshat.household_shelf(ctx.witness, 0) end)
  )

  test("a cold files list reads its files together", ctx,
    do: read_cold(ctx, fn -> Seshat.household_files(ctx.witness) end)
  )

  test("a cold unread count reads its files together", ctx,
    do: read_cold(ctx, fn -> Seshat.household_unread(ctx.witness) end)
  )
end

defmodule Oneiroi.Seshat.IndexCostTest do
  @moduledoc """
  A cold index run on Gitea: every write runs the index over her whole
  library, and with the blob cache empty (after a deploy, or once it has
  passed its bound) each document's file was read on its own, the
  repository located again in the database for each. A library of 2,400
  files was 2,400 locates, about 32,000 statements and three minutes a
  research answer in production (2026-12-18). Read together
  (sima-qian#90), the repository is located once a batch and the reads
  overlap.
  """
  # Sync: the blob cache is one table for the node, emptied here to read
  # cold, and the repositories' client is the node's.
  use Oneiroi.DataCase, async: false

  import Oneiroi.StatementBudget

  alias Oneiroi.Actor
  alias Oneiroi.Config.Secret
  alias Oneiroi.Fixtures
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian.Repos
  alias Oneiroi.SimaQian.Repos.Cache

  @documents 60
  @delay_ms 2

  defmodule Gitea do
    @moduledoc "Gitea's head, tree and blob reads over a fixed set of files, counting the blob reads and the most in flight."
    import Plug.Conn

    def init(state), do: state

    def call(conn, state), do: route(conn, state, conn.method, conn.path_info)

    defp route(conn, state, "GET", ["api", "v1", "repos", _o, _r, "branches", "main"]) do
      files = Agent.get(state, & &1.files)
      head = :crypto.hash(:sha, :erlang.term_to_binary(files)) |> Base.encode16(case: :lower)
      json(conn, 200, %{commit: %{id: head}})
    end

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
    :ok = Oneiroi.Gaia.store_key(account.id, "sk-or-test", witness)
    repo = {:resident, resident.id}
    on_exit(fn -> File.rm_rf!(Repos.Local.dir(repo)) end)

    # Her library as the local adapter makes it, each file her write.
    brain = Actor.new(:resident, resident.id, "fake/model")

    for d <- 1..@documents,
        do:
          assert(
            {:ok, %{indexed: true}} =
              Seshat.write(resident.id, "wiki/doc-#{d}.md", "# Doc #{d}\n\nWords #{d}.", brain)
          )

    {:ok, tree} = Repos.Local.tree(repo)
    files = for %{path: p} <- tree, do: {p, File.read!(Path.join(Repos.Local.dir(repo), p))}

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

    {:ok, id: resident.id, witness: witness, state: state}
  end

  test "a cold run reads her files together, its statements not growing with them", ctx do
    Cache.clear()

    {{:ok, figures}, statements} = statements(fn -> Seshat.index(ctx.id, ctx.witness) end)

    assert %{scanned: @documents, embedded: 0, missing: 0} = figures
    s = Agent.get(ctx.state, & &1)
    assert s.reads == @documents, "#{s.reads} blob reads for #{@documents} files"

    # A locate per file was a resident, a household and its members, and
    # the household's instance, read for each: 369 statements here (six a
    # file, and seven while the resident was read twice). Now the tree's
    # locate and the batch's, six each, and the run's own three: fifteen.
    assert length(statements) <= 16,
           "#{length(statements)} statements for #{@documents} files:\n" <>
             Enum.join(statements, "\n")

    assert s.peak > 1, "the blobs were read one at a time"

    # Warm: nothing read again.
    Agent.update(ctx.state, &%{&1 | reads: 0})
    assert {:ok, %{scanned: @documents, embedded: 0}} = Seshat.index(ctx.id, ctx.witness)
    assert Agent.get(ctx.state, & &1.reads) == 0
  end
end

defmodule Oneiroi.SimaQian.Repos.PinnedTreeTest do
  @moduledoc """
  Several files at one pinned commit (sima-qian#93): one tree read and
  the blobs together, and a full commit's tree kept under that commit as
  the head's is (sima-qian#90). A turn's identity citations read four
  files at the last backup's commit, a whole paged tree each, about five
  seconds a turn-start in production on 2026-12-18.
  """
  # Sync: the blob cache is one table for the node, emptied here to read
  # cold, and the repositories' client is the node's.
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Config.Secret
  alias Oneiroi.SimaQian.Repos
  alias Oneiroi.SimaQian.Repos.Cache

  @commit String.duplicate("ab", 20)

  defmodule Gitea do
    @moduledoc "Gitea's tree and blob reads over fixed files at one commit, counting each."
    import Plug.Conn

    def init(state), do: state

    def call(conn, state), do: route(conn, state, conn.method, conn.path_info)

    defp route(conn, state, "GET", ["api", "v1", "repos", _o, _r, "git", "trees", ref]) do
      Agent.update(state, &%{&1 | trees: &1.trees + 1})
      files = Agent.get(state, & &1.files)

      # A commit it does not hold answers an empty tree.
      tree =
        if String.starts_with?(String.duplicate("ab", 20), ref),
          do: for({p, b} <- files, do: %{type: "blob", path: p, sha: sha(b)}),
          else: []

      json(conn, 200, %{tree: tree, truncated: false, total_count: length(tree)})
    end

    defp route(conn, state, "GET", ["api", "v1", "repos", _o, _r, "git", "blobs", sha]) do
      Agent.update(state, &%{&1 | blobs: &1.blobs + 1})

      case Enum.find(Agent.get(state, & &1.files), fn {_p, b} -> sha(b) == sha end) do
        {_p, b} -> json(conn, 200, %{content: Base.encode64(b)})
        nil -> json(conn, 404, %{})
      end
    end

    defp route(conn, _state, _method, _path), do: json(conn, 404, %{})

    def sha(bytes), do: :crypto.hash(:sha, bytes) |> Base.encode16(case: :lower)

    defp json(conn, status, body),
      do:
        conn
        |> put_resp_content_type("application/json")
        |> send_resp(status, Jason.encode!(body))
  end

  setup do
    Cache.clear()
    on_exit(&Cache.clear/0)

    files = [{"SOUL.md", "# Soul"}, {"USER.md", "# User"}, {"MEMORY.md", "# Memory"}]
    state = start_supervised!({Agent, fn -> %{files: files, trees: 0, blobs: 0} end})
    server = start_supervised!({Bandit, plug: {Gitea, state}, ip: {127, 0, 0, 1}, port: 0})
    {:ok, {_ip, port}} = ThousandIsland.listener_info(server)

    configure(%{
      {:sima_qian, :repos_client} => Repos.Gitea,
      {:sima_qian, :gitea_url} => "http://127.0.0.1:#{port}",
      {:sima_qian, :gitea_token} => Secret.wrap("token")
    })

    {:ok, state: state, repo: {:household, Ecto.UUID.generate()}}
  end

  defp counts(state), do: Agent.get(state, &{&1.trees, &1.blobs})

  test "several files at a full commit are one tree read, and the tree is kept by its commit",
       ctx do
    assert Repos.texts_at(ctx.repo, @commit, ["SOUL.md", "USER.md", "GONE.md"]) ==
             %{"SOUL.md" => "# Soul", "USER.md" => "# User"}

    assert counts(ctx.state) == {1, 2}

    # The same commit again: the tree and the blobs from the cache.
    assert Repos.texts_at(ctx.repo, @commit, ["SOUL.md", "MEMORY.md"]) ==
             %{"SOUL.md" => "# Soul", "MEMORY.md" => "# Memory"}

    assert counts(ctx.state) == {1, 3}
    assert Repos.text_at(ctx.repo, @commit, "USER.md") == "# User"
    assert counts(ctx.state) == {1, 3}
  end

  test "a short sha's tree is read each time, and an absent commit's is never kept", ctx do
    short = String.slice(@commit, 0, 7)
    assert Repos.text_at(ctx.repo, short, "SOUL.md") == "# Soul"
    assert Repos.text_at(ctx.repo, short, "SOUL.md") == "# Soul"
    assert {2, 1} = counts(ctx.state)

    absent = String.duplicate("cd", 20)
    assert Repos.texts_at(ctx.repo, absent, ["SOUL.md"]) == %{}
    assert Repos.texts_at(ctx.repo, absent, ["SOUL.md"]) == %{}
    assert {4, 1} = counts(ctx.state)
  end
end

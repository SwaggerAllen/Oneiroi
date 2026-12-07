defmodule Oneiroi.SimaQian.ReposWriteRaceTest do
  @moduledoc """
  Writes to one Gitea repository at once (sima-qian#87): Gitea pushes
  each change-files call against the head it read as the call began, so
  of two at once the slower was refused with a 500 (`cannot lock ref`,
  2026-12-06). A repository takes one write at a time from this node; a
  write Gitea still refuses for a moved branch is sent again, its files
  computed anew, and named when it never lands; writes to other
  repositories never wait.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Config.Secret
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.SimaQian.Gitea
  alias Oneiroi.SimaQian.Repos
  alias Oneiroi.SimaQian.Repos.WriteLock

  defmodule Server do
    @moduledoc """
    Gitea's contents API as a write reaches it: a file's read, and the
    change-files call, which reads the branch's head as it begins and is
    refused as Gitea refuses it when the head moved before its push. The
    test can also have the next calls refused that way (`reject`), with
    another hand's commit landing first when it says so (`move`).
    """
    import Plug.Conn

    def init(state), do: state

    def call(conn, state) do
      {:ok, body, conn} = read_body(conn, length: 10_000_000)
      route(conn, state, conn.method, conn.path_info, body)
    end

    defp route(conn, state, "GET", ["api", "v1", "repos", o, r, "contents" | path], _body) do
      Agent.update(state, &%{&1 | reads: &1.reads + 1})

      case Map.fetch(files(state, "#{o}/#{r}"), Enum.join(path, "/")) do
        {:ok, b} ->
          json(conn, 200, %{type: "file", content: Base.encode64(b), sha: Repos.Local.sha(b)})

        :error ->
          json(conn, 404, %{})
      end
    end

    defp route(conn, state, "POST", ["api", "v1", "repos", o, r, "contents"], body) do
      %{"files" => changes} = Jason.decode!(body)
      repo = "#{o}/#{r}"

      head =
        Agent.get_and_update(state, fn s ->
          flying = Map.update(s.flying, repo, 1, &(&1 + 1))
          most = max(s.most, flying[repo])
          {Map.get(s.heads, repo, 0), %{s | posts: s.posts + 1, flying: flying, most: most}}
        end)

      # Gitea's own time between reading the head and pushing on it,
      # where a second write to the repository overtook the first.
      Process.sleep(20)

      Agent.get_and_update(state, fn s ->
        s = %{s | flying: Map.update!(s.flying, repo, &(&1 - 1))}
        land(s, repo, head, changes)
      end)
      |> then(fn {status, out} -> json(conn, status, out) end)
    end

    defp route(conn, _state, _method, _path, _body), do: json(conn, 404, %{})

    defp land(%{boom: n} = s, _repo, _head, _changes) when n > 0,
      do: {{500, %{message: "out of memory"}}, %{s | boom: n - 1}}

    defp land(%{reject: n} = s, repo, _head, _changes) when n > 0 do
      s = if s.move, do: moved_by_another(s, repo), else: s
      {{500, %{message: lock_refusal()}}, %{s | reject: n - 1, rejected: s.rejected + 1}}
    end

    defp land(s, repo, head, changes) do
      cond do
        Map.get(s.heads, repo, 0) != head ->
          {{500, %{message: lock_refusal()}}, %{s | rejected: s.rejected + 1}}

        (why = refused(Map.get(s.repos, repo, %{}), changes)) != nil ->
          {{422, %{message: why}}, s}

        true ->
          files = Enum.reduce(changes, Map.get(s.repos, repo, %{}), &apply_change/2)
          head = Map.get(s.heads, repo, 0) + 1
          sha = :crypto.hash(:sha, "#{repo}#{head}") |> Base.encode16(case: :lower)

          {{201, %{commit: %{sha: sha}}},
           %{s | repos: Map.put(s.repos, repo, files), heads: Map.put(s.heads, repo, head)}}
      end
    end

    # Another writer's commit, landing between this one's read and push.
    defp moved_by_another(s, repo) do
      files = Map.update(Map.get(s.repos, repo, %{}), "a.md", "theirs", &(&1 <> " theirs"))
      %{s | repos: Map.put(s.repos, repo, files), heads: Map.update(s.heads, repo, 1, &(&1 + 1))}
    end

    # Gitea 1.22's body for the refusal, as its log printed it (2026-12-06).
    defp lock_refusal,
      do:
        "PushRejected Error: exit status 1 - remote: error: cannot lock ref 'refs/heads/main': " <>
          "is at 6c42d5aa17125b337804ce2d67e5e09a7ebc6e60 but expected 3e5cc1e4226fb83cd8e8789f226f354bad67ab1f"

    defp refused(files, changes), do: Enum.find_value(changes, &refusal(files, &1))

    defp refusal(files, %{"operation" => "create", "path" => p}),
      do: if(Map.has_key?(files, p), do: "a file already exists")

    defp refusal(files, %{"path" => p, "sha" => sha}) do
      case Map.fetch(files, p) do
        {:ok, b} -> if Repos.Local.sha(b) != sha, do: "sha does not match"
        :error -> "file does not exist"
      end
    end

    defp apply_change(%{"operation" => "delete", "path" => p}, files), do: Map.delete(files, p)

    defp apply_change(%{"path" => p, "content" => c}, files),
      do: Map.put(files, p, Base.decode64!(c))

    defp files(state, repo), do: Agent.get(state, &Map.get(&1.repos, repo, %{}))

    defp json(conn, status, body),
      do:
        conn
        |> put_resp_content_type("application/json")
        |> send_resp(status, Jason.encode!(body))
  end

  setup do
    a = Fixtures.account!()
    witness = Actor.new(:witness, a.id)

    {:ok, _} =
      Oneiroi.Seshat.household_propose_contract(witness, "We share this house.", "founding")

    wren = Fixtures.resident!(a, "wren-#{System.unique_integer([:positive])}")

    state =
      start_supervised!(
        {Agent,
         fn ->
           %{
             repos: %{},
             heads: %{},
             flying: %{},
             most: 0,
             posts: 0,
             reads: 0,
             rejected: 0,
             reject: 0,
             boom: 0,
             move: false
           }
         end}
      )

    server = start_supervised!({Bandit, plug: {Server, state}, ip: {127, 0, 0, 1}, port: 0})
    {:ok, {_ip, port}} = ThousandIsland.listener_info(server)

    configure(%{
      {:sima_qian, :repos_client} => Repos.Gitea,
      {:sima_qian, :gitea_url} => "http://127.0.0.1:#{port}",
      {:sima_qian, :gitea_token} => Secret.wrap("token"),
      {:sima_qian, :head_backoff_ms} => 1
    })

    {:ok, state: state, wren: {:resident, wren.id}, house: {:household, Gaia.household_id(a.id)}}
  end

  defp put(state, changes), do: Agent.update(state, &Map.merge(&1, changes))
  defp seen(state), do: Agent.get(state, & &1)

  defp write(repo, changes), do: Repos.Gitea.write(repo, changes, "A write", Repos.platform())

  test "writes to one repository at once all land, one at a time", %{state: state, wren: wren} do
    results =
      1..6
      |> Enum.map(fn i -> Task.async(fn -> write(wren, [{:create, "n#{i}.md", "#{i}"}]) end) end)
      |> Task.await_many(10_000)

    assert Enum.all?(results, &match?({:ok, _}, &1))
    s = seen(state)
    assert s.posts == 6
    assert s.rejected == 0
    assert s.most == 1
    assert s.repos |> Map.values() |> hd() |> map_size() == 6
  end

  test "a write refused for a moved branch is sent again and lands, its :any read anew",
       %{state: state, wren: wren} do
    {:ok, _} = write(wren, [{:create, "a.md", "first"}])
    put(state, %{reject: 2, posts: 0, reads: 0})

    assert {:ok, _} = write(wren, [{:put, "a.md", "second", :any}])
    s = seen(state)
    assert s.posts == 3
    assert s.reads == 3
    assert s.repos |> Map.values() |> hd() |> Map.fetch!("a.md") == "second"
  end

  test "a write naming its blob keeps its condition through the retry: a file that moved is a conflict",
       %{state: state, wren: wren} do
    {:ok, _} = write(wren, [{:create, "a.md", "first"}])
    sha = Repos.Local.sha("first")
    put(state, %{reject: 1, move: true, posts: 0})

    assert {:error, %{kind: :sima_qian_repos_conflict}} =
             write(wren, [{:put, "a.md", "mine", sha}])

    s = seen(state)
    assert s.posts == 2
    assert s.repos |> Map.values() |> hd() |> Map.fetch!("a.md") == "first theirs"
  end

  test "a branch that keeps moving ends in the named refusal, after the tries it has",
       %{state: state, wren: wren} do
    configure(%{{:sima_qian, :head_tries} => 3})
    put(state, %{reject: 99})

    assert {:error, %{kind: :sima_qian_repos_head_moved}} =
             write(wren, [{:create, "a.md", "a"}])

    assert seen(state).posts == 3
  end

  test "any other 500 is not sent again", %{state: state, wren: wren} do
    # A server error without the push-rejected words: not known to have landed nothing.
    put(state, %{boom: 1})

    assert {:error, %{kind: :sima_qian_gitea_failed}} = write(wren, [{:create, "a.md", "a"}])
    assert seen(state).posts == 1
  end

  test "a write to another repository never waits on a held one; the held one's waiter is refused at its bound",
       %{state: state, wren: wren, house: house} do
    {:ok, located} = Gitea.locate(house)
    test = self()

    holder =
      Task.async(fn ->
        WriteLock.hold(located, 1_000, fn ->
          send(test, :holding)

          receive do
            :let_go -> :ok
          end
        end)
      end)

    assert_receive :holding
    assert {:ok, _} = write(wren, [{:create, "a.md", "a"}])

    configure(%{{:sima_qian, :write_wait_ms} => 50})

    assert {:error, %{kind: :sima_qian_repos_busy}} =
             write(house, [{:create, "b.md", "b"}])

    assert seen(state).posts == 1
    send(holder.pid, :let_go)
    assert :ok = Task.await(holder)
    assert {:ok, _} = write(house, [{:create, "b.md", "b"}])
  end

  test "a holder that dies lets the next writer in" do
    key = {:test, System.unique_integer([:positive])}
    test = self()

    {pid, ref} =
      spawn_monitor(fn ->
        WriteLock.hold(key, 1_000, fn ->
          send(test, :holding)
          exit(:gone)
        end)
      end)

    assert_receive :holding
    assert_receive {:DOWN, ^ref, :process, ^pid, :gone}
    assert :ran = WriteLock.hold(key, 1_000, fn -> :ran end)
  end

  test "a holder asking again for its own repository runs at once" do
    key = {:test, System.unique_integer([:positive])}
    assert :inner = WriteLock.hold(key, 10, fn -> WriteLock.hold(key, 10, fn -> :inner end) end)
  end
end

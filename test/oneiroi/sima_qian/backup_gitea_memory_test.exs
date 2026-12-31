defmodule Oneiroi.SimaQian.BackupGiteaMemoryTest do
  @moduledoc """
  The backup's memory on Gitea (sima-qian#100): a large day file is sent
  streamed and its answer read without its content, so the job's process
  never holds the file, its base64 or Gitea's copy of it; a file past the
  bound is left out by name while the rest lands; a stopped run's
  staging directory is removed by the next; the staging directory is
  bounded on the disk.
  """
  # Sync: reads or writes the event store across streams, one log for every test, never rolled back.
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon.Events.IdMinted
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Config.Secret
  alias Oneiroi.Fixtures
  alias Oneiroi.SimaQian.Backup
  alias Oneiroi.SimaQian.Repos
  alias Oneiroi.SimaQian.Repos.Contents

  # One day's lines, each event carrying this many bytes of text.
  @events 400
  @event_bytes 100_000

  defmodule Server do
    @moduledoc """
    Gitea as a backup reaches it, answering a commit as Gitea does: every
    file it committed sent back whole, in base64.
    """
    import Plug.Conn

    def init(state), do: state

    def call(conn, state) do
      {:ok, body, conn} = read_body(conn, length: 500_000_000)
      route(conn, state, conn.method, conn.path_info, body)
    end

    defp route(conn, state, "GET", ["api", "v1", "repos", o, r, "git", "trees", _ref], _body) do
      case Agent.get(state, &Map.get(&1, "#{o}/#{r}", %{})) do
        empty when map_size(empty) == 0 ->
          json(conn, 404, %{})

        files ->
          tree = for {p, b} <- files, do: %{type: "blob", path: p, sha: Repos.Local.sha(b)}
          json(conn, 200, %{tree: tree, truncated: false, total_count: length(tree)})
      end
    end

    defp route(conn, state, "GET", ["api", "v1", "repos", o, r, "git", "blobs", sha], _body) do
      files = Agent.get(state, &Map.get(&1, "#{o}/#{r}", %{}))

      case Enum.find(files, fn {_p, b} -> Repos.Local.sha(b) == sha end) do
        {_p, b} -> json(conn, 200, %{sha: sha, size: byte_size(b), content: Base.encode64(b)})
        nil -> json(conn, 404, %{})
      end
    end

    defp route(conn, state, "POST", ["api", "v1", "repos", o, r, "contents"], body) do
      %{"files" => changes} = Jason.decode!(body)
      repo = "#{o}/#{r}"

      Agent.update(state, fn s ->
        files =
          Enum.reduce(changes, Map.get(s, repo, %{}), fn
            %{"operation" => "delete", "path" => p}, files -> Map.delete(files, p)
            %{"path" => p, "content" => c}, files -> Map.put(files, p, Base.decode64!(c))
          end)

        Map.put(s, repo, files)
      end)

      sha = :crypto.hash(:sha, body) |> Base.encode16(case: :lower)

      answered =
        for %{"path" => p} = c <- changes,
            do: %{name: Path.basename(p), path: p, content: c["content"], encoding: "base64"}

      json(conn, 201, %{files: answered, commit: %{url: "u", sha: sha}, verification: nil})
    end

    defp route(conn, _state, _method, _path, _body), do: json(conn, 404, %{})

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

    r = Fixtures.resident!(a, "wren-#{System.unique_integer([:positive])}")
    {:ok, _} = Oneiroi.AgathosDaimon.mint_id(r.id, "bookmark", witness)
    on_exit(fn -> File.rm_rf!(Backup.dir(r.id)) end)

    state = start_supervised!({Agent, fn -> %{} end})
    server = start_supervised!({Bandit, plug: {Server, state}, ip: {127, 0, 0, 1}, port: 0})
    {:ok, {_ip, port}} = ThousandIsland.listener_info(server)

    configure(%{
      {:sima_qian, :repos_client} => Repos.Gitea,
      {:sima_qian, :gitea_url} => "http://127.0.0.1:#{port}",
      {:sima_qian, :gitea_token} => Secret.wrap("token")
    })

    {:ok, r: r, actor: witness, state: state}
  end

  # A long day on one of her streams: @events lines of @event_bytes each.
  defp long_day!(r, actor) do
    for part <- Enum.chunk_every(1..@events, 100) do
      events =
        for n <- part do
          %EventStore.EventData{
            event_type: "Elixir.Oneiroi.AgathosDaimon.Events.IdMinted",
            data: %IdMinted{
              actor: actor,
              at: Clock.now(),
              id: r.id,
              kind: String.duplicate("w", @event_bytes),
              number: n
            },
            metadata: %{}
          }
        end

      :ok = Oneiroi.EventStore.append_to_stream("journal-#{r.id}", :any_version, events)
    end

    Clock.Fake.advance(120)
  end

  # The most this process held while `fun` ran: its heap and every binary
  # it referenced, sampled each millisecond from beside it.
  defp peak(fun) do
    me = self()
    sampler = spawn_link(fn -> sample(me, 0) end)
    result = fun.()
    send(sampler, {:stop, self()})

    receive do
      {:peak, peak} -> {result, peak}
    end
  end

  defp sample(pid, peak) do
    receive do
      {:stop, from} -> send(from, {:peak, peak})
    after
      1 -> sample(pid, max(peak, held(pid)))
    end
  end

  defp held(pid) do
    case :erlang.process_info(pid, [:memory, :binary]) do
      [memory: heap, binary: binaries] ->
        heap + (binaries |> Enum.uniq_by(&elem(&1, 0)) |> Enum.map(&elem(&1, 1)) |> Enum.sum())

      nil ->
        0
    end
  end

  # One line on her stream larger than `bytes`.
  defp big_line!(r, actor, bytes) do
    event = %EventStore.EventData{
      event_type: "Elixir.Oneiroi.AgathosDaimon.Events.IdMinted",
      data: %IdMinted{
        actor: actor,
        at: Clock.now(),
        id: r.id,
        kind: String.duplicate("w", bytes),
        number: @events + 1
      },
      metadata: %{}
    }

    :ok = Oneiroi.EventStore.append_to_stream("journal-#{r.id}", :any_version, [event])
    Clock.Fake.advance(120)
    bytes
  end

  # A day's lines as the server holds them, part after part.
  defp day_parts(state, day) do
    held = Agent.get(state, fn s -> s |> Map.values() |> Enum.reduce(%{}, &Map.merge/2) end)
    first = "records/events/#{day}.jsonl"

    rest =
      held
      |> Map.keys()
      |> Enum.filter(&String.starts_with?(&1, "records/events/#{day}.part-"))
      |> Enum.sort_by(
        &(&1
          |> String.split(".part-")
          |> List.last()
          |> Integer.parse()
          |> elem(0))
      )

    for path <- [first | rest], Map.has_key?(held, path), do: {path, held[path]}
  end

  defp commits_recorded(r) do
    {:ok, events} = Oneiroi.EventStore.read_stream_forward("resident-#{r.id}", 0, 1_000)
    for %{data: %Oneiroi.AgathosDaimon.Events.BackupCommitted{} = e} <- events, do: e
  end

  defp day_file(state) do
    state
    |> Agent.get(fn s -> s |> Map.values() |> Enum.reduce(%{}, &Map.merge/2) end)
    |> Enum.filter(fn {p, _b} -> String.starts_with?(p, "records/events/") end)
    |> Enum.max_by(fn {_p, b} -> byte_size(b) end)
  end

  test "a long day is sent streamed: the job never holds the file, its base64 or Gitea's answer",
       %{r: r, actor: actor, state: state} do
    long_day!(r, actor)
    {result, peak} = peak(fn -> Backup.run(r.id, actor) end)
    assert {:ok, %{commits: [_ | _]}} = result

    # The day landed whole, byte for byte as the export staged it.
    {_path, bytes} = day_file(state)
    size = byte_size(bytes)
    assert size > @events * @event_bytes

    # Before: the file read whole, its base64 and the answer's base64
    # decoded, five times the file (measured 2026-12-29: 210MB for a
    # 40MB day; 21MB streamed). Streamed, a read of the store's batch and a piece
    # of the file at a time.
    assert peak < size, "the job held #{peak} bytes for a #{size}-byte day file"
  end

  # sima-qian#102: a day past the bound was left out whole, and its run
  # recorded no watermark, so no night ever got past that day.
  test "a day's lines past the bound go in parts, each under it, and the day lands with its watermark",
       %{r: r, actor: actor, state: state} do
    long_day!(r, actor)
    bound = div(@events * @event_bytes, 2)
    configure(%{{:sima_qian, :commit_file_bytes} => bound})

    assert {:ok, %{commits: [_ | _]}} = Backup.run(r.id, actor)
    parts = day_parts(state, "2026-10-26")
    assert [{"records/events/2026-10-26.jsonl", _} | _] = parts
    assert length(parts) >= 3
    assert Enum.all?(parts, fn {_path, bytes} -> byte_size(bytes) <= bound end)

    # The parts are the day's lines in order, none lost or repeated.
    sequences =
      parts
      |> Enum.flat_map(fn {_path, bytes} -> String.split(bytes, "\n", trim: true) end)
      |> Enum.map(&(&1 |> Jason.decode!() |> Map.fetch!("sequence")))

    assert sequences == Enum.to_list(1..length(sequences))
    assert length(sequences) > @events
    assert [%{lines: lines}] = commits_recorded(r)
    assert lines == length(sequences)

    # A day kept as it stands keeps all its parts.
    Clock.Fake.advance(86_400)
    {:ok, _} = Oneiroi.AgathosDaimon.mint_id(r.id, "bookmark", actor)
    Clock.Fake.advance(120)
    assert {:ok, _} = Backup.run(r.id, actor)
    assert day_parts(state, "2026-10-26") == parts
  end

  test "a file past the bound that no part can hold is left out by name; the rest lands and no watermark is taken",
       %{r: r, actor: actor, state: state} do
    long_day!(r, actor)
    bound = div(@events * @event_bytes, 4)
    big = big_line!(r, actor, bound + 1)
    configure(%{{:sima_qian, :commit_file_bytes} => bound})

    assert {:error, %{kind: :sima_qian_backup_file_too_large} = e} = Backup.run(r.id, actor)
    assert [{"records/events/2026-10-26.part-" <> _ = path, size}] = e.details[:files]
    assert size > big

    held = Agent.get(state, fn s -> s |> Map.values() |> Enum.reduce(%{}, &Map.merge/2) end)
    assert Map.has_key?(held, "records/README.md")
    assert Map.has_key?(held, "records/events/2026-10-26.jsonl")
    refute Map.has_key?(held, path)

    # Nothing was taken for backed up: no backup recorded on her stream.
    assert commits_recorded(r) == []

    # Raised, the next run sends it and lands.
    configure(%{{:sima_qian, :commit_file_bytes} => 1_000_000_000})
    assert {:ok, %{commits: [_ | _]}} = Backup.run(r.id, actor)
    assert [{_path, bytes}] = day_parts(state, "2026-10-26")
    assert byte_size(bytes) > @events * @event_bytes + big
  end

  test "a stopped run's staging directory is removed by the resident's next run", %{
    r: r,
    actor: actor
  } do
    stale = Path.join(System.tmp_dir!(), "oneiroi-export-#{r.id}-1")
    File.mkdir_p!(stale)
    File.write!(Path.join(stale, "left.jsonl"), "a stopped run's day\n")

    other =
      Path.join(System.tmp_dir!(), "oneiroi-export-other-#{System.unique_integer([:positive])}")

    File.mkdir_p!(other)
    on_exit(fn -> File.rm_rf!(other) end)

    assert {:ok, _} = Backup.run(r.id, actor)
    refute File.exists?(stale)
    assert File.dir?(other)
    assert Path.wildcard(Path.join(System.tmp_dir!(), "oneiroi-export-#{r.id}-*")) == []
  end

  test "the staging directory past its bound stops the export by name, nothing committed",
       %{r: r, actor: actor, state: state} do
    Clock.Fake.advance(120)
    configure(%{{:sima_qian, :export_disk_bytes} => 0})
    assert {:error, %{kind: :sima_qian_export_disk_full}} = Backup.run(r.id, actor)
    assert Agent.get(state, & &1) == %{}
    assert Path.wildcard(Path.join(System.tmp_dir!(), "oneiroi-export-#{r.id}-*")) == []
  end

  describe "Contents" do
    @answer Jason.encode!(%{
              files: [
                %{path: "a", content: Base.encode64(String.duplicate("x", 300)), sha: "1"},
                %{path: "b", content: nil},
                %{path: "c\\\"d", content: "es\\\"caped"}
              ],
              commit: %{sha: "abc"}
            })

    test "drops every content however the answer is cut into chunks" do
      expected = %{
        "files" => [
          %{"path" => "a", "content" => nil, "sha" => "1"},
          %{"path" => "b", "content" => nil},
          %{"path" => "c\\\"d", "content" => nil}
        ],
        "commit" => %{"sha" => "abc"}
      }

      for cut <- 0..byte_size(@answer), size <- [1, 3, 7, 64] do
        <<first::binary-size(cut), rest::binary>> = @answer

        {kept, nil} =
          [first | for(<<c::binary-size(size) <- rest>>, do: c) ++ [tail(rest, size)]]
          |> Enum.reduce(Contents.new(), &Contents.feed(&2, &1))
          |> Contents.finish()

        assert Jason.decode!(kept) == expected, "cut at #{cut}, chunks of #{size}"
      end
    end

    defp tail(rest, size),
      do:
        binary_part(
          rest,
          byte_size(rest) - rem(byte_size(rest), size),
          rem(byte_size(rest), size)
        )

    test "folds a blob's base64 into its hash as it streams" do
      bytes = :crypto.strong_rand_bytes(10_001)
      answer = Jason.encode!(%{sha: "s", content: Base.encode64(bytes), size: 10_001})
      start = {:crypto.hash_update(:crypto.hash_init(:sha256), ["p", <<0>>]), "", 0}

      for size <- [1, 5, 4096] do
        {_kept, acc} =
          (for(<<c::binary-size(size) <- answer>>, do: c) ++ [tail(answer, size)])
          |> Enum.reduce(Contents.new(&Contents.hash_fold/2, start), &Contents.feed(&2, &1))
          |> Contents.finish()

        assert Contents.hash_final(acc) ==
                 {:ok, :crypto.hash(:sha256, ["p", <<0>>, bytes]), 10_001}
      end
    end

    test "a streamed body is the JSON of its files, a staged file encoded whole, its length exact" do
      path = Path.join(System.tmp_dir!(), "contents-#{System.unique_integer([:positive])}")
      bytes = :crypto.strong_rand_bytes(3 * 65_536 + 7)
      File.write!(path, bytes)
      on_exit(fn -> File.rm(path) end)

      meta = %{branch: "main", message: "m \"q\"", author: %{name: "n", email: "e"}}

      files = [
        %{operation: "create", path: "a", content: {:file, path}},
        %{operation: "update", path: "b", content: ["it", "er"], sha: "s"},
        %{operation: "delete", path: "c", sha: "t"}
      ]

      {body, length} = Contents.body(meta, files)
      sent = body |> Enum.to_list() |> IO.iodata_to_binary()
      assert byte_size(sent) == length

      assert Jason.decode!(sent) == %{
               "branch" => "main",
               "message" => "m \"q\"",
               "author" => %{"name" => "n", "email" => "e"},
               "files" => [
                 %{"operation" => "create", "path" => "a", "content" => Base.encode64(bytes)},
                 %{
                   "operation" => "update",
                   "path" => "b",
                   "content" => Base.encode64("iter"),
                   "sha" => "s"
                 },
                 %{"operation" => "delete", "path" => "c", "sha" => "t"}
               ]
             }
    end
  end
end

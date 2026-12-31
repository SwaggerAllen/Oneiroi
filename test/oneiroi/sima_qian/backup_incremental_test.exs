defmodule Oneiroi.SimaQian.BackupIncrementalTest do
  @moduledoc """
  The nightly backup after 2026-12-04 (sima-qian#82): a night writes the
  days with something new and leaves every other day as the repository
  has it, so an event version bump never rewrites history; each change
  carries the blob it replaces, so nothing is downloaded to learn it; and
  a class's changes go in commits capped by size, a failure part-way
  leaving the parts before it landed and the next run sending the rest.
  """
  # Sync: reads or writes the event store across streams, one log for every test, never rolled back.
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon.Commands
  alias Oneiroi.AgathosDaimon.Events.BackupCommitted
  alias Oneiroi.AgathosDaimon.Events.IdMinted
  alias Oneiroi.AgathosDaimon.Router
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Config.Secret
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.ConversationStore.ContextRecord
  alias Oneiroi.Kumbukumbu.ConversationStore.ContextTexts
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.SimaQian.Backup
  alias Oneiroi.SimaQian.Export
  alias Oneiroi.SimaQian.Leaves
  alias Oneiroi.SimaQian.Merkle
  alias Oneiroi.SimaQian.RecordFiles
  alias Oneiroi.SimaQian.Repos

  @day1 "records/events/2026-10-26.jsonl"
  @day2 "records/events/2026-10-27.jsonl"
  @day3 "records/events/2026-10-28.jsonl"

  setup do
    a = Fixtures.account!()
    r = Fixtures.resident!(a)
    actor = Actor.new(:witness, a.id)
    {:ok, 1} = Oneiroi.AgathosDaimon.mint_id(r.id, "bookmark", actor)
    on_exit(fn -> File.rm_rf!(Backup.dir(r.id)) end)
    Clock.Fake.advance(120)
    {:ok, r: r, a: a, actor: actor, repo: {:resident, r.id}, working: Backup.dir(r.id)}
  end

  # The paths a run's commits changed, in the working repository.
  defp changed(working, commits) when is_list(commits),
    do: commits |> Enum.flat_map(fn {_class, sha} -> changed(working, sha) end) |> Enum.sort()

  defp changed(working, sha),
    do:
      working
      |> Fixtures.git!(["diff-tree", "--root", "--no-commit-id", "--name-only", "-r", sha])
      |> String.split("\n", trim: true)

  # A day later, one new line on it, past the watermark.
  defp next_day!(r, actor) do
    Clock.Fake.advance(86_400)
    {:ok, _} = Oneiroi.AgathosDaimon.mint_id(r.id, "bookmark", actor)
    Clock.Fake.advance(120)
  end

  # The day file as the repository holds it, made to differ from what the
  # export renders today: as a line written at an older event version
  # differs once an upcaster runs (the 2026-12-04 night).
  defp older!(repo, path) do
    {:ok, bytes, sha} = Repos.read(repo, path)
    older = String.replace(bytes, ~s("version":1), ~s("version":0))
    refute older == bytes
    {:ok, _} = Repos.write(repo, [{:put, path, older, sha}], "an older shape", Repos.platform())
    older
  end

  # A turn's context record appended as the turn wrote it: inline, as
  # before references (legacy), or by citation; its words in the store.
  defp context!(r, a, actor, n, legacy?) do
    {:ok, key} = Kumbukumbu.main_session(r.id, a.id, actor)
    text = "section #{n}"
    digest = ContextRecord.hash(text)

    injection =
      if legacy?,
        do: %{label: "memory", text: text},
        else: %{label: "memory", digest: digest, cites: [ContextRecord.cite(digest)]}

    data = %Oneiroi.Kumbukumbu.Events.ContextAssembled{
      actor: actor,
      at: Clock.now(),
      id: "#{r.id}-#{key}-#{n}",
      resident_id: r.id,
      session_key: key,
      turn_ref: "t#{n}",
      injections: [injection]
    }

    Scope.resident(r.id, fn -> ContextTexts.insert(Repo, r.id, %{digest => text}, Clock.now()) end)

    :ok =
      Oneiroi.EventStore.append_to_stream("conversation-#{r.id}-#{key}", :any_version, [
        %EventStore.EventData{
          event_type: "Elixir.Oneiroi.Kumbukumbu.Events.ContextAssembled",
          data: data,
          metadata: %{}
        }
      ])

    "records/context/#{digest}.txt"
  end

  # Her backups' records, in order, off her stream.
  defp marks(r) do
    {:ok, events} = Oneiroi.EventStore.read_stream_forward("resident-#{r.id}", 0, 10_000)
    for %{data: %BackupCommitted{} = e} <- events, do: e
  end

  # The last line's sequence in a day file's bytes.
  defp last_sequence(bytes),
    do:
      bytes
      |> String.split("\n", trim: true)
      |> List.last()
      |> Jason.decode!()
      |> Map.fetch!("sequence")

  # A day of heavy lines on one of her streams.
  defp heavy_day!(r, actor) do
    events =
      for n <- 1..20 do
        %EventStore.EventData{
          event_type: "Elixir.Oneiroi.AgathosDaimon.Events.IdMinted",
          data: %IdMinted{
            actor: actor,
            at: Clock.now(),
            id: r.id,
            kind: String.duplicate("w", 10_000),
            number: n
          },
          metadata: %{}
        }
      end

    :ok = Oneiroi.EventStore.append_to_stream("journal-#{r.id}", :any_version, events)
  end

  defp attested_root(working),
    do: Merkle.root(Path.join(working, "records"), &RecordFiles.per_item?/1)

  test "a night with nothing new writes nothing; a new day writes that day alone", %{
    r: r,
    actor: actor,
    working: working
  } do
    assert {:ok, %{commits: [{"machine", first}]}} = Oneiroi.SimaQian.backup(r.id, actor)
    assert @day1 in changed(working, first)

    Clock.Fake.advance(120)
    assert {:ok, %{commits: []}} = Oneiroi.SimaQian.backup(r.id, actor)

    next_day!(r, actor)
    assert {:ok, %{commits: commits, root: root}} = Oneiroi.SimaQian.backup(r.id, actor)
    assert changed(working, commits) == [@day2]
    assert root == attested_root(working)
  end

  test "a past day is never written again: its lines stay as the repository holds them, and the root is the repository's",
       %{r: r, actor: actor, repo: repo, working: working} do
    assert {:ok, _} = Oneiroi.SimaQian.backup(r.id, actor)
    older = older!(repo, @day1)

    next_day!(r, actor)
    assert {:ok, %{commits: commits, root: root}} = Oneiroi.SimaQian.backup(r.id, actor)
    assert changed(working, commits) == [@day2]
    assert Repos.text(repo, @day1) == older
    assert root == attested_root(working)
    assert {:ok, :held} = Oneiroi.SimaQian.attest(r.id, actor)

    # The day's lines carry on the ordinals the past day left off at.
    [last] = Repos.text(repo, @day1) |> String.split("\n", trim: true) |> Enum.take(-1)
    [next] = Repos.text(repo, @day2) |> String.split("\n", trim: true) |> Enum.take(1)
    assert Jason.decode!(next)["sequence"] == Jason.decode!(last)["sequence"] + 1
  end

  # sima-qian#98: every night writes its own turns' context files, and
  # each one re-read every day of history holding a legacy context line.
  test "legacy context days are normalized by the first backup with context files alone", %{
    r: r,
    a: a,
    actor: actor,
    repo: repo,
    working: working
  } do
    legacy = context!(r, a, actor, 1, true)
    Clock.Fake.advance(120)
    assert {:ok, %{commits: first}} = Oneiroi.SimaQian.backup(r.id, actor)
    assert @day1 in changed(working, first)
    assert legacy in changed(working, first)
    older = older!(repo, @day1)

    Clock.Fake.advance(86_400)
    fresh = context!(r, a, actor, 2, false)
    Clock.Fake.advance(120)
    assert {:ok, %{commits: commits}} = Oneiroi.SimaQian.backup(r.id, actor)
    assert changed(working, commits) == Enum.sort([@day2, fresh])
    assert Repos.text(repo, @day1) == older
  end

  # sima-qian#99: every night read every context text of the history
  # back from the store to check the file it already had, thirteen
  # minutes of the night that died on 2026-12-26.
  test "a context file the repository holds is kept without its text being read", %{
    r: r,
    a: a,
    actor: actor,
    repo: repo,
    working: working
  } do
    first = context!(r, a, actor, 1, false)
    Clock.Fake.advance(120)
    assert {:ok, %{commits: commits}} = Oneiroi.SimaQian.backup(r.id, actor)
    assert first in changed(working, commits)
    bytes = Repos.text(repo, first)

    # Its text gone from the store: a night that read it would fail.
    Scope.resident(r.id, fn ->
      Repo.query!("DELETE FROM public.kumbukumbu_context_text WHERE resident_id = $1::uuid", [
        Ecto.UUID.dump!(r.id)
      ])
    end)

    Clock.Fake.advance(86_400)
    second = context!(r, a, actor, 2, false)
    Clock.Fake.advance(120)
    assert {:ok, %{commits: commits}} = Oneiroi.SimaQian.backup(r.id, actor)
    assert changed(working, commits) == Enum.sort([@day2, second])
    assert Repos.text(repo, first) == bytes
  end

  test "a day the repository lacks is written again", %{r: r, actor: actor, repo: repo} do
    assert {:ok, _} = Oneiroi.SimaQian.backup(r.id, actor)
    {:ok, bytes, sha} = Repos.read(repo, @day1)
    {:ok, _} = Repos.write(repo, [{:delete, @day1, sha}], "lost", Repos.platform())

    Clock.Fake.advance(120)
    assert {:ok, %{commits: [{"machine", _}]}} = Oneiroi.SimaQian.backup(r.id, actor)
    assert Repos.text(repo, @day1) == bytes
  end

  test "a file the backup removes takes its kept leaf with it", %{
    r: r,
    actor: actor,
    repo: repo
  } do
    assert {:ok, _} = Oneiroi.SimaQian.backup(r.id, actor)

    {:ok, _} =
      Repos.write(repo, [{:create, "records/stray.md", "by hand\n"}], "stray", Repos.platform())

    assert {:ok, :mismatch} = Oneiroi.SimaQian.attest(r.id, actor)
    assert Map.has_key?(Leaves.cached(r.id), "records/stray.md")

    Clock.Fake.advance(120)
    assert {:ok, %{root: root}} = Oneiroi.SimaQian.backup(r.id, actor)
    refute Repos.exists?(repo, "records/stray.md")
    refute Map.has_key?(Leaves.cached(r.id), "records/stray.md")
    assert Map.has_key?(Leaves.cached(r.id), @day1)
    assert {:ok, :held} = Oneiroi.SimaQian.attest(r.id, actor)
    assert {:ok, snapshot} = Repos.snapshot(repo)
    assert {:ok, ^root, []} = Leaves.root(r.id, snapshot)
  end

  test "a watermark that no longer names the same lines writes every day again", %{
    r: r,
    actor: actor,
    repo: repo
  } do
    assert {:ok, %{root: root, commits: [{"machine", sha}]}} =
             Oneiroi.SimaQian.backup(r.id, actor)

    {:ok, rendered, _} = Repos.read(repo, @day1)
    _older = older!(repo, @day1)

    # As a stream newly exported would leave it: the lines the watermark
    # counts are no longer the same events.
    {:ok, _} =
      Router.dispatch_sited(%Commands.RecordBackup{
        actor: actor,
        at: Clock.now(),
        id: r.id,
        sequence: 3,
        root: root,
        commit: sha,
        lines: 2,
        digest: String.duplicate("0", 64)
      })

    Clock.Fake.advance(120)
    assert {:ok, %{commits: [{"machine", _}]}} = Oneiroi.SimaQian.backup(r.id, actor)
    assert Repos.text(repo, @day1) == rendered
  end

  test "a session's privacy changing writes the conversations of every day it spoke, never those days' lines",
       %{r: r, a: a, repo: repo, actor: actor} do
    brain = Actor.new(:resident, r.id, "fake/model")
    unique = "heron-#{System.unique_integer([:positive])}"
    {:ok, key} = Kumbukumbu.open_session(r.id, "free_time", "brain", [a.id], brain, private: true)
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        r.id,
        key,
        "t-alone",
        at,
        [
          %{role: :user, content: "Shall we bake?", sent_at: at},
          %{role: :assistant, content: "I watched a #{unique}.", sent_at: at, actor: brain}
        ],
        brain
      )

    Clock.Fake.advance(120)
    assert {:ok, _} = Oneiroi.SimaQian.backup(r.id, actor)
    conversations = "records/conversations/2026-10-26.md"
    refute Repos.text(repo, conversations) =~ unique
    lines = Repos.text(repo, @day1)

    Clock.Fake.advance(86_400)
    :ok = Kumbukumbu.share_session(r.id, key, "for you to read", brain)
    Clock.Fake.advance(120)
    assert {:ok, %{commits: commits}} = Oneiroi.SimaQian.backup(r.id, actor)
    changed = changed(Backup.dir(r.id), commits)
    assert conversations in changed
    refute @day1 in changed
    assert Repos.text(repo, conversations) =~ unique
    assert Repos.text(repo, @day1) == lines
  end

  # sima-qian#102: a run behind by many days staged them all at once and
  # stopped past the disk bound, every night, recording nothing.
  test "a run's staging holds one day at a time, so a backlog past the disk bound still lands",
       %{r: r, actor: actor, repo: repo} do
    heavy_day!(r, actor)

    for _ <- 1..2 do
      Clock.Fake.advance(86_400)
      heavy_day!(r, actor)
    end

    Clock.Fake.advance(120)
    # Past one day and the run's own files, short of two days.
    configure(%{{:sima_qian, :export_disk_bytes} => 300_000})
    assert {:ok, _} = Oneiroi.SimaQian.backup(r.id, actor)
    assert byte_size(Repos.text(repo, @day2)) > 200_000
    assert byte_size(Repos.text(repo, @day3)) > 200_000
    assert length(marks(r)) == 3
  end

  # sima-qian#102: a step's watermark past a session's privacy change
  # would leave a day copy it shows unwritten for every later run.
  test "a watermark passes a session's privacy change only once every day it shows is written",
       %{r: r, a: a, repo: repo, actor: actor} do
    brain = Actor.new(:resident, r.id, "fake/model")
    {:ok, key} = Kumbukumbu.open_session(r.id, "free_time", "brain", [a.id], brain, private: true)
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        r.id,
        key,
        "t-alone",
        at,
        [
          %{role: :user, content: "Shall we bake?", sent_at: at},
          %{role: :assistant, content: "I watched a heron.", sent_at: at, actor: brain}
        ],
        brain
      )

    Clock.Fake.advance(120)
    assert {:ok, _} = Oneiroi.SimaQian.backup(r.id, actor)
    [%{lines: since}] = marks(r)

    Clock.Fake.advance(86_400)
    :ok = Kumbukumbu.share_session(r.id, key, "for you to read", brain)
    Clock.Fake.advance(120)
    {:ok, head} = Repos.snapshot(repo)
    {:ok, run} = Export.prepare(r.id, present: MapSet.new(Map.keys(head)), context_blobs: head)
    assert Export.days(run) == ["2026-10-26", "2026-10-27"]

    assert Export.mark(run, ["2026-10-27"]).lines == since
    assert Export.mark(run, ["2026-10-26", "2026-10-27"]).lines > since
  end

  test "a class's changes split by size and count, a larger file alone" do
    put = fn path, n -> {:put, path, String.duplicate("x", n), nil} end
    changes = [put.("a", 4), put.("b", 4), put.("c", 20), {:delete, "d", "sha"}, put.("e", 3)]

    assert Backup.chunks(changes, 10, 100) == [
             [put.("a", 4), put.("b", 4)],
             [put.("c", 20)],
             [{:delete, "d", "sha"}, put.("e", 3)]
           ]

    assert Backup.chunks(changes, 1_000, 2) == [
             [put.("a", 4), put.("b", 4)],
             [put.("c", 20), {:delete, "d", "sha"}],
             [put.("e", 3)]
           ]

    assert Backup.chunks([], 10, 10) == []
  end

  defmodule Server do
    @moduledoc """
    Gitea's contents API as far as a backup reaches it: trees, blobs,
    the change-files commit held to its conditions, every request
    recorded, and a commit refused on the turn the test names.
    """
    import Plug.Conn

    def init(state), do: state

    def call(conn, state) do
      {:ok, body, conn} = read_body(conn, length: 100_000_000)
      Agent.update(state, &%{&1 | requests: &1.requests ++ [{conn.method, conn.request_path}]})
      route(conn, state, conn.method, conn.path_info, body)
    end

    defp route(conn, state, "GET", ["api", "v1", "repos", o, r, "git", "trees", _ref], _body) do
      case files(state, "#{o}/#{r}") do
        empty when map_size(empty) == 0 ->
          json(conn, 404, %{})

        files ->
          tree = for {p, b} <- files, do: %{type: "blob", path: p, sha: Repos.Local.sha(b)}
          json(conn, 200, %{tree: tree, truncated: false, total_count: length(tree)})
      end
    end

    defp route(conn, state, "GET", ["api", "v1", "repos", o, r, "git", "blobs", sha], _body) do
      case Enum.find(files(state, "#{o}/#{r}"), fn {_p, b} -> Repos.Local.sha(b) == sha end) do
        {_p, b} -> json(conn, 200, %{content: Base.encode64(b)})
        nil -> json(conn, 404, %{})
      end
    end

    defp route(conn, state, "POST", ["api", "v1", "repos", o, r, "contents"], body) do
      %{"files" => changes} = Jason.decode!(body)
      repo = "#{o}/#{r}"

      paths = Enum.map(changes, & &1["path"])
      seen = Agent.get(state, & &1.observe).()

      Agent.get_and_update(state, fn s ->
        posts = s.posts + 1
        s = %{s | posts: posts, sent: s.sent ++ [paths], seen: s.seen ++ [{paths, seen}]}

        cond do
          posts in s.fail or Enum.any?(paths, &(&1 in s.fail_paths)) ->
            {{500, %{message: "out of memory"}}, s}

          (why = refused(Map.get(s.repos, repo, %{}), changes)) != nil ->
            {{422, %{message: why}}, s}

          true ->
            files = Enum.reduce(changes, Map.get(s.repos, repo, %{}), &apply_change/2)
            sha = :crypto.hash(:sha, "#{posts}") |> Base.encode16(case: :lower)
            {{201, %{commit: %{sha: sha}}}, %{s | repos: Map.put(s.repos, repo, files)}}
        end
      end)
      |> then(fn {status, out} -> json(conn, status, out) end)
    end

    defp route(conn, _state, _method, _path, _body), do: json(conn, 404, %{})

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

  describe "on Gitea" do
    setup %{a: a} do
      witness = Actor.new(:witness, a.id)

      {:ok, _} =
        Oneiroi.Seshat.household_propose_contract(witness, "We share this house.", "founding")

      wren = Fixtures.resident!(a, "wren-#{System.unique_integer([:positive])}")
      {:ok, _} = Oneiroi.AgathosDaimon.mint_id(wren.id, "bookmark", witness)
      on_exit(fn -> File.rm_rf!(Backup.dir(wren.id)) end)
      Clock.Fake.advance(120)

      state =
        start_supervised!(
          {Agent,
           fn ->
             %{
               repos: %{},
               requests: [],
               posts: 0,
               sent: [],
               fail: [],
               fail_paths: [],
               seen: [],
               observe: fn -> nil end
             }
           end}
        )

      server = start_supervised!({Bandit, plug: {Server, state}, ip: {127, 0, 0, 1}, port: 0})
      {:ok, {_ip, port}} = ThousandIsland.listener_info(server)

      configure(%{
        {:sima_qian, :repos_client} => Repos.Gitea,
        {:sima_qian, :gitea_url} => "http://127.0.0.1:#{port}",
        {:sima_qian, :gitea_token} => Secret.wrap("token"),
        {:sima_qian, :commit_files} => 1
      })

      {:ok, wren: wren, state: state}
    end

    defp requests(state), do: Agent.get(state, & &1.requests)

    # The day files a run's staging directory holds now.
    defp staged_days(r),
      do:
        [System.tmp_dir!(), "oneiroi-export-#{r.id}-*", "records", "events", "*.jsonl"]
        |> Path.join()
        |> Path.wildcard()
        |> Enum.map(&Path.basename/1)
        |> Enum.sort()

    defp blob_reads(state),
      do: state |> requests() |> Enum.count(fn {m, p} -> m == "GET" and p =~ ~r{/git/blobs/} end)

    defp records_root(state),
      do:
        state
        |> held()
        |> Enum.filter(fn {p, _} -> String.starts_with?(p, "records/") end)
        |> Enum.map(fn {p, b} -> {String.replace_prefix(p, "records/", ""), b} end)
        |> Merkle.root_of()

    # Every file the server holds, whichever repository.
    defp held(state),
      do: Agent.get(state, fn s -> s.repos |> Map.values() |> Enum.reduce(%{}, &Map.merge/2) end)

    defp read_contents?(requests),
      do: Enum.any?(requests, fn {m, p} -> m == "GET" and p =~ ~r{/contents/} end)

    test "a backup reads no file to learn its blob, and a class goes in parts with the run's trailers",
         %{wren: wren, actor: actor, state: state} do
      assert {:ok, %{commits: commits}} = Backup.run(wren.id, actor)
      assert length(commits) > 1
      refute read_contents?(requests(state))
      assert Enum.all?(Agent.get(state, & &1.sent), &(length(&1) == 1))

      # Every part a commit of its own, and the next night, with a day's
      # line on top, updates that day and still reads nothing.
      Agent.update(state, &%{&1 | requests: [], sent: []})
      next_day!(wren, actor)
      assert {:ok, %{commits: [{"machine", _}]}} = Backup.run(wren.id, actor)
      assert Agent.get(state, & &1.sent) == [[@day2]]
      refute read_contents?(requests(state))
    end

    # sima-qian#102: a night behind wrote its whole backlog before its
    # first commit and recorded a watermark only once all of it landed.
    test "a run three days behind lands them a day at a time, oldest first, each recorded before the next is staged",
         %{wren: wren, actor: actor, state: state} do
      next_day!(wren, actor)
      next_day!(wren, actor)
      Clock.Fake.advance(120)

      Agent.update(state, fn s ->
        %{s | observe: fn -> {length(marks(wren)), staged_days(wren)} end}
      end)

      assert {:ok, %{commits: commits}} = Backup.run(wren.id, actor)
      seen = Agent.get(state, & &1.seen)
      days = [@day1, @day2, @day3]
      assert seen |> Enum.flat_map(&elem(&1, 0)) |> Enum.filter(&(&1 in days)) == days

      # Each day went with only itself staged, once the days before it
      # were recorded.
      for {day, recorded} <- Enum.with_index(days) do
        assert {_paths, {^recorded, staged}} = Enum.find(seen, &(elem(&1, 0) == [day]))
        assert staged == [Path.basename(day)]
      end

      # Each record's watermark is its day's last line, and the last is the
      # run's own, on its last commit.
      held = held(state)
      marks = marks(wren)
      assert Enum.map(marks, & &1.lines) == Enum.map(days, &last_sequence(held[&1]))
      assert List.last(marks).commit == commits |> List.last() |> elem(1)

      # Up to date, a night with nothing new writes and records nothing,
      # and one with a new day is one step, as before.
      Clock.Fake.advance(120)
      Agent.update(state, &%{&1 | sent: []})
      assert {:ok, %{commits: []}} = Backup.run(wren.id, actor)
      assert Agent.get(state, & &1.sent) == []
      next_day!(wren, actor)
      assert {:ok, %{commits: [{"machine", _}]}} = Backup.run(wren.id, actor)
      assert length(marks(wren)) == 4
    end

    test "a run stopped on its third day keeps the two before it; the next starts at the third and sends nothing twice",
         %{wren: wren, actor: actor, state: state} do
      next_day!(wren, actor)
      next_day!(wren, actor)
      Clock.Fake.advance(120)
      Agent.update(state, &%{&1 | fail_paths: [@day3]})

      assert {:error, _} = Backup.run(wren.id, actor)
      held = held(state)
      landed = Map.keys(held)
      assert @day2 in landed
      refute @day3 in landed
      assert [_, second] = marks(wren)
      assert second.lines == last_sequence(held[@day2])

      Agent.update(state, &%{&1 | fail_paths: [], sent: []})
      Clock.Fake.advance(120)
      assert {:ok, _} = Backup.run(wren.id, actor)
      sent = state |> Agent.get(& &1.sent) |> List.flatten()
      assert @day3 in sent
      refute Enum.any?(landed, &(&1 in sent))
      assert [_, _, third] = marks(wren)
      assert third.lines == last_sequence(held(state)[@day3])
    end

    test "a warm cache reads only the files another hand changed, and the root is attestation's",
         %{wren: wren, actor: actor, state: state} do
      assert {:ok, _} = Backup.run(wren.id, actor)

      # A push from outside rewrites a past day.
      Agent.update(state, fn s ->
        repos =
          Map.new(s.repos, fn {name, files} ->
            {name, if(Map.has_key?(files, @day1), do: Map.put(files, @day1, "{}\n"), else: files)}
          end)

        %{s | repos: repos, requests: []}
      end)

      next_day!(wren, actor)
      assert {:ok, %{root: root}} = Backup.run(wren.id, actor)
      assert blob_reads(state) == 1
      assert root == records_root(state)

      Agent.update(state, &%{&1 | requests: []})
      assert {:ok, :held} = Oneiroi.SimaQian.attest(wren.id, actor)
      next_day!(wren, actor)
      assert {:ok, %{root: root}} = Backup.run(wren.id, actor)
      assert blob_reads(state) == 0
      assert root == records_root(state)
      assert {:ok, :held} = Oneiroi.SimaQian.attest(wren.id, actor)
      assert blob_reads(state) == 0
      refute read_contents?(requests(state))
    end

    test "a run that fails part-way leaves its parts landed, and the next sends only the rest",
         %{wren: wren, actor: actor, state: state} do
      Agent.update(state, &%{&1 | fail: [2]})
      assert {:error, _} = Backup.run(wren.id, actor)
      [landed, failed] = Agent.get(state, & &1.sent)
      assert state |> held() |> Map.keys() == landed

      Agent.update(state, &%{&1 | fail: [], sent: []})
      Clock.Fake.advance(120)
      assert {:ok, %{commits: commits, root: root}} = Backup.run(wren.id, actor)
      sent = Agent.get(state, & &1.sent) |> List.flatten()
      assert failed -- sent == []
      refute Enum.any?(landed, &(&1 in sent))
      assert length(commits) == length(sent)

      assert root ==
               state
               |> held()
               |> Enum.filter(fn {p, _} -> String.starts_with?(p, "records/") end)
               |> Enum.map(fn {p, b} -> {String.replace_prefix(p, "records/", ""), b} end)
               |> Merkle.root_of()

      Clock.Fake.advance(120)
      Agent.update(state, &%{&1 | sent: []})
      assert {:ok, %{commits: []}} = Backup.run(wren.id, actor)
      assert Agent.get(state, & &1.sent) == []
    end
  end
end

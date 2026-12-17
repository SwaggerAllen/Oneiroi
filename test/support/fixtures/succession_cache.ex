defmodule Oneiroi.Fixtures.Succession.Cache do
  @moduledoc """
  The succession fixture's stage cache: each `(stage, opts)` walked once
  per run through the real commands, then restored into every later test
  that asks for it, under fresh ids. The walk is the record; the cache is
  a copy of what the walk wrote, never a second way of writing it. A
  stage not yet stored is walked on from the latest earlier stage stored
  with the same options (past `:screened`, from `:screened`, stored
  first), so the stages a run asks for share their common walk.

  ## What a snapshot holds

  Everything the walk wrote, read back at its end once every
  subscription on `$all` has caught up:

    * every row of every table the test's transaction inserted into
      (read under the platform scope; the test began pristine, so each
      row is the walk's);
    * the resident context texts committed with its events, selected by
      the resident ids written by the walk;
    * every stream it created in the event store (`eventstore`, which the
      sandbox does not cover), each event with its place in `$all` or
      its absence from it (a fork's copied lines are unlinked on
      purpose, and the cutover reads that difference, sima-qian#72),
      and every snapshot it wrote;
    * each git repository it made under the records root (the
      residents', the household's, the workspace's, the fork's) and the
      backup's bare one, as its `git fast-export`, or as a plain copy
      when nothing in it names an id;
    * the context it returned, the process scope and the connection's
      scope settings it left.

  ## How a restore lands

  Every id the walk minted (each UUID in what it wrote, the slugs, the
  witness's email, the backup's path) is mapped to a fresh one, and the
  copy is written under the new ids:

    * projection rows inserted into the test's own transaction, so the
      sandbox rolls them back; a serial column takes its sequence's next
      value, in the walk's order. Context texts are committed with the
      restored event streams, as they were on the walk;
    * streams written into the event store's tables beside the log, as
      `Oneiroi.SimaQian.LogCopy` writes a fork's. A linked event takes a
      place in `$all` below zero, behind every subscription's position,
      so no handler reads it again (its rows are restored already) while
      it stays linked for anything that asks; an unlinked one stays
      unlinked. Aggregates for the new ids have never run, so each loads
      from the restored stream and snapshot: no process left from an
      earlier test can answer for them;
    * repositories imported from their export rewritten under the new
      ids (paths, files, messages), checked out clean; each commit's new
      sha replaces the old wherever a row or a line names it;
    * what is derived from an id is derived again: a workspace id
      (`Oneiroi.Janus.workspace_id/2`), an id without its dashes or as a
      Gitea name's twelve characters, and a sha256 whose preimage the
      walk also wrote (her C0 bundle's digest).

  `verify!/1` reads a restored test back and holds it to the snapshot,
  ids aside; `test/oneiroi/janus/succession_cache_test.exs` runs it.

  ## The rule

  A restore must leave exactly what the walk would have, ids aside. So
  the cache is used only where that holds, and the walk runs live
  everywhere else:

    * only into a pristine test, one whose transaction has written
      nothing yet (no transaction id assigned); a walk is stored only
      when it started from one;
    * only for options that are plain data (a function with an
      environment, a pid or a reference could differ between tests);
      a `script:` is run again on the new id after a restore, since the
      fake's scripts live in memory, not in the tables;
    * the key carries what else the walk reads from outside its options:
      the process's fake clock and the fake provider's model list; a
      process-local provider script turns the cache off;
    * a walk that appended to a stream it did not create, linked a line
      into another stream, left a repository with changes outside its
      history, or made anything under the records root but a git
      repository, is not stored;
    * only from a test that is not async: the walk itself needs the
      shared sandbox, since its projectors write from their own
      processes.

  What memory alone holds is not copied: the fake push and provider
  logs, per-resident ETS entries, a repository's reflog. Nor is a digest
  whose preimage the walk never wrote (a turn's input fingerprints,
  `kumbukumbu_context_injection.digest`): kept as the walk wrote it, a
  record nothing compares. `SUCCESSION_CACHE=off` walks every stage live.
  """
  import ExUnit.Assertions

  alias Ecto.Adapters.SQL
  alias Oneiroi.Nisaba.Provider.Fake, as: Provider
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @uuid ~r/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/
  @table :oneiroi_succession_cache
  @es ~s|"eventstore"|

  # Never copied: the migrations' ledger; the projectors' positions in
  # `$all` (one row a projector, every resident's); and the rows a timer
  # writes from whatever ran in the last few seconds (the span
  # collector's batches, the health samples), which land in whichever
  # test holds the shared connection, never one walk's.
  @skip ~w(schema_migrations projection_versions apsu_span apsu_health)

  @doc """
  The context of a house walked to `stage` with `opts`: restored from
  the cache when this stage is stored and the test is pristine;
  otherwise walked, and stored when the walk qualifies. A walk not
  stored starts from the latest earlier stage stored with the same
  options (restored, then walked on by `advance`), or, past
  `:screened`, from `:screened` walked and stored first, so the stages
  a file asks for share their common walk. `walk.(stage)` walks a new
  house to `stage`; `advance.(ctx, stage)` walks one on.
  """
  def fetch(stage, opts, walk, advance) do
    key = key(stage, opts)

    cond do
      key == nil -> walk.(stage)
      System.get_env("SUCCESSION_CACHE") == "off" -> walk.(stage)
      Process.get(:nisaba_fake_script) || Process.get(:nisaba_fake_embed) -> walk.(stage)
      not pristine?() -> walk.(stage)
      snap = lookup(key) -> restore(key, snap, opts)
      true -> build_and_store(key, fn -> from_prefix(stage, opts, walk, advance) end)
    end
  end

  @checkpoint :screened

  defp from_prefix(stage, opts, walk, advance) do
    earlier = Enum.take_while(stages(), &(&1 != stage))
    prefix = Enum.find_value(Enum.reverse(earlier), &stored(&1, opts))

    cond do
      prefix ->
        {pkey, snap} = prefix
        ctx = pkey |> restore(snap, opts) |> advance.(stage)
        # Walked on: no longer the restore `verify!/1` reads.
        Process.delete({__MODULE__, :restored})
        ctx

      @checkpoint in earlier ->
        @checkpoint
        |> key(opts)
        |> build_and_store(fn -> walk.(@checkpoint) end)
        |> advance.(stage)

      true ->
        walk.(stage)
    end
  end

  defp stored(stage, opts) do
    key = key(stage, opts)
    if snap = lookup(key), do: {key, snap}
  end

  # The fixture's stages, in the order its walk reaches them. Its own copy
  # of `Oneiroi.Fixtures.Succession.stages/0`, held equal by its test, so
  # the cache never calls back into the fixture that calls it (a compile
  # cycle in the test build).
  @stages [
    :house,
    :proposed,
    :open,
    :forked,
    :pooled,
    :prepared,
    :screened,
    :judged,
    :deliberating,
    :deciding,
    :nominated,
    :consenting,
    :farewell,
    :rolling
  ]

  @doc "The fixture's stages, in walk order."
  def stages, do: @stages

  @doc "The cache key for `stage` and `opts`, or nil when they are not plain data."
  def key(stage, opts) do
    if plain?(opts) do
      {:ok, models} = Provider.models()
      {stage, opts, Process.get(:oneiroi_fake_now), models}
    end
  end

  defp plain?(term) when is_pid(term) or is_reference(term) or is_port(term), do: false

  defp plain?(term) when is_function(term),
    do: :erlang.fun_info(term, :env) == {:env, []}

  defp plain?(term) when is_list(term), do: Enum.all?(term, &plain?/1)
  defp plain?(term) when is_tuple(term), do: term |> Tuple.to_list() |> plain?()
  defp plain?(%{} = term), do: Enum.all?(term, fn {k, v} -> plain?(k) and plain?(v) end)
  defp plain?(_term), do: true

  # ---- the store ------------------------------------------------------------

  defp lookup(key) do
    case :ets.whereis(@table) do
      :undefined ->
        nil

      _ ->
        case :ets.lookup(@table, key) do
          [{^key, snap}] -> snap
          [] -> nil
        end
    end
  end

  defp store(key, snap) do
    table()
    :ets.insert(@table, {key, snap})
  end

  # The table outlives every test: an heir-less owner that never exits.
  defp table do
    case :ets.whereis(@table) do
      :undefined ->
        parent = self()

        pid =
          spawn(fn ->
            try do
              :ets.new(@table, [:named_table, :public, :set])
            rescue
              ArgumentError -> :ok
            end

            send(parent, :ready)
            Process.sleep(:infinity)
          end)

        receive do
          :ready -> pid
        end

      _ ->
        :ok
    end
  end

  # ---- pristine ---------------------------------------------------------------

  defp tables do
    case :persistent_term.get({__MODULE__, :tables}, nil) do
      nil ->
        tables =
          platform(fn ->
            q!("""
            SELECT c.relname,
                   array_agg(a.attname::text ORDER BY a.attnum) FILTER (WHERE a.attgenerated = ''),
                   array_agg(a.attname::text ORDER BY a.attnum) FILTER (WHERE a.attgenerated = '' AND pg_get_expr(d.adbin, d.adrelid) LIKE 'nextval%')
            FROM pg_class c
            JOIN pg_namespace n ON n.oid = c.relnamespace AND n.nspname = 'public'
            JOIN pg_attribute a ON a.attrelid = c.oid AND a.attnum > 0 AND NOT a.attisdropped
            LEFT JOIN pg_attrdef d ON d.adrelid = c.oid AND d.adnum = a.attnum
            WHERE c.relkind IN ('r', 'p') AND NOT c.relispartition
            GROUP BY c.relname ORDER BY c.relname
            """).rows
          end)
          |> Enum.reject(fn [name | _] -> name in @skip end)
          |> Enum.map(fn [name, cols, serial] -> {name, cols, serial || []} end)

        :persistent_term.put({__MODULE__, :tables}, tables)
        tables

      tables ->
        tables
    end
  end

  # The test's transaction has written nothing yet: no transaction id is
  # assigned until a row is written, in it or in any savepoint of it, and
  # the database holds no committed row but the migrations'. So nothing
  # the test did before the walk can change what the walk does.
  defp pristine?, do: q!("SELECT pg_current_xact_id_if_assigned() IS NULL").rows == [[true]]

  # ---- build and capture ------------------------------------------------------

  defp build_and_store(key, build) do
    before = es_base()
    files = listing()
    ctx = build.()
    quiesce()

    case capture(ctx, before, files) do
      {:ok, snap} -> store(key, snap)
      {:skip, _why} -> :ok
    end

    ctx
  end

  @doc """
  Waits until every subscription on `$all` has caught up with the log,
  so every eventual handler's rows are in before they are read, and none
  lands later in whichever test holds the shared connection next. A
  handler's own writes (a step line's commit, seshat#162's events of it)
  move the log on, so the wait covers what they set off too.
  """
  def quiesce(tries \\ 250) do
    %{rows: [[behind]]} =
      es!(
        """
        SELECT count(*) FROM #{@es}.subscriptions s, #{@es}.streams a
        WHERE s.stream_uuid = '$all' AND a.stream_id = 0 AND COALESCE(s.last_seen, 0) < a.stream_version
        """,
        []
      )

    cond do
      behind == 0 ->
        :ok

      tries == 0 ->
        flunk("the succession cache waited 5 s for #{behind} subscriptions to catch up")

      true ->
        Process.sleep(20) && quiesce(tries - 1)
    end
  end

  defp es_base do
    %{rows: [[streams, all]]} =
      es!(
        "SELECT (SELECT COALESCE(max(stream_id), 0) FROM #{@es}.streams), " <>
          "(SELECT stream_version FROM #{@es}.streams WHERE stream_id = 0)",
        []
      )

    %{rows: snaps} = es!("SELECT source_uuid, source_version FROM #{@es}.snapshots", [])
    %{streams: streams, all: all || 0, snapshots: MapSet.new(snaps, &List.to_tuple/1)}
  end

  defp capture(ctx, before, files) do
    rows = capture_rows()

    found =
      found_ids([
        inspect(ctx, limit: :infinity, printable_limit: :infinity)
        | for({_, _, _, j} <- rows, do: j)
      ])

    es = capture_es(before, found)

    es_text =
      inspect({es.streams, es.events, es.snapshots}, limit: :infinity, printable_limit: :infinity)

    found = MapSet.union(found, found_ids([es_text]))

    with :ok <- es.ok,
         {:ok, repos} <- capture_files(files, ctx) do
      hashes = preimages(rows, es, ctx)
      tokens = tokens(ctx)

      needles =
        Enum.flat_map(found, &[&1, short(&1, 32), short(&1, 12)]) ++
          tokens ++ Enum.map(hashes, &elem(&1, 0))

      {:ok,
       %{
         rows: rows,
         streams: es.streams,
         events: es.events,
         snapshots: es.snapshots,
         repos:
           repos
           |> Task.async_stream(&verbatim(&1, needles), timeout: 60_000)
           |> Enum.map(fn {:ok, r} -> r end),
         ctx: ctx,
         scope: Process.get(:oneiroi_scope),
         settings: settings(),
         ids: found,
         tokens: tokens,
         shorts: shorts(found, rows, es_text),
         hashes: hashes
       }}
    end
  end

  @context_table "kumbukumbu_context_text"

  # Every row of every table this transaction has inserted into (its
  # own statistics, `pg_stat_xact_user_tables`: the test began pristine,
  # so a row it can see is one it wrote). Context texts land with the
  # event store, outside this transaction, and are picked by resident.
  defp capture_rows do
    written =
      q!(
        "SELECT relname FROM pg_stat_xact_user_tables WHERE schemaname = 'public' AND n_tup_ins > 0"
      ).rows
      |> List.flatten()
      |> MapSet.new()
      |> MapSet.delete(@context_table)

    platform_keeping(fn ->
      tables = tables()

      rows =
        for {t, cols, serial} <- tables,
            MapSet.member?(written, t),
            [[json]] = q!(~s|SELECT json_agg(x)::text FROM "#{t}" x|).rows,
            json != nil do
          {t, cols, serial, json}
        end

      rows ++ capture_context(rows, tables)
    end)
  end

  defp capture_context(rows, tables) do
    case List.keyfind(rows, "agathos_daimon_resident", 0) do
      {_, _, _, json} ->
        ids = json |> Jason.decode!() |> Enum.map(& &1["id"])
        capture_context_rows(ids, List.keyfind(tables, @context_table, 0))

      nil ->
        []
    end
  end

  defp capture_context_rows(ids, {table, cols, serial}) do
    query = """
    SELECT json_agg(x)::text FROM (
      SELECT resident_id, digest, convert_from(text, 'UTF8') AS text, at
      FROM kumbukumbu_context_text
      WHERE resident_id::text = ANY($1)
    ) x
    """

    case q!(query, [ids]).rows do
      [[nil]] -> []
      [[json]] -> [{table, cols, serial, json}]
    end
  end

  # Every UUID the walk wrote. The test was pristine and no UUID is
  # written in the code, so each was minted by the walk (or derived from
  # one, `derived/2`).
  defp found_ids(texts) do
    texts
    |> Enum.flat_map(&Regex.scan(@uuid, &1))
    |> List.flatten()
    |> MapSet.new()
  end

  defp capture_es(before, found) do
    %{rows: streams} =
      es!(
        "SELECT stream_id, stream_uuid, stream_version, created_at, deleted_at FROM #{@es}.streams WHERE stream_id > $1 ORDER BY stream_id",
        [before.streams]
      )

    ours? = fn uuid ->
      Enum.any?(Regex.scan(@uuid, uuid), fn [u] -> MapSet.member?(found, u) end)
    end

    streams = Enum.filter(streams, fn [_, uuid | _] -> ours?.(uuid) end)
    ids = Enum.map(streams, &hd/1)

    %{rows: events} =
      es!(
        """
        SELECT se.stream_id, se.stream_version, e.event_id::text, e.event_type,
               e.causation_id::text, e.correlation_id::text, e.data::text, e.metadata::text,
               e.created_at, a.stream_version
        FROM #{@es}.stream_events se
        JOIN #{@es}.events e ON e.event_id = se.event_id
        LEFT JOIN #{@es}.stream_events a ON a.stream_id = 0 AND a.event_id = se.event_id
        WHERE se.stream_id = ANY($1) AND se.original_stream_id = se.stream_id
        ORDER BY se.stream_id, se.stream_version
        """,
        [ids]
      )

    # Lines the walk appended to a stream it did not create, or linked
    # into one: a restore could not reproduce them, so it is not stored.
    %{rows: [[foreign, linked]]} =
      es!(
        """
        SELECT
          (SELECT count(*) FROM #{@es}.stream_events a
           JOIN #{@es}.stream_events se ON se.event_id = a.event_id AND se.stream_id = se.original_stream_id
           JOIN #{@es}.streams st ON st.stream_id = se.stream_id
           WHERE a.stream_id = 0 AND a.stream_version > $1 AND se.stream_id <= $2
             AND st.stream_uuid ~ '[0-9a-f]{8}-[0-9a-f]{4}-'),
          (SELECT count(*) FROM #{@es}.stream_events se
           WHERE se.stream_id = ANY($3) AND se.original_stream_id <> se.stream_id)
        """,
        [before.all, before.streams, ids]
      )

    %{rows: snaps} =
      es!(
        "SELECT source_uuid, source_version, source_type, data::text, metadata::text, created_at FROM #{@es}.snapshots",
        []
      )

    # A resident's snapshot is opaque (agathos-daimon#68, ETF): the ids in
    # it could not be rewritten to the restore's, so it is left out and
    # her restored aggregate folds her restored stream, as it would with
    # no snapshot. Snapshots are an optimisation; leaving one out changes
    # no state.
    snaps =
      Enum.filter(snaps, fn [uuid, v | _] ->
        not MapSet.member?(before.snapshots, {uuid, v}) and ours?.(uuid) and
          not String.starts_with?(uuid, "resident-")
      end)

    ok =
      cond do
        foreign > 0 -> {:skip, "#{foreign} lines appended to a stream that predates the walk"}
        linked > 0 -> {:skip, "#{linked} linked lines"}
        true -> :ok
      end

    %{ok: ok, streams: streams, events: events, snapshots: snaps}
  end

  # The scope settings the walk left on the connection, which a restore
  # leaves as the walk did (`CLAUDE.md`: a transaction-local
  # `set_config` outlives its savepoint under the sandbox).
  defp settings do
    q!(
      "SELECT current_setting('oneiroi.scope', true), current_setting('oneiroi.resident_id', true), " <>
        "current_setting('oneiroi.account_id', true)"
    ).rows
    |> hd()
  end

  # ---- files ------------------------------------------------------------------

  defp root, do: Oneiroi.Config.fetch!(:sima_qian, :root)

  # The records root's entries, two levels where it nests (households,
  # workspaces), relative to the root.
  defp listing do
    r = root()

    top = ls(r)

    nested =
      for d <- top,
          File.dir?(Path.join(r, d)),
          not uuid?(d),
          e <- ls(Path.join(r, d)),
          do: Path.join(d, e)

    MapSet.new(Enum.filter(top, &uuid?/1) ++ nested)
  end

  defp uuid?(name), do: Regex.match?(~r/\A#{@uuid.source}\z/, name)

  defp ls(dir) do
    case File.ls(dir) do
      {:ok, names} -> names
      {:error, _} -> []
    end
  end

  # This run's own directory for the walks' repositories, the last run's
  # removed when it is first asked for: a name taken in an earlier run
  # (the unique integers start again each run) is never written into.
  defp cache_dir do
    case :persistent_term.get({__MODULE__, :dir}, nil) do
      # First asked by several capture tasks at once: one makes it, under
      # a lock, and the rest find it made rather than removing it again
      # under a task already writing into it.
      nil -> :global.trans({__MODULE__, :dir}, &make_cache_dir/0)
      dir -> dir
    end
  end

  defp make_cache_dir do
    case :persistent_term.get({__MODULE__, :dir}, nil) do
      nil ->
        base =
          Path.join([
            System.tmp_dir!(),
            "oneiroi-succession-cache",
            System.get_env("PGDATABASE", "db")
          ])

        # This run's own directory, never the base removed under another:
        # a run's leftovers stay in their own directory, named apart.
        dir = Path.join(base, "#{System.pid()}-#{System.os_time(:millisecond)}")
        File.mkdir_p!(dir)
        :persistent_term.put({__MODULE__, :dir}, dir)
        dir

      dir ->
        dir
    end
  end

  # Each directory the walk made, and the backup's bare repository, as a
  # git repository's history (`capture_repo/1`); anything else there is
  # not stored.
  defp capture_files(before, ctx) do
    new = MapSet.difference(listing(), before) |> Enum.sort()
    bare = if is_binary(ctx[:bare]) and File.dir?(ctx.bare), do: [{:abs, ctx.bare}], else: []

    # Each repository its own git processes, so they run side by side.
    (Enum.map(new, &{:root, &1}) ++ bare)
    |> Task.async_stream(
      fn {where, rel} ->
        path = if where == :root, do: Path.join(root(), rel), else: rel
        {where, rel, capture_repo(path)}
      end,
      timeout: 60_000
    )
    |> Enum.reduce_while({:ok, []}, fn
      {:ok, {where, rel, {:ok, repo}}}, {:ok, acc} -> {:cont, {:ok, [{where, rel, repo} | acc]}}
      {:ok, {_, _, skip}}, _acc -> {:halt, skip}
    end)
    |> case do
      {:ok, repos} -> {:ok, Enum.reverse(repos)}
      skip -> skip
    end
  end

  @git_files ~w(COMMIT_EDITMSG config description HEAD hooks index info logs objects refs packed-refs ORIG_HEAD)

  # A repository as `git fast-export` writes it: every ref, commit, tree
  # path and blob as text, which a restore rewrites under the new ids
  # and imports, so her files, paths and messages name the new ids the
  # way the walk's named the old. The working tree must be clean (it is
  # checked out again from HEAD), and its git directory hold nothing the
  # export does not carry but its config and HEAD.
  defp capture_repo(path) do
    bare? = git!(path, ~w(rev-parse --is-bare-repository)) == "true"
    gitdir = if bare?, do: path, else: Path.join(path, ".git")

    cond do
      not File.dir?(gitdir) ->
        {:skip, "#{path} is not a git repository"}

      (changes = changes(path, bare?)) != "" ->
        {:skip, "#{path} has changes outside its history: #{changes}"}

      (extra = ls(gitdir) -- @git_files) != [] ->
        {:skip, "#{path}'s git directory holds #{inspect(extra)}"}

      true ->
        marks = Path.join(cache_dir(), "marks-#{System.unique_integer([:positive])}")
        File.mkdir_p!(cache_dir())

        stream =
          if git!(path, ~w(for-each-ref --count=1)) == "",
            do: "",
            else:
              git_raw!(path, [
                "fast-export",
                "--all",
                "--signed-tags=strip",
                "--reencode=yes",
                "--export-marks=#{marks}"
              ])

        {:ok,
         %{
           bare?: bare?,
           head: File.read!(Path.join(gitdir, "HEAD")),
           config: File.read!(Path.join(gitdir, "config")),
           stream: stream,
           marks: read_marks(marks)
         }}
    end
  end

  defp changes(_path, true), do: ""
  defp changes(path, false), do: git!(path, ~w(status --porcelain --ignored))

  defp read_marks(file) do
    case File.read(file) do
      {:ok, text} ->
        File.rm(file)

        for line <- String.split(text, "\n", trim: true), into: %{} do
          [mark, sha] = String.split(line, " ")
          {mark, sha}
        end

      {:error, _} ->
        %{}
    end
  end

  defp git!(dir, args), do: dir |> git_raw!(args) |> String.trim_trailing()

  defp git_raw!(dir, args) do
    {out, 0} = System.cmd("git", args, cd: dir)
    out
  end

  # A repository naming nothing a restore rewrites (no id, slug, path
  # or digest in its history, config or HEAD) is kept as a copy of its
  # directory and copied back whole, its commits' shas unchanged.
  defp verbatim({where, rel, repo}, needles) do
    text = repo.stream <> repo.config <> repo.head

    if :binary.match(text, needles) == :nomatch do
      path = if where == :root, do: Path.join(root(), rel), else: rel
      copy = Path.join(cache_dir(), "repo-#{System.unique_integer([:positive])}")
      {_, 0} = System.cmd("cp", ["-R", path, copy])
      {where, rel, Map.put(repo, :copy, copy)}
    else
      {where, rel, repo}
    end
  end

  # A repository written again at `to` from its rewritten export: the
  # commits' new shas, by the old.
  defp restore_repo(%{copy: copy}, to, _rw) do
    File.mkdir_p!(Path.dirname(to))
    {_, 0} = System.cmd("cp", ["-R", copy, to])
    %{}
  end

  defp restore_repo(repo, to, rw) do
    File.mkdir_p!(to)
    git!(to, ["init", "-q"] ++ if(repo.bare?, do: ["--bare"], else: []))
    gitdir = if repo.bare?, do: to, else: Path.join(to, ".git")
    File.write!(Path.join(gitdir, "config"), rw.(repo.config))
    File.write!(Path.join(gitdir, "HEAD"), rw.(repo.head))

    if repo.stream == "" do
      %{}
    else
      n = System.unique_integer([:positive])
      stream = Path.join(cache_dir(), "stream-#{n}")
      marks = Path.join(cache_dir(), "marks-#{n}")
      File.write!(stream, rewrite_stream(repo.stream, rw))

      {_, 0} =
        System.cmd(
          "sh",
          ["-c", ~s|git fast-import --quiet --export-marks="$1" < "$2"|, "sh", marks, stream],
          cd: to,
          stderr_to_stdout: true
        )

      File.rm(stream)
      unless repo.bare?, do: git!(to, ~w(reset -q --hard))
      new = read_marks(marks)

      for {mark, old} <- repo.marks,
          new_sha = Map.get(new, mark),
          old != new_sha,
          into: %{},
          do: {old, new_sha}
    end
  end

  # The export's text rewritten line by line, each `data` block whole
  # and its length counted again.
  defp rewrite_stream(bin, rw), do: rewrite_stream(bin, rw, [])

  defp rewrite_stream("", _rw, acc), do: acc |> Enum.reverse() |> IO.iodata_to_binary()

  defp rewrite_stream(bin, rw, acc) do
    {line, rest} =
      case :binary.split(bin, "\n") do
        [line, rest] -> {line, rest}
        [line] -> {line, ""}
      end

    case line do
      "data " <> n ->
        size = String.to_integer(n)
        <<payload::binary-size(size), rest::binary>> = rest
        payload = rw.(payload)
        rewrite_stream(rest, rw, [payload, "data #{byte_size(payload)}\n" | acc])

      line ->
        rewrite_stream(rest, rw, ["\n", rw.(line) | acc])
    end
  end

  # Each sha256 the walk wrote whose preimage it also wrote (her C0
  # bundle's digest, a message's key): hashed again from the rewritten
  # preimage on a restore, so a digest still matches its text.
  defp preimages(rows, es, ctx) do
    texts =
      Enum.map(rows, &elem(&1, 3)) ++ for(e <- es.events, t <- Enum.slice(e, 6, 2), t, do: t)

    hexes =
      texts |> Enum.flat_map(&Regex.scan(~r/[0-9a-f]{64}/, &1)) |> List.flatten() |> MapSet.new()

    strings =
      Enum.flat_map(rows, fn {_, _, _, j} -> leaves(Jason.decode!(j)) end) ++
        Enum.flat_map(es.events, fn e ->
          e
          |> Enum.slice(6, 2)
          |> Enum.reject(&is_nil/1)
          |> Enum.flat_map(&leaves(Jason.decode!(&1)))
        end) ++
        leaves(ctx)

    for s <- Enum.uniq(strings), h = sha256(s), MapSet.member?(hexes, h), uniq: true, do: {h, s}
  end

  # Every string in a term, JSON inside a string included.
  defp leaves(s) when is_binary(s) do
    case Jason.decode(s) do
      {:ok, inner} when is_map(inner) or is_list(inner) -> [s | leaves(inner)]
      _ -> [s]
    end
  end

  defp leaves(%_{} = struct), do: struct |> Map.from_struct() |> leaves()
  defp leaves(%{} = map), do: Enum.flat_map(map, fn {k, v} -> leaves(k) ++ leaves(v) end)
  defp leaves(list) when is_list(list), do: Enum.flat_map(list, &leaves/1)
  defp leaves(tuple) when is_tuple(tuple), do: tuple |> Tuple.to_list() |> leaves()
  defp leaves(_), do: []

  defp sha256(s), do: :crypto.hash(:sha256, s) |> Base.encode16(case: :lower)

  # ---- restore ----------------------------------------------------------------

  defp tokens(ctx) do
    slugs = for r <- [ctx[:lily], ctx[:scarlett]], r, do: r.slug
    email = get_in(ctx, [:witness, :email])
    bare = if is_binary(ctx[:bare]), do: [ctx.bare], else: []
    Enum.reject(slugs ++ [email] ++ bare, &is_nil/1)
  end

  # An id written without its dashes, whole or as the twelve-character
  # prefix a Gitea name takes (`Oneiroi.SimaQian.Gitea`): kept where the
  # walk wrote one, so a restore rewrites it with its id.
  defp shorts(found, rows, es_text) do
    runs =
      [es_text | Enum.map(rows, &elem(&1, 3))]
      |> Enum.flat_map(&Regex.scan(~r/[0-9a-f]{12,}/, &1))
      |> Enum.flat_map(fn [run] -> [run, binary_part(run, 0, 12)] end)
      |> MapSet.new()

    for id <- found, kind <- [32, 12], MapSet.member?(runs, short(id, kind)), do: {id, kind}
  end

  defp short(id, n), do: id |> String.replace("-", "") |> String.slice(0, n)

  # Ids derived from another (`Oneiroi.Janus.workspace_id/2`, a hash of
  # her id and the episode, never stored as hers): derived again from
  # the new id, so a reader deriving it finds the restored one.
  @episodes 1..6
  defp derived(map, ids) do
    for {old, new} <- map,
        n <- @episodes,
        ws = Oneiroi.Janus.workspace_id(old, n),
        MapSet.member?(ids, ws),
        into: map,
        do: {ws, Oneiroi.Janus.workspace_id(new, n)}
  end

  defp restore(key, snap, opts) do
    map = snap.ids |> Map.new(&{&1, Ecto.UUID.generate()}) |> derived(snap.ids)

    tokens =
      snap.tokens
      |> Map.new(&{&1, fresh(&1)})
      |> Map.merge(
        Map.new(snap.shorts, fn {id, n} -> {short(id, n), short(Map.fetch!(map, id), n)} end)
      )

    rw0 = rewriter(map, tokens)
    hashes = for {h, s} <- snap.hashes, new = sha256(rw0.(s)), new != h, into: %{}, do: {h, new}
    tokens = Map.merge(tokens, hashes)

    # Her repositories first: their commits' new shas are rewritten
    # wherever a row or a line names one.
    tokens = Map.merge(tokens, restore_repos(snap.repos, tokens, rewriter(map, tokens)))
    rw = rewriter(map, tokens)
    Process.put({__MODULE__, :restored}, %{key: key, map: map, tokens: tokens})

    restore_es(snap, rw)

    platform_keeping(fn ->
      for {t, cols, serial, json} <- snap.rows,
          t != @context_table,
          do: insert(t, cols, serial, rw.(json))
    end)

    ctx = deep(snap.ctx, rw)
    put_settings(Enum.map(snap.settings, &(&1 && rw.(&1))))
    put_scope(snap.scope && deep(snap.scope, rw))
    rescript(Keyword.get(opts, :script), snap.ctx.stage, ctx.id)
    ctx
  end

  # Each repository its own git processes, so they run side by side.
  defp restore_repos(repos, tokens, rw) do
    repos
    |> Enum.map(fn {where, rel, repo} ->
      to = if where == :root, do: Path.join(root(), rw.(rel)), else: Map.fetch!(tokens, rel)
      ExUnit.Callbacks.on_exit(fn -> Oneiroi.Fixtures.remove_tree(to) end)
      {repo, to}
    end)
    |> Task.async_stream(fn {repo, to} -> restore_repo(repo, to, rw) end, timeout: 60_000)
    |> Enum.reduce(%{}, fn {:ok, shas}, acc -> Map.merge(acc, shas) end)
  end

  defp put_scope(nil), do: Process.delete(:oneiroi_scope)
  defp put_scope(scope), do: Process.put(:oneiroi_scope, scope)

  # The fake's scripts live in memory, keyed by her id: a walk screened
  # under one is scripted again for the new id.
  defp rescript(nil, _stage, _id), do: :ok

  defp rescript(script, stage, id) do
    if screened?(stage), do: script.(id)
    :ok
  end

  @doc """
  Asserts the test's state is the snapshot it was restored from, ids
  aside: every row, stream, event (with its place in `$all` or not),
  snapshot and repository read back now and written under the walk's
  ids again equals what the walk wrote. The cache's own test.
  """
  def verify!(ctx) do
    %{key: key, map: map, tokens: tokens} = Process.get({__MODULE__, :restored})
    snap = lookup(key)

    back =
      rewriter(Map.new(map, fn {k, v} -> {v, k} end), Map.new(tokens, fn {k, v} -> {v, k} end))

    fwd = rewriter(map, tokens)

    assert deep(ctx, back) == snap.ctx

    rows = capture_rows()
    assert Enum.map(rows, &elem(&1, 0)) == Enum.map(snap.rows, &elem(&1, 0))

    for {{t, _, serial, now}, {t, _, serial, then}} <- Enum.zip(rows, snap.rows) do
      assert table_rows(back.(now), serial) == table_rows(then, serial), "table #{t} differs"
    end

    uuids = Enum.map(snap.streams, &fwd.(Enum.at(&1, 1)))

    %{rows: streams} =
      es!(
        "SELECT stream_id, stream_uuid, stream_version, created_at, deleted_at FROM #{@es}.streams WHERE stream_uuid = ANY($1) ORDER BY stream_id",
        [uuids]
      )

    assert Enum.map(streams, fn [_, u | rest] -> [back.(u) | rest] end) ==
             Enum.map(snap.streams, fn [_ | rest] -> rest end)

    ids = Enum.map(streams, &hd/1)
    by_id = Map.new(Enum.zip(ids, Enum.map(snap.streams, &hd/1)))

    %{rows: events} =
      es!(
        """
        SELECT se.stream_id, se.stream_version, e.event_id::text, e.event_type,
               e.causation_id::text, e.correlation_id::text, e.data::text, e.metadata::text,
               e.created_at, a.stream_version
        FROM #{@es}.stream_events se
        JOIN #{@es}.events e ON e.event_id = se.event_id
        LEFT JOIN #{@es}.stream_events a ON a.stream_id = 0 AND a.event_id = se.event_id
        WHERE se.stream_id = ANY($1) AND se.original_stream_id = se.stream_id
        ORDER BY se.stream_id, se.stream_version
        """,
        [ids]
      )

    norm = fn [stream, v, id, type, c, k, data, meta, at, all], rw, stream_of ->
      [
        stream_of.(stream),
        v,
        rw.(id),
        type,
        c && rw.(c),
        k && rw.(k),
        Jason.decode!(rw.(data)),
        meta && Jason.decode!(rw.(meta)),
        at,
        all != nil
      ]
    end

    restored = Enum.map(events, &norm.(&1, back, fn s -> Map.fetch!(by_id, s) end))
    id = fn x -> x end
    walked = Enum.map(snap.events, &norm.(&1, id, id))
    assert restored == walked

    # The walk's own order in `$all`, kept below zero.
    assert events
           |> Enum.filter(&List.last/1)
           |> Enum.sort_by(&List.last/1)
           |> Enum.map(&back.(Enum.at(&1, 2))) ==
             snap.events
             |> Enum.filter(&List.last/1)
             |> Enum.sort_by(&List.last/1)
             |> Enum.map(&Enum.at(&1, 2))

    %{rows: snaps} =
      es!(
        "SELECT source_uuid, source_version, source_type, data::text, metadata::text, created_at FROM #{@es}.snapshots WHERE source_uuid = ANY($1)",
        [Enum.map(snap.snapshots, &fwd.(hd(&1)))]
      )

    decode = fn [u, v, t, d, m, at], rw ->
      [rw.(u), v, t, Jason.decode!(rw.(d)), m && Jason.decode!(rw.(m)), at]
    end

    assert Enum.sort(Enum.map(snaps, &decode.(&1, back))) ==
             Enum.sort(Enum.map(snap.snapshots, &decode.(&1, fn x -> x end)))

    for {where, rel, repo} <- snap.repos do
      path = if where == :root, do: Path.join(root(), fwd.(rel)), else: Map.fetch!(tokens, rel)
      {:ok, now} = capture_repo(path)
      assert rewrite_stream(now.stream, back) == repo.stream, "repository #{rel} differs"

      assert {back.(now.head), back.(now.config), now.bare?} ==
               {repo.head, repo.config, repo.bare?}
    end

    :ok
  end

  defp table_rows(json, serial),
    do: json |> Jason.decode!() |> Enum.map(&Map.drop(&1, serial)) |> Enum.sort()

  defp screened?(stage),
    do: Enum.find_index(stages(), &(&1 == stage)) >= Enum.find_index(stages(), &(&1 == :screened))

  # A fresh slug, email or path for one the walk minted: its unique
  # integer replaced.
  defp fresh(token) do
    n = Integer.to_string(System.unique_integer([:positive]))
    Regex.replace(~r/\d+(?=(@[^@]*)?\z)/, token, n, global: false)
  end

  # Ids, then the minted tokens, each whole (a slug never matches inside
  # a longer one).
  defp rewriter(map, tokens) do
    token_re = token_re(Map.keys(tokens))

    fn text ->
      text = Regex.replace(@uuid, text, fn u -> Map.get(map, u, u) end)
      if token_re, do: Regex.replace(token_re, text, &Map.fetch!(tokens, &1)), else: text
    end
  end

  defp token_re([]), do: nil

  defp token_re(keys) do
    keys
    |> Enum.sort_by(&(-String.length(&1)))
    |> Enum.map_join("|", &Regex.escape/1)
    |> then(&Regex.compile!("(?:#{&1})(?![0-9])"))
  end

  defp deep(term, rw) when is_binary(term), do: rw.(term)

  defp deep(%_{} = struct, rw),
    do: struct |> Map.from_struct() |> deep(rw) |> then(&struct(struct.__struct__, &1))

  defp deep(%{} = map, rw), do: Map.new(map, fn {k, v} -> {deep(k, rw), deep(v, rw)} end)
  defp deep(list, rw) when is_list(list), do: Enum.map(list, &deep(&1, rw))

  defp deep(tuple, rw) when is_tuple(tuple),
    do: tuple |> Tuple.to_list() |> deep(rw) |> List.to_tuple()

  defp deep(term, _rw), do: term

  # A serial column is left to its sequence (a restore into the same
  # test twice would collide on the walk's numbers), the rows inserted in
  # the walk's order so the numbers keep it.
  defp insert(table, cols, serial, json) do
    kept = cols -- serial
    names = Enum.map_join(kept, ", ", &~s|"#{&1}"|)

    order =
      if serial == [], do: "", else: " ORDER BY " <> Enum.map_join(serial, ", ", &~s|"#{&1}"|)

    # sobelow_skip ["SQL.Query"]
    q!(
      ~s|INSERT INTO "#{table}" (#{names}) SELECT #{names} FROM json_populate_recordset(NULL::"#{table}", $1::text::json)#{order}|,
      [json]
    )
  end

  # Commit texts with their events using the same connection a later
  # context append will use. A sandbox row would hold the conflicting
  # digest's lock until the test ended, while that append waits for it.
  defp restore_context(_conn, nil, _rw), do: :ok

  defp restore_context(conn, {@context_table, _cols, _serial, json}, rw) do
    Postgrex.query!(conn, "SELECT set_config('oneiroi.scope', 'platform', true)", [])

    Postgrex.query!(
      conn,
      """
      INSERT INTO kumbukumbu_context_text (resident_id, digest, text, at)
      SELECT resident_id, digest, convert_to(text, 'UTF8'), at
      FROM json_to_recordset($1::text::json)
        AS rows(resident_id uuid, digest text, text text, at timestamp)
      """,
      [rw.(json)]
    )
  end

  defp restore_es(snap, rw) do
    Postgrex.transaction(es_conn(), fn conn ->
      Postgrex.query!(
        conn,
        "SELECT pg_advisory_xact_lock(hashtext('oneiroi_succession_cache'))",
        []
      )

      restore_context(conn, List.keyfind(snap.rows, @context_table, 0), rw)
      ids = Map.new(snap.streams, &insert_stream(conn, &1, rw))
      events = Enum.map(snap.events, &event(&1, ids, rw))
      unless events == [], do: insert_events(conn, events)

      for [uuid, version, type, data, meta, created] <- snap.snapshots do
        Postgrex.query!(
          conn,
          "INSERT INTO #{@es}.snapshots (source_uuid, source_version, source_type, data, metadata, created_at) VALUES ($1, $2, $3, $4::text::jsonb, $5::text::jsonb, $6)",
          [rw.(uuid), version, type, rw.(data), meta && rw.(meta), created]
        )
      end
    end)
    |> case do
      {:ok, _} ->
        :ok

      {:error, reason} ->
        flunk("the succession cache could not restore the log: #{inspect(reason)}")
    end
  end

  defp insert_stream(conn, [old, uuid, version, created, deleted], rw) do
    %{rows: [[new]]} =
      Postgrex.query!(
        conn,
        "INSERT INTO #{@es}.streams (stream_uuid, stream_version, created_at, deleted_at) VALUES ($1, $2, $3, $4) RETURNING stream_id",
        [rw.(uuid), version, created, deleted]
      )

    {old, new}
  end

  defp event(
         [stream, version, event, type, causation, correlation, data, meta, at, all],
         ids,
         rw
       ),
       do: %{
         stream: Map.fetch!(ids, stream),
         version: version,
         id: rw.(event),
         type: type,
         causation: causation && rw.(causation),
         correlation: correlation && rw.(correlation),
         data: rw.(data),
         meta: meta && rw.(meta),
         at: at,
         all: all
       }

  # The events, each linked in its own stream, and those the walk linked
  # into `$all` linked again below its lowest place, in the walk's order.
  defp insert_events(conn, events) do
    %{rows: [[low]]} =
      Postgrex.query!(
        conn,
        "SELECT LEAST(COALESCE(min(stream_version), 0), 0) FROM #{@es}.stream_events WHERE stream_id = 0",
        []
      )

    linked = events |> Enum.filter(& &1.all) |> Enum.sort_by(& &1.all)
    n = length(linked)
    places = linked |> Enum.with_index() |> Map.new(fn {e, i} -> {e.id, low - n + i} end)

    Postgrex.query!(
      conn,
      """
      INSERT INTO #{@es}.events (event_id, event_type, causation_id, correlation_id, data, metadata, created_at)
      SELECT u.id::uuid, u.type, u.causation::uuid, u.correlation::uuid, u.data::jsonb, u.meta::jsonb, u.at
      FROM unnest($1::text[], $2::text[], $3::text[], $4::text[], $5::text[], $6::text[], $7::timestamptz[])
        AS u(id, type, causation, correlation, data, meta, at)
      """,
      Enum.map([:id, :type, :causation, :correlation, :data, :meta, :at], fn k ->
        Enum.map(events, &Map.fetch!(&1, k))
      end)
    )

    links =
      Enum.map(events, &[uuid_bin(&1.id), &1.stream, &1.version, &1.stream, &1.version]) ++
        Enum.map(linked, &[uuid_bin(&1.id), 0, Map.fetch!(places, &1.id), &1.stream, &1.version])

    Postgrex.query!(
      conn,
      """
      INSERT INTO #{@es}.stream_events (event_id, stream_id, stream_version, original_stream_id, original_stream_version)
      SELECT * FROM unnest($1::uuid[], $2::bigint[], $3::bigint[], $4::bigint[], $5::bigint[])
      """,
      Enum.zip_with(links, & &1)
    )
  end

  defp uuid_bin(text) do
    {:ok, bin} = Ecto.UUID.dump(text)
    bin
  end

  # ---- plumbing ---------------------------------------------------------------

  defp es_conn, do: Keyword.fetch!(EventStore.Config.lookup(Oneiroi.EventStore), :conn)

  defp es!(sql, params), do: Postgrex.query!(es_conn(), sql, params)

  defp q!(sql, params \\ []), do: SQL.query!(Repo, sql, params)

  defp platform(fun), do: Scope.platform(fun)

  # Under the platform scope, the connection's scope settings put back
  # as they were after: a restore leaves the connection as it found it.
  defp platform_keeping(fun) do
    before = settings()
    result = platform(fun)
    put_settings(before)
    result
  end

  defp put_settings([scope, resident, account]) do
    q!(
      "SELECT set_config('oneiroi.scope', $1, true), set_config('oneiroi.resident_id', $2, true), " <>
        "set_config('oneiroi.account_id', $3, true)",
      [scope || "", resident || "", account || ""]
    )

    :ok
  end
end

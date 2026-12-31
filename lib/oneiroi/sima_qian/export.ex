defmodule Oneiroi.SimaQian.Export do
  @moduledoc """
  The resident's streams as `records/events/<day>.jsonl` (spec §6.10):
  every stream that is the resident's (sima-qian#20), its own and its
  conversations', memory's, judgement's, journal's, library's, schedule's
  and the rest, so a rebuild restores the resident and not only its
  identity. `stream` names each line's stream with the resident's id
  taken out: `resident`, `memory`, `conversation-<session key>`.

  One line per event, keys in a fixed order (`sequence`, `stream`,
  `type`, `version`, `at`, `actor`, `data`), data keys sorted, days by
  the event's own instant in UTC, and a day file written whole whenever
  it is written, so an unchanged store exports identical bytes and a
  change shows as exactly the lines it touched; a day's lines past
  `SIMA_QIAN_COMMIT_FILE_BYTES` go on in `<day>.part-2.jsonl` and on,
  each part a whole number of lines (sima-qian#102). The backup's run
  writes only the days with a line past its last watermark, a day at a
  time (`prepare/2`, `write_step/4`, `mark/2`; sima-qian#102); a day it
  leaves keeps the lines, and the versions, it was written with. The resident's own uuid never
  appears: every occurrence is written as `$self`, which is what lets a
  rebuild be a new resident and still re-export byte for byte (plan
  P0.7). Fields an event declares `redact:` are written as null, and an
  event declared `export: false` (the export's own bookkeeping) is not
  written at all.

  `sequence` is the line's ordinal among the exported events, dense from
  1, across every stream in the order they were appended: the streams
  are read one by one and merged on the store's own append instant, so
  the export reads this resident's events and never the whole store, and
  a rebuild that appends the lines in order, each append stamped after
  the last, re-exports them in the same order, byte for byte. The resident
  stream's version the export ran through is the backup commit's
  `Oneiroi-Sequence` trailer and the `ExportWritten` event's `through`.

  The export stays a watermark behind capture: an event younger than the
  configured seconds is left for the next run.

  Beside the lines, reading copies rendered from them on the same run
  (`Oneiroi.SimaQian.Readable`, sima-qian#41): the transcripts by day
  and the bookmarks, never read back; and `records/citations.json`, her
  citations' identity (sima-qian#88), which an offline reader resolves
  her own citations by. What the repository does not carry
  at all is `exceptions/0`, the code's copy of spec §6.10's list.
  """

  require Logger

  alias Commanded.Event.Upcaster
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Config
  alias Oneiroi.Event.Types
  alias Oneiroi.Gaia
  alias Oneiroi.Nisaba
  alias Oneiroi.SimaQian.ContextFiles
  alias Oneiroi.SimaQian.Error
  alias Oneiroi.SimaQian.Headroom
  alias Oneiroi.SimaQian.Readable

  @self "$self"
  @backup Oneiroi.AgathosDaimon.Events.BackupCommitted
  # Her house's sign-up sheet, as the export names it (gaia#75).
  @house_sheet "sheet-house"
  @page 200

  # The resident's streams, by prefix (sima-qian#20). Every router's
  # prefix is here or in `@not_exported`, which the export test asserts
  # against the routers themselves.
  # `memory-reports` (the memory door's filings, seshat#134) is read
  # under `memory`, the part of a stream's name before its first dash,
  # and named here for the export test's check against the routers.
  @streams ~w(resident ethos judgement audits conversation memory memory-reports ledger library schedule journal scenes governance subscription xenia asks pieces work plugins kinds routes reacts traversal theme presence sheet)

  # Everything of the resident's that the repository does not carry,
  # each with the reason (sima-qian#43). The author's law (spec §6.10):
  # all raw text is in the repository unless there is a really good
  # reason, and this table is the list of reasons. A `:stream` entry is
  # a stream prefix the export leaves out, which `not_exported/0` names
  # and the export test holds against the routers themselves; the rest
  # are what leaves no stream out but still stays in the database.
  # Spec §6.10's `oneiroi:db-only` list names these same keys, and a
  # test fails when the two drift.
  @not_exported %{
    "regression" =>
      {:stream, "sealed: the resident's own trials, never exported or read (eunomia#12)"},
    "succession" =>
      {:stream,
       "sealed: the succession's record holds verdicts walled from every reader but the judge who wrote them; what travels to a successor travels as the artifacts the cutover writes (janus#3)"},
    "account" => {:stream, "the witness's account, not the resident's"},
    "profiles" =>
      {:stream,
       "the signed-in contexts her routes read through: credentials have one home, the witness's machine, and it is not transportable; her routes travel and name the profile they need (xenia#19)"},
    "platform" => {:stream, "the platform's front door and roles, no resident's (gaia#16)"},
    "household" =>
      {:stream,
       "the household, the billing owner, every member's and no one resident's (gaia#17)"},
    "queue" =>
      {:stream,
       "the house queue, every member's and no one resident's (sunna#80); each task is in the house repository as its index document"},
    "task" =>
      {:stream,
       "a house queue task, every member's and no one resident's (sunna#80, #124); each is in the house repository as its index document"},
    "rounds" =>
      {:stream,
       "the household's round-robin turns, every member's and no one resident's (gaia#53); the threads they gate are on the household's shelf"},
    "coverage" =>
      {:stream,
       "what a house's resident has been shown of the house and the change sets her indexes named (seshat#154, #155): the house's record of its own delivery to her, kept with the house, whose shelf the items are"},
    "household-reacts" =>
      {:stream,
       "the household's reacts on its house threads' posts (seshat#160), every member's and no one resident's; the posts they sit on are in the house repository"},
    "house-files" =>
      {:stream,
       "a house's or a succession workspace's files as events (seshat#162), every member's and no one resident's; the files themselves are in the house's or the workspace's repository, which is their record"},
    "noun-history" =>
      {:stream,
       "her noun history's entries as rows (seshat/library#2), derived from nouns/history.json in her repository, which is their record; a rebuilt resident's rows are imported from it again"},
    "workspace" =>
      {:stream,
       "a succession's workspace and its roster (gaia#61): sealed with the succession, every member's and never the resident's; what it holds that travels is in its own repository"},
    "feedback" =>
      {:stream,
       "the platform's triage list: reports from people and residents alike, no one resident's (gaia#20)"},
    "invite" =>
      {:stream, "the platform's invite codes, the front door's keys, no resident's (gaia#18)"},
    "truss-permission" =>
      {:stream,
       "her coders' permission prompts and the witness's answers to them (truss#6): his relay from his machine to his phone, one stream a prompt, settled within minutes; what a prompt let through is in her transcripts as the tool's run"},
    "embeddings" =>
      {:derived,
       "the library's chunks and vectors and every projection table: derived from what the repository holds, rebuilt by replay and an index run, and written in a pattern git does not fit"},
    "witness-only spend" =>
      {:events,
       "ledger events billed under a purpose the resident's own view never shows (drafting, regression; nisaba#4), whose presence in the export would tell her what the unawareness invariant hides"},
    "redacted" =>
      {:fields,
       "fields an event declares `redact:`, the records remote's encrypted token among them: secrets stay in the vault, written as null"},
    "custody" =>
      {:table,
       "custody's tables (kvasir#15): the buffers are ciphertext whose keys are never stored, destroyed by design and never to be restored (db-access-consent §5.2, T-C2); the submissions and the mint log are custody's own working records, walled off from the application (kvasir#33); the receipts are not on this list, rendered into her repository as receipts/custody.md by another writer (kvasir#32), and her consents are a document kind there (kvasir#30)"},
    "tool_use" =>
      {:table,
       "tool-use counters (brain#211): a repository copy would preserve expired days and bypass current audience switches"},
    "leases" =>
      {:table,
       "the witness's edit leases (seshat#55): who has an editor open on which file, minutes long; what one decides lands in the repository as the writes it let through and the draft it kept, and a lease replayed would lock a rebuilt resident's file for an editor nobody has open"}
  }

  # An event its module keeps out (the export's own bookkeeping), or one
  # billed under a purpose the resident's own ledger view never shows
  # (nisaba#4): the export is a surface she can reach, and a regression
  # run's calls in it would tell her what the unawareness invariant hides
  # (eunomia#12). Found by that invariant's test the day the ledger was
  # first exported. A rebuild therefore restores no drafting or
  # regression spend and no budget on either; the witness sets those
  # budgets again.
  defp exported?(%{data: %module{} = event}) do
    module.__export__?() and not witness_only?(Map.get(event, :purpose))
  end

  defp witness_only?(nil), do: false

  defp witness_only?(purpose),
    do: Enum.any?(Nisaba.purposes_witness_only(), &(to_string(&1) == to_string(purpose)))

  @doc "The stream prefixes the export carries."
  @spec streams() :: [String.t()]
  def streams, do: @streams

  @doc "The stream prefixes it does not, each with the reason."
  @spec not_exported() :: %{String.t() => String.t()}
  def not_exported, do: for({name, {:stream, why}} <- @not_exported, into: %{}, do: {name, why})

  @doc "Everything of the resident's the repository does not carry, streams and the rest, each with the reason (spec §6.10)."
  @spec exceptions() :: %{String.t() => String.t()}
  def exceptions, do: Map.new(@not_exported, fn {name, {_what, why}} -> {name, why} end)

  @typedoc """
  What a run wrote (`files`), the paths it left as the repository has
  them (`kept`, sima-qian#82), the session keys whose words stay the
  resident's (`Readable.private_sessions/1`), and the watermark the next
  run starts from: how many lines the export holds (`lines`) and a digest
  of which events they are, in order (`digest`).
  """
  @type result :: %{
          through: non_neg_integer(),
          files: [String.t()],
          kept: [String.t()],
          private: MapSet.t(String.t()),
          lines: non_neg_integer(),
          digest: String.t()
        }

  @doc """
  Writes the export under `dir` (the repository root) and returns the
  last sequence written and the files. `cutoff: :now` takes every event
  recorded so far rather than stopping at the watermark: a succession's
  fork is the resident as she stands at that instant (janus#4), and
  the watermark exists for a backup that races the projectors.

  `present:` (the backup's, sima-qian#82), the paths the repository
  holds, makes the run incremental: only the days with a line past the
  last backup's watermark, or with no file in the repository, are
  written, and the rest are named in `kept`, left as they stand. Without
  it every day is written, as a rebuild's check and a fork's need.
  """
  @spec write(String.t(), Path.t(), keyword()) :: {:ok, result()} | {:error, term()}
  # Sobelow reads a `File` call on a built path as a traversal; every path
  # here is the records root (a setting) under a resident id the platform
  # minted, or a clone this code made under the temp dir. No request
  # value reaches a path in this system.
  # sobelow_skip ["Traversal.FileModule"]
  def write(resident_id, dir, opts \\ []) do
    guarded(resident_id, fn ->
      with {:ok, run} <- prepared(resident_id, opts),
           do: write_records(run, dir)
    end)
  end

  @typedoc """
  A run's export planned and not yet written (sima-qian#102): its index,
  the lines it exports, which days it writes and which it keeps, and the
  context texts it writes with each day. Read by `days/1`, written by
  `write_step/3` a day at a time and marked by `mark/2`.
  """
  @type prepared :: map()

  @doc """
  Plans a backup's run without writing it (sima-qian#102): the index read
  once, the days to write and the paths kept as `write/3` would have
  them. `present:` and `context_blobs:` are `write/3`'s.
  """
  @spec prepare(String.t(), keyword()) :: {:ok, prepared()} | {:error, term()}
  def prepare(resident_id, opts \\ []),
    do: guarded(resident_id, fn -> prepared(resident_id, opts) end)

  @doc "The days a prepared run writes, oldest first (sima-qian#102)."
  @spec days(prepared()) :: [String.t()]
  def days(%{render: render}), do: render

  @doc "The paths a prepared run leaves as the repository has them (sima-qian#82): the days it does not write and the context files it holds."
  @spec kept(prepared()) :: [String.t()]
  def kept(%{kept: kept}), do: kept

  @doc "The watermark a prepared run's export is cut at: what its letters' receipt reads (agathos-daimon#28)."
  @spec cut(prepared()) :: DateTime.t()
  def cut(%{cut: cut}), do: cut

  @doc """
  Writes one step of a prepared run under `dir` (sima-qian#102): `day`'s
  files (its lines, in parts past `SIMA_QIAN_COMMIT_FILE_BYTES`, and its
  conversations) and the context texts first cited on it, and with
  `first?: true` the run's own files besides (the root-level copies, the
  identity files, `STATE.md` and the texts no day of the run cites
  first). `day` nil writes the run's own files alone. The files written,
  by path.
  """
  @spec write_step(prepared(), Path.t(), String.t() | nil, keyword()) ::
          {:ok, [String.t()]} | {:error, term()}
  def write_step(run, dir, day, opts \\ []) do
    first? = Keyword.get(opts, :first?, false)
    last? = Keyword.get(opts, :last?, false)

    guarded(run.resident_id, fn -> written_step(run, dir, day, first?, last?) end)
  end

  defp written_step(run, dir, day, first?, last?) do
    with {:ok, {context, _kept}} <-
           ContextFiles.write(run.resident_id, dir, step_context(run, day, first?, last?), %{}) do
      own = if first?, do: own_files(run, dir), else: []
      days = if day, do: step_day(run, dir, day), else: []
      {:ok, own ++ days ++ context}
    end
  end

  defp step_day(run, dir, day) do
    {files, conversation} = write_one(run, dir, day)
    files ++ List.wrap(conversation)
  end

  # The context texts a step writes (sima-qian#102): those first cited on
  # its day, and on the first step those no day of the run cites first.
  # A run that must also rewrite legacy days the watermark does not name
  # (sima-qian#98) writes every text on its last step instead, since the
  # first text in the repository ends that rewrite for every later run.
  defp step_context(%{context: %{defer?: true, all: all}}, _day, _first?, true), do: all
  defp step_context(%{context: %{defer?: true}}, _day, _first?, false), do: []

  defp step_context(%{context: context}, day, first?, _last?),
    do: Map.get(context.by_day, day, []) ++ if(first?, do: context.rest, else: [])

  @doc """
  The watermark once `done` (days a prepared run wrote) has landed
  (sima-qian#102): the longest run of lines from the first whose days
  are all written, a line that changed a session's privacy counting only
  once every day that session shows is written, and the digest and the
  resident stream's version through them. Every day written, it is the
  whole run's, `write/3`'s.
  """
  @spec mark(prepared(), [String.t()]) :: %{
          lines: non_neg_integer(),
          digest: String.t(),
          through: non_neg_integer()
        }
  def mark(run, done) do
    done = MapSet.new(done)

    lines =
      Enum.find_value(run.exported, length(run.exported), fn {e, ordinal} ->
        if ordinal > run.since and not done?(e, done, run.shown), do: ordinal - 1
      end)

    %{
      lines: lines,
      digest: digest(Enum.take(run.exported, lines)),
      through: through(run, lines)
    }
  end

  defp done?(e, done, shown) do
    MapSet.member?(done, e.day) and
      (not e.privacy? or MapSet.subset?(Map.get(shown, e.name, MapSet.new()), done))
  end

  # The resident stream's version through the first `lines` lines: the
  # last of her own entries before the next exported one, every entry of
  # the index once they are all.
  defp through(%{index: index, own: own}, lines) do
    index
    |> Enum.reduce_while({0, 0}, fn e, {through, n} ->
      cond do
        e.exported? and n == lines -> {:halt, {through, n}}
        e.stream_uuid == own -> {:cont, {e.stream_version, n + if(e.exported?, do: 1, else: 0)}}
        true -> {:cont, {through, n + if(e.exported?, do: 1, else: 0)}}
      end
    end)
    |> elem(0)
  end

  # The memory and disk guards' stops, named (sima-qian#98, #100).
  defp guarded(resident_id, fun) do
    fun.()
  rescue
    e in Headroom.Exhausted ->
      {:error,
       Error.new(:sima_qian_export_memory_high, :sima_qian_export_headroom,
         total: e.total,
         bound: e.bound
       )}

    e in Headroom.DiskFull ->
      Logger.warning("export: resident #{resident_id} stopped: #{Exception.message(e)}")

      {:error,
       Error.new(:sima_qian_export_disk_full, :sima_qian_export_disk,
         bytes: e.bytes,
         bound: e.bound
       )}
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp prepared(resident_id, opts) do
    cut = if opts[:cutoff] == :now, do: Clock.now(), else: cutoff()
    {index, cited} = indexed(resident_id, cut)
    exported = index |> Enum.filter(& &1.exported?) |> Enum.with_index(1)
    blobs = opts[:context_blobs] || %{}

    with {:ok, {wanted, context_kept}} <-
           ContextFiles.wanted(Enum.map(cited, &elem(&1, 0)), blobs) do
      plan = plan(index, exported, opts[:present], wanted)

      # The lines the whole-history copies read, kept across the run; small
      # events all (`Readable.whole?/2`).
      whole =
        for {%{keep: %EventStore.RecordedEvent{} = recorded}, ordinal} <- exported,
            do: Jason.decode!(line(recorded, ordinal, resident_id))

      days = exported |> Enum.group_by(fn {entry, _ordinal} -> entry.day end) |> Enum.sort()
      render = for {day, _entries} <- days, plan.render?.(day), do: day

      {:ok,
       %{
         resident_id: resident_id,
         cut: cut,
         own: "resident-" <> resident_id,
         index: index,
         exported: exported,
         plan: plan,
         since: plan.since,
         shown: plan.shown,
         whole: whole,
         private: Readable.private_sessions(whole),
         opened: Readable.openings(whole),
         days: Map.new(days),
         render: render,
         context: context_plan(cited, MapSet.new(wanted), MapSet.new(render), plan.defer?),
         kept: kept(days, plan, opts[:present]) ++ context_kept
       }}
    end
  end

  # Each text the run writes goes with the day first citing it, when the
  # run writes that day; the rest with the run's own files.
  defp context_plan(cited, wanted, render, defer?) do
    {by_day, rest} =
      Enum.reduce(cited, {%{}, []}, fn {digest, day}, {by_day, rest} ->
        cond do
          not MapSet.member?(wanted, digest) -> {by_day, rest}
          MapSet.member?(render, day) -> {Map.update(by_day, day, [digest], &[digest | &1]), rest}
          true -> {by_day, [digest | rest]}
        end
      end)

    %{by_day: by_day, rest: rest, all: MapSet.to_list(wanted), defer?: defer?}
  end

  # The whole export under one directory, as every caller but the
  # backup's run has it.
  # sobelow_skip ["Traversal.FileModule"]
  defp write_records(run, dir) do
    with {:ok, {context_files, _kept}} <-
           ContextFiles.write(run.resident_id, dir, run.context.all, %{}) do
      File.mkdir_p!(Path.join([dir, "records", "events"]))

      # A day at a time (sima-qian#54): read, write, render, let go; only
      # the days this run writes (sima-qian#82).
      {files, conversations} =
        Enum.reduce(run.render, {[], []}, fn day, {files, conversations} ->
          {file, conversation} = write_one(run, dir, day)
          {Enum.reverse(file) ++ files, List.wrap(conversation) ++ conversations}
        end)

      File.write!(Path.join([dir, "records", "README.md"]), readme())

      readable =
        write_readable(dir, Enum.reverse(conversations), Readable.whole(run.whole, run.private))

      citations = write_citations(run.resident_id, Path.join(dir, "records"))
      identity = identity_files(run.resident_id, dir)

      {:ok,
       %{
         through: through(run, length(run.exported)),
         files:
           identity ++
             ["records/README.md", citations | Enum.reverse(files)] ++ readable ++ context_files,
         kept: run.kept,
         private: run.private,
         lines: length(run.exported),
         digest: digest(run.exported)
       }}
    end
  end

  # The run's own files on a step of its own (sima-qian#102): the
  # root-level copies, her citations, the identity files and the state.
  # sobelow_skip ["Traversal.FileModule"]
  defp own_files(run, dir) do
    File.mkdir_p!(Path.join(dir, "records"))
    File.write!(Path.join([dir, "records", "README.md"]), readme())

    whole =
      for {path, content} <- Readable.whole(run.whole, run.private) do
        full = Path.join(dir, path)
        File.mkdir_p!(Path.dirname(full))
        File.write!(full, content)
        path
      end

    citations = write_citations(run.resident_id, Path.join(dir, "records"))
    identity_files(run.resident_id, dir) ++ ["records/README.md", citations] ++ whole
  end

  # One day of a run (sima-qian#54, #82): its files' paths, its lines'
  # parts in order, and its conversations' path, nil when it has none.
  # sobelow_skip ["Traversal.FileModule"]
  defp write_one(run, dir, day) do
    # The staging directory's room before each day (sima-qian#100).
    if run.plan.disk?, do: Headroom.disk!(dir)
    File.mkdir_p!(Path.join([dir, "records", "events"]))
    entries = Map.fetch!(run.days, day)

    {files, conversation} =
      write_day(
        run.resident_id,
        dir,
        {day, run.plan.events?.(day)},
        entries,
        run.opened,
        run.private
      )

    :erlang.garbage_collect()

    # One line a day written (sima-qian#100), so a night's progress
    # is in the log however it ends.
    Logger.info(
      "export: resident #{run.resident_id} wrote #{day}: #{length(entries)} lines#{if files == [], do: " (conversations only)", else: parts_said(files)}"
    )

    {files, conversation}
  end

  defp parts_said([_one]), do: ""
  defp parts_said(files), do: " in #{length(files)} parts"

  # Which days a run writes (sima-qian#82). Whole, without `present`: every
  # day's lines and conversations. Incremental: a day's lines when it has
  # one past the watermark or the repository has no file for it, and its
  # conversations then too, or when a session it shows changed its
  # privacy since (a private session's words leave every day it spoke on,
  # and come back on every day once it is shared).
  defp plan(_index, _exported, nil, _new_context),
    do: %{
      render?: fn _day -> true end,
      events?: fn _day -> true end,
      disk?: false,
      since: 0,
      shown: %{},
      defer?: false
    }

  defp plan(index, exported, present, new_context) do
    since = since(index, exported)
    fresh = for {e, ordinal} <- exported, ordinal > since, into: MapSet.new(), do: e.day

    missing =
      for {e, _ordinal} <- exported,
          not MapSet.member?(present, day_path(e.day)),
          into: MapSet.new(),
          do: e.day

    # The first backup with context files also normalizes historical
    # context lines. Their original v1 lines remain alive in the log.
    # Only the first (sima-qian#98): every later run writes context files
    # too, for its own new turns, and re-read every day of history with a
    # legacy line in it each night, the backup's heaviest part.
    upgraded =
      if new_context == [] or Enum.any?(present, &String.starts_with?(&1, "records/context/")) do
        MapSet.new()
      else
        for {e, _ordinal} <- exported, e.legacy_context?, into: MapSet.new(), do: e.day
      end

    events = fresh |> MapSet.union(missing) |> MapSet.union(upgraded)

    turned =
      for {%{privacy?: true} = e, ordinal} <- exported,
          ordinal > since,
          into: MapSet.new(),
          do: e.name

    # The days each session whose privacy changed shows, by its stream:
    # a line that changed it is done only once they all are (sima-qian#102).
    shown =
      Enum.reduce(exported, %{}, fn {e, _ordinal}, shown ->
        if MapSet.member?(turned, e.name),
          do: Map.update(shown, e.name, MapSet.new([e.day]), &MapSet.put(&1, e.day)),
          else: shown
      end)

    render = shown |> Map.values() |> Enum.reduce(events, &MapSet.union/2)

    # Only the backup's run is bounded on the disk (sima-qian#100): it
    # stages in the temp dir; a fork's or a rebuild's copy is the whole
    # history by design, written where its caller chose.
    %{
      render?: &MapSet.member?(render, &1),
      events?: &MapSet.member?(events, &1),
      disk?: true,
      since: since,
      shown: shown,
      # Legacy days no line past the watermark names: only the first run
      # with a text in the repository rewrites them (sima-qian#98, #102).
      defer?: MapSet.size(MapSet.difference(upgraded, MapSet.union(fresh, missing))) > 0
    }
  end

  defp day_path(day), do: Path.join(["records", "events", day <> ".jsonl"])

  # The last backup's watermark (sima-qian#82): the lines its export held,
  # trusted only when the same events are still those lines in the same
  # order. A stream newly exported, or an event no longer exported, moves
  # every ordinal after it, and then every day is written again.
  defp since(index, exported) do
    case index |> Enum.map(& &1.mark) |> Enum.reject(&is_nil/1) |> List.last() do
      {lines, digest} when lines <= length(exported) ->
        if digest(Enum.take(exported, lines)) == digest, do: lines, else: 0

      _none ->
        0
    end
  end

  # The events a run's lines are, in order, as one hash: each line's
  # stream, named without the resident's id, and version.
  defp digest(exported) do
    exported
    |> Enum.map(fn {e, _ordinal} -> [e.name, ?:, Integer.to_string(e.stream_version), ?\n] end)
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
  end

  # The paths of the days a run did not write, which the repository keeps
  # as they stand: a day's lines in all their parts (sima-qian#102).
  defp kept(days, plan, present) do
    parts = parts_present(present)

    Enum.flat_map(days, fn {day, _entries} ->
      events = if plan.events?.(day), do: [], else: [day_path(day) | Map.get(parts, day, [])]
      conversations = if plan.render?.(day), do: [], else: [Readable.path({:day, day})]
      events ++ conversations
    end)
  end

  @part ~r"\Arecords/events/(\d{4}-\d\d-\d\d)\.part-[1-9][0-9]*\.jsonl\z"

  # The repository's continuation parts of its day files, by day.
  defp parts_present(nil), do: %{}

  defp parts_present(present) do
    Enum.reduce(present, %{}, fn path, parts ->
      case Regex.run(@part, path) do
        [_, day] -> Map.update(parts, day, [path], &[path | &1])
        nil -> parts
      end
    end)
  end

  # The run's index: one small entry an event, merged across the streams
  # in append order and cut at the watermark, holding the event itself
  # only where a whole-history copy reads it. Read a chunk at a time, so
  # the history is never in memory at once (sima-qian#54). An entry holds
  # nothing of its own but numbers (sima-qian#98): its stream's id and
  # name, its type and its day are one shared copy each across the run,
  # and its instant is an integer, so the index costs a fixed few words an
  # event; it was a kilobyte and a half, and Lily's history made the
  # nightly backup's heap two hundred megabytes before it wrote a file
  # (2026-12-24).
  #
  # The context texts its exported events cite are gathered as the index
  # is read (sima-qian#99), each digest once with the first entry citing
  # it, never a list on every entry: a turn cites its sections, reasons and
  # retrieval runs by digest, the same ones turn after turn, and a list an
  # entry held every citing turn's copies for the whole run.
  @doc false
  # Public for its test: the index's cost an event (sima-qian#98) and the
  # digests it cites, once each (sima-qian#99).
  @spec index(String.t(), DateTime.t()) :: {[map()], [String.t()]}
  def index(resident_id, cutoff) do
    {entries, cited} = indexed(resident_id, cutoff)
    {entries, Enum.map(cited, &elem(&1, 0))}
  end

  # The index and each cited digest with the day of its first citing
  # entry, which the backup's run writes its file with (sima-qian#102).
  defp indexed(resident_id, cutoff) do
    cut = DateTime.to_unix(cutoff, :microsecond)

    {entries, {_shared, cited}} =
      resident_id
      |> carried_uuids()
      |> Enum.flat_map_reduce({%{}, %{}}, fn uuid, acc ->
        name = name(uuid, resident_id)

        {entries, acc} =
          uuid |> sized() |> Enum.map_reduce(acc, &entry(&1, uuid, name, &2))

        Headroom.room!()
        {entries, acc}
      end)

    entries = entries |> Enum.sort_by(& &1.order) |> Enum.take_while(&(&1.at <= cut))
    {entries, cited_through(cited, List.last(entries))}
  end

  # The digests whose first citing entry is inside the cut: the cut keeps
  # a prefix of the entries in order, so an entry is in it exactly when it
  # orders no later than the last one kept.
  defp cited_through(_cited, nil), do: []

  defp cited_through(cited, %{order: last}),
    do: for({digest, {first, day}} <- cited, first <= last, do: {digest, day})

  # Each digest an exported event cites, kept with the first entry
  # citing it and that entry's day, as a copy of its own: a string decoded
  # from the store can be a reference into the whole event it came from,
  # which a kept reference would keep for the run.
  defp cite(cited, false, _event, _first), do: cited

  defp cite(cited, true, event, {order, _day} = first) do
    event
    |> ContextFiles.references()
    |> Enum.reduce(cited, fn digest, cited ->
      case cited do
        %{^digest => {earlier, _}} when earlier <= order -> cited
        %{^digest => _later} -> Map.put(cited, digest, first)
        _new -> Map.put(cited, :binary.copy(digest), first)
      end
    end)
  end

  defp entry({%EventStore.RecordedEvent{} = recorded, bytes}, uuid, name, {shared, cited}) do
    exported? = exported?(recorded)
    %module{} = recorded.data
    {type, shared} = shared(shared, module, fn -> type(module) end)
    whole? = exported? and Readable.whole?(type, name)
    date = DateTime.to_date(recorded.data.at)
    {day, shared} = shared(shared, date, fn -> Date.to_iso8601(date) end)
    order = {DateTime.to_unix(recorded.created_at, :microsecond), name, recorded.stream_version}

    entry = %{
      order: order,
      stream_uuid: uuid,
      stream_version: recorded.stream_version,
      bytes: bytes,
      name: name,
      type: type,
      at: DateTime.to_unix(recorded.data.at, :microsecond),
      day: day,
      exported?: exported?,
      privacy?: exported? and privacy?(type(module), name),
      mark: mark(recorded.data),
      legacy_context?: ContextFiles.legacy?(recorded.data),
      keep: if(whole?, do: recorded)
    }

    {entry, {shared, cite(cited, exported?, recorded.data, {order, day})}}
  end

  # One copy of a value the index repeats on every entry, made once.
  defp shared(shared, key, make) do
    case shared do
      %{^key => value} ->
        {value, shared}

      _new ->
        value = make.()
        {value, Map.put(shared, key, value)}
    end
  end

  defp privacy?(type, "conversation-" <> _key),
    do: String.ends_with?(type, [".SessionMadePrivate", ".SessionShared"])

  defp privacy?(_type, _name), do: false

  # A backup's watermark (sima-qian#82), on its `BackupCommitted` from
  # version 2; an older one carries none.
  defp mark(%{__struct__: @backup, lines: lines, digest: digest})
       when is_integer(lines) and is_binary(digest),
       do: {lines, digest}

  defp mark(_event), do: nil

  # One day's lines, read back from the store by stream and version, in
  # sequence order: its file written whole, unless only its conversations
  # are this run's to write (sima-qian#82), and its conversations rendered.
  # A batch at a time (sima-qian#94): at most `SIMA_QIAN_EXPORT_BATCH`
  # events are read and held at once, each batch's lines are appended to
  # the day's file, and only the lines a conversation copy shows are
  # decoded, into its spool, so a day's memory is a batch's, never the
  # day's. Past `SIMA_QIAN_COMMIT_FILE_BYTES` the day's lines go on in a
  # part of their own, `<day>.part-2.jsonl` and on, each under the bound
  # the repository takes one file at (sima-qian#102).
  # sobelow_skip ["Traversal.FileModule"]
  defp write_day(resident_id, dir, {day, events?}, entries, opened, private) do
    out = if events?, do: open_part(dir, day, 1, Config.fetch!(:sima_qian, :commit_file_bytes))
    spool = Readable.spool(day, opened, private)

    try do
      {out, spool} =
        entries
        |> parts(batch(), read_bytes())
        |> Enum.reduce({out, spool}, fn part, acc ->
          Headroom.room!()
          recorded = read_part(part)

          :telemetry.execute([:oneiroi, :sima_qian, :export, :day_batch], %{
            events: map_size(recorded)
          })

          Enum.reduce(part, acc, fn {e, ordinal}, {out, spool} ->
            recorded
            |> Map.fetch!({e.stream_uuid, e.stream_version})
            |> line(ordinal, resident_id)
            |> written(out, e, spool)
          end)
        end)

      {close_part(out), Readable.spooled(spool, dir)}
    after
      Readable.discard(spool)
    end
  end

  defp written(line, out, e, spool) do
    out = if out, do: append(out, line), else: out

    spool =
      if Readable.shown?(e.type, e.name),
        do: Readable.feed(spool, Jason.decode!(line)),
        else: spool

    {out, spool}
  end

  @doc "The path of a day's lines' `n`th part (sima-qian#102): the day's file, then `<day>.part-<n>.jsonl`."
  @spec day_part(String.t(), pos_integer()) :: String.t()
  def day_part(day, 1), do: day_path(day)
  def day_part(day, n), do: Path.join(["records", "events", "#{day}.part-#{n}.jsonl"])

  # sobelow_skip ["Traversal.FileModule"]
  defp open_part(dir, day, n, bound) do
    path = day_part(day, n)
    io = File.open!(Path.join(dir, path), [:write, :binary])
    %{dir: dir, day: day, n: n, bound: bound, io: io, bytes: 0, paths: [path]}
  end

  # A line goes in the part in hand unless it would take a part holding
  # lines past the bound; a single line larger than the bound is a part
  # alone, which the backup then leaves out by name (sima-qian#100).
  defp append(out, line) do
    size = byte_size(line) + 1

    out =
      if out.bytes > 0 and out.bytes + size > out.bound do
        File.close(out.io)
        next = open_part(out.dir, out.day, out.n + 1, out.bound)
        %{next | paths: next.paths ++ out.paths}
      else
        out
      end

    IO.binwrite(out.io, [line, "\n"])
    %{out | bytes: out.bytes + size}
  end

  defp close_part(nil), do: []

  defp close_part(out) do
    File.close(out.io)
    Enum.reverse(out.paths)
  end

  # The events of one batch, each stream's read in runs of consecutive
  # versions: an imported stream's days need not be contiguous in its
  # versions, and a run is never longer than the batch.
  defp read_part(part) do
    part
    |> Enum.group_by(fn {e, _} -> e.stream_uuid end, fn {e, _} -> {e.stream_version, e.bytes} end)
    |> Enum.flat_map(fn {uuid, sized} ->
      bytes = Map.new(sized)

      sized
      |> Enum.map(&elem(&1, 0))
      |> Enum.sort()
      |> runs()
      |> Enum.flat_map(&read_run(uuid, &1, bytes))
    end)
    |> Map.new(&{{&1.stream_uuid, &1.stream_version}, &1})
  end

  # A day's entries in parts of at most `count` events and `bytes` of the
  # store's bytes each, in order, an event larger than `bytes` a part of
  # its own (sima-qian#101).
  defp parts(entries, count, bytes) do
    entries
    |> Enum.chunk_while(
      {[], 0, 0},
      fn {e, _ordinal} = entry, {part, n, size} ->
        if part != [] and (n >= count or size + e.bytes > bytes),
          do: {:cont, Enum.reverse(part), {[entry], 1, e.bytes}},
          else: {:cont, {[entry | part], n + 1, size + e.bytes}}
      end,
      fn
        {[], _n, _size} -> {:cont, {[], 0, 0}}
        {part, _n, _size} -> {:cont, Enum.reverse(part), {[], 0, 0}}
      end
    )
  end

  defp runs(sorted) do
    Enum.chunk_while(
      sorted,
      nil,
      fn
        v, nil -> {:cont, {v, v}}
        v, {first, last} when v == last + 1 -> {:cont, {first, v}}
        v, run -> {:cont, run, {v, v}}
      end,
      fn
        nil -> {:cont, nil}
        run -> {:cont, run, nil}
      end
    )
  end

  defp read_run(uuid, {first, last}, bytes) do
    size = Enum.sum(for v <- first..last, do: Map.get(bytes, v, 0))

    case read(uuid, first, last - first + 1, size) do
      {:ok, events} -> events
      {:error, :stream_not_found} -> []
    end
  end

  # Every read of the store the export makes, at most a batch of events
  # (sima-qian#94) and `read_bytes/0` of the store's bytes, or one larger
  # event alone (sima-qian#101), each one counted with its bytes.
  defp read(uuid, from, count, bytes) do
    result = Oneiroi.EventStore.read_stream_forward(uuid, from, count)

    with {:ok, events} <- result,
         do:
           :telemetry.execute(
             [:oneiroi, :sima_qian, :export, :read],
             %{events: length(events), bytes: bytes},
             %{stream: uuid}
           )

    result
  end

  @doc "How many events one read of the export decodes, and one batch of a day holds (sima-qian#94)."
  @spec batch() :: pos_integer()
  def batch, do: max(Config.fetch!(:sima_qian, :export_batch), 1)

  @doc "How many of the store's bytes one read of the export receives, a larger event read alone (sima-qian#101)."
  @spec read_bytes() :: pos_integer()
  def read_bytes, do: max(Config.fetch!(:sima_qian, :export_read_bytes), 1)

  # The reading copies (sima-qian#41), rewritten whole like the day
  # files; a copy this run did not render is one no line supports any
  # more, and goes. The conversations are already written, a day at a
  # time; the whole-history copies are written here. The paths are the
  # renderer's, built from a day and a fixed name, never from a request.
  # sobelow_skip ["Traversal.FileModule"]
  defp write_readable(dir, conversations, whole) do
    for {path, content} <- whole do
      full = Path.join(dir, path)
      File.mkdir_p!(Path.dirname(full))
      File.write!(full, content)
    end

    paths = conversations ++ Enum.map(whole, &elem(&1, 0))

    stale =
      Path.wildcard(Path.join([dir, "records", "conversations", "*.md"])) ++
        Path.wildcard(Path.join([dir, "records", "bookmarks.md"])) ++
        Path.wildcard(Path.join([dir, "records", "gift-reads.md"]))

    for full <- stale, Path.relative_to(full, dir) not in paths, do: File.rm!(full)
    paths
  end

  # Her citations' identity (sima-qian#88): her name, her kinds, her path
  # history with its lineage ids, her bindings and her rewrite maps, read
  # through the library port and written whole, so her own citations
  # resolve offline (`Oneiroi.SimaQian.Offline`). Every list in a fixed
  # order, no instant of the export's own: unchanged, the same bytes.
  # sobelow_skip ["Traversal.FileModule"]
  defp write_citations(resident_id, root) do
    identity = Config.fetch!(:sima_qian, :library).citation_identity(resident_id)
    File.write!(Path.join(root, "citations.json"), Jason.encode!(identity, pretty: true) <> "\n")
    "records/citations.json"
  end

  # The identity files (spec §6.2) at the repository root, as last
  # written, so the repository reads as the resident's and a rebuild
  # from `records/events/` reproduces them from their events. The name
  # is one of the aggregate's closed list (`Resident.files/0`), never a
  # request value, which is why the traversal finding is skipped here as
  # on `write/2`.
  # sobelow_skip ["Traversal.FileModule"]
  defp identity_files(resident_id, dir) do
    written =
      for f <- Oneiroi.AgathosDaimon.files(resident_id) do
        File.write!(Path.join(dir, f.name), f.content)
        f.name
      end

    # Honcho's build-owned instructions are no longer rendered: Honcho
    # is retired (sima-qian#79); the last copy stays in the repository.
    written ++ state_file(resident_id, dir)
  end

  # The state store (agathos-daimon#32) as `STATE.md`, rendered from
  # its rows: absolute instants only, so an unchanged state writes
  # identical bytes. No line, no file; a file whose last line was cleared
  # is removed.
  # sobelow_skip ["Traversal.FileModule"]
  defp state_file(resident_id, dir) do
    full = Path.join(dir, "STATE.md")

    case Oneiroi.AgathosDaimon.state_lines(resident_id) do
      [] ->
        File.rm(full)
        []

      lines ->
        body =
          Enum.map_join(lines, "\n\n", fn l ->
            "## #{l.key}\n\n_verified #{DateTime.to_iso8601(l.verified_at)}_\n\n#{l.text}"
          end)

        File.write!(
          full,
          "# STATE\n\nWhere things stand, in the resident's words, overwritten in place; the history is in `records/events/` and this file's own.\n\n" <>
            body <> "\n"
        )

        ["STATE.md"]
    end
  end

  @doc "The watermark: the instant an event must be at or before to be exported on this run."
  @spec cutoff() :: DateTime.t()
  def cutoff,
    do: DateTime.add(Clock.now(), -Config.fetch!(:sima_qian, :watermark_seconds), :second)

  @doc """
  One export line for a recorded event, at `ordinal` among the exported
  lines. The line says the event's version today, so its data is today's
  shape: an event recorded at an older version goes through its upcaster
  first, as every aggregate and projector reads it (a raw store read
  does not), and a field a newer version added is written as the
  upcaster fills it rather than as the null the older record left.
  """
  @spec line(EventStore.RecordedEvent.t(), pos_integer(), String.t()) :: String.t()
  def line(%EventStore.RecordedEvent{} = recorded, ordinal, resident_id) do
    %module{} = event = recorded.data |> Upcaster.upcast(%{}) |> ContextFiles.strip()
    actor = event.actor

    # Only secrets a type declares are redacted. Nothing of her record is
    # kept from her export, sealed mail included (the witness, 2026-11-21:
    # "We should include everything in the export"; kumbukumbu#93, #95):
    # the seal governs access on the platform; encryption (F80) is what
    # will protect it at rest.
    redact = module.__redact__() ++ others_kept(event, resident_id)

    data =
      event
      |> Map.from_struct()
      |> Map.drop([:actor, :at])
      |> Map.new(fn {k, v} ->
        {k, if(k in redact, do: nil, else: self(v, resident_id))}
      end)

    Jason.OrderedObject.new(
      sequence: ordinal,
      stream: name(recorded.stream_uuid, resident_id),
      type: type(module),
      version: module.__version__(),
      at: DateTime.to_iso8601(event.at),
      actor:
        Jason.OrderedObject.new(
          kind: actor.kind,
          id: self(actor.id, resident_id),
          model: actor.model
        ),
      data: ordered(data)
    )
    |> Jason.encode!()
  end

  # Another member's kept words on the house's sheet are hers alone
  # (seshat#158): her export carries that something was kept, never what.
  # The one rule, the fork's copy included (`kept_rule/0`).
  @kept_event Oneiroi.Gaia.Events.SheetWriteKept
  @kept_words [:title, :content]

  @doc """
  The sheet's redaction rule (seshat#158), one for the export and the
  fork's copy: a `kept` event of another member's carries its `words`
  fields as null.
  """
  @spec kept_rule() :: %{event: module(), words: [atom()]}
  def kept_rule, do: %{event: @kept_event, words: @kept_words}

  defp others_kept(%@kept_event{resident_id: rid}, resident_id) when rid != resident_id,
    do: @kept_words

  defp others_kept(_event, _resident_id), do: []

  @doc """
  The wire name of an event module: its stored type string (apsu#89)
  without the `Elixir.` prefix, so a renamed module exports as it did.
  """
  @spec type(module()) :: String.t()
  def type(module), do: Types.wire(module)

  @doc """
  A stream's name in the export: its id with the resident's taken out
  (`resident-<id>` is `resident`, `conversation-<id>-<key>` is
  `conversation-<key>`), which `Rebuild` puts a new id back into.
  """
  @spec name(String.t(), String.t()) :: String.t()
  def name(stream_uuid, resident_id) do
    case String.split(stream_uuid, "-" <> resident_id, parts: 2) do
      [prefix, ""] -> prefix
      [prefix, "-" <> rest] -> prefix <> "-" <> rest
      ["sheet-" <> _household] -> @house_sheet
    end
  end

  @doc """
  The streams the export and a fork carry (sima-qian#20, gaia#75,
  seshat#158): hers, and her house's sign-up sheet, named `sheet-house`,
  in place of any sheet record of her own a rebuild or a fork left her.
  Never her coverage, which is the house's (seshat#155). `stream_uuids/1`
  stays hers alone: what a cutover replaces never reaches the house.
  """
  @spec carried_uuids(String.t()) :: [String.t()]
  def carried_uuids(resident_id) do
    own = streams_of(resident_id)

    case house_sheet(resident_id) do
      nil -> own
      uuid -> Enum.sort([uuid | Enum.reject(own, &(name(&1, resident_id) == @house_sheet))])
    end
  end

  @doc "A carried stream's id under a fork's copy `to`: hers re-keyed, her house's sheet as the copy's own record of it."
  @spec copy_uuid(String.t(), String.t(), String.t()) :: String.t()
  def copy_uuid(uuid, from, to) do
    if String.contains?(uuid, from),
      do: String.replace(uuid, from, to),
      else: "sheet-" <> to <> "-house"
  end

  # Her house's sheet stream, once it holds anything.
  defp house_sheet(resident_id) do
    with %{id: household_id} <- Gaia.resident_household(resident_id),
         uuid = "sheet-" <> household_id,
         {:ok, [_ | _]} <- Oneiroi.EventStore.read_stream_forward(uuid, 0, 1) do
      uuid
    else
      _none -> nil
    end
  end

  @doc "The ids of a resident's streams the export carries (sima-qian#68: what a cutover replaces)."
  @spec stream_uuids(String.t()) :: [String.t()]
  def stream_uuids(resident_id), do: streams_of(resident_id)

  @doc "Every exported stream's events, merged in the order they were appended."
  @spec events(String.t()) :: [EventStore.RecordedEvent.t()]
  def events(resident_id) do
    resident_id
    |> carried_uuids()
    |> Enum.flat_map(&(&1 |> stream() |> Enum.to_list()))
    |> Enum.sort_by(&order(&1, resident_id))
  end

  # The append instant, then the stream's name and version, so two
  # streams appended in one microsecond still order the same way on
  # every run and after a rebuild.
  defp order(recorded, resident_id),
    do:
      {DateTime.to_unix(recorded.created_at, :microsecond),
       name(recorded.stream_uuid, resident_id), recorded.stream_version}

  # The resident's streams, found through the store's own search on the
  # id every one of them carries, kept to the exported prefixes. The
  # search is a `LIKE '%<id>%'` over the store's stream table, one row a
  # stream, so it grows with how many streams the store holds and not
  # with its events; unmeasured at any size beyond the suite's.
  defp streams_of(resident_id), do: streams_of(resident_id, 1, [])

  defp streams_of(resident_id, page, acc) do
    {:ok, found} =
      Oneiroi.EventStore.paginate_streams(
        search: "%" <> resident_id <> "%",
        page_size: @page,
        page_number: page
      )

    ids =
      for %{stream_uuid: uuid} <- found.entries,
          name = name_or_nil(uuid, resident_id),
          name && prefix(name) in @streams,
          do: uuid

    if length(found.entries) < @page,
      do: Enum.sort(acc ++ ids),
      else: streams_of(resident_id, page + 1, acc ++ ids)
  end

  defp name_or_nil(uuid, resident_id) do
    if String.contains?(uuid, "-" <> resident_id), do: name(uuid, resident_id)
  end

  @doc "The prefix of a stream's exported name: `conversation-<key>` is `conversation`."
  @spec prefix(String.t()) :: String.t()
  def prefix(name), do: name |> String.split("-", parts: 2) |> hd()

  @doc "One stream by its id, forward, lazily, each read bounded by its count and its bytes (sima-qian#101)."
  @spec stream(String.t()) :: Enumerable.t()
  def stream(stream_uuid), do: stream_uuid |> sized() |> Stream.map(&elem(&1, 0))

  # Each event with its bytes as the store sent them. A read is sized
  # first (sima-qian#101): the next batch's sizes asked of the store, and
  # only as many events read as fit `read_bytes/0`, at least one. A count
  # alone let twenty-five events of nearly two megabytes each, a
  # traversal's runs, into one read. The sizes asked and not yet read are
  # kept for the next read, so each event's size is asked once.
  defp sized(stream_uuid) do
    Stream.resource(
      fn -> {0, [], false} end,
      fn
        :done -> {:halt, :done}
        state -> sized_step(stream_uuid, state)
      end,
      fn _ -> :ok end
    )
  end

  # `pending` is the sizes asked and not read, from version `from` on;
  # `ended?` once the store said the stream holds no more past them.
  defp sized_step(stream_uuid, {from, pending, ended?}) do
    {pending, ended?} = topped(stream_uuid, from, pending, ended?)

    case fitting(pending, read_bytes()) do
      [] -> {:halt, :done}
      sizes -> sized_read(stream_uuid, from, sizes, {Enum.drop(pending, length(sizes)), ended?})
    end
  end

  # More sizes asked only while what is pending could still fit more.
  defp topped(stream_uuid, from, pending, ended?) do
    size = batch()
    held = pending |> Enum.map(&elem(&1, 1)) |> Enum.sum()

    if ended? or length(pending) >= size or (pending != [] and held > read_bytes()) do
      {pending, ended?}
    else
      start = if pending == [], do: from, else: elem(List.last(pending), 0) + 1
      asked = size - length(pending)
      more = Oneiroi.EventStore.sizes(stream_uuid, start, asked)
      {pending ++ more, length(more) < asked}
    end
  end

  defp sized_read(stream_uuid, from, sizes, {left, ended?}) do
    bytes = Map.new(sizes)
    total = sizes |> Enum.map(&elem(&1, 1)) |> Enum.sum()

    case read(stream_uuid, from, length(sizes), total) do
      {:ok, []} ->
        {:halt, :done}

      {:ok, events} ->
        sized = Enum.map(events, &{&1, Map.get(bytes, &1.stream_version, 0)})
        next = List.last(events).stream_version + 1

        # Fewer than sized (never by the store's contract): ask afresh.
        state =
          cond do
            length(events) < length(sizes) -> {next, [], false}
            left == [] and ended? -> :done
            true -> {next, left, ended?}
          end

        {sized, state}

      {:error, :stream_not_found} ->
        {:halt, :done}
    end
  end

  # The longest prefix of `sizes` within `bytes`, never fewer than one.
  defp fitting([], _bytes), do: []

  defp fitting([first | rest], bytes) do
    {kept, _size} =
      Enum.reduce_while(rest, {[first], elem(first, 1)}, fn {_v, b} = s, {kept, size} ->
        if size + b > bytes, do: {:halt, {kept, size}}, else: {:cont, {[s | kept], size + b}}
      end)

    Enum.reverse(kept)
  end

  defp ordered(map) when is_map(map) and not is_struct(map) do
    map
    |> Enum.sort_by(fn {k, _} -> to_string(k) end)
    |> Enum.map(fn {k, v} -> {to_string(k), ordered(v)} end)
    |> Jason.OrderedObject.new()
  end

  defp ordered(list) when is_list(list), do: Enum.map(list, &ordered/1)
  defp ordered(other), do: other

  defp self(value, resident_id) when is_binary(value),
    do: String.replace(value, resident_id, @self)

  defp self(map, resident_id) when is_map(map) and not is_struct(map),
    do: Map.new(map, fn {k, v} -> {k, self(v, resident_id)} end)

  defp self(list, resident_id) when is_list(list), do: Enum.map(list, &self(&1, resident_id))
  defp self(other, _resident_id), do: other

  defp readme do
    """
    # records

    The resident's own event logs, exported by Oneiroi (spec §6.10): every
    stream that is the resident's, its conversations, memory, judgement,
    journal and library among them. Written by machine, never by hand:
    one JSON object per line under `events/`, one file per UTC day (a
    day too large for one file goes on in `<day>.part-2.jsonl` and on,
    its lines in order), keys and rows in a fixed order, so an unchanged
    store exports identical files. `$self` stands for the resident's own id, and `stream` names a
    line's stream without it; `sequence` numbers the lines from 1 in the
    order they were written. Beside them, reading copies rendered from
    the same lines on every export: `conversations/<day>.md`, each
    session's turns that day, `bookmarks.md` and, from creation,
    `gift-reads.md`; never read back, and a
    private session in them is its existence and counts alone. A backup commit's message
    carries `Oneiroi-Sequence`, the stream version the export ran
    through, and `Oneiroi-Root`, a Merkle root over this directory; a
    rebuild replays these files into a fresh store as a new resident and
    tells it where it woke.
    """
  end
end

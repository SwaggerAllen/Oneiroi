defmodule Oneiroi.Seshat.Citations.PathHistory do
  @moduledoc """
  Every scope's append-only path history (seshat#144), read: which
  lineage held a path over which interval, where a lineage went, the
  paths an archive left a tombstone file at, and the lineage that held a
  path at a commit, which is what the identity rebuild binds an
  occurrence by (seshat#145). Also the house's own history, recorded at
  each commit that registers or removes one of its documents, and the
  copy edges a copy leaves (`copied_from`).

  A resident's rows are folded from her library stream
  (`Projectors.Library`, the rows `Oneiroi.Seshat.Citations.Lineages` names) and
  keyed by their event's number, so they carry no commit: an act is
  recorded before or after the commit that carries it, and the
  repository says which commit that was. `placed/2` reads it from the
  path's own history, the way a document's versions are read (seshat
  #54): an opening act at the first later commit that left its words at
  the path, a removal or a move away at the first later commit that took
  the path's file away, an archive at the first that left its tombstone
  file. An act whose commit the history does not show (the repository's
  history cut short, or the act's commit never landed) stays unplaced,
  and a lineage at a commit inside its reach is `:unplaced` rather than a
  guess (seshat#145's ambiguity is the binding stage's to say).

  A house's rows carry their commit, known when the commit lands.

  An interval is read from consecutive rows: an opening row
  (`Lineages.opening/0`) to the next closing row of the same lineage at
  that path, or open.
  """

  alias Oneiroi.Config
  alias Oneiroi.ContentCache
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Citations.Lineages
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Tables
  alias Oneiroi.SimaQian

  # The commits read to place a commit against a path's acts: the whole
  # history of a repository a resident or a house writes in a day is far
  # below this, and a history cut short leaves the act unplaced, never
  # misplaced.
  @log_limit 100_000

  @type interval :: %{
          lineage: String.t(),
          path: String.t(),
          opened: map(),
          closed: map() | nil
        }

  # ---- a resident's ----

  @doc "A path's history in her scope, in order."
  @spec rows(String.t(), String.t()) :: [map()]
  def rows(resident_id, path),
    do: Scope.resident(resident_id, fn -> Tables.path_history(path) end)

  @doc "A lineage's rows in her scope, in order: every path it held, and how it left each."
  @spec lineage(String.t(), String.t()) :: [map()]
  def lineage(resident_id, lineage),
    do: Scope.resident(resident_id, fn -> Tables.lineage_history(lineage) end)

  @doc "A path's intervals in her scope, oldest first."
  @spec intervals(String.t(), String.t()) :: [interval()]
  def intervals(resident_id, path), do: resident_id |> rows(path) |> to_intervals()

  @doc """
  Where a lineage is now: `{:held, path}`, `{:archived, row}` (the row at
  the old path, its `other_path` where the words lie), `{:removed, row}`,
  or nil for a lineage her scope never recorded.
  """
  @spec now(String.t(), String.t()) :: {:held, String.t()} | {atom(), map()} | nil
  def now(resident_id, lineage) do
    case resident_id |> lineage(lineage) |> Enum.reject(&(&1.event == "archived_in")) do
      [] -> nil
      rows -> ended(List.last(rows))
    end
  end

  defp ended(%{event: "archived"} = r), do: {:archived, r}
  defp ended(%{event: "removed"} = r), do: {:removed, r}
  defp ended(%{event: "moved_out"} = r), do: {:moved, r}
  defp ended(%{path: path}), do: {:held, path}

  @doc "The archive's row when the latest act at `path` archived its lineage (the file there is a tombstone, no document), else nil."
  @spec archived(String.t(), String.t()) :: map() | nil
  def archived(resident_id, path) do
    case resident_id |> rows(path) |> List.last() do
      %{event: "archived"} = r -> r
      _other -> nil
    end
  end

  @doc "The paths an archive left a tombstone file at and nothing was written over since."
  @spec tombstones(String.t()) :: [String.t()]
  def tombstones(resident_id), do: Scope.resident(resident_id, fn -> Tables.tombstone_paths() end)

  @doc """
  The path's intervals in her scope, each act placed at its commit (see
  the moduledoc): `opened_commit` and `closed_commit`, nil where the
  history does not show it.
  """
  @spec placed(String.t(), String.t()) :: {:ok, [map()]} | {:error, term()}
  def placed(resident_id, path) do
    repo = {:resident, resident_id}

    with {:ok, history} <- SimaQian.repo_history(repo, path, @log_limit) do
      rows = place(rows(resident_id, path), Enum.reverse(history), repo)
      {:ok, rows |> to_intervals() |> Enum.map(&placed_interval/1)}
    end
  end

  @doc """
  The lineage that held `path` in her scope at `commit` (seshat#145): a
  full sha or a prefix of one. `{:ok, lineage}`; `:none` when no lineage
  held the path then; `:unplaced` when an act the answer turns on has
  no commit the history shows; `seshat_no_such_commit` or
  `seshat_ambiguous_commit` for a commit the repository does not name
  once.
  """
  @spec lineage_at(String.t(), String.t(), String.t()) ::
          {:ok, String.t()} | :none | :unplaced | {:error, Error.t()}
  def lineage_at(resident_id, path, commit) do
    repo = {:resident, resident_id}

    with {:ok, intervals} <- placed(resident_id, path),
         {:ok, order} <- order(repo),
         {:ok, at} <- position(order, commit) do
      holding(intervals, order, at)
    end
  end

  @doc """
  `lineage_at/3` for many `{path, commit}` pairs at once, keyed by the
  pair, each the same answer `lineage_at/3` gives it (seshat#197). The
  repository's log is read once for the batch and each distinct path's
  history once, `SESHAT_PATH_HISTORY_READS` at a time; the rows are read
  in one statement for every path, after those reads,
  and no connection is held across a round trip. A lineage found is held
  under her, the path and the commit the log names for the pin
  (`Oneiroi.ContentCache`), since which lineage held a path at a commit
  never changes; only that answer is held, never `:none`, `:unplaced` or
  a refusal. A held pin still has the log read, which says whether it
  names one commit (seshat#145's ambiguous commit); it reads no history.
  """
  @spec lineage_at_many(String.t(), [{String.t(), String.t()}]) :: %{
          {String.t(), String.t()} =>
            {:ok, String.t()} | :none | :unplaced | {:error, Error.t() | term()}
        }
  def lineage_at_many(_resident_id, []), do: %{}

  def lineage_at_many(resident_id, pairs) do
    repo = {:resident, resident_id}
    pairs = Enum.uniq(pairs)

    case order(repo) do
      {:ok, order} -> at_many(resident_id, repo, order, pairs)
      {:error, _} = failed -> Map.new(pairs, &{&1, failed})
    end
  end

  defp at_many(resident_id, repo, order, pairs) do
    shas = Map.new(order, fn {sha, i} -> {i, sha} end)

    {answered, wanted} =
      Enum.reduce(pairs, {%{}, []}, fn {path, commit} = pair, {answered, wanted} ->
        with {:ok, at} <- position(order, commit),
             nil <- ContentCache.get(:path_lineage, resident_id, held_key(shas[at], path)) do
          {answered, [{pair, at} | wanted]}
        else
          {:error, _} = refused -> {Map.put(answered, pair, refused), wanted}
          lineage -> {Map.put(answered, pair, {:ok, lineage}), wanted}
        end
      end)

    paths = wanted |> Enum.map(fn {{path, _}, _} -> path end) |> Enum.uniq()
    histories = histories(repo, paths)

    rows =
      if paths == [],
        do: %{},
        else: Scope.resident(resident_id, fn -> Tables.path_histories(paths) end)

    intervals =
      Map.new(histories, fn
        {path, {:ok, history}} ->
          placed = place(Map.get(rows, path, []), Enum.reverse(history), repo)
          {path, {:ok, placed |> to_intervals() |> Enum.map(&placed_interval/1)}}

        {path, failed} ->
          {path, failed}
      end)

    Enum.reduce(wanted, answered, fn {{path, _} = pair, at}, acc ->
      answer =
        with {:ok, held} <- intervals[path], do: holding(held, order, at)

      with {:ok, lineage} <- answer,
           do: ContentCache.put(:path_lineage, resident_id, held_key(shas[at], path), lineage)

      Map.put(acc, pair, answer)
    end)
  end

  defp held_key(sha, path), do: sha <> ":" <> path

  # Each path's history, `SESHAT_PATH_HISTORY_READS` in flight at a time;
  # a read that fails or times out answers for its path alone.
  defp histories(_repo, []), do: %{}

  defp histories(repo, paths) do
    paths
    |> Task.async_stream(&SimaQian.repo_history(repo, &1, @log_limit),
      max_concurrency: max(Config.fetch!(:seshat, :path_history_reads), 1),
      timeout: 60_000,
      on_timeout: :kill_task,
      ordered: true
    )
    |> Enum.zip(paths)
    |> Map.new(fn
      {{:ok, {:ok, _} = read}, path} -> {path, read}
      {{:ok, failed}, path} -> {path, failed}
      {{:exit, reason}, path} -> {path, {:error, reason}}
    end)
  end

  @doc """
  Inserts rows `Lineages.derive/2` made (the identity rebuild's, seshat
  #149), each once: a row the projector recorded already stays as it is.
  Answers how many were new.
  """
  @spec insert_derived(String.t(), [map()]) :: non_neg_integer()
  def insert_derived(resident_id, rows) do
    rows =
      Enum.map(rows, fn r ->
        %{
          resident_id: resident_id,
          position: r.position,
          path: r.path,
          lineage: r.lineage,
          event: r.event,
          other_path: r.other_path,
          hash: r.hash,
          actor_kind: r.actor_kind,
          why: r.why,
          at: r.at
        }
      end)

    Scope.resident(resident_id, fn -> Tables.insert_path_history(rows) end)
  end

  # ---- a house's ----

  @doc "A house's or a workspace's path history at a path (`scope` its repository's key), in commit order."
  @spec house_rows(tuple(), String.t()) :: [map()]
  def house_rows(repo, path),
    do: Scope.platform(fn -> Tables.house_path_history(key(repo), path) end)

  @doc "The paths a house document has held in order."
  def house_history(repo, lineage),
    do: Scope.platform(fn -> Tables.house_lineage_history(key(repo), lineage) end)

  @doc "A house's intervals at a path, oldest first."
  @spec house_intervals(tuple(), String.t()) :: [interval()]
  def house_intervals(repo, path), do: repo |> house_rows(path) |> to_intervals()

  @doc "The lineage that held a house's path at a commit, as `lineage_at/3` answers."
  @spec house_lineage_at(tuple(), String.t(), String.t()) ::
          {:ok, String.t()} | :none | {:error, Error.t()}
  def house_lineage_at(repo, path, commit) do
    with {:ok, order} <- order(repo),
         {:ok, at} <- position(order, commit) do
      repo
      |> house_intervals(path)
      |> Enum.map(fn i ->
        Map.merge(i, %{
          opened_commit: i.opened.commit,
          closed_commit: i.closed && i.closed.commit
        })
      end)
      |> holding(order, at)
    end
  end

  @doc "The lineage holding a house's path now, or nil."
  @spec house_lineage(tuple(), String.t()) :: String.t() | nil
  def house_lineage(repo, path) do
    case repo |> house_intervals(path) |> List.last() do
      %{closed: nil, lineage: lineage} -> lineage
      _none -> nil
    end
  end

  @doc """
  Where a house's or a workspace's lineage is now, as `now/2` answers
  for hers: `{:held, path}`, `{:removed, row}` (its `author` and `at`
  who and when), or nil for a lineage the scope never recorded.
  """
  @spec house_now(tuple(), String.t()) :: {:held, String.t()} | {:removed, map()} | nil
  def house_now(repo, lineage) do
    case house_history(repo, lineage) do
      [] -> nil
      rows -> house_ended(List.last(rows))
    end
  end

  defp house_ended(%{event: "removed"} = r), do: {:removed, r}
  defp house_ended(%{path: path}), do: {:held, path}

  @doc "The copy edges a lineage in a scope has, oldest first."
  @spec copies(tuple(), String.t()) :: [map()]
  def copies(repo, lineage), do: Scope.platform(fn -> Tables.copies(key(repo), lineage) end)

  @doc "The copies made of a source lineage, in any scope."
  @spec copies_of(tuple(), String.t()) :: [map()]
  def copies_of(repo, lineage), do: Scope.platform(fn -> Tables.copies_of(key(repo), lineage) end)

  @doc "A repository's key as the identity tables hold it: `{\"household\", id}`."
  @spec key(tuple()) :: {String.t(), String.t()}
  def key({kind, id}), do: {Atom.to_string(kind), to_string(id)}

  # ---- intervals ----

  @doc false
  def to_intervals(rows) do
    opening = Lineages.opening()

    rows
    |> Enum.reduce([], fn r, acc ->
      if r.event in opening,
        do: [%{lineage: r.lineage, path: r.path, opened: r, closed: nil} | acc],
        else: close(acc, r)
    end)
    |> Enum.reverse()
  end

  defp close([%{lineage: l, closed: nil} = i | rest], %{lineage: l} = r),
    do: [%{i | closed: r} | rest]

  defp close([i | rest], r), do: [i | close(rest, r)]
  defp close([], _r), do: []

  defp placed_interval(i),
    do:
      Map.merge(i, %{
        opened_commit: Map.get(i.opened, :commit),
        closed_commit: i.closed && Map.get(i.closed, :commit)
      })

  defp holding(intervals, order, at) do
    Enum.reduce_while(intervals, :none, fn i, acc ->
      case span(order, i) do
        {:ok, from, to} when from <= at and (to == :open or at < to) -> {:halt, {:ok, i.lineage}}
        {:ok, _from, _to} -> {:cont, acc}
        :unplaced -> {:halt, :unplaced}
      end
    end)
  end

  defp span(order, i) do
    with {:ok, from} <- placed_at(order, i.opened_commit),
         {:ok, to} <- placed_at(order, i.closed_commit, :open),
         do: {:ok, from, to}
  end

  defp placed_at(order, commit, open \\ nil)
  defp placed_at(_order, nil, :open), do: {:ok, :open}
  defp placed_at(_order, nil, _), do: :unplaced

  defp placed_at(order, commit, _) do
    case position(order, commit) do
      {:ok, n} -> {:ok, n}
      _other -> :unplaced
    end
  end

  # ---- commits ----

  # Each act matched to the commit that carried it, walking the path's
  # history oldest first: an act takes the first commit after the last
  # one matched that shows it.
  defp place(rows, history, repo) do
    {placed, _rest} =
      Enum.map_reduce(rows, history, fn r, remaining ->
        case Enum.split_while(remaining, &(not carries?(repo, r, &1))) do
          {_skipped, [c | rest]} -> {Map.put(r, :commit, c.commit), rest}
          {_all, []} -> {Map.put(r, :commit, Map.get(r, :commit)), remaining}
        end
      end)

    placed
  end

  defp carries?(_repo, %{event: event}, %{blob: nil}) when event in ["removed", "moved_out"],
    do: true

  defp carries?(_repo, %{event: event}, _c) when event in ["removed", "moved_out"], do: false
  defp carries?(_repo, %{hash: nil}, _c), do: false
  defp carries?(_repo, _r, %{blob: nil}), do: false

  defp carries?(repo, %{hash: hash}, %{blob: blob}) do
    case SimaQian.repo_blob(repo, blob) do
      {:ok, words} -> hash(words) == hash
      _unreadable -> false
    end
  end

  # The library's hash of a file's words (`Documents.hash/1`'s form).
  defp hash(words), do: :crypto.hash(:sha256, words) |> Base.encode16(case: :lower)

  # The repository's commits, oldest first, each sha (abbreviated as the
  # log gives it) to its place.
  defp order(repo) do
    with {:ok, log} <- SimaQian.repo_log(repo, nil, @log_limit) do
      {:ok, log |> Enum.reverse() |> Enum.with_index() |> Enum.map(fn {c, i} -> {c.sha, i} end)}
    end
  end

  defp position(order, commit) when is_binary(commit) do
    case Enum.filter(order, fn {sha, _i} -> same?(sha, commit) end) do
      [{_sha, i}] ->
        {:ok, i}

      [] ->
        {:error, Error.new(:seshat_no_such_commit, :seshat_path_history_commit, commit: commit)}

      _several ->
        {:error,
         Error.new(:seshat_ambiguous_commit, :seshat_path_history_commit_prefix, commit: commit)}
    end
  end

  defp position(_order, commit),
    do:
      {:error, Error.new(:seshat_no_such_commit, :seshat_path_history_no_commit, commit: commit)}

  defp same?(sha, commit),
    do: String.starts_with?(sha, commit) or String.starts_with?(commit, sha)
end

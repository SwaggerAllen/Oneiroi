defmodule Oneiroi.Seshat.Citations.Binding do
  @moduledoc """
  An occurrence binds to a lineage by time, and only by time (seshat
  #145). Its moment is:

  - for an unpinned occurrence in a document, the commit at which its
    string first appeared in the citing lineage, read across the citing
    document's own moves (`moment/4`): the citing file's versions newest
    first, through each interval its lineage held, back to where the
    string's run began. A string that first appeared in a rewrite's
    commit takes its moment from the map's old string, and from that
    string's own map (seshat#149, `Oneiroi.Seshat.Citations.RewriteMaps`);
  - for a pinned occurrence, the pin, in the cited scope's repository;
  - for a record nobody edits, a delivered letter, a queue note or
    result, the instant of the event that wrote it, and for a transcript
    the turn's own (`{:at, instant}`).

  It binds to the lineage whose interval at the cited path contains the
  moment (`bind/3`), and nothing else binds it: not how many lineages the
  path has had, never the current holder. In the citing scope's own
  repository the interval is read by commit order; across scopes by
  instant, a moment known to the second only and falling in the second
  of an interval's edge being one that cannot be placed. The outcomes:

  - `{:bound, lineage}`;
  - `:unbound`, when no interval contains the moment ("no document held
    this path when cited");
  - `:ambiguous`, when the moment can't be placed (the citing record's
    history is missing or doesn't settle it, or an interval's edge is
    unplaced): never a guess;
  - for a pin, `{:pin, :no_such_revision}` (no lineage held the path at
    the pin), `{:pin, :no_such_commit}`, `{:pin, :ambiguous_commit}`;
    none falls back to the unpinned reading.

  Stored in the occurrence's `binding` column (`encode/1`): a lineage's
  id, or `unbound`, `ambiguous`, `no_such_revision`, `no_such_commit`,
  `ambiguous_commit`; its moment beside it (`encode_moment/1`). A
  context (`context/2`) caches a run's reads of one repository: its log,
  each path's placed intervals, each file's history and each blob's
  citations.
  """

  alias Oneiroi.Seshat.Citations.CitationTable
  alias Oneiroi.Seshat.Citations.LibraryPort
  alias Oneiroi.Seshat.Citations.PathHistory
  alias Oneiroi.Seshat.Citations.RewriteMaps
  alias Oneiroi.Seshat.Citations.SourcesPort
  alias Oneiroi.Seshat.Citations.TaskMove
  alias Oneiroi.SimaQian

  defp library, do: LibraryPort.impl()
  defp sources, do: SourcesPort.impl()

  # The commits read of one repository: as `PathHistory` reads them, a
  # history cut short leaves a moment unplaced, never misplaced.
  @log_limit 100_000

  @pin_failures [:no_such_revision, :no_such_commit, :ambiguous_commit]

  defstruct repo: nil,
            scopes: %{},
            log: nil,
            placed: %{},
            histories: %{},
            words: %{},
            others: %{}

  @type t :: %__MODULE__{}
  @type outcome ::
          {:bound, String.t()}
          | :unbound
          | :ambiguous
          | {:pin, :no_such_revision | :no_such_commit | :ambiguous_commit}
  @type moment ::
          {:commit, String.t(), DateTime.t() | nil} | {:at, DateTime.t()} | :unplaced

  # ---- the stored form ----

  @doc "An outcome as the `binding` column holds it."
  @spec encode(outcome()) :: String.t()
  def encode({:bound, lineage}), do: lineage
  def encode(:unbound), do: "unbound"
  def encode(:ambiguous), do: "ambiguous"
  def encode({:pin, failure}) when failure in @pin_failures, do: Atom.to_string(failure)

  @doc "The `binding` column read back: nil when not bound yet."
  @spec decode(String.t() | nil) :: outcome() | nil
  def decode(nil), do: nil
  def decode("unbound"), do: :unbound
  def decode("ambiguous"), do: :ambiguous
  def decode("no_such_revision"), do: {:pin, :no_such_revision}
  def decode("no_such_commit"), do: {:pin, :no_such_commit}
  def decode("ambiguous_commit"), do: {:pin, :ambiguous_commit}
  def decode(lineage) when is_binary(lineage), do: {:bound, lineage}

  @doc "Whether a stored binding is one the owner is told of (seshat#149's report): unbound, ambiguous or a pin that binds nothing."
  @spec reported?(String.t() | nil) :: boolean()
  def reported?(binding) do
    case decode(binding) do
      nil -> false
      {:bound, _lineage} -> false
      _other -> true
    end
  end

  @doc "A moment as the `moment` column holds it: `commit:<sha>`, `at:<instant>`, `pin:<commit>`; nil unplaced."
  @spec encode_moment(moment() | {:pin, String.t()}) :: String.t() | nil
  def encode_moment({:commit, sha, _at}), do: "commit:" <> sha
  def encode_moment({:at, %DateTime{} = at}), do: "at:" <> DateTime.to_iso8601(at)
  def encode_moment({:pin, pin}), do: "pin:" <> pin
  def encode_moment(:unplaced), do: nil

  # ---- the context ----

  @doc """
  A run's context over the citing scope's repository (`{:resident, id}`,
  `{:household, id}` or a succession workspace's repository). `scopes` maps each scope a
  citation may name, as written without its server (`lily`,
  `house/strut`, `succession/lily-1`), to its repository; a scope it
  does not name is not bound here.
  """
  @spec context(tuple(), map()) :: t()
  def context(repo, scopes \\ %{}), do: %__MODULE__{repo: repo, scopes: scopes}

  @doc "The repository a citation's scope names in this context, or nil."
  @spec cited_repo(t(), map()) :: tuple() | nil
  def cited_repo(%__MODULE__{scopes: scopes}, %{slug: slug}), do: Map.get(scopes, slug)

  # ---- the moment in a document ----

  @doc """
  The moment of an unpinned string in a citing file: `segments` its
  lineage's intervals newest first (`resident_segments/3`,
  `house_segments/3`), and the answer the commit its run began at, or
  `:unplaced`.
  """
  @spec moment(t(), [map()], String.t()) :: {t(), moment()}
  def moment(ctx, segments, string) do
    {ctx, versions, settled?} = versions(ctx, segments)
    run_start(ctx, versions, string, settled?)
  end

  @doc """
  A resident's citing file's intervals, newest first: every interval her
  lineage held at each path it had (a move or an archive continues
  across), each `%{path, from, to, opening}`; one open interval over the
  path's whole history when the file has no lineage yet.
  """
  @spec resident_segments(t(), String.t() | nil, String.t()) :: {t(), [map()]}
  def resident_segments(%__MODULE__{repo: {:resident, _id}} = ctx, nil, path),
    do: {ctx, [%{path: path, from: nil, to: nil, opening: nil}]}

  def resident_segments(%__MODULE__{repo: {:resident, id}} = ctx, lineage, _path) do
    paths = id |> PathHistory.lineage(lineage) |> Enum.map(& &1.path) |> Enum.uniq()

    {ctx, segments} =
      Enum.reduce(paths, {ctx, []}, fn p, {ctx, acc} ->
        {ctx, intervals} = placed(ctx, p)
        mine = Enum.filter(intervals, &(&1.lineage == lineage))
        {ctx, acc ++ mine}
      end)

    {ctx,
     segments
     |> Enum.sort_by(& &1.opened.position, :desc)
     |> Enum.map(&segment/1)}
  end

  @doc "A house's citing file's intervals, newest first: a document's lineage's at its path; a post's, the file's whole history."
  @spec house_segments(t(), String.t() | nil, String.t()) :: {t(), [map()]}
  def house_segments(ctx, nil, path),
    do: {ctx, [%{path: path, from: nil, to: nil, opening: "post"}]}

  def house_segments(ctx, lineage, _path) do
    rows = PathHistory.house_history(ctx.repo, lineage)
    paths = Enum.uniq_by(rows, & &1.path)

    {segments, ctx} =
      Enum.map_reduce(paths, ctx, fn row, acc ->
        {acc, intervals} = placed(acc, row.path)
        {Enum.filter(intervals, &(&1.lineage == lineage)), acc}
      end)

    {ctx,
     segments
     |> List.flatten()
     |> Enum.sort_by(& &1.opened.sequence, :desc)
     |> Enum.map(&segment/1)}
  end

  defp segment(i) do
    %{
      path: i.path,
      from: i.opened_commit,
      to: i.closed_commit,
      closed?: not is_nil(i.closed),
      opening: i.opened.event
    }
  end

  # The citing file's versions newest first, across its segments, and
  # whether the oldest is where the lineage began (so a string present
  # there began there).
  defp versions(ctx, segments),
    do: Enum.reduce_while(segments, {ctx, [], false}, &versions_of/2)

  defp versions_of(seg, {ctx, acc, _settled}) do
    case segment_versions(ctx, seg) do
      {:ok, ctx, vs} ->
        if continues?(seg),
          do: {:cont, {ctx, acc ++ vs, false}},
          else: {:halt, {ctx, acc ++ vs, settled_start?(seg)}}

      {:unplaced, ctx} ->
        {:halt, {ctx, acc, false}}
    end
  end

  # A move or an archive brought the lineage here: its versions go on at
  # the path it came from.
  defp continues?(%{opening: opening}), do: opening in ["moved_in", "archived_in"]

  # Where a registration opened it, or a post's whole history, the
  # oldest version is the first.
  defp settled_start?(%{opening: opening, from: from}),
    do: opening == "post" or (opening in ["written", "adopted", "imported"] and not is_nil(from))

  # An interval whose edge the history does not place: which of the
  # path's versions are this lineage's is unknown.
  defp segment_versions(ctx, %{closed?: true, to: nil}), do: {:unplaced, ctx}

  defp segment_versions(ctx, %{opening: opening, from: nil})
       when opening not in [nil, "post"],
       do: {:unplaced, ctx}

  defp segment_versions(ctx, seg) do
    {ctx, history} = history(ctx, seg.path)
    {ctx, log} = log(ctx)

    with {:ok, from} <- bound(log, seg.from, 0),
         {:ok, to} <- bound(log, seg.to, :open) do
      vs = Enum.filter(history, &within?(log, &1.commit, from, to))
      {:ok, ctx, Enum.map(vs, &Map.put(&1, :path, seg.path))}
    else
      _unplaced -> {:unplaced, ctx}
    end
  end

  defp within?(log, commit, from, to) do
    case position(log, commit) do
      {:ok, p} -> p >= from and (to == :open or p < to)
      _other -> false
    end
  end

  defp bound(_log, nil, default), do: {:ok, default}

  defp bound(log, commit, _default) do
    case position(log, commit) do
      {:ok, p} -> {:ok, p}
      _other -> :unplaced
    end
  end

  # Newest first while the string stands; its run began at the oldest
  # version that holds it. A run reaching past the versions read is
  # settled only where the lineage began there.
  defp run_start(ctx, versions, string, settled?) do
    {ctx, run, rest} = take_run(ctx, versions, string, [])

    case {run, rest} do
      {[], _rest} ->
        {ctx, :unplaced}

      {[first | _], []} ->
        if settled?, do: rewritten(ctx, first, [], string, settled?), else: {ctx, :unplaced}

      {[first | _], rest} ->
        rewritten(ctx, first, rest, string, settled?)
    end
  end

  defp take_run(ctx, [], _string, run), do: {ctx, run, []}

  defp take_run(ctx, [v | rest] = all, string, run) do
    {ctx, holds?} = holds?(ctx, v, string)
    if holds?, do: take_run(ctx, rest, string, [v | run]), else: {ctx, run, all}
  end

  # The commit the run began at, or, where a map says that commit
  # rewrote the string, the old string's own run before it.
  defp rewritten(ctx, first, rest, string, settled?) do
    case RewriteMaps.old_string(ctx.repo, first.path, first.commit, string) do
      nil ->
        {ctx, {:commit, first.commit, instant(first.at)}}

      old ->
        before_rewrite(ctx, rest, old, settled?)
    end
  end

  # The old string stood in the version before the rewrite, or the map
  # and the history disagree and the moment can't be placed.
  defp before_rewrite(ctx, [], _old, _settled?), do: {ctx, :unplaced}

  defp before_rewrite(ctx, [prior | _] = rest, old, settled?) do
    case holds?(ctx, prior, old) do
      {ctx, true} -> run_start(ctx, rest, old, settled?)
      {ctx, false} -> {ctx, :unplaced}
    end
  end

  defp holds?(ctx, %{blob: nil}, _string), do: {ctx, false}

  defp holds?(ctx, %{blob: blob}, string) do
    case Map.fetch(ctx.words, blob) do
      {:ok, targets} ->
        {ctx, MapSet.member?(targets, string)}

      :error ->
        targets = targets(ctx.repo, blob)
        {%{ctx | words: Map.put(ctx.words, blob, targets)}, MapSet.member?(targets, string)}
    end
  end

  # The citations a version holds, each string as written.
  defp targets(repo, blob) do
    case SimaQian.repo_blob(repo, blob) do
      {:ok, words} -> words |> CitationTable.extract() |> MapSet.new(& &1.target)
      _unreadable -> MapSet.new()
    end
  end

  # ---- a file's occurrences ----

  @doc """
  Binds a citing file's occurrence rows (`Occurrences.fields/1`'s, with
  their stored `binding`), each a document's that this context's scopes
  name and not bound yet; every other row is answered as it was. Each
  bound row gains `binding`, `moment` and, bound to a lineage, that
  lineage as its `identity`. `segments` is a function of the context
  answering the citing file's intervals (`resident_segments/3`,
  `house_segments/3`), read only if an unpinned row needs its moment;
  `moment:` gives every unpinned row one moment instead (a house's
  commit, where every new string is the commit's own). Answers the
  context and the rows.
  """
  @spec bind_rows(t(), (t() -> {t(), [map()]}), [map()], keyword()) :: {t(), [map()]}
  def bind_rows(ctx, segments, rows, opts \\ []) do
    fixed = Keyword.get(opts, :moment)
    fresh = Keyword.get(opts, :fresh, not is_nil(fixed))

    {rows, {ctx, _segs}} =
      Enum.map_reduce(rows, {ctx, nil}, fn row, {ctx, segs} ->
        case cited(ctx, row) do
          nil ->
            {row, {ctx, segs}}

          cited ->
            {ctx, segs, moment} = moment_of(ctx, segments, segs, row, fixed)
            {ctx, outcome} = bind_occurrence(ctx, cited, moment, fresh)
            outcome = reserved_binding(row, cited, outcome, moment)
            {bound_row(row, outcome, moment), {ctx, segs}}
        end
      end)

    {ctx, rows}
  end

  # A forced rebind can find a gap between holders. Git dates the
  # move, but only the stored occurrence can attest that this exact
  # string was written during the reservation (seshat/citations#21).
  # Check its moment and the move itself before accepting that evidence.
  defp reserved_binding(
         %{prior: {lineage, at}, identity: lineage},
         %{repo: {:household, _} = repo, path: "tasks/" <> _ = path, pin: nil},
         :unbound,
         moment
       )
       when is_binary(lineage) and is_binary(at) do
    if at == encode_moment(moment) and
         Enum.any?(
           PathHistory.house_rows(repo, path),
           &(&1.lineage == lineage and &1.event in ["moved_out", "moved_in"])
         ) do
      {:bound, lineage}
    else
      :unbound
    end
  end

  defp reserved_binding(_, _, outcome, _), do: outcome

  # Only a new occurrence sees an unfinished move. Rebuilding older
  # occurrences still considers the exact commit they were written at.
  defp bind_occurrence(ctx, %{repo: repo, path: path, pin: nil} = cited, moment, true) do
    case TaskMove.pending(repo, path) do
      nil -> bind(ctx, cited, moment)
      m -> {ctx, {:bound, m.lineage}}
    end
  end

  defp bind_occurrence(ctx, cited, moment, _), do: bind(ctx, cited, moment)

  defp cited(ctx, %{path: path, binding: nil} = row) when is_binary(path) do
    with true <- here?(row[:server]),
         repo when not is_nil(repo) <- cited_repo(ctx, row) do
      %{repo: repo, path: path, pin: row[:pin]}
    else
      _not_here -> nil
    end
  end

  defp cited(_ctx, _row), do: nil

  # A citation naming another server binds nothing here (apsu#64).
  defp here?(nil), do: true
  defp here?(server), do: server == Oneiroi.Config.fetch!(:apsu, :server_name)

  defp moment_of(ctx, _segments, segs, %{pin: pin}, _fixed) when is_binary(pin),
    do: {ctx, segs, {:pin, pin}}

  defp moment_of(ctx, _segments, segs, _row, fixed) when not is_nil(fixed), do: {ctx, segs, fixed}

  defp moment_of(ctx, segments, nil, row, fixed) do
    {ctx, segs} = segments.(ctx)
    moment_of(ctx, segments, segs, row, fixed)
  end

  defp moment_of(ctx, _segments, segs, row, _fixed) do
    {ctx, moment} = moment(ctx, segs, row.target)
    {ctx, segs, moment}
  end

  defp bound_row(row, outcome, moment) do
    identity =
      case outcome do
        {:bound, lineage} -> lineage
        _other -> row[:identity]
      end

    Map.merge(row, %{binding: encode(outcome), moment: encode_moment(moment), identity: identity})
  end

  # ---- across scopes: a housemate's, an outside source's ----

  @doc """
  A housemate's occurrences bound only as far as her published commits
  show (seshat#147): `owners` maps each housemate's slug, as written, to
  her id. A row bound to one of her lineages keeps it only when that
  lineage held the cited path at a commit she published of it, and a
  pinned row only when the pin is such a commit; any other outcome of
  hers, a pin that binds nothing among them, is `unbound`, so nothing
  stored beside her housemate's string says what she has not published.
  """
  @spec published_only([map()], %{String.t() => String.t()}) :: [map()]
  def published_only(rows, owners) when map_size(owners) == 0, do: rows

  def published_only(rows, owners) do
    Enum.map(rows, fn row ->
      case Map.fetch(owners, row[:slug]) do
        {:ok, owner} when is_binary(row.binding) -> published_row(row, owner)
        _other -> row
      end
    end)
  end

  defp published_row(row, owner) do
    published = Enum.filter(library().published(owner), &(&1.path == row.path))

    held? =
      case decode(row.binding) do
        {:bound, lineage} ->
          Enum.any?(published, fn p ->
            pin_matches?(row[:pin], p.commit) and
              PathHistory.lineage_at(owner, p.path, p.commit) == {:ok, lineage}
          end)

        _other ->
          false
      end

    if held?, do: row, else: %{row | binding: encode(:unbound), identity: nil}
  end

  defp pin_matches?(nil, _commit), do: true
  defp pin_matches?(pin, commit), do: String.starts_with?(commit, pin)

  @doc """
  An outside source's occurrences in her own scope bound to the copy
  that stood at their moment (seshat#151): `binding` the copy's digest,
  or `no_copy_at` for a pin no copy stood at and `no_copy` for a string
  written before the first copy; `moment` beside it. Rows of any other
  target, or bound already, pass as they are. `segments` as for
  `bind_rows/4`.
  """
  @spec bind_copies(t(), (t() -> {t(), [map()]}), [map()], String.t(), String.t()) ::
          {t(), [map()]}
  def bind_copies(ctx, segments, rows, resident_id, own) do
    {rows, {ctx, _segs}} =
      Enum.map_reduce(rows, {ctx, nil}, fn row, {ctx, segs} ->
        with true <- copy_row?(row, own),
             %{} = x <- sources().by_citation(resident_id, row.kind, row.ref) do
          {ctx, segs, moment} = moment_of(ctx, segments, segs, row, nil)
          {copy_row(row, x, resident_id, moment), {ctx, segs}}
        else
          _other -> {row, {ctx, segs}}
        end
      end)

    {ctx, rows}
  end

  defp copy_row?(%{kind: kind, slug: slug, binding: nil} = row, own)
       when kind in ["web", "doc"],
       do: slug == own and here?(row[:server])

  defp copy_row?(_row, _own), do: false

  defp copy_row(row, x, resident_id, moment) do
    commit =
      case moment do
        {:pin, pin} -> pin
        {:commit, sha, _at} -> sha
        _unplaced -> nil
      end

    binding =
      case commit && sources().copy_at(resident_id, x, commit) do
        %{digest: digest} when is_binary(digest) -> digest
        _none when is_nil(commit) -> nil
        _none -> if row[:pin], do: "no_copy_at", else: "no_copy"
      end

    Map.merge(row, %{binding: binding, moment: encode_moment(moment)})
  end

  # ---- binding ----

  @doc """
  Binds one occurrence: `cited` its `%{repo, path}` (the cited scope's
  repository and the path its string names) and `pin` when pinned, at
  `moment` when not.
  """
  @spec bind(t(), map(), moment()) :: {t(), outcome()}
  def bind(ctx, %{repo: repo, path: path, pin: pin}, _moment) when is_binary(pin) do
    {ctx, other} = repo_ctx(ctx, repo)
    {other, log} = log(other)

    {other, outcome} =
      case position(log, pin) do
        {:refused, failure} ->
          {other, {:pin, failure}}

        {:ok, at} ->
          {other, intervals} = placed(other, path)

          case holding(log, intervals, at) do
            {:ok, lineage} -> {other, {:bound, lineage}}
            :none -> {other, {:pin, :no_such_revision}}
            :unplaced -> {other, :ambiguous}
          end
      end

    {put_repo_ctx(ctx, repo, other), outcome}
  end

  def bind(ctx, _cited, :unplaced), do: {ctx, :ambiguous}
  def bind(ctx, cited, {:pin, pin}), do: bind(ctx, Map.put(cited, :pin, pin), nil)

  def bind(%__MODULE__{repo: repo} = ctx, %{repo: repo, path: path}, {:commit, sha, _at}) do
    {ctx, intervals} = placed(ctx, path)
    {ctx, log} = log(ctx)

    outcome =
      case position(log, sha) do
        {:ok, at} -> outcome(intervals, holding(log, intervals, at))
        _unplaced -> outcome(intervals, :unplaced)
      end

    {ctx, outcome}
  end

  def bind(ctx, %{repo: repo, path: path}, moment) do
    {ctx, other} = repo_ctx(ctx, repo)
    {other, intervals} = placed(other, path)

    outcome =
      case instant_of(moment) do
        {at, precision} -> outcome(intervals, holding_at(intervals, at, precision))
        nil -> outcome(intervals, :unplaced)
      end

    {put_repo_ctx(ctx, repo, other), outcome}
  end

  # A path no lineage ever held binds nothing, whatever the moment.
  defp outcome([], _held), do: :unbound
  defp outcome(_intervals, {:ok, lineage}), do: {:bound, lineage}
  defp outcome(_intervals, :none), do: :unbound
  defp outcome(_intervals, :unplaced), do: :ambiguous

  defp instant_of({:at, %DateTime{} = at}), do: {at, :exact}
  defp instant_of({:commit, _sha, %DateTime{} = at}), do: {at, :second}
  defp instant_of(_other), do: nil

  defp holding(log, intervals, at) do
    Enum.reduce_while(intervals, :none, fn i, acc ->
      case span(log, i) do
        {:ok, from, to} when from <= at and (to == :open or at < to) -> {:halt, {:ok, i.lineage}}
        {:ok, _from, _to} -> {:cont, acc}
        :unplaced -> {:halt, :unplaced}
      end
    end)
  end

  defp span(log, i) do
    with {:ok, from} <- edge(log, i.opened_commit),
         {:ok, to} <- closing(log, i),
         do: {:ok, from, to}
  end

  defp edge(_log, nil), do: :unplaced
  defp edge(log, commit), do: bound(log, commit, nil)

  defp closing(_log, %{closed: nil}), do: {:ok, :open}
  defp closing(log, %{closed_commit: commit}), do: edge(log, commit)

  # By instant, across repositories: an interval's edges are its acts'
  # instants. A moment known to the second that falls in an edge's
  # second cannot be placed.
  defp holding_at(intervals, at, precision) do
    Enum.reduce_while(intervals, :none, fn i, acc ->
      from = i.opened.at
      to = i.closed && i.closed.at

      cond do
        precision == :second and (same_second?(from, at) or same_second?(to, at)) ->
          {:halt, :unplaced}

        DateTime.compare(from, at) != :gt and (is_nil(to) or DateTime.compare(at, to) == :lt) ->
          {:halt, {:ok, i.lineage}}

        true ->
          {:cont, acc}
      end
    end)
  end

  defp same_second?(nil, _at), do: false

  defp same_second?(a, b),
    do: DateTime.truncate(a, :second) == DateTime.truncate(b, :second)

  @doc """
  The lineages a path has had in a repository, oldest first: what an
  ambiguous occurrence lists ("N documents have held this path").
  """
  @spec lineages_at(t(), tuple(), String.t()) :: {t(), [String.t()]}
  def lineages_at(ctx, repo, path) do
    {ctx, other} = repo_ctx(ctx, repo)
    {other, intervals} = placed(other, path)
    {put_repo_ctx(ctx, repo, other), intervals |> Enum.map(& &1.lineage) |> Enum.uniq()}
  end

  # ---- reads, cached ----

  defp repo_ctx(%__MODULE__{repo: repo} = ctx, repo), do: {ctx, ctx}

  defp repo_ctx(ctx, repo),
    do: {ctx, Map.get(ctx.others, repo) || %__MODULE__{repo: repo, scopes: ctx.scopes}}

  defp put_repo_ctx(%__MODULE__{repo: repo}, repo, other), do: other
  defp put_repo_ctx(ctx, repo, other), do: %{ctx | others: Map.put(ctx.others, repo, other)}

  # A path's intervals, each act at its commit: a resident's placed from
  # the path's history (`PathHistory.placed/2`), a house's as recorded.
  defp placed(%__MODULE__{placed: cache} = ctx, path) when is_map_key(cache, path),
    do: {ctx, Map.fetch!(cache, path)}

  defp placed(%__MODULE__{repo: {:resident, id}} = ctx, path) do
    intervals =
      case PathHistory.placed(id, path) do
        {:ok, intervals} -> intervals
        _unread -> unplaced(PathHistory.intervals(id, path))
      end

    {%{ctx | placed: Map.put(ctx.placed, path, intervals)}, intervals}
  end

  defp placed(%__MODULE__{repo: repo} = ctx, path) do
    intervals =
      repo
      |> PathHistory.house_intervals(path)
      |> Enum.map(fn i ->
        Map.merge(i, %{opened_commit: i.opened.commit, closed_commit: i.closed && i.closed.commit})
      end)

    {%{ctx | placed: Map.put(ctx.placed, path, intervals)}, intervals}
  end

  defp unplaced(intervals),
    do: Enum.map(intervals, &Map.merge(&1, %{opened_commit: nil, closed_commit: nil}))

  defp history(%__MODULE__{histories: cache} = ctx, path) when is_map_key(cache, path),
    do: {ctx, Map.fetch!(cache, path)}

  defp history(ctx, path) do
    history =
      case SimaQian.repo_history(ctx.repo, path, @log_limit) do
        {:ok, h} -> h
        _unread -> []
      end

    {%{ctx | histories: Map.put(ctx.histories, path, history)}, history}
  end

  # The repository's commits oldest first: each abbreviated sha to its
  # place, and the abbreviations' lengths, so a full sha is found by its
  # prefix in one lookup.
  defp log(%__MODULE__{log: nil} = ctx) do
    log =
      case SimaQian.repo_log(ctx.repo, nil, @log_limit) do
        {:ok, entries} ->
          order =
            entries
            |> Enum.reverse()
            |> Enum.with_index()
            |> Enum.map(fn {c, i} -> {c.sha, i} end)

          %{
            order: order,
            index: Map.new(order),
            lengths: order |> Enum.map(&byte_size(elem(&1, 0))) |> Enum.uniq()
          }

        _unread ->
          %{order: [], index: %{}, lengths: []}
      end

    {%{ctx | log: log}, log}
  end

  defp log(ctx), do: {ctx, ctx.log}

  defp position(log, commit) when is_binary(commit) do
    fast =
      Enum.find_value(log.lengths, fn len ->
        byte_size(commit) >= len and Map.get(log.index, binary_part(commit, 0, len))
      end)

    if is_integer(fast), do: {:ok, fast}, else: scan(log.order, commit)
  end

  defp position(_log, _none), do: {:refused, :no_such_commit}

  defp scan(order, commit) do
    case Enum.filter(order, fn {sha, _i} -> same?(sha, commit) end) do
      [{_sha, i}] -> {:ok, i}
      [] -> {:refused, :no_such_commit}
      _several -> {:refused, :ambiguous_commit}
    end
  end

  defp same?(sha, commit),
    do: String.starts_with?(sha, commit) or String.starts_with?(commit, sha)

  defp instant(nil), do: nil
  defp instant(%DateTime{} = at), do: at

  defp instant(text) when is_binary(text) do
    case DateTime.from_iso8601(text) do
      {:ok, at, _offset} -> at
      _other -> nil
    end
  end
end

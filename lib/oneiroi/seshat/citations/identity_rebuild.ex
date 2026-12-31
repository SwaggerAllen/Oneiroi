defmodule Oneiroi.Seshat.Citations.IdentityRebuild do
  @moduledoc """
  The identity rebuild (seshat#149): occurrences from before the binding
  build are bound once, from their own history. Run by an operator,
  once, before the migration (seshat#150) and before the refusal at
  write (seshat#148) is switched on: `mix oneiroi.seshat.identity_rebuild`
  (`run_all/1`). Never run by the platform on its own.

  In order:

  1. **The server's key** (apsu#64): a server with no key generates one
     here, before the migration.
  2. **Each resident's lineages and path intervals**, derived from her
     library stream (`Lineages.derive/2`, seshat#144) and inserted once
     (`PathHistory.insert_derived/2`); each document from before this
     build is given its lineage.
  3. **Each house's and succession workspace's**, derived from its
     repository's history: every document path any commit held, walked
     through its own history, a lineage written where the file appears
     and removed where it goes, at that commit (a lineage the house's
     commit already recorded keeps its id); and every citing file at
     its head gets its occurrences, when it has none recorded.
  4. **Every occurrence bound**, whatever its spelling, from the citing
     record's own history (`Oneiroi.Seshat.Citations.Binding`): its moment the
     commit its string's run began at in the citing lineage, read across
     its moves, and from a rewrite's map where the string was rewritten;
     a pin, its pin. Never the rebuild's time, never the current holder.
     A legacy spelling is read into its path by the grammar alone.
  5. **The mark** (`Oneiroi.Seshat.Citations.RebuildMark`) for each scope, and for
     the platform once every scope is bound.

  Idempotent and safe to re-run: a derived row the projector or an
  earlier run holds is never written twice (a house's derived lineage
  is minted from its scope, path and commit, so a re-run mints the same
  id), and an occurrence already bound keeps its binding unless
  `rebind: true` asks for every one again from the same history.

  An unbound or ambiguous occurrence (and a pin that binds nothing) is
  listed for its owner (`report/1`), the list the migration's report
  carries, and is never bound to the current holder.
  """

  require Logger

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Citations.Binding
  alias Oneiroi.Seshat.Citations.BindingScopes
  alias Oneiroi.Seshat.Citations.CitationTable
  alias Oneiroi.Seshat.Citations.HouseholdPort
  alias Oneiroi.Seshat.Citations.HouseIdentity
  alias Oneiroi.Seshat.Citations.Lineages
  alias Oneiroi.Seshat.Citations.Occurrences
  alias Oneiroi.Seshat.Citations.PathHistory
  alias Oneiroi.Seshat.Citations.RebuildMark
  alias Oneiroi.Seshat.Citations.RecordCiters
  alias Oneiroi.Seshat.Citations.TaskMove
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Tables
  alias Oneiroi.SimaQian

  defp household, do: HouseholdPort.impl()

  @app Oneiroi.Commanded
  @limit 100_000

  # The occurrence's fields the grammar names, refreshed on a row from
  # before this build, and what binding adds.
  @fields [:identity, :path, :pin, :anchor, :server]

  @doc """
  The whole rebuild: the server's key, every resident, then every house
  and succession workspace a resident cites from, then the platform's
  mark. `{:ok, %{fingerprint, scopes}}`, each scope's figures by its
  key; a scope that fails is logged and named, and leaves the platform
  unmarked, so the migration waits.
  """
  @spec run_all(keyword()) :: {:ok, map()} | {:error, map()}
  def run_all(opts \\ []) do
    {:ok, fingerprint} = Oneiroi.Apsu.ensure_server_key()
    residents = AgathosDaimon.residents()

    resident_runs =
      Enum.map(residents, &{{:resident, &1.id}, guarded(fn -> run_resident(&1.id, opts) end)})

    houses =
      residents
      |> Enum.flat_map(&household().citing_scopes(Actor.new(:resident, &1.id)))
      |> Enum.map(&elem(&1, 1))
      |> Enum.uniq()

    house_runs = Enum.map(houses, &{&1, guarded(fn -> run_house(&1, opts) end)})
    runs = resident_runs ++ house_runs
    failed = for {repo, {:error, why}} <- runs, do: {repo, why}
    scopes = Map.new(runs, fn {repo, result} -> {PathHistory.key(repo), result} end)

    if failed == [] do
      :ok = RebuildMark.put(:platform, %{"scopes" => length(runs), "fingerprint" => fingerprint})
      {:ok, %{fingerprint: fingerprint, scopes: scopes}}
    else
      {:error, %{fingerprint: fingerprint, scopes: scopes, failed: failed}}
    end
  end

  defp guarded(fun) do
    fun.()
  rescue
    e ->
      error = Error.caught(:seshat_identity_rebuild_failed, :seshat_identity_rebuild_scope, e)

      Logger.error(
        "seshat: the identity rebuild failed for a scope",
        [component: "seshat"] ++ Oneiroi.Error.metadata(error)
      )

      {:error, error}
  end

  # ---- a resident ----

  @doc """
  One resident's rebuild: her lineages and path history from her library
  stream, each document's lineage, every occurrence bound, her mark.
  `{:ok, figures}`.
  """
  @spec run_resident(String.t(), keyword()) :: {:ok, map()}
  def run_resident(resident_id, opts \\ []) do
    repo = {:resident, resident_id}
    derived = Lineages.derive(resident_id, stream(resident_id))
    inserted = PathHistory.insert_derived(resident_id, derived.rows)

    Scope.resident(resident_id, fn ->
      Enum.each(derived.live, fn {path, lineage} ->
        Tables.fill_document_lineage(path, lineage)
      end)
    end)

    rows = resident_id |> Scope.resident(&Tables.all_references/0) |> Enum.map(&refresh(&1, opts))

    lineages =
      resident_id |> Scope.resident(&Tables.documents/0) |> Map.new(&{&1.path, &1.lineage})

    ctx = Binding.context(repo, scopes(resident_id, rows))

    {_ctx, bound} =
      rows
      |> Enum.group_by(& &1.from_path)
      |> Enum.reduce({ctx, []}, fn {path, file_rows}, {ctx, acc} ->
        segments = &Binding.resident_segments(&1, Map.get(lineages, path), path)
        {ctx, rows} = bind_file(ctx, resident_id, segments, file_rows)
        {ctx, acc ++ rows}
      end)

    Scope.resident(resident_id, fn ->
      Enum.each(bound, &Tables.update_reference(&1.from_path, &1.ordinal, written(&1)))
    end)

    # Her records nobody edits, from before this build, as citers
    # (seshat#145), each at its event's instant.
    {:ok, records} = RecordCiters.sweep(resident_id)

    figures =
      tally(bound)
      |> Map.put("path_history_rows", inserted)
      |> Map.put("record_occurrences", records.recorded)
      |> Map.put("record_occurrences_bound", records.bound)

    :ok = RebuildMark.put(repo, figures)
    {:ok, figures}
  end

  defp stream(resident_id) do
    case Commanded.EventStore.stream_forward(@app, "library-" <> resident_id) do
      {:error, _none} -> []
      events -> Enum.to_list(events)
    end
  end

  @doc "The scopes a resident's occurrences name, to their repositories (`Oneiroi.Seshat.Citations.BindingScopes.scopes/2`)."
  @spec scopes(String.t(), [map()]) :: map()
  defdelegate scopes(resident_id, rows), to: BindingScopes

  @doc "The housemates a resident's rows name (`Oneiroi.Seshat.Citations.BindingScopes.housemates/2`)."
  @spec housemates(String.t(), [map()]) :: %{String.t() => String.t()}
  defdelegate housemates(resident_id, rows), to: BindingScopes

  @doc """
  One citing file's rows bound (seshat#145, #147, #151): each document's
  by its moment, a housemate's only as far as her published commits
  show, an outside source's to the copy that stood then. The context and
  the rows.
  """
  @spec bind_file(Binding.t(), String.t(), (Binding.t() -> {Binding.t(), [map()]}), [map()]) ::
          {Binding.t(), [map()]}
  def bind_file(ctx, resident_id, segments, rows, opts \\ []) do
    {ctx, rows} = Binding.bind_rows(ctx, segments, rows, opts)
    rows = Binding.published_only(rows, housemates(resident_id, rows))

    case AgathosDaimon.fetch(resident_id) do
      {:ok, %{slug: own}} -> Binding.bind_copies(ctx, segments, rows, resident_id, own)
      _gone -> {ctx, rows}
    end
  end

  # ---- a house ----

  @doc """
  One house's or succession workspace's rebuild (`{:household, id}` or
  a succession workspace's repository): its lineages from its repository's history, its
  citing files' occurrences at its head where none are recorded, every
  occurrence bound, its mark. `{:ok, figures}`.
  """
  @spec run_house(tuple(), keyword()) :: {:ok, map()}
  def run_house(repo, opts \\ []) do
    key = PathHistory.key(repo)
    inserted = derive_house(repo, key)
    recorded = record_head(repo, key)

    rows =
      Scope.platform(fn -> Tables.house_scope_references(key) end) |> Enum.map(&refresh(&1, opts))

    ctx = Binding.context(repo, HouseIdentity.scopes(repo, rows))

    {_ctx, bound} =
      rows
      |> Enum.group_by(& &1.from_path)
      |> Enum.reduce({ctx, []}, fn {path, file_rows}, {ctx, acc} ->
        lineage = if HouseIdentity.document?(path), do: PathHistory.house_lineage(repo, path)
        segments = &Binding.house_segments(&1, lineage, path)
        {ctx, rows} = Binding.bind_rows(ctx, segments, file_rows)
        {ctx, acc ++ rows}
      end)

    Scope.platform(fn ->
      Enum.each(bound, &Tables.update_house_reference(key, &1.from_path, &1.ordinal, written(&1)))
    end)

    figures =
      bound
      |> tally()
      |> Map.merge(%{"path_history_rows" => inserted, "files_recorded" => recorded})

    :ok = RebuildMark.put(repo, figures)
    {:ok, figures}
  end

  # Every document path any commit held, each walked through its own
  # history oldest first: a lineage opens where the file appears and
  # ends where it goes. A row the house's commit recorded keeps its
  # lineage; one derived here is minted from the scope, path and commit.
  defp derive_house(repo, key) do
    case SimaQian.repo_log(repo, nil, @limit) do
      {:ok, log} ->
        order =
          log
          |> Enum.reverse()
          |> Enum.with_index()
          |> Map.new(fn {entry, idx} -> {entry.sha, idx} end)

        log
        |> Enum.reduce(MapSet.new(), &(repo |> documents_at(&1.sha) |> MapSet.union(&2)))
        |> Enum.flat_map(&path_rows(repo, key, &1))
        |> Enum.sort_by(&{Map.get(order, String.slice(&1.commit, 0, 7)), &1.event == "moved_in"})
        |> then(&Scope.platform(fn -> Tables.insert_house_path_history(&1) end))

      {:error, reason} ->
        Logger.warning(
          "seshat: a house's history was not read for the rebuild",
          [component: "seshat"] ++ Oneiroi.Error.metadata(reason)
        )

        0
    end
  end

  defp documents_at(repo, commit) do
    case SimaQian.repo_snapshot_at(repo, commit) do
      {:ok, files} ->
        files |> Map.keys() |> Enum.filter(&HouseIdentity.document?/1) |> MapSet.new()

      _unread ->
        MapSet.new()
    end
  end

  defp path_rows(repo, key, path) do
    recorded = PathHistory.house_rows(repo, path)

    case SimaQian.repo_history(repo, path, @limit) do
      {:ok, history} ->
        {rows, _live} =
          history
          |> Enum.reverse()
          |> Enum.flat_map_reduce(nil, &house_act(key, path, recorded, &1, &2))

        rows

      _unread ->
        []
    end
  end

  # A recovery in flight owns both halves until it records them.
  defp house_act(key, path, recorded, h, live) do
    case TaskMove.parse(h.subject) do
      %{old_path: old, new_path: new} = m when path in [old, new] ->
        event = if old == path, do: "moved_out", else: "moved_in"

        rows =
          if recovering?(key, m),
            do: [],
            else: Enum.filter(TaskMove.rows(key, m, h), &(&1.event == event))

        {rows, if(path == new, do: m.lineage)}

      _ ->
        act(key, path, recorded, h, live)
    end
  end

  defp recovering?({"household", id}, move) do
    case TaskMove.pending({:household, id}, move.old_path) do
      %{id: id} -> id == move.id
      _ -> false
    end
  end

  defp recovering?(_, _), do: false

  # A version where the path held nothing before opens a lineage; one
  # where it holds nothing now ends it; any other is a version.
  defp act({kind, id}, path, recorded, %{blob: blob} = h, nil) when not is_nil(blob) do
    lineage =
      recorded_lineage(recorded, h.commit, "written") ||
        Lineages.mint("#{kind}/#{id}:#{path}@#{h.commit}", 1)

    {[row(kind, id, path, lineage, "written", h)], lineage}
  end

  defp act({kind, id}, path, _recorded, %{blob: nil} = h, live) when not is_nil(live),
    do: {[row(kind, id, path, live, "removed", h)], nil}

  defp act(_key, _path, _recorded, _h, live), do: {[], live}

  defp recorded_lineage(recorded, commit, event) do
    Enum.find_value(recorded, fn r ->
      if r.event == event and same?(r.commit, commit), do: r.lineage
    end)
  end

  defp row(kind, id, path, lineage, event, h),
    do: %{
      scope_kind: kind,
      scope_id: id,
      path: path,
      lineage: lineage,
      event: event,
      commit: h.commit,
      other_path: nil,
      author: nil,
      at: instant(h.at)
    }

  # A citing file at the head with no occurrences recorded (one from
  # before this build) gets them, at the head's commit.
  defp record_head(repo, key) do
    with {:ok, head} when is_binary(head) <- SimaQian.repo_head(repo),
         {:ok, files} <- SimaQian.repo_snapshot(repo) do
      now = Clock.now()

      files
      |> Map.keys()
      |> Enum.filter(&(HouseIdentity.citing?(&1) and unrecorded?(key, &1)))
      |> Enum.count(&record_file(repo, key, files, &1, head, now))
    else
      _empty -> 0
    end
  end

  defp unrecorded?({"household", id} = key, "tasks/" <> _ = path) do
    is_nil(TaskMove.pending({:household, id}, path)) and
      Scope.platform(fn -> Tables.house_references(key, path) end) == []
  end

  defp unrecorded?(key, path),
    do: Scope.platform(fn -> Tables.house_references(key, path) end) == []

  defp record_file(repo, key, files, path, head, now) do
    case SimaQian.repo_at(repo, files, path) do
      words when is_binary(words) ->
        rows = HouseIdentity.occurrences(key, path, words, head, now)
        Scope.platform(fn -> Tables.replace_house_references(key, path, rows) end)
        rows != []

      nil ->
        false
    end
  end

  # ---- occurrences ----

  # A row from before this build has only its string: the grammar alone
  # reads it into its parts. `rebind: true` binds it again.
  defp refresh(row, opts) do
    row = Map.from_struct(row)

    row =
      if Keyword.get(opts, :rebind, false) do
        row
        |> Map.put(:prior, {row.binding, row.moment})
        |> Map.merge(%{binding: nil, moment: nil})
      else
        row
      end

    if is_nil(row.path) and is_nil(row.identity) do
      case CitationTable.extract(row.target) do
        [%{target: target} = occ] when target == row.target ->
          Map.merge(row, Map.take(Occurrences.fields(occ), @fields))

        _not_one ->
          row
      end
    else
      row
    end
  end

  defp written(row), do: Enum.map(@fields ++ [:binding, :moment], &{&1, Map.get(row, &1)})

  defp tally(rows) do
    Enum.reduce(
      rows,
      %{"bound" => 0, "unbound" => 0, "ambiguous" => 0, "pin" => 0, "other" => 0},
      fn r, acc ->
        key =
          case Binding.decode(r.binding) do
            {:bound, _} -> "bound"
            :unbound -> "unbound"
            :ambiguous -> "ambiguous"
            {:pin, _} -> "pin"
            nil -> "other"
          end

        Map.update!(acc, key, &(&1 + 1))
      end
    )
  end

  # ---- the report ----

  @doc """
  The occurrences the rebuild could not bind in a scope, for its owner
  (seshat#149's report, which the migration's carries): each unbound or
  ambiguous one, and each pin that binds nothing, with its file, its
  string as written, what it found and its moment.
  """
  @spec report(tuple()) :: [map()]
  def report({:resident, id}),
    do: id |> Scope.resident(&Tables.all_references/0) |> reported()

  def report(repo),
    do:
      Scope.platform(fn -> Tables.house_scope_references(PathHistory.key(repo)) end) |> reported()

  defp reported(rows) do
    for r <- rows, Binding.reported?(r.binding) do
      %{
        from_path: r.from_path,
        ordinal: r.ordinal,
        target: r.target,
        binding: r.binding,
        moment: r.moment
      }
    end
  end

  defp same?(a, b), do: String.starts_with?(a, b) or String.starts_with?(b, a)

  defp instant(text) when is_binary(text) do
    case DateTime.from_iso8601(text) do
      {:ok, at, _offset} -> %{at | microsecond: {elem(at.microsecond, 0), 6}}
      _other -> Clock.now()
    end
  end

  @doc "Ready one index and bind its outstanding references, without marking the scope rebuilt."
  def ready_task_lineage(repo, path) do
    key = PathHistory.key(repo)

    unless PathHistory.house_lineage(repo, path) do
      rows = path_rows(repo, key, path)
      Scope.platform(fn -> Tables.insert_house_path_history(rows) end)
    end

    case PathHistory.house_lineage(repo, path) do
      nil ->
        {:error,
         Error.new(:seshat_task_index_move, :seshat_task_index_rebuild,
           named:
             "Cannot establish the lineage of #{path}. Run the identity rebuild before moving this task."
         )}

      lineage ->
        bind_index_references(repo, key, path)
        {:ok, lineage}
    end
  end

  defp bind_index_references(repo, key, path) do
    rows =
      Scope.platform(fn -> Tables.house_scope_references(key) end)
      |> Enum.filter(&(&1.path == path and &1.binding in [nil, "unbound", "ambiguous"]))
      |> Enum.map(&refresh(&1, rebind: true))

    ctx = Binding.context(repo, HouseIdentity.scopes(repo, rows))

    for {file, refs} <- Enum.group_by(rows, & &1.from_path) do
      lineage = PathHistory.house_lineage(repo, file)
      {_, bound} = Binding.bind_rows(ctx, &Binding.house_segments(&1, lineage, file), refs)

      Scope.platform(fn ->
        Enum.each(bound, &Tables.update_house_reference(key, file, &1.ordinal, written(&1)))
      end)
    end
  end
end

defmodule Oneiroi.Kumbukumbu.Edges.Projectors.EdgeLearn do
  @moduledoc """
  Learning from use (kumbukumbu#156 to #161), the fold the cutover refold
  runs (kumbukumbu#162, `kumbukumbu_edges_4`): a function of the event
  stream, the bookmarks' registers and the turns her transcripts hold,
  so run twice over the same stream it writes the same weights,
  citations and records.

  A turn's recordings are gathered on its learning record as they come,
  in any order:

  - *Returned*, by origin (kumbukumbu#159): through the index, reached
    along its recorded paths when the recording carries one for it,
    similar when it carries none (no connection brought it), and reached
    with its path missing on a recording from before paths were
    recorded, which cannot tell the two apart; through the draw, random;
    through the madeleine, similar. An empty path ticks nothing.
  - *The feedback*: a version 3 recording's `feedback` gives its reading
    (a list or the flag), its list and its refusals; an older recording
    whose uses came through `feedback` replays as a list from before
    feedback every turn, each entry used. A second feedback for a turn
    is counted and skipped.
  - *The outputs*: a version 3 recording's `outputs`, used through the
    text, joined with the list. An older recording's outputs are never
    read.
  - *The turn's identity* (kumbukumbu#163): stamped on a version 3
    recording by the conversation that knows the turn; on an older one,
    the turn her transcript holds by that ref, if any.

  Then the turn is folded (`Oneiroi.Kumbukumbu.Edges.Learning`): its steps,
  tick, bonus, co-use, turn connections and charge, in that order on
  each connection, then the floor; its use-citations written; and the
  record of what changed, by step, before and after. A later recording
  of the same turn folds it again from each connection's weight before
  the turn first touched it, so the order holds whatever order the
  recordings came in; a connection another turn has moved since is
  given only the steps it has not had. A pin learns nothing (kumbukumbu
  #45) and is cited. Nothing is inferred from what is missing.
  """

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu.Edges.Learning
  alias Oneiroi.Kumbukumbu.Events.RetrievalRecorded
  alias Oneiroi.Kumbukumbu.RetrievalStore.EdgeTables

  alias Oneiroi.Kumbukumbu.MemoryStore.Bookmark

  alias Oneiroi.Kumbukumbu.RetrievalStore.{
    LearnedEdge,
    RecordEdge,
    TurnEdge,
    TurnLearning,
    UseCitation
  }

  alias Oneiroi.Kumbukumbu.ConversationStore.Message

  alias Oneiroi.Kumbukumbu.Edges.Weights
  alias Oneiroi.Ref

  @feedback "feedback"

  @doc "A turn's retrieval recorded: gathered on its learning record, then what it teaches."
  @spec retrieval(Ecto.Repo.t(), struct(), EdgeTables.t()) :: :ok
  def retrieval(_repo, %{learning: false}, _tables), do: :ok

  def retrieval(repo, e, tables) do
    uses = Enum.map(e.uses || [], &normal/1)

    row =
      repo
      |> turn(tables, e)
      |> returned(uses, strings(field(e, :paths)), strings(field(e, :reports)) || %{})
      |> feedback(field(e, :feedback), uses)
      |> outputs(field(e, :outputs))
      |> identity(repo, e)

    row = learn(repo, tables, e, row)
    row = %{row | missing: missing(row), at: e.at}

    repo.insert!(Ecto.put_meta(row, source: tables.turn),
      on_conflict: {:replace_all_except, [:resident_id, :turn_ref]},
      conflict_target: [:resident_id, :turn_ref]
    )

    cite(repo, tables, e, row)
  end

  defp turn(repo, tables, e) do
    repo.one(
      from(t in {tables.turn, TurnLearning},
        where: t.resident_id == ^e.resident_id and t.turn_ref == ^e.turn_ref
      )
    ) ||
      %TurnLearning{
        resident_id: e.resident_id,
        turn_ref: e.turn_ref,
        session_key: e.session_key,
        returned: %{},
        paths: %{},
        list_used: [],
        text_used: [],
        refused: [],
        changes: [],
        missing: [],
        base: %{},
        wrote: %{},
        done: %{},
        trails: %{},
        duplicates: 0
      }
  end

  # Each returned bookmark by its origin and, reached, its paths; the
  # first origin a turn recorded for it stands. A seed or an index or
  # draw recording says the turn's retrieval record has arrived.
  defp returned(row, uses, paths, reports) do
    {returned, kept} =
      for %{stage: "returned", via: via, target: target} <- uses,
          via in ["index", "splat", "explored", "madeleine", "citation"],
          is_binary(target),
          reduce: {row.returned, row.paths} do
        {acc, kept} ->
          {origin, path} =
            if reports[via <> ":" <> target],
              do: {"report", nil},
              else: origin(via, target, paths)

          if Map.has_key?(acc, target),
            do: {acc, kept},
            else:
              {Map.put(acc, target, origin),
               if(path, do: Map.put(kept, target, path), else: kept)}
      end

    indexed? =
      Enum.any?(
        uses,
        &(&1.stage == "seed" or &1.via in ["index", "splat", "explored", "citation"])
      )

    %{row | returned: returned, paths: kept, indexed: row.indexed || indexed?}
  end

  defp origin("citation", _target, _paths), do: {"citation", nil}
  # The splat tool's returns teach by default context's rule (kumbukumbu/edges#3).
  defp origin("splat", target, paths), do: origin("index", target, paths)
  defp origin("explored", _target, _paths), do: {"random", nil}
  defp origin("madeleine", _target, _paths), do: {"similar", nil}
  # A recording from before paths were recorded: reached, path missing.
  defp origin("index", _target, nil), do: {"reached", nil}

  defp origin("index", target, paths) when is_map(paths) do
    case Map.fetch(paths, target) do
      {:ok, [_ | _] = recorded} -> {"reached", Enum.map(recorded, &hops/1)}
      # Its caller did not know its paths: reached, path missing.
      {:ok, "missing"} -> {"reached", nil}
      _none -> {"similar", nil}
    end
  end

  defp hops(path), do: Enum.map(path, &stringify/1)

  defp feedback(row, given, _uses) when is_map(given) do
    given = normal_feedback(given)
    once(row, given.reading, given.used, given.refused, "live")
  end

  defp feedback(row, nil, uses) do
    case for(%{stage: "used", via: @feedback, target: t} <- uses, do: t) do
      [] ->
        row

      # A list from before feedback every turn: each entry used; the
      # marker an empty list left (`turn/<ref>`) names no record.
      targets ->
        once(
          row,
          "list",
          Enum.reject(targets, &String.starts_with?(&1, "turn/")),
          [],
          "historical"
        )
    end
  end

  defp once(%{reading: nil} = row, reading, used, refused, provenance),
    do: %{
      row
      | reading: reading,
        list_used: Enum.uniq(used),
        refused: refused,
        provenance: provenance
    }

  defp once(row, _reading, _used, _refused, _provenance),
    do: %{row | duplicates: row.duplicates + 1}

  defp outputs(row, targets) when is_list(targets),
    do: %{row | text_used: Enum.uniq(row.text_used ++ targets)}

  defp outputs(row, _older), do: row

  # The turn's citable identity (kumbukumbu#163): the conversation's
  # stamp on a version 3 recording, else the turn her transcript holds
  # under this ref, else none, and nothing is guessed.
  defp identity(%{identity: id} = row, _repo, _e) when is_binary(id), do: row

  defp identity(row, repo, e) do
    case field(e, :turn) do
      id when is_binary(id) -> %{row | identity: id}
      _older -> %{row | identity: captured(repo, e)}
    end
  end

  defp captured(_repo, %{session_key: key, turn_ref: ref})
       when not is_binary(key) or not is_binary(ref),
       do: nil

  defp captured(repo, e) do
    held? =
      repo.exists?(
        from(m in Message,
          where:
            m.resident_id == ^e.resident_id and m.session_key == ^e.session_key and
              m.turn_ref == ^e.turn_ref
        )
      )

    if held?, do: Ref.target("transcript", "#{e.session_key}/#{e.turn_ref}")
  end

  # ---- the fold ----

  defp learn(repo, tables, e, row) do
    used = used(repo, e.resident_id, row)
    used = if field(e, :learning) == true, do: used, else: Enum.filter(used, &bookmark/1)

    desired =
      Learning.steps(%{
        returned: row.returned,
        paths: row.paths,
        indexed: row.indexed,
        reading: row.reading,
        used: used,
        text: row.text_used,
        identity: row.identity
      })

    keys = Enum.uniq(Map.keys(desired) ++ Map.keys(row.wrote))
    n = numbers()
    floor = Config.fetch!(:kumbukumbu, :edge_floor_permille) / 1000

    Enum.reduce(Enum.sort(keys), row, fn key, row ->
      fold(repo, tables, e, row, key, Map.get(desired, key, []), {n, floor})
    end)
    |> then(&%{&1 | changes: changes(&1.trails)})
  end

  defp fold(repo, tables, e, row, key, steps, {n, floor}) do
    current = weight(repo, tables, e.resident_id, key)

    {start, to_run, base} = start(row, key, current, steps)
    {w, trail} = Learning.run(start, to_run, n)

    {w, trail} =
      if w != nil and Weights.below_floor?(w, floor),
        do: {nil, trail ++ [{"floor", w, nil}]},
        else: {w, trail}

    if w != current, do: put(repo, tables, e, key, w)

    trail = for {step, before, after_} <- trail, do: change(key, step, before, after_)

    trails =
      if moved?(row, key, current),
        do: Map.update(row.trails, key, trail, &(&1 ++ trail)),
        else: Map.put(row.trails, key, trail)

    %{
      row
      | base: base,
        wrote: Map.put(row.wrote, key, w),
        done: Map.put(row.done, key, steps),
        trails: trails
    }
  end

  # Where a connection's fold starts, the steps it runs and the turn's
  # starting weights.
  defp start(row, key, current, steps) do
    cond do
      # Untouched since this turn last wrote it: folded again from where
      # the turn began.
      Map.has_key?(row.wrote, key) and not moved?(row, key, current) ->
        {row.base[key], steps, row.base}

      # Another turn moved it since: only the steps it has not had.
      Map.has_key?(row.wrote, key) ->
        {current, steps -- Map.get(row.done, key, []), row.base}

      true ->
        {current, steps, Map.put(row.base, key, current)}
    end
  end

  defp moved?(row, key, current), do: Map.has_key?(row.wrote, key) and row.wrote[key] != current

  defp numbers,
    do: %{
      a: Config.fetch!(:kumbukumbu, :edge_turn_permille) / 1000,
      b: Config.fetch!(:kumbukumbu, :edge_paid_permille) / 1000,
      d: Config.fetch!(:kumbukumbu, :edge_couse_permille) / 1000,
      e: Config.fetch!(:kumbukumbu, :edge_charged_permille) / 1000,
      r: Config.fetch!(:kumbukumbu, :edge_tick_permille) / 1000
    }

  # Every record the turn used, by the list or its outputs' text, but a
  # pin, which learns no connection (kumbukumbu#45).
  defp used(repo, resident_id, row) do
    all = Enum.uniq(row.list_used ++ row.text_used)
    numbers = all |> Enum.map(&bookmark/1) |> Enum.reject(&is_nil/1)
    pinned = pinned(numbers, repo, resident_id)
    Enum.reject(all, &(bookmark(&1) in pinned))
  end

  defp pinned([], _repo, _resident_id), do: []

  defp pinned(numbers, repo, resident_id),
    do:
      repo.all(
        from(b in Bookmark,
          where:
            b.resident_id == ^resident_id and b.number in ^numbers and not is_nil(b.pinned_at),
          select: b.number
        )
      )

  defp changes(trails),
    do: trails |> Enum.sort_by(&elem(&1, 0)) |> Enum.flat_map(&elem(&1, 1))

  defp change(key, step, before, after_) do
    {from, to} = Learning.ends(key)

    %{
      "from" => end_of(from),
      "to" => end_of(to),
      "step" => step,
      "before" => before,
      "after" => after_
    }
  end

  # A bookmark's end by its number, as the record always named them; a
  # turn's by its citation.
  defp end_of(target), do: bookmark(target) || target

  # ---- the connections' tables ----

  defp weight(repo, tables, resident_id, key) do
    case place(key) do
      {:record, source, destination} ->
        edge = repo.one(record_edge(resident_id, source, destination))
        edge && edge.w

      {:edge, from, to} ->
        read_bookmark(repo, tables, resident_id, from, to)

      {:turn_edge, number, session, ref, toward} ->
        repo.one(
          from(x in {tables.turn_edge, TurnEdge},
            where:
              x.resident_id == ^resident_id and x.number == ^number and
                x.session_key == ^session and x.turn_ref == ^ref and x.toward == ^toward,
            select: x.w
          )
        )
    end
  end

  defp read_bookmark(repo, tables, resident_id, from, to) do
    repo.one(
      from(x in {tables.edge, LearnedEdge},
        where: x.resident_id == ^resident_id and x.from_number == ^from and x.to_number == ^to,
        select: x.w
      )
    )
  end

  defp put(repo, tables, e, key, nil) do
    case place(key) do
      {:record, source, destination} ->
        repo.delete_all(record_edge(e.resident_id, source, destination))

      {:edge, from, to} ->
        delete_bookmark(repo, tables, e, from, to)

      {:turn_edge, number, session, ref, toward} ->
        repo.delete_all(
          from(x in {tables.turn_edge, TurnEdge},
            where:
              x.resident_id == ^e.resident_id and x.number == ^number and
                x.session_key == ^session and x.turn_ref == ^ref and x.toward == ^toward
          )
        )
    end
  end

  defp put(repo, tables, e, key, w) do
    case place(key) do
      {:record, source, destination} ->
        repo.insert!(
          %RecordEdge{
            resident_id: e.resident_id,
            source: source,
            destination: destination,
            w: w,
            touched_at: e.at
          },
          on_conflict: {:replace, [:w, :touched_at]},
          conflict_target: [:resident_id, :source, :destination]
        )

      {:edge, from, to} ->
        repo.insert!(
          Ecto.put_meta(
            %LearnedEdge{
              resident_id: e.resident_id,
              from_number: from,
              to_number: to,
              w: w,
              touched_at: e.at
            },
            source: tables.edge
          ),
          on_conflict: {:replace, [:w, :touched_at]},
          conflict_target: [:resident_id, :from_number, :to_number]
        )

      {:turn_edge, number, session, ref, toward} ->
        repo.insert!(
          Ecto.put_meta(
            %TurnEdge{
              resident_id: e.resident_id,
              number: number,
              session_key: session,
              turn_ref: ref,
              toward: toward,
              w: w,
              touched_at: e.at
            },
            source: tables.turn_edge
          ),
          on_conflict: {:replace, [:w, :touched_at]},
          conflict_target: [:resident_id, :number, :session_key, :turn_ref, :toward]
        )
    end
  end

  # Where a connection is stored: between two bookmarks, or a bookmark's
  # turn connection, toward the turn or toward the record.
  defp delete_bookmark(repo, tables, e, from, to) do
    repo.delete_all(
      from(x in {tables.edge, LearnedEdge},
        where: x.resident_id == ^e.resident_id and x.from_number == ^from and x.to_number == ^to
      )
    )
  end

  defp record_edge(id, source, destination),
    do:
      from(x in RecordEdge,
        where: x.resident_id == ^id and x.source == ^source and x.destination == ^destination
      )

  defp place(key) do
    case Learning.ends(key) do
      {"bookmark/" <> _ = from, "bookmark/" <> _ = to} ->
        {:edge, bookmark(from), bookmark(to)}

      {"bookmark/" <> _ = from, "transcript/" <> _ = turn} ->
        {session, ref} = turn_of(turn)
        {:turn_edge, bookmark(from), session, ref, "turn"}

      {"transcript/" <> _ = turn, "bookmark/" <> _ = to} ->
        {session, ref} = turn_of(turn)
        {:turn_edge, bookmark(to), session, ref, "record"}

      {source, destination} ->
        {:record, source, destination}
    end
  end

  # `transcript/<session>/<turn>`: the turn is the last segment.
  defp turn_of("transcript/" <> rest) do
    [ref | session] = rest |> String.split("/") |> Enum.reverse()
    {session |> Enum.reverse() |> Enum.join("/"), ref}
  end

  # ---- the use-citations (kumbukumbu#157) ----

  # Each record the turn used, cited from the turn with its source, once
  # the turn has a citable identity; a citation is only ever added or
  # its source widened, never removed.
  defp cite(_repo, _tables, _e, %{identity: nil}), do: :ok

  defp cite(repo, tables, e, row) do
    list = MapSet.new(row.list_used)
    text = MapSet.new(row.text_used)
    {session, ref} = turn_of(row.identity)

    rows =
      for target <- Enum.uniq(row.list_used ++ row.text_used) do
        %{
          resident_id: e.resident_id,
          session_key: session,
          turn_ref: ref,
          target: target,
          source: source(MapSet.member?(list, target), MapSet.member?(text, target)),
          at: e.at
        }
      end

    if rows != [],
      do:
        repo.insert_all({tables.use_citation, UseCitation}, rows,
          on_conflict: {:replace, [:source]},
          conflict_target: [:resident_id, :session_key, :turn_ref, :target]
        )

    :ok
  end

  defp source(true, true), do: "both"
  defp source(true, false), do: "list"
  defp source(false, true), do: "text"

  # The missing instrumentation the turn met (kumbukumbu#159, #161),
  # each named, never read as evidence: a reached return with no path,
  # a feedback with no retrieval record, and used records waiting on a
  # citable turn for their use-citations and turn connections.
  defp missing(row) do
    paths =
      for {target, "reached"} <- Enum.sort(row.returned),
          not Map.has_key?(row.paths, target),
          do: %{"kind" => "path_missing", "target" => target}

    given? = row.reading != nil or row.text_used != []

    record =
      if given? and not row.indexed,
        do: [%{"kind" => "retrieval_record_missing"}],
        else: []

    identity =
      case {row.identity, Enum.uniq(row.list_used ++ row.text_used)} do
        {_id, []} -> []
        {nil, used} -> [%{"kind" => "turn_identity_unresolved", "targets" => used}]
        {_id, _used} -> []
      end

    paths ++ record ++ identity
  end

  defp bookmark(target) do
    with {:ok, "bookmark", n} <- Ref.parse_target(target || ""),
         {number, ""} <- Integer.parse(n) do
      number
    else
      _other -> nil
    end
  end

  defp normal(use) do
    %{
      target: RetrievalRecorded.canonical(field(use, :target), field(use, :via)),
      stage: field(use, :stage),
      via: field(use, :via)
    }
  end

  defp normal_feedback(given) do
    %{
      reading: field(given, :reading),
      used:
        Enum.map(List.wrap(field(given, :used)), &RetrievalRecorded.canonical(&1, "feedback")),
      refused: given |> field(:refused) |> List.wrap() |> Enum.map(&stringify/1)
    }
  end

  defp stringify(map) when is_map(map), do: Map.new(map, fn {k, v} -> {to_string(k), v} end)

  # A recording's paths as stored, its keys read back as strings at
  # every depth.
  defp strings(map) when is_map(map),
    do: Map.new(map, fn {k, v} -> {to_string(k), strings(v)} end)

  defp strings(list) when is_list(list), do: Enum.map(list, &strings/1)
  defp strings(other), do: other

  defp field(map, key) when is_map(map), do: Map.get(map, key) || Map.get(map, to_string(key))
end

defmodule Oneiroi.Kumbukumbu.Projectors.EdgeLearn do
  @moduledoc """
  Learning from use (kumbukumbu#156, #160, #161), the fold the cutover
  refold runs (kumbukumbu#162, `kumbukumbu_edges_4`): a function of the
  event stream and the bookmarks' registers alone, so run twice over the
  same stream it writes the same weights and records.

  A turn's recordings are gathered on its learning record as they come,
  in either order:

  - *Returned*, by origin: through the index, reached with its path
    missing, since no recording yet carries per-hop paths (kumbukumbu
    #159) and the index cannot tell similar from reached; through the
    draw, random, its path empty; through the madeleine, similar, its
    path empty.
  - *The feedback*: a version 3 recording's `feedback` gives its reading
    (a list or the flag), its list and its refusals; an older recording
    whose uses came through `feedback` replays as a list from before
    feedback every turn, each entry used. A second feedback for a turn
    is counted and skipped.
  - *The outputs*: a version 3 recording's `outputs`, used through the
    text, joined with the list. An older recording's outputs are never
    read.

  Then the steps that stand without a path or a citable turn: co-use, D
  on the learned connection of each ordered pair of bookmarks used, once
  a pair a turn, walked or not and created if none exists; the floor,
  deleting a connection nearer neutral than ε; and the record of what
  changed, by step, before and after. A pin learns nothing (kumbukumbu
  #45). The tick, the bonus and the charge need the per-hop path record
  and are not built; the use-citations and the turn connections need a
  citable turn and are not built: the record names each turn's used
  records as waiting on turn identity, and every reached return as path
  missing. Nothing is inferred from what is missing.
  """

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu.Edges
  alias Oneiroi.Kumbukumbu.EdgeTables
  alias Oneiroi.Kumbukumbu.Store.{Bookmark, LearnedEdge, TurnLearning}
  alias Oneiroi.Ref

  @origins %{"index" => "reached", "explored" => "random", "madeleine" => "similar"}
  @feedback "feedback"

  @doc "A turn's retrieval recorded: gathered on its learning record, then what it teaches."
  @spec retrieval(Ecto.Repo.t(), struct(), EdgeTables.t()) :: :ok
  def retrieval(repo, e, tables) do
    uses = Enum.map(e.uses || [], &normal/1)
    row = turn(repo, tables, e)

    row =
      row
      |> returned(uses)
      |> feedback(field(e, :feedback), uses)
      |> outputs(field(e, :outputs))

    {row, changes} = co_use(repo, tables, e, row)

    row = %{
      row
      | changes: row.changes ++ changes,
        missing: missing(row),
        at: e.at
    }

    repo.insert!(Ecto.put_meta(row, source: tables.turn),
      on_conflict: {:replace_all_except, [:resident_id, :turn_ref]},
      conflict_target: [:resident_id, :turn_ref]
    )

    :ok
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
        list_used: [],
        text_used: [],
        applied: [],
        refused: [],
        changes: [],
        missing: [],
        duplicates: 0
      }
  end

  # Each returned bookmark by its origin; the first origin a turn
  # recorded for it stands. A seed or an index or draw recording says
  # the turn's retrieval record has arrived.
  defp returned(row, uses) do
    returned =
      for %{stage: "returned", via: via, target: target} <- uses,
          Map.has_key?(@origins, via),
          bookmark(target),
          reduce: row.returned,
          do: (acc -> Map.put_new(acc, target, @origins[via]))

    indexed? =
      Enum.any?(uses, &(&1.stage == "seed" or &1.via in ["index", "explored"]))

    %{row | returned: returned, indexed: row.indexed || indexed?}
  end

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

  # Co-use (kumbukumbu#160): +D on each ordered pair of the bookmarks
  # used, once a pair a turn, then the floor.
  defp co_use(repo, tables, e, row) do
    used =
      (row.list_used ++ row.text_used)
      |> Enum.flat_map(&List.wrap(bookmark(&1)))
      |> Enum.uniq()
      |> unpinned(repo, e.resident_id)

    pairs = Enum.reject(Edges.co_used(used), &(key(&1) in row.applied))

    case pairs do
      [] ->
        {row, []}

      pairs ->
        d = Config.fetch!(:kumbukumbu, :edge_couse_permille) / 1000
        floor = Config.fetch!(:kumbukumbu, :edge_floor_permille) / 1000
        changes = Enum.flat_map(pairs, &raise_pair(repo, tables, e, &1, {d, floor}))
        {%{row | applied: row.applied ++ Enum.map(pairs, &key/1)}, changes}
    end
  end

  defp raise_pair(repo, tables, e, {from, to}, {d, floor}) do
    before =
      repo.one(
        from(x in {tables.edge, LearnedEdge},
          where:
            x.resident_id == ^e.resident_id and x.from_number == ^from and x.to_number == ^to,
          select: x.w
        )
      )

    after_ = Edges.bump(before || 0.0, d)

    step = %{
      "from" => from,
      "to" => to,
      "step" => "co-use",
      "before" => before,
      "after" => after_
    }

    if Edges.below_floor?(after_, floor) do
      repo.delete_all(
        from(x in {tables.edge, LearnedEdge},
          where: x.resident_id == ^e.resident_id and x.from_number == ^from and x.to_number == ^to
        )
      )

      [step, %{"from" => from, "to" => to, "step" => "floor", "before" => after_, "after" => nil}]
    else
      edge = %LearnedEdge{
        resident_id: e.resident_id,
        from_number: from,
        to_number: to,
        w: after_,
        touched_at: e.at
      }

      repo.insert!(Ecto.put_meta(edge, source: tables.edge),
        on_conflict: {:replace, [:w, :touched_at]},
        conflict_target: [:resident_id, :from_number, :to_number]
      )

      [step]
    end
  end

  # A pin is a decision, not a measurement (kumbukumbu#45): it learns no
  # connection. Read from the bookmarks as they stand, the registers the
  # refold may read.
  defp unpinned([], _repo, _resident_id), do: []

  defp unpinned(numbers, repo, resident_id) do
    pinned =
      from(b in Bookmark,
        where: b.resident_id == ^resident_id and b.number in ^numbers and not is_nil(b.pinned_at),
        select: b.number
      )
      |> repo.all()

    numbers -- pinned
  end

  # The missing instrumentation the turn met (kumbukumbu#159, #161),
  # each named, never read as evidence: a reached return with no path,
  # a feedback with no retrieval record, and used records waiting on a
  # citable turn for their use-citations and turn connections.
  defp missing(row) do
    paths =
      for {target, "reached"} <- Enum.sort(row.returned),
          do: %{"kind" => "path_missing", "target" => target}

    given? = row.reading != nil or row.text_used != []

    record =
      if given? and not row.indexed,
        do: [%{"kind" => "retrieval_record_missing"}],
        else: []

    identity =
      case Enum.uniq(row.list_used ++ row.text_used) do
        [] -> []
        used -> [%{"kind" => "turn_identity_unresolved", "targets" => used}]
      end

    paths ++ record ++ identity
  end

  defp key({from, to}), do: "#{from}>#{to}"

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
      target: field(use, :target),
      stage: field(use, :stage),
      via: field(use, :via)
    }
  end

  defp normal_feedback(given) do
    %{
      reading: field(given, :reading),
      used: List.wrap(field(given, :used)),
      refused: given |> field(:refused) |> List.wrap() |> Enum.map(&stringify/1)
    }
  end

  defp stringify(map) when is_map(map), do: Map.new(map, fn {k, v} -> {to_string(k), v} end)

  defp field(map, key) when is_map(map), do: Map.get(map, key) || Map.get(map, to_string(key))
end

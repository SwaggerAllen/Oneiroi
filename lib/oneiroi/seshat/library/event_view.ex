defmodule Oneiroi.Seshat.Library.EventView do
  @moduledoc """
  An event's record as a reading reaches it (kumbukumbu/memory#12 to
  #20): its pattern versions and one-off times, its minted occurrences
  with their identities, statuses, remaps and joins, and where each
  observation sits, folded from the rows this reader can read and no
  others, so what a reader cannot reach is absent and never marked
  (kumbukumbu/memory#19). Times are as said; the reads below turn them
  into instants in a zone and count nothing that is not reached.
  """
  alias Oneiroi.Seshat.Library.EventTime, as: T

  @ops ~w(pattern time accept decline end zone mint extra status attach place placement_candidate confirm_placement remap propose_remap decline_remap join propose_join decline_join quiet unquiet)
  @observations ~w(first observe)
  # How far back a last-time link or a next occurrence is looked for.
  @back 400
  @ahead 400

  @doc "The rows only an event takes."
  # The rows that rest on an occurrence and never hold it
  # (kumbukumbu/memory#19).
  @rests_on ~w(remap join propose_remap propose_join)

  def ops, do: @ops

  @doc """
  The event's record from the rows this reading reaches (already
  filtered and closed), and the event effects active on them (each
  `%{reason, target, number}`, seshat/memory_reports#5).
  """
  def fold(rows, retired_at, holds) do
    rows = as_decided(rows)
    proposals = for r <- rows, r["proposed"] == true, do: r["id"]
    accepted = MapSet.new(for %{"op" => "accept", "part" => p} <- rows, do: p)
    in_force = fn r -> r["proposed"] != true or MapSet.member?(accepted, r["id"]) end

    superseded =
      for r <- rows,
          r["op"] in ~w(pattern time status),
          is_binary(r["supersedes"]),
          in_force.(r),
          into: %{},
          do: {r["supersedes"], r["id"]}

    versions = versions(rows, in_force, superseded)
    times = for r <- rows, r["op"] == "time", do: time(r, in_force, superseded)
    occurrences = occurrences(rows, superseded)
    visible = MapSet.new(Map.keys(occurrences))
    held_places = for %{reason: "observation_misplaced", target: t} <- holds, do: t

    %{
      form: form(rows, in_force),
      zone: Enum.reduce(rows, nil, &zone/2),
      quiet: Enum.reduce(rows, false, &quiet/2),
      retired_at: retired_at,
      versions: versions,
      times: times,
      occurrences: occurrences |> Map.values() |> Enum.sort_by(& &1.order),
      attachments: attachments(rows, visible, held_places),
      candidates: candidates(rows),
      proposals: pending(rows, proposals, accepted, {occurrences, versions}),
      held: for(%{reason: "occurrence_miscomputed", target: t} <- holds, do: t)
    }
  end

  # An accepted proposal stands to what its accept decided, worked out
  # from what was in force when she accepted it, not to what the pass
  # proposed (kumbukumbu/memory#22); the proposal's own row is unchanged
  # in the history.
  defp as_decided(rows) do
    decided =
      for %{"op" => "accept", "decided" => true, "part" => p} = a <- rows,
          into: %{},
          do: {p, a |> Map.take(~w(changes supersedes)) |> Map.reject(fn {_, v} -> is_nil(v) end)}

    if decided == %{}, do: rows, else: Enum.map(rows, &decide(&1, decided[&1["id"]]))
  end

  defp decide(r, nil), do: r
  defp decide(r, d), do: r |> Map.drop(~w(changes supersedes)) |> Map.merge(d)

  defp zone(%{"op" => "zone", "zone" => zone}, _), do: zone
  defp zone(_, zone), do: zone

  defp quiet(%{"op" => "quiet"}, _), do: true
  defp quiet(%{"op" => "unquiet"}, _), do: false
  defp quiet(_, quiet), do: quiet

  defp candidates(rows) do
    for %{"op" => "placement_candidate"} = r <- rows, not settled?(rows, r["part"], r) do
      %{id: r["id"], part: r["part"], considered: r["considered"], actor: r["actor"]}
    end
  end

  defp time(r, in_force, superseded) do
    %{
      id: r["id"],
      when: r["when"],
      words: T.once_words(r["when"]),
      superseded_by: superseded[r["id"]],
      proposed: not in_force.(r),
      inference: r["inference"] == true,
      labels: r["labels"]
    }
  end

  # Each version with its validity: a change ends, at the instant it
  # takes effect from, every version that took force before it (so every
  # one still in force then or after), a one-off time ends them at the
  # instant it took force, an end at its own instant, a correction
  # supersedes over the whole validity of what it corrects. Only the
  # versions this reading reaches are ended, so each reader has one
  # version in force at a time and none is named (kumbukumbu/memory#13).
  defp versions(rows, in_force, superseded) do
    patterns = for r <- rows, r["op"] == "pattern", into: %{}, do: {r["id"], r}
    times = for r <- rows, r["op"] == "time", into: %{}, do: {r["id"], r}

    cut =
      rows
      |> Enum.reduce(%{}, &cut(&1, &2, in_force))
      |> changes(rows, {patterns, times})

    for %{"op" => "pattern"} = r <- rows do
      {from, to} = validity(patterns, cut, r["id"])

      %{
        id: r["id"],
        rule: r["rule"],
        words: T.words(r["rule"]),
        from: from,
        to: to,
        superseded_by: superseded[r["id"]],
        supersedes: r["supersedes"],
        changes: r["changes"],
        proposed: not in_force.(r),
        inference: r["inference"] == true,
        in_force: in_force.(r) and is_nil(superseded[r["id"]]),
        labels: r["labels"]
      }
    end
  end

  defp cut(%{"op" => "pattern", "changes" => old, "from" => from} = r, acc, in_force)
       when is_binary(old) do
    if in_force.(r), do: Map.update(acc, old, [from], &[from | &1]), else: acc
  end

  defp cut(%{"op" => "end", "part" => old, "at" => at}, acc, _),
    do: Map.update(acc, old, [at], &[at | &1])

  defp cut(_, acc, _), do: acc

  # In the order each base version took force (its own row, or its
  # accept for a proposal), a change cuts every one before it at its
  # start that belonged to the same event then: its own side before a
  # merge, both sides after it, each side its own again after a split.
  # A one-off time that took force (its row, or its accept, keeping the
  # instant) cuts them the same way at that instant, unless it corrects
  # a time this reading still reaches. A correction stands to what it
  # corrects.
  defp changes(cut, rows, kinds) do
    {cut, _, _} = Enum.reduce(rows, {cut, [], %{}}, &took_force_at(&1, &2, kinds))
    cut
  end

  defp took_force_at(r, {cut, before, sides}, {patterns, times}) do
    case {took_force(r, patterns), time_took_force(r, times)} do
      {nil, nil} ->
        {cut, before, joined(r, sides)}

      {nil, {noun, at}} ->
        {cut_before(cut, before, side(sides, noun), at), before, sides}

      {%{"id" => id, "from" => from, "noun" => noun}, _} ->
        cut = cut_before(cut, before, side(sides, r["noun"] || noun), from)
        {cut, before ++ [{id, noun}], sides}
    end
  end

  defp cut_before(cut, before, same, at) do
    ended = for {old, of} <- before, of in same, do: old
    Enum.reduce(ended, cut, &Map.update(&2, &1, [at], fn l -> [at | l] end))
  end

  # The side and instant of a one-off time taking force here: her time
  # row, or her accept of a pass's, with no time it corrects in reach.
  defp time_took_force(%{"op" => "time", "ends_at" => at} = r, _)
       when is_binary(at) and not is_map_key(r, "supersedes"),
       do: {r["noun"], at}

  defp time_took_force(%{"op" => "accept", "part" => p, "ends_at" => at} = r, times)
       when is_binary(at) do
    case times[p] do
      %{} = t when not is_map_key(t, "supersedes") -> {r["noun"] || t["noun"], at}
      _ -> nil
    end
  end

  defp time_took_force(_, _), do: nil

  defp side(sides, noun), do: Map.get(sides, noun, [noun])

  defp joined(%{"op" => "merge", "noun" => a, "other" => b}, sides) do
    both = Enum.uniq(side(sides, a) ++ side(sides, b))
    Enum.reduce(both, sides, &Map.put(&2, &1, both))
  end

  defp joined(%{"op" => "split", "noun" => a, "other" => b}, sides) do
    rest = side(sides, a) -- [b]
    sides = Enum.reduce(rest, sides, &Map.put(&2, &1, rest))
    Map.put(sides, b, [b])
  end

  defp joined(_, sides), do: sides

  defp took_force(%{"op" => "pattern", "proposed" => true}, _), do: nil

  defp took_force(%{"op" => "pattern", "from" => from} = r, _)
       when is_binary(from) and not is_map_key(r, "supersedes"),
       do: r

  defp took_force(%{"op" => "accept", "part" => p}, patterns) do
    case patterns[p] do
      %{"from" => from} = r when is_binary(from) and not is_map_key(r, "supersedes") -> r
      _ -> nil
    end
  end

  defp took_force(_, _), do: nil

  defp validity(patterns, cut, id) do
    r = patterns[id]

    case r["supersedes"] do
      old when is_binary(old) and is_map_key(patterns, old) ->
        validity(patterns, cut, old)

      _ ->
        to =
          [r["until"] | Map.get(cut, id, [])]
          |> Enum.reject(&is_nil/1)
          |> Enum.map(&T.bound/1)
          |> Enum.reject(&is_nil/1)
          |> Enum.min(NaiveDateTime, fn -> nil end)

        {r["from"], to && NaiveDateTime.to_iso8601(to)}
    end
  end

  # One-off, recurring or irregular, by the last act that says which.
  # An accepted proposal takes its form where she accepts it.
  defp form(rows, in_force) do
    by_id = Map.new(rows, &{&1["id"], &1})
    Enum.reduce(rows, nil, &form_step(&1, &2, in_force, by_id))
  end

  defp form_step(%{"op" => "accept", "part" => p}, form, _, by_id) do
    case by_id[p] do
      %{"op" => "time"} = r when not is_map_key(r, "supersedes") -> "one_off"
      %{"op" => "pattern"} = r when not is_map_key(r, "supersedes") -> "recurring"
      _ -> form
    end
  end

  defp form_step(r, form, in_force, _), do: form_step(r, form, in_force)

  defp form_step(%{"op" => "end"}, _, _), do: "irregular"
  defp form_step(%{"op" => "extra"}, nil, _), do: "irregular"

  defp form_step(%{"op" => "pattern"} = r, form, in_force),
    do: if(first_in_force?(r, in_force), do: "recurring", else: form)

  defp form_step(%{"op" => "time"} = r, form, in_force),
    do: if(first_in_force?(r, in_force), do: "one_off", else: form)

  defp form_step(_, form, _), do: form

  defp first_in_force?(r, in_force), do: in_force.(r) and is_nil(r["supersedes"])

  defp occurrences(rows, superseded) do
    rows
    |> Enum.with_index()
    |> Enum.reduce(%{}, fn {r, i}, acc -> occurrence_row(r, i, acc, superseded) end)
  end

  defp occurrence_row(%{"op" => "mint", "occurrence" => o} = r, i, acc, _),
    do: Map.put(acc, o, minted(r, i, r["slot"], nil))

  defp occurrence_row(%{"op" => "extra", "occurrence" => o} = r, i, acc, _),
    do: Map.put(acc, o, minted(r, i, nil, r["when"]))

  defp occurrence_row(%{"op" => "remap", "occurrence" => o} = r, _, acc, _)
       when is_map_key(acc, o) do
    Map.update!(acc, o, fn occ ->
      remap = %{id: r["id"], slot: r["slot"], at: r["recorded"]}
      %{occ | slot: r["slot"], remaps: occ.remaps ++ [remap]}
    end)
  end

  defp occurrence_row(%{"op" => "status", "occurrence" => o} = r, _, acc, superseded)
       when is_map_key(acc, o) do
    if superseded[r["id"]] || r["status"] == "reinstated" do
      acc
    else
      status = Map.take(r, ~w(id status when recorded source observed))
      Map.update!(acc, o, &%{&1 | statuses: &1.statuses ++ [status]})
    end
  end

  defp occurrence_row(%{"op" => "join", "occurrence" => a, "with" => b} = r, _, acc, _)
       when is_map_key(acc, a) and is_map_key(acc, b) do
    joined = %{by: r["actor"], at: r["recorded"], id: r["id"]}

    acc
    |> Map.update!(a, &%{&1 | joined: Map.put(joined, :with, b)})
    |> Map.update!(b, &%{&1 | joined: Map.put(joined, :with, a)})
  end

  defp occurrence_row(_, _, acc, _), do: acc

  defp minted(r, i, slot, explicit) do
    %{
      id: r["occurrence"],
      citation: r["noun"] <> "#" <> r["occurrence"],
      row: r["id"],
      order: i,
      slot: slot,
      explicit: explicit,
      minted_by: r["actor"],
      statuses: [],
      remaps: [],
      joined: nil
    }
  end

  # Where each observation sits: her explicit attachment, a placement
  # only while nothing later settles it and no report holds it out, and
  # otherwise the event as a whole (kumbukumbu/memory#16). Her explicit
  # attachment (its about, an attachment, a confirmation, or a detach,
  # which says the event as a whole) is never overridden by a later
  # placement; only a later act of hers changes it. Only reached
  # occurrences count; an attachment to none reached reads as one of
  # the event as a whole (kumbukumbu/memory#19), and a reader who does
  # not reach her attachment reads the placement, where its own check
  # lets it. A placement a report holds out clears an older placement,
  # so the observation reads as of the whole until a later placement or
  # her own act says where it goes (seshat/memory_reports#5).
  defp attachments(rows, visible, held_places) do
    places = for %{"op" => "place"} = r <- rows, into: %{}, do: {r["id"], r}

    rows
    |> Enum.reduce(%{}, &attachment(&1, &2, places, held_places))
    |> Enum.map(fn {part, a} ->
      {part, %{a | occurrences: Enum.filter(a.occurrences, &MapSet.member?(visible, &1))}}
    end)
    |> Enum.reject(fn {_, a} -> a.occurrences == [] end)
    |> Map.new()
  end

  defp attachment(%{"op" => op, "about" => [_ | _] = about} = r, acc, _, _)
       when op in @observations,
       do: Map.put(acc, r["id"], %{occurrences: about, how: "explicit", by: r["id"]})

  defp attachment(%{"op" => "attach", "part" => p} = r, acc, _, _),
    do: Map.put(acc, p, %{occurrences: r["occurrences"] || [], how: "explicit", by: r["id"]})

  defp attachment(%{"op" => "place", "part" => p} = r, acc, _, held_places) do
    cond do
      match?(%{how: "explicit"}, acc[p]) -> acc
      r["id"] in held_places -> Map.delete(acc, p)
      true -> Map.put(acc, p, placed(r))
    end
  end

  defp attachment(%{"op" => "confirm_placement", "part" => place} = r, acc, places, _)
       when is_map_key(places, place) do
    p = places[place]
    Map.put(acc, p["part"], %{occurrences: p["occurrences"], how: "explicit", by: r["id"]})
  end

  defp attachment(_, acc, _, _), do: acc

  defp placed(r) do
    %{
      occurrences: r["occurrences"],
      how: "placed",
      by: r["id"],
      placement: r["id"],
      reason: r["reason"],
      actor: r["actor"]
    }
  end

  defp settled?(rows, part, candidate) do
    later = Enum.drop_while(rows, &(&1["id"] != candidate["id"]))
    Enum.any?(later, &(&1["op"] in ~w(attach place) and &1["part"] == part))
  end

  # A remap proposal whose slot this reading no longer generates (its
  # version corrected, ended or changed away) reads as lapsed, decided
  # on read like the ends, and nothing accepts it (kumbukumbu/memory#14).
  defp pending(rows, proposals, accepted, {occurrences, versions}) do
    visible = MapSet.new(Map.keys(occurrences))

    declined =
      MapSet.new(for r <- rows, r["op"] in ~w(decline decline_remap decline_join), do: r["part"])

    remaps =
      for %{"op" => "propose_remap"} = r <- rows,
          MapSet.member?(visible, r["occurrence"]),
          not MapSet.member?(declined, r["id"]),
          not remapped_after?(rows, r),
          do: %{
            id: r["id"],
            kind: "remap",
            occurrence: r["occurrence"],
            slot: r["slot"],
            actor: r["actor"],
            lapsed: not generated?(versions, r["slot"])
          }

    joins =
      for %{"op" => "propose_join"} = r <- rows,
          MapSet.member?(visible, r["occurrence"]) and MapSet.member?(visible, r["with"]),
          not MapSet.member?(declined, r["id"]),
          # Once the two are joined, by accepting it or by her own join.
          get_in(occurrences, [r["occurrence"], :joined, :with]) != r["with"],
          do: %{
            id: r["id"],
            kind: "join",
            occurrence: r["occurrence"],
            with: r["with"],
            actor: r["actor"]
          }

    inferred =
      for r <- rows,
          r["id"] in proposals,
          not MapSet.member?(accepted, r["id"]),
          not MapSet.member?(declined, r["id"]),
          do: %{
            id: r["id"],
            kind: r["op"],
            actor: r["actor"],
            evidence: r["evidence"] || [],
            inference: true
          }

    remaps ++ joins ++ inferred
  end

  defp remapped_after?(rows, proposal) do
    rows
    |> Enum.drop_while(&(&1["id"] != proposal["id"]))
    |> Enum.any?(&(&1["op"] == "remap" and &1["occurrence"] == proposal["occurrence"]))
  end

  @doc """
  The rows without a mint whose holder this reading does not reach: a
  mint written for an observation, a placement, an attachment or a
  status shows only where that holder, or another row holding the
  occurrence, reaches, so nobody learns an occurrence was picked out by
  something they cannot read (kumbukumbu/memory#19). A remap, a join and
  a proposal of either rest on an occurrence and never hold it: where
  nothing else the reading reaches holds it, they go with the mint, and
  what rests on them goes with them when the page closes again. The
  mint's own domain is not narrowed: something they can read may hold it
  later.
  """
  def unheld(rows) do
    ids = MapSet.new(rows, & &1["id"])

    held =
      for r <- rows,
          r["op"] not in ["mint" | @rests_on],
          key <- ~w(occurrence occurrences about),
          o <- List.wrap(r[key]),
          is_binary(o),
          into: MapSet.new(),
          do: o

    gone =
      for r <- rows,
          r["op"] == "mint",
          is_binary(r["for"]) and not MapSet.member?(ids, r["for"]),
          not MapSet.member?(held, r["occurrence"]),
          into: MapSet.new(),
          do: r

    occurrences = MapSet.new(gone, & &1["occurrence"])

    kept =
      Enum.reject(rows, fn r ->
        MapSet.member?(gone, r) or
          (r["op"] in @rests_on and
             Enum.any?([r["occurrence"], r["with"]], &MapSet.member?(occurrences, &1)))
      end)

    # A row that stays, a candidate that considered the occurrence, names
    # no mint dropped here, not even in what it requires.
    dropped = MapSet.new(gone, & &1["id"])

    if MapSet.size(dropped) == 0,
      do: kept,
      else: Enum.map(kept, &unrequire(&1, dropped))
  end

  defp unrequire(%{"requires" => [_ | _] = requires} = r, dropped),
    do: %{r | "requires" => Enum.reject(requires, &MapSet.member?(dropped, &1))}

  defp unrequire(r, _), do: r

  @doc """
  The rows rewritten so an attachment names only occurrences this
  reading reaches: an identity it cannot reach is not shown, not even
  as a blank (kumbukumbu/memory#19). An attachment or placement left
  naming none of them goes; a detach, recorded naming none, stays
  (kumbukumbu/memory#16).
  """
  def scrub(rows) do
    visible =
      MapSet.new(for r <- rows, r["op"] in ~w(mint extra), do: r["occurrence"])

    ids = MapSet.new(rows, & &1["id"])

    rows
    |> Enum.flat_map(fn r ->
      s = Enum.reduce(~w(about occurrences), r, &scrub_key(&1, &2, visible))
      if emptied?(r, s), do: [], else: [s]
    end)
    |> Enum.map(&unpoint(&1, ids))
    |> repoint()
  end

  # Emptied by this reading, not recorded empty.
  defp emptied?(%{"op" => op, "occurrences" => [_ | _]}, %{"occurrences" => []})
       when op in ~w(attach place),
       do: true

  defp emptied?(_, _), do: false

  # A version, a time or an accept that names a row this reading does
  # not reach, the version it changes or the one it corrects, names
  # nothing: the pointer is dropped and the fold reads it as it stands
  # (kumbukumbu/memory#19). A version whose pointer is dropped, a
  # correction, a change naming its version or a pass's proposal of
  # either, reads as the plain change recorded then would: the version it
  # changes is the one this reading would have named, and it is marked
  # implied, as the platform marks every change that names none.
  defp unpoint(%{"op" => op} = r, ids) when op in ~w(pattern time accept remap) do
    out =
      Enum.reduce(~w(changes supersedes proposal), r, fn key, r ->
        cond do
          not is_binary(r[key]) or MapSet.member?(ids, r[key]) -> r
          key == "changes" -> Map.put(r, key, :repoint)
          true -> Map.delete(r, key)
        end
      end)

    if op == "pattern" and (out["changes"] == :repoint or out["supersedes"] != r["supersedes"]),
      do: out |> Map.put("changes", :repoint) |> Map.put("implied", true),
      else: out
  end

  # A mint kept because something else holds it names no holder this
  # reading does not reach.
  defp unpoint(%{"op" => "mint", "for" => holder} = r, ids) when is_binary(holder) do
    if MapSet.member?(ids, holder), do: r, else: Map.delete(r, "for")
  end

  defp unpoint(r, _), do: r

  # The version a change names, when she named none (the platform's
  # implied pointer) or the one written is out of this reading's reach,
  # is the one this reading would have named when the change was
  # recorded or accepted: the last version in force at its
  # start or after, among the rows before it as this reading has them,
  # or none (kumbukumbu/memory#13, #19). So a dropped pointer never shows
  # that a version this reader cannot reach stood in between.
  defp repoint(rows) do
    {out, _} =
      Enum.map_reduce(rows, [], fn r, before ->
        r =
          if r["changes"] == :repoint or (r["implied"] == true and r["op"] in ~w(pattern accept)),
            do: repointed(r, Enum.reverse(before)),
            else: r

        {r, [r | before]}
      end)

    out
  end

  defp repointed(r, before) do
    {from, except} = changing(r, before)
    same = side(Enum.reduce(before, %{}, &joined/2), r["noun"])
    before = Enum.filter(before, &(&1["noun"] in same))

    case List.last(open_at(fold(before, nil, []).versions, from && T.bound(from), except)) do
      nil -> Map.delete(r, "changes")
      id -> Map.put(r, "changes", id)
    end
  end

  # The start a change takes effect from, and the version that is the
  # change itself: an accept's is its proposal's.
  defp changing(%{"op" => "accept", "part" => p}, before),
    do: {Enum.find(before, &(&1["id"] == p))["from"], p}

  defp changing(r, _before), do: {r["from"], r["id"]}

  # The versions in force at a start or after it, the change aside.
  defp open_at(_versions, nil, _except), do: []

  defp open_at(versions, at, except) do
    for v <- versions,
        v.in_force and v.id != except,
        is_nil(v.to) or NaiveDateTime.compare(T.bound(v.to), at) == :gt,
        do: v.id
  end

  # An observation's attachment to nothing reached is no key at all, so it
  # reads as any observation of the event as a whole.
  defp scrub_key(key, r, visible) do
    case r[key] do
      list when is_list(list) ->
        case Enum.filter(list, &MapSet.member?(visible, &1)) do
          [] when key == "about" -> Map.delete(r, key)
          kept -> Map.put(r, key, kept)
        end

      _ ->
        r
    end
  end

  # ---- reads, in a zone ----

  @doc "A version by its id."
  def version(event, id), do: Enum.find(event.versions, &(&1.id == id))

  @doc "The one-off's current time."
  def current_time(event),
    do: Enum.find(Enum.reverse(event.times), &(is_nil(&1.superseded_by) and not &1.proposed))

  @doc "The occurrence by its identity, or nil."
  def occurrence(event, id), do: Enum.find(event.occurrences, &(&1.id == id))

  @doc """
  Where a minted occurrence's time comes from now, and what it is: its
  slot's version and nominal start, the one-off's time, or its own
  explicit time; then any move, postponement or cancellation on it
  (kumbukumbu/memory#14). `source` names the row its time derives from.
  """
  def derive(event, occ, zone) do
    base = base(event, occ, zone)
    Enum.reduce(occ.statuses, base, &status(&1, &2, base, zone))
  end

  # Every status in order, so a move then a cancellation reads cancelled
  # at the time it was moved to, the move kept.
  defp status(%{"status" => "cancelled"} = s, d, _base, _zone),
    do: Map.merge(d, %{status: "cancelled", status_row: s["id"]})

  defp status(%{"status" => status} = s, d, base, zone) when status in ~w(moved postponed) do
    Map.merge(d, %{
      status: status,
      status_row: s["id"],
      moved: true,
      moved_from: base.interval,
      interval: if(s["when"], do: T.once_interval(s["when"], zone)),
      start: s["when"] && T.once_start(s["when"]),
      source: s["id"],
      approximate: match?(%{"approx" => _}, s["when"])
    })
  end

  defp status(_, d, _, _), do: d

  defp base(_event, %{explicit: w} = occ, zone) when is_map(w) do
    %{
      occurrence: occ.id,
      source: occ.row,
      interval: T.once_interval(w, zone),
      start: T.once_start(w),
      generated: true,
      approximate: match?(%{"approx" => _}, w),
      status: nil
    }
  end

  defp base(event, %{slot: %{"once" => true}} = occ, zone) do
    case current_time(event) do
      nil ->
        %{
          occurrence: occ.id,
          source: nil,
          interval: nil,
          start: nil,
          generated: true,
          status: nil,
          approximate: false
        }

      t ->
        %{
          occurrence: occ.id,
          source: t.id,
          interval: T.once_interval(t.when, zone),
          start: T.once_start(t.when),
          generated: true,
          approximate: match?(%{"approx" => _}, t.when),
          status: nil
        }
    end
  end

  defp base(event, %{slot: %{"version" => vid, "start" => start}} = occ, zone) do
    v = version(event, vid)
    {:ok, s} = T.local(start)
    generated = generated?(event.versions, occ.slot)

    rule = if v, do: v.rule, else: %{"times" => ["00:00"]}

    %{
      occurrence: occ.id,
      source: vid,
      interval: T.slot_interval(rule, s, zone),
      start: s,
      generated: generated,
      approximate: false,
      status: nil
    }
  end

  @doc """
  Whether this reading's versions generate a slot: its version in force
  and the slot inside its validity (kumbukumbu/memory#14).
  """
  def generated?(versions, %{"version" => vid, "start" => start}) do
    with %{in_force: true} = v <- Enum.find(versions, &(&1.id == vid)),
         {:ok, s} <- T.local(start) do
      T.valid?(s, T.bound(v.from), T.bound(v.to)) and T.slot?(v.rule, s, T.bound(v.from))
    else
      _ -> false
    end
  end

  def generated?(_versions, _slot), do: false

  @doc """
  The occurrences whose time meets `[a, b)` (instants), each once
  (kumbukumbu/memory#17): generated slots, minted or not, the one-off,
  and minted occurrences no slot generates now; cancelled ones marked,
  held ones (seshat/memory_reports#5) and those after a retirement
  absent, a joined pair once.
  """
  def within(event, zone, a, b, opts \\ []) do
    minted = Map.new(event.occurrences, &{bound_to(&1), &1})
    held = MapSet.new(event.held)

    generated =
      for v <- event.versions,
          v.in_force,
          from = T.bound(v.from),
          from != nil,
          s <- T.slots(v.rule, from, T.bound(v.to), zone, a, b) do
        key = "#{v.id}@#{NaiveDateTime.to_iso8601(s.start)}"

        case minted[key] do
          nil ->
            %{
              occurrence: nil,
              source: v.id,
              interval: s.interval,
              start: s.start,
              generated: true,
              approximate: false,
              status: nil,
              key: key
            }

          occ ->
            derive(event, occ, zone) |> Map.put(:key, key)
        end
      end

    once =
      case {event.form, current_time(event), minted["once"]} do
        {"one_off", %{} = t, nil} ->
          [
            %{
              occurrence: nil,
              source: t.id,
              interval: T.once_interval(t.when, zone),
              start: T.once_start(t.when),
              generated: true,
              approximate: match?(%{"approx" => _}, t.when),
              status: nil,
              key: "once"
            }
          ]

        _ ->
          []
      end

    covered = MapSet.new(generated, & &1.key)

    others =
      for occ <- event.occurrences,
          not MapSet.member?(covered, bound_to(occ)),
          d = derive(event, occ, zone),
          do: Map.put(d, :key, bound_to(occ))

    (generated ++ once ++ others)
    |> Enum.uniq_by(& &1.key)
    |> Enum.reject(&(is_nil(&1.interval) or MapSet.member?(held, &1.occurrence)))
    |> Enum.filter(&T.meets?(&1.interval, a, b))
    |> Enum.reject(&after_retirement?(event, &1))
    |> one_per_join(event)
    |> Enum.reject(&(Keyword.get(opts, :uncancelled, false) and &1.status == "cancelled"))
    |> Enum.sort_by(&DateTime.to_unix(&1.interval.from))
  end

  @doc "What an occurrence is bound to: its slot, the one-off, or its own time; an entry's key."
  def key(occ), do: bound_to(occ)

  defp bound_to(%{explicit: w} = occ) when is_map(w), do: "x:" <> occ.id
  defp bound_to(%{slot: %{"once" => true}}), do: "once"
  defp bound_to(%{slot: %{"version" => v, "start" => s}}), do: "#{v}@#{s}"

  defp after_retirement?(%{retired_at: nil}, _), do: false

  defp after_retirement?(%{retired_at: at}, o) do
    {:ok, retired, _} = DateTime.from_iso8601(at)
    DateTime.compare(o.interval.from, retired) != :lt
  end

  defp one_per_join(list, event) do
    {kept, _} =
      Enum.reduce(list, {[], MapSet.new()}, fn o, {kept, seen} ->
        occ = o.occurrence && occurrence(event, o.occurrence)
        other = occ && occ.joined && occ.joined.with

        if o.occurrence && MapSet.member?(seen, o.occurrence),
          do: {kept, seen},
          else: {kept ++ [o], if(other, do: MapSet.put(seen, other), else: seen)}
      end)

    kept
  end

  @doc "The last occurrence before an instant, not cancelled, among what this reading reaches; or nil."
  def last_before(event, zone, at) do
    event
    |> within(zone, DateTime.add(at, -@back, :day), at, uncancelled: true)
    |> Enum.filter(&(DateTime.compare(&1.interval.from, at) == :lt))
    |> List.last()
  end

  @doc """
  The next occurrence from an instant on that is not cancelled, among what
  this reading reaches, or nil; with `cancelled: true`, `{next, cancelled}`,
  the cancelled ones before it beside it (kumbukumbu/memory#14, #17).
  """
  def next_from(event, zone, at, opts \\ []) do
    {cancelled, rest} =
      event
      |> within(zone, at, DateTime.add(at, @ahead, :day))
      |> Enum.filter(&(DateTime.compare(&1.interval.from, at) != :lt))
      |> Enum.split_while(&(&1.status == "cancelled"))

    next = List.first(rest)
    if Keyword.get(opts, :cancelled, false), do: {next, cancelled}, else: next
  end

  @doc """
  Before, during or after (kumbukumbu/memory#16), derived on the read
  from the observation's source time and the occurrence's current time,
  never written: before when it precedes the earliest possible start,
  after when it follows the latest possible end, during otherwise.
  """
  def position(observed, %{from: s, to: e}, zone) do
    case source_span(observed, zone) do
      nil -> nil
      {t, t} -> instant_position(t, s, e)
      {first, next} -> day_position(first, next, s, e)
    end
  end

  defp instant_position(t, s, e) do
    cond do
      DateTime.compare(t, s) == :lt -> "before"
      DateTime.compare(s, e) == :eq -> "after"
      DateTime.compare(t, e) != :lt -> "after"
      true -> "during"
    end
  end

  # A day said alone is labelled only where the whole day settles it.
  defp day_position(first, next, s, e) do
    cond do
      DateTime.compare(next, s) != :gt -> "before"
      DateTime.compare(s, e) == :eq and DateTime.compare(first, s) != :lt -> "after"
      DateTime.compare(s, e) != :eq and DateTime.compare(first, e) != :lt -> "after"
      DateTime.compare(first, s) != :lt and DateTime.compare(next, e) != :gt -> "during"
      true -> nil
    end
  end

  @doc """
  An observation's source time as instants in the event's zone, `{from,
  to}`: an instant is itself twice, a day said alone is that local day
  in the zone (kumbukumbu/memory#16); nil when it is neither.
  """
  def source_span(observed, zone) when is_binary(observed) do
    case DateTime.from_iso8601(observed) do
      {:ok, t, _} ->
        {t, t}

      _ ->
        case Date.from_iso8601(observed) do
          {:ok, d} -> T.day_span(d, zone)
          _ -> nil
        end
    end
  end

  def source_span(_, _), do: nil

  @doc """
  The observations attached to an occurrence, each with its position, in
  order of it; a joined occurrence's are both halves' (kumbukumbu/memory#14),
  each half as this reading reaches it.
  """
  def observations_of(event, observations, occurrence_id, interval, zone) do
    ids = joined_ids(event, occurrence_id)

    for o <- observations,
        a = event.attachments[o["id"]],
        a != nil,
        Enum.any?(ids, &(&1 in a.occurrences)) do
      %{
        observation: o,
        how: a.how,
        placement: Map.get(a, :placement),
        # A joined pair is one happening, so a set reaches beyond it.
        set: a.occurrences -- ids != [],
        position: interval && position(o["observed"], interval, zone)
      }
    end
    |> Enum.sort_by(fn x -> x.observation["observed"] |> source_span(zone) |> sort_key() end)
  end

  defp joined_ids(event, id) do
    case occurrence(event, id) do
      %{joined: %{with: other}} -> [id, other]
      _ -> [id]
    end
  end

  defp sort_key(nil), do: 0
  defp sort_key({t, _}), do: DateTime.to_unix(t)

  @doc "The observations of the event as a whole: those attached to no occurrence this reading reaches."
  def of_the_whole(event, observations),
    do: Enum.reject(observations, &Map.has_key?(event.attachments, &1["id"]))
end

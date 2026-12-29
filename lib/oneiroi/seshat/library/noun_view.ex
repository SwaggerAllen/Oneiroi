defmodule Oneiroi.Seshat.Library.NounView do
  @moduledoc """
  Reader-relative fold of noun histories. A merge never copies a row into
  another noun. Project its original side first, then join visible sides.
  Dependencies are checked after projection, including both ends of links.

  A goal or project noun also carries his statement, quoted candidates and
  the lines a migration offers him (kumbukumbu/memory#5): each version of
  a statement part is a row of its own, and a `revised` marker, carrying
  the domain of the version it replaces, tells a reader who can reach that
  version that it is no longer current, so no reader ever reads an older
  wording as his current one (kumbukumbu/memory#9). Rows of his that name
  a statement part (its root) follow the side his sign-off placed it on
  after a split (kumbukumbu/memory#8).
  """
  alias Oneiroi.Config
  alias Oneiroi.Seshat.Citations
  alias Oneiroi.Seshat.Library.EventPlace
  alias Oneiroi.Seshat.Library.EventView

  @label "The history as this reading reaches it"
  @names ~w(create alias)
  @observations ~w(first observe)
  # Markers that only steer the fold, never shown as history.
  @internal ~w(revised)

  @statement_label "His statement"
  @candidate_label "Quoted from his words, not confirmed by him"

  # `holds` are the parts a report holds out, by id, and an event
  # effect's hold (`%{reason, target, number}`, seshat/memory_reports#5),
  # which the event's own fold reads.
  def project(events, reachable, holds \\ []) do
    limits = for %{"op" => "narrow"} = e <- events, into: %{}, do: {e["part"], e["labels"]}
    {ids, event_holds} = Enum.split_with(holds, &is_binary/1)

    all =
      events
      |> placed()
      |> Enum.reject(&(&1["id"] in ids))
      |> Enum.map(&Map.put(&1, "labels", Map.get(limits, &1["id"], &1["labels"])))

    visible =
      all
      |> Enum.filter(reachable)
      |> close()
      |> placements(all)

    groups = groups(visible)

    docs =
      for {key, sides} <- groups, into: %{} do
        rows = Enum.filter(visible, &(&1["noun"] in sides))
        {key, document(key, sides, rows, event_holds)}
      end

    Enum.map(docs, fn {_, doc} -> Map.put(doc, :backlinks, backlinks(doc, docs)) end)
  end

  # A statement part he first wrote while two nouns were merged goes, with
  # every row naming it, to the side he signed off on (kumbukumbu/memory#8).
  defp placed(events) do
    sides = for %{"op" => "sign_side"} = e <- events, into: %{}, do: {e["statement"], e["side"]}

    if sides == %{}, do: events, else: Enum.map(events, &place(&1, sides))
  end

  defp place(%{"op" => "sign_side"} = e, _), do: e

  defp place(e, sides) do
    case Map.fetch(sides, e["statement"]) do
      {:ok, side} -> Map.put(e, "noun", side)
      :error -> e
    end
  end

  # Recompute after removing a name, a cited observation or a hidden merge.
  defp close(rows) do
    ids = MapSet.new(rows, & &1["id"])
    names = MapSet.new(Enum.filter(rows, &(&1["op"] in @names)), & &1["noun"])

    kept =
      Enum.filter(rows, fn e ->
        (is_nil(e["noun"]) or MapSet.member?(names, e["noun"])) and
          source_visible?(e["source"], ids) and
          Enum.all?(e["requires"] || [], &MapSet.member?(ids, &1)) and
          Enum.all?(e["links"] || [], &MapSet.member?(names, &1))
      end)

    if length(kept) == length(rows), do: kept, else: close(kept)
  end

  # The page a reading reads from the rows it reaches: a row whose name,
  # source or requirement is gone goes too, a mint whose holder it cannot
  # reach goes with the remaps, joins and proposals resting on it, then
  # what rests on those, until nothing more goes; and a pointer to a row
  # it cannot reach is dropped. The placement check reads the rows before
  # a placement through this same page, so the two never read different
  # records (kumbukumbu/memory#19).
  defp page(rows), do: rows |> close() |> settle() |> EventView.scrub()

  defp settle(rows) do
    next = rows |> EventView.unheld() |> close()
    if length(next) == length(rows), do: next, else: settle(next)
  end

  # In row order, a reader sees a placement only where the rows before it,
  # as their page read them then, resolve its words to the same
  # occurrences: earlier placements left out are gone with what requires
  # them, and the placement's own mints never count, so no mint counts
  # unless something the reader reaches held it first; acts recorded after
  # it never count. Where they do, its reason names the version as they
  # resolve it; otherwise it is left out, with what requires it
  # (kumbukumbu/memory#19). A reader who reaches every row before it needs
  # no check.
  defp placements(visible, all) do
    before = all |> Enum.with_index() |> Map.new(fn {r, i} -> {r["id"], i} end)

    visible
    |> Enum.with_index()
    |> Enum.reduce([], fn {r, i}, kept ->
      cond do
        r["op"] != "place" -> [r | kept]
        before[r["id"]] == i -> [Map.delete(r, "local_zone") | kept]
        true -> placement_seen(r, kept)
      end
    end)
    |> Enum.reverse()
    |> page()
  end

  defp placement_seen(place, kept) do
    {rows, mints} = seen_rows(place, Enum.reverse(kept))
    event = EventView.fold(rows, retired_at(rows), [])
    obs = Enum.find(rows, &(&1["id"] == place["part"])) || %{}
    zone = event.zone || place["local_zone"] || "Etc/UTC"
    placed = Enum.map(place["occurrences"] || [], &placed_key(event, mints, &1))

    case EventPlace.resolve(event, zone, place["reason"]["words"], obs["observed"]) do
      {:ok, entries, version} ->
        if EventPlace.keys(entries) == placed,
          do: [place |> Map.delete("local_zone") |> put_in(["reason", "version"], version) | kept],
          else: kept

      _ ->
        kept
    end
  end

  # The rows before the placement as the reader's page read them, without
  # the mints the placement itself wrote, on the placement's sides; and
  # every mint among them by its occurrence (kumbukumbu/memory#19).
  defp seen_rows(place, earlier) do
    rows =
      earlier
      |> Enum.reject(&(&1["op"] == "mint" and &1["for"] == place["id"]))
      |> page()

    sides =
      rows
      |> groups()
      |> Map.values()
      |> Enum.find([place["noun"]], &(place["noun"] in &1))

    mints = for %{"op" => "mint"} = r <- earlier, into: %{}, do: {r["occurrence"], r}
    {Enum.filter(rows, &(&1["noun"] in sides)), mints}
  end

  # What a placed occurrence is bound to: its mint's slot whenever that
  # mint is not in the fold.
  defp placed_key(event, mints, id) do
    case EventView.occurrence(event, id) do
      nil -> mints[id] && slot_key(mints[id]["slot"])
      occ -> EventView.key(occ)
    end
  end

  defp slot_key(%{"once" => true}), do: "once"
  defp slot_key(%{"version" => v, "start" => s}), do: "#{v}@#{s}"
  defp slot_key(_), do: nil

  defp retired_at(rows) do
    case Enum.reduce(rows, nil, &retire/2) do
      %{"op" => "retire"} = r -> r["recorded"]
      _ -> nil
    end
  end

  defp retire(%{"op" => op} = r, _) when op in ~w(retire restore), do: r
  defp retire(_, last), do: last

  defp source_visible?(source, ids) when is_binary(source) do
    not String.starts_with?(source, ~w(noun/ observation/ alias/ statement/ candidate/)) or
      MapSet.member?(ids, source)
  end

  defp source_visible?(_, _), do: true

  defp groups(rows) do
    names = for e <- rows, e["op"] in @names, into: %{}, do: {e["noun"], [e["noun"]]}

    Enum.reduce(rows, names, fn
      %{"op" => "merge", "noun" => a, "other" => b}, acc ->
        Map.put(Map.delete(acc, b), a, Map.fetch!(acc, a) ++ Map.fetch!(acc, b))

      %{"op" => "split", "noun" => a, "other" => b}, acc ->
        Map.merge(acc, %{a => [a], b => [b]})

      _, acc ->
        acc
    end)
  end

  defp document(key, sides, rows, event_holds) do
    names = Enum.filter(rows, &(&1["op"] in @names))
    main = Enum.find(names, &(&1["noun"] == key))
    observations = for e <- rows, e["op"] in @observations, do: mark(e, rows)
    full = Enum.any?(rows, &(&1["op"] == "grow"))

    kind =
      Enum.reduce(rows, main["kind"], fn
        %{"op" => "kind", "noun" => ^key, "kind" => k}, _ -> k
        _, k -> k
      end)

    retired =
      Enum.reduce(rows, false, fn
        %{"op" => "retire"}, _ -> true
        %{"op" => "restore"}, _ -> false
        _, r -> r
      end)

    %{
      noun: key,
      sides: sides,
      name: main["text"],
      kind: kind,
      names: names,
      aliases: names -- [main],
      observations: observations,
      statement: statement(rows),
      statement_versions: for(e <- rows, e["op"] == "state", do: e),
      candidates: candidates(rows),
      offers: offers(rows),
      wordings: wordings(rows),
      placements: side_placements(rows),
      full: full,
      retired: retired,
      summary: summary(rows),
      history_label: @label,
      history: Enum.reject(rows, &(&1["op"] in @internal)),
      growth_offered:
        not (full or retired) and
          days(observations) >= growth_days()
    }
    |> event(kind, rows, retired, event_holds)
  end

  # An event's record beside its document (kumbukumbu/memory#12 to #20).
  defp event(doc, "event", rows, retired, holds) do
    retired_at =
      if retired,
        do: rows |> Enum.filter(&(&1["op"] == "retire")) |> List.last() |> Map.get("recorded")

    Map.put(doc, :event, EventView.fold(rows, retired_at, holds))
  end

  defp event(doc, _kind, _rows, _retired, _holds), do: doc

  @doc """
  His current statement parts among `rows`, in their order: each part's
  latest version a reader can reach that no reachable marker says was
  replaced, and whose part he has not withdrawn.
  """
  def statement(rows) do
    replaced = for e <- rows, e["op"] in ~w(revised withdraw), into: MapSet.new(), do: e["part"]
    withdrawn = for e <- rows, e["op"] == "withdraw", into: MapSet.new(), do: e["statement"]

    rows
    |> Enum.filter(&(&1["op"] == "state"))
    |> Enum.reject(
      &(MapSet.member?(replaced, &1["id"]) or MapSet.member?(withdrawn, &1["statement"]))
    )
    |> Enum.sort_by(&{&1["order"] || 1_000_000, &1["recorded"]})
    |> Enum.map(&Map.put(&1, "label", @statement_label))
  end

  defp candidates(rows) do
    answers =
      for e <- rows, e["op"] in ~w(confirm rewrite dismiss), into: %{}, do: {e["part"], e}

    # An event's candidate placement carries what it considered; his
    # quoted candidate never does (kumbukumbu/memory#5, #19).
    for e <- rows, e["op"] == "candidate", not is_map_key(e, "considered") do
      case answers[e["id"]] do
        nil ->
          Map.merge(e, %{"state" => "live", "label" => @candidate_label})

        %{"op" => "confirm"} = a ->
          Map.merge(e, %{
            "state" => "confirmed",
            "label" => "Confirmed by him",
            "answered" => a["recorded"]
          })

        %{"op" => "rewrite"} = a ->
          Map.merge(e, %{
            "state" => "rewritten",
            "label" => "Rewritten by him",
            "answered" => a["recorded"]
          })

        %{"op" => "dismiss"} = a ->
          Map.merge(e, %{
            "state" => "dismissed",
            "label" => "Dismissed by him",
            "answered" => a["recorded"]
          })
      end
    end
  end

  defp offers(rows) do
    answers = for e <- rows, e["op"] in ~w(adopt decline_offer), into: %{}, do: {e["part"], e}

    for e <- rows, e["op"] == "observe", e["offer"] == true do
      state =
        case answers[e["id"]] do
          nil -> "offered"
          %{"op" => "adopt"} -> "adopted"
          _ -> "declined"
        end

      Map.put(e, "state", state)
    end
  end

  defp wordings(rows) do
    answers = for e <- rows, e["op"] == "answer_wording", into: %{}, do: {e["part"], e}

    for e <- rows, e["op"] == "propose_wording" do
      state =
        case answers[e["id"]] do
          nil -> "open"
          %{"accept" => true} -> "accepted"
          _ -> "declined"
        end

      Map.put(e, "state", state)
    end
  end

  defp side_placements(rows) do
    signed = for e <- rows, e["op"] == "sign_side", into: %{}, do: {e["statement"], e}

    for e <- rows, e["op"] == "propose_side" do
      case signed[e["statement"]] do
        nil -> Map.put(e, "state", "open")
        s -> Map.merge(e, %{"state" => "signed", "signed_side" => s["side"]})
      end
    end
  end

  defp mark(e, rows) do
    Enum.reduce(rows, e, fn row, acc ->
      cond do
        row["supersedes"] == e["id"] -> Map.put(acc, "superseded_by", row["id"])
        row["disagrees"] == e["id"] -> Map.put(acc, "disagreement", row["id"])
        true -> acc
      end
    end)
  end

  defp summary(rows) do
    case Enum.find(Enum.reverse(rows), &(&1["op"] == "summary")) do
      nil -> nil
      row -> Map.put(row, "label", "Her current reading")
    end
  end

  def growth_days,
    do: Config.fetch!(:kumbukumbu, :noun_growth_days) || Config.fetch!(:ethos, :portrait_days)

  defp days(rows), do: rows |> MapSet.new(&String.slice(&1["observed"], 0, 10)) |> MapSet.size()

  # An observation or a current statement part citing a noun lists it back
  # (kumbukumbu#210, kumbukumbu/memory#5).
  defp backlinks(doc, docs) do
    for {key, other} <- docs,
        row <- other.observations ++ other.statement,
        Enum.any?(row["links"] || [], &(&1 in doc.sides)),
        do: %{noun: key, observation: row["id"]}
  end

  @doc "The nouns a text cites (kumbukumbu#210)."
  def cited(text) when is_binary(text),
    do: for(%{kind: "noun", ref: ref} <- Citations.extract(text), do: "noun/" <> ref)

  def cited(_), do: []

  def find(docs, "portraits/" <> _ = ref) do
    Enum.find(docs, fn d ->
      Enum.any?(d.names, &(&1["portrait"] in [ref, ref <> ".md"]))
    end)
  end

  def find(docs, ref) do
    Enum.find(docs, fn d ->
      ref in d.sides or
        Enum.any?(
          d.names ++ d.observations ++ d.statement_versions ++ d.candidates,
          &(&1["id"] == ref or &1["statement"] == ref)
        )
    end)
  end

  @doc """
  The parts matching `query`, each naming which kind of words matched
  (kumbukumbu#212, kumbukumbu/memory#10): a name, an alias, her
  observation or summary, his statement or a quoted candidate. A dismissed
  candidate no longer comes back as a live one.
  """
  def matches(docs, query) do
    q = String.downcase(query)

    for doc <- docs,
        not doc.retired,
        part <-
          doc.names ++
            doc.observations ++
            List.wrap(doc.summary) ++
            doc.statement ++ Enum.filter(doc.candidates, &(&1["state"] == "live")),
        String.contains?(String.downcase(part["text"] || ""), q) or q in (part["links"] || []),
        do: %{noun: doc.noun, name: doc.name, match: part, words: words(doc, part)}
  end

  @doc "Which kind of words a matched part is (kumbukumbu/memory#10)."
  def words(doc, %{"op" => "create", "noun" => noun}) when noun == doc.noun, do: "name"
  def words(_doc, %{"op" => op}) when op in @names, do: "alias"
  def words(_doc, %{"op" => "state"}), do: "his statement"
  def words(_doc, %{"op" => "candidate"}), do: "a quoted candidate, not confirmed by him"
  def words(_doc, %{"op" => "summary"}), do: "her summary"
  def words(_doc, _part), do: "her observation"
end

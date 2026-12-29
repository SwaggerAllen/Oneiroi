defmodule Oneiroi.Seshat.Citations.RecordTargets do
  @moduledoc """
  Memory's records port, answered here (kumbukumbu#127): whether a row
  a tag or a revision targets exists, for the taggable kinds memory does
  not own. The library already resolves each of them for a citation, so
  it answers the same way: a document by its path, a journal day or row
  by `<day>` or `<day>/<n>`, and the other systems' rows as a citation
  of them resolves (`Oneiroi.Seshat.Citations`).
  """

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Ref
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Citations.HouseholdPort
  alias Oneiroi.Seshat.Citations.LibraryPort
  alias Oneiroi.Seshat.Citations.PathHistory
  alias Oneiroi.Seshat.Citations.Service
  alias Oneiroi.Seshat.Kinds
  alias Oneiroi.Seshat.Tables
  defp library, do: LibraryPort.impl()
  defp household, do: HouseholdPort.impl()

  def history(id, targets) do
    documents =
      for target <- targets,
          [kind, name] <- [String.split(target, "/", parts: 2)],
          kind not in ~w(journal scenes) and kind not in Ref.record_kinds(),
          do: {target, Ref.document_path(kind, name)}

    for {target, path} <- documents,
        [_ | _] = intervals <- [PathHistory.intervals(id, path)],
        into: %{},
        do: {target, intervals}
  end

  @doc """
  `metadata/2` for many targets at once, keyed by target. Bookmarks, the
  kind a turn names most, are read in one batch rather than one by one
  (kumbukumbu#198's budget); every other kind as `metadata/2` reads it.
  """
  #
  # The database's reads share one transaction (apsu#69); the targets
  # answered from the repository (the noun book, a pinned document's
  # history), which reads over HTTP, are read before it opens and never
  # inside it, and the noun book is read once for all of them.
  def metadata_many(id, targets) do
    targets = Enum.uniq(targets)

    houses = Enum.filter(targets, &String.starts_with?(&1, "house/"))
    house_meta = if houses == [], do: %{}, else: household().unit_metadata(id, houses)

    numbers =
      for "bookmark/" <> n = t <- targets,
          {number, ""} <- [Integer.parse(n)],
          number > 0 and number <= 2_147_483_647,
          into: %{},
          do: {t, number}

    {repository, database} =
      targets
      |> Enum.reject(&(Map.has_key?(numbers, &1) or String.starts_with?(&1, "house/")))
      |> Enum.split_with(&repository?/1)

    # Pinned documents are placed together (seshat#197): her kinds read
    # once, the log once and each path's history once, outside the
    # transaction; where each lineage is now is read inside it.
    {pinned, repository} = Enum.split_with(repository, &pinned?/1)
    placed = pinned_lineages(id, pinned)

    nouns = named_nouns(id, repository)
    outside = Map.new(repository, &{&1, repository_metadata(id, &1, nouns)})

    # Journal rows, scenes, letters and positions are read a kind a
    # statement, their source turns' labels in one more: one read per
    # target was a turn's every considered record read one by one.
    {batched, single} = Enum.split_with(database, &batched?/1)

    inside =
      Scope.batch(fn ->
        marks = bookmarks_metadata(id, Map.values(numbers))
        rows = Map.new(numbers, fn {t, n} -> {t, Map.get(marks, n)} end)
        rows = Map.merge(rows, records_metadata(id, batched))
        rows = Map.merge(rows, pinned_metadata_many(id, placed))
        Enum.into(single, rows, &{&1, metadata(id, &1)})
      end)

    Map.new(targets, fn t ->
      cond do
        is_map_key(house_meta, t) -> {t, house_meta[t]}
        is_map_key(outside, t) -> {t, outside[t]}
        true -> {t, Map.get(inside, t)}
      end
    end)
  end

  @nouns ~w(noun observation alias summary statement candidate)

  defp batched?(target),
    do: match?([kind, _] when kind in ~w(journal scenes letter position), split(target))

  defp split(target), do: String.split(target, "/", parts: 2)

  # The same answers as `metadata/2` gives each target, read a kind at a
  # time.
  defp records_metadata(_id, []), do: %{}

  defp records_metadata(id, targets) do
    parsed = for t <- targets, key = record_key(t), into: %{}, do: {t, key}
    wanted = fn kind -> for {_, {^kind, k}} <- parsed, uniq: true, do: k end

    journal = Scope.resident(id, fn -> Tables.journal_entries_at(id, wanted.("journal")) end)
    scenes = Scope.resident(id, fn -> Tables.scenes_at(id, wanted.("scenes")) end)
    letters = Kumbukumbu.letters_numbered(id, wanted.("letter"))
    letters = Kumbukumbu.with_derived(id, "letter", letters, & &1.number)
    own = Kumbukumbu.letters_labels(id, letters)
    positions = if wanted.("position") == [], do: [], else: Oneiroi.Eunomia.positions(id)

    origins =
      Kumbukumbu.common_recall_labels(
        id,
        Enum.map(journal, & &1.turn_ref) ++
          Enum.map(letters, & &1.turn_ref) ++ Enum.map(positions, & &1.turn_ref)
      )

    ranges = Kumbukumbu.common_recall_scene_labels(id, scenes)

    found =
      Map.merge(
        Map.new(journal, &{{"journal", {&1.day, &1.number}}, journal_meta(&1, origins)}),
        Map.new(scenes, &{{"scenes", {&1.day, &1.number}}, scene_meta(&1, ranges)})
      )
      |> Map.merge(Map.new(letters, &{{"letter", &1.number}, letter_meta(&1, own, origins)}))
      |> Map.merge(
        Map.new(positions, &{{"position", to_string(&1.number)}, position_meta(&1, origins)})
      )

    Map.new(targets, fn t -> {t, parsed[t] && found[parsed[t]]} end)
  end

  defp record_key(target) do
    case split(target) do
      [kind, ref] when kind in ~w(journal scenes) ->
        with [day, n] <- String.split(ref, "/"),
             {number, ""} <- Integer.parse(n),
             do: {kind, {day, number}},
             else: (_ -> nil)

      ["letter", n] ->
        case Integer.parse(n) do
          {number, ""} when number > 0 and number <= 2_147_483_647 -> {"letter", number}
          _ -> nil
        end

      ["position", n] ->
        {"position", n}
    end
  end

  defp journal_meta(r, origins),
    do: %{labels: inherited_from(r.labels, origins[r.turn_ref]), revision: to_string(r.at)}

  defp scene_meta(s, ranges),
    do: %{labels: ranges[{s.from_turn, s.to_turn}], revision: to_string(s.at)}

  defp letter_meta(l, own, origins) do
    meta = %{
      labels: inherited_from(own[l.number], origins[l.turn_ref]),
      revision: to_string(l.sent_at)
    }

    if l.sealed, do: Map.put(meta, :sealed, true), else: meta
  end

  defp position_meta(p, origins),
    do: %{labels: origins[p.turn_ref], revision: to_string(p.taken_at)}

  defp inherited_from([], _), do: []
  defp inherited_from(nil, _), do: []
  defp inherited_from(labels, origins), do: Enum.uniq(labels ++ List.wrap(origins))

  # A target whose metadata reads the repository: a noun-book part, or
  # a document pinned at a commit.
  defp repository?(target) do
    case String.split(target, "/", parts: 2) do
      [kind, ref] -> kind in @nouns or String.contains?(ref, "@")
      _ -> false
    end
  end

  # A document target pinned at a commit, as `metadata/3`'s last clause
  # reads it: no kind with a clause of its own.
  @own_clauses ~w(journal scenes letter self_letter bookmark transcript position state)

  defp pinned?(target) do
    case split(target) do
      ["lineage:" <> _, _] ->
        false

      [kind, ref] ->
        kind not in @own_clauses and kind not in @nouns and String.contains?(ref, "@")

      _ ->
        false
    end
  end

  # Each pinned target's kind, path and pin, and the lineage that held
  # the path at the pin; read from the repository, so never inside a
  # transaction. A target whose kind she has not, or a record kind's,
  # answers nil as `metadata/3` does.
  defp pinned_lineages(_id, []), do: []

  defp pinned_lineages(id, targets) do
    kinds = id |> Kinds.all() |> MapSet.new(& &1.kind)
    records = Ref.record_kinds()

    parsed =
      for target <- targets,
          [kind, ref] = split(target),
          [name, pin] = String.split(ref, "@", parts: 2) do
        cond do
          kind in records or kind not in kinds ->
            {target, :none}

          Regex.match?(~r/\A[0-9a-f]{7,40}\z/, pin) ->
            {target, {Ref.document_path(kind, name), pin}}

          true ->
            {target, :unpinned}
        end
      end

    lineages = PathHistory.lineage_at_many(id, for({_, {_, _} = pair} <- parsed, do: pair))

    Enum.map(parsed, fn
      {target, {_path, pin} = pair} -> {target, {pin, lineages[pair]}}
      other -> other
    end)
  end

  # The same answers `pinned_metadata/3` gives, from the lineages placed.
  defp pinned_metadata_many(id, placed) do
    Map.new(placed, fn
      {target, :none} ->
        {target, nil}

      {target, {pin, {:ok, lineage}}} ->
        with {:held, current} <- PathHistory.now(id, lineage),
             %{lineage: ^lineage} = meta <- document_metadata(id, current) do
          {target, Map.put(meta, :pin, pin)}
        else
          _ -> {target, %{labels: []}}
        end

      {target, _unplaced} ->
        {target, %{labels: []}}
    end)
  end

  defp noun?(target),
    do: match?([kind, _] when kind in @nouns, String.split(target, "/", parts: 2))

  # The noun parts named, read with what they depend on (seshat/library#2).
  defp named_nouns(id, repository) do
    case Enum.filter(repository, &noun?/1) do
      [] -> nil
      named -> elem(library().noun_book_named(id, :resident, :outside, named, false), 0)
    end
  end

  defp repository_metadata(id, target, nouns) do
    case String.split(target, "/", parts: 2) do
      [kind, ref] when kind in @nouns -> noun_metadata(nouns, kind, ref)
      _ -> metadata(id, target)
    end
  end

  defp bookmarks_metadata(_id, []), do: %{}

  defp bookmarks_metadata(id, numbers) do
    rows = Kumbukumbu.bookmark_identities(id, numbers)
    anchors = Kumbukumbu.common_recall_labels(id, for(b <- rows, not b.private, do: b.anchor_ref))

    # A bookmark's own kept labels only where its anchor turn says nothing.
    kept =
      Kumbukumbu.bookmark_labels(
        id,
        for(b <- rows, not b.private, is_nil(anchors[b.anchor_ref]), do: b.number)
      )

    Map.new(rows, &{&1.number, bookmark_metadata(&1, anchors, kept)})
  end

  defp bookmark_metadata(%{private: true}, _, _), do: %{labels: [%{"kind" => "private"}]}

  defp bookmark_metadata(b, anchors, kept) do
    %{
      labels: anchors[b.anchor_ref] || kept[b.number],
      revision: to_string(b.weighed_at || b.created_at),
      pinned: not is_nil(b.pinned_at),
      anchor: b.anchor_ref,
      turns_back: b.turns_back
    }
  end

  # Internal ledger key only. Resolve by identity even after a different
  # document acquires the original name.
  def metadata(id, "lineage:" <> lineage) do
    with {:ok, uuid} <- Ecto.UUID.cast(lineage),
         {:held, path} <- PathHistory.now(id, uuid),
         %{lineage: ^uuid} = meta <- document_metadata(id, path) do
      meta
    else
      _ -> %{labels: []}
    end
  end

  def metadata(id, "house/" <> _ = target), do: household().unit_metadata(id, [target])[target]

  def metadata(id, target) do
    case String.split(target, "/", parts: 2) do
      [kind, ref] -> metadata(id, kind, ref)
      _ -> nil
    end
  end

  defp metadata(id, kind, ref) when kind in @nouns do
    {docs, _} = library().noun_book_named(id, :resident, :outside, [kind <> "/" <> ref], false)
    noun_metadata(docs, kind, ref)
  end

  defp metadata(id, kind, ref) when kind in ~w(journal scenes) do
    with [day, n] <- String.split(ref, "/"),
         {number, ""} <- Integer.parse(n),
         rows = Scope.resident(id, fn -> day_rows(kind, day) end),
         %{} = row <- Enum.find(rows, &(&1.number == number)) do
      %{labels: row_labels(id, kind, row), revision: to_string(row.at)}
    else
      _ -> nil
    end
  end

  defp metadata(id, kind, n) when kind in ~w(letter self_letter bookmark) do
    case Integer.parse(n) do
      {number, ""} when number > 0 and number <= 2_147_483_647 -> numbered(id, kind, number)
      _ -> nil
    end
  end

  defp metadata(id, "transcript", ref) do
    with [session, turn] <- String.split(ref, "/", parts: 2),
         turn when is_binary(turn) <- turn_ref(id, session, turn),
         messages = Kumbukumbu.turn_messages(id, turn),
         [_ | _] <- Enum.filter(messages, &(&1.session_key == session)) do
      %{
        target: "transcript/#{session}/#{turn}",
        labels: Kumbukumbu.common_recall_labels(id, [turn])[turn],
        revision: turn
      }
    else
      _ -> nil
    end
  end

  defp metadata(id, "position", number) do
    position = Enum.find(Oneiroi.Eunomia.positions(id), &(to_string(&1.number) == number))

    if position do
      %{
        labels: Kumbukumbu.common_recall_labels(id, [position.turn_ref])[position.turn_ref],
        revision: to_string(position.taken_at)
      }
    end
  end

  defp metadata(id, "state", key) do
    line = Enum.find(AgathosDaimon.state_lines(id), &(&1.key == key))

    if line,
      do: %{revision: to_string(line.verified_at)}
  end

  defp metadata(id, kind, ref) do
    if kind not in Ref.record_kinds() and Kinds.named(id, kind) do
      case String.split(ref, "@", parts: 2) do
        [name, pin] -> pinned_metadata(id, Ref.document_path(kind, name), pin)
        [name] -> document_metadata(id, Ref.document_path(kind, name))
      end
    end
  end

  defp noun_metadata(docs, kind, ref) do
    for doc <- docs, part <- doc.history, part["id"] == kind <> "/" <> ref do
      %{labels: part["labels"], revision: part["recorded"], kind: doc.kind}
    end
    |> List.first()
  end

  defp turn_ref(id, key, segment) do
    case Integer.parse(segment) do
      {number, ""} when number > 0 and number < 9_223_372_036_854_775_808 ->
        Kumbukumbu.turn_of_sequence({:resident, id}, key, number)

      _ ->
        segment
    end
  end

  defp pinned_metadata(id, path, pin) do
    with true <- Regex.match?(~r/\A[0-9a-f]{7,40}\z/, pin),
         {:ok, lineage} <- PathHistory.lineage_at(id, path, pin),
         {:held, current} <- PathHistory.now(id, lineage),
         %{lineage: ^lineage} = meta <- document_metadata(id, current) do
      Map.put(meta, :pin, pin)
    else
      _ -> %{labels: []}
    end
  end

  defp document_metadata(id, path) do
    current = Scope.resident(id, fn -> Tables.document(path) end)
    doc = current || moved(id, path)

    if doc do
      ref =
        doc.path |> String.replace_prefix(doc.kind <> "/", "") |> String.replace_suffix(".md", "")

      %{
        target: "#{doc.kind}/#{ref}",
        lineage: doc.lineage,
        revision: doc.hash,
        labels: document_labels(doc)
      }
    end
  end

  defp moved(id, path) do
    with %{lineage: lineage} <- List.last(PathHistory.intervals(id, path)),
         {:held, current} <- PathHistory.now(id, lineage) do
      Scope.resident(id, fn -> Tables.document(current) end)
    else
      _ -> nil
    end
  end

  defp document_labels(%{classified_at: nil}), do: []
  defp document_labels(%{class_domain: nil, class_person: nil}), do: [%{"kind" => "common_room"}]
  defp document_labels(doc), do: [%{"person" => doc.class_person, "domain" => doc.class_domain}]

  defp day_rows("journal", day), do: Tables.journal_entries(day)
  defp day_rows("scenes", day), do: Tables.scenes(day)

  defp row_labels(id, "scenes", s),
    do: Kumbukumbu.common_recall_scene_labels(id, [s])[{s.from_turn, s.to_turn}]

  defp row_labels(id, "journal", r), do: inherited(id, r.labels, r.turn_ref)

  defp inherited(_id, [], _), do: []
  defp inherited(_id, nil, _), do: []

  defp inherited(id, labels, turn),
    do: Enum.uniq(labels ++ List.wrap(Kumbukumbu.common_recall_labels(id, [turn])[turn]))

  defp numbered(id, "letter", n) do
    case Kumbukumbu.letter(id, n) do
      nil ->
        nil

      l ->
        # Her dyad's labels as the letter tools read them (kumbukumbu#101,
        # #133); a seal is said apart, since it decides who reads the
        # letter, not which domain it is in (kumbukumbu#93).
        [l] = Kumbukumbu.with_derived(id, "letter", [l], & &1.number)

        meta = %{
          labels: inherited(id, Kumbukumbu.letter_labels(id, l), l.turn_ref),
          revision: to_string(l.sent_at)
        }

        if l.sealed, do: Map.put(meta, :sealed, true), else: meta
    end
  end

  defp numbered(id, "self_letter", n) do
    l = Enum.find(AgathosDaimon.self_letters(id), &(&1.number == n))

    if l,
      do: %{labels: inherited(id, l.labels, l.turn_ref), revision: to_string(l.written_at)}
  end

  defp numbered(id, "bookmark", n) do
    case Kumbukumbu.witness_bookmark(id, n) do
      {:ok, %{private: true}, _} ->
        %{labels: [%{"kind" => "private"}]}

      {:ok, b, _} ->
        bookmark_metadata(
          b,
          Kumbukumbu.common_recall_labels(id, [b.anchor_ref]),
          Kumbukumbu.bookmark_labels(id, [n])
        )

      _ ->
        nil
    end
  end

  @doc "`:ok` when the row exists for the resident, `:absent` when it does not."
  @spec exists(String.t(), String.t(), String.t()) :: :ok | :absent
  def exists(resident_id, "document", path) do
    case Scope.resident(resident_id, fn -> Tables.document(path) end) do
      %{missing_at: nil} -> :ok
      _absent -> :absent
    end
  end

  def exists(resident_id, "journal", ref) do
    entries = fn day -> Scope.resident(resident_id, fn -> Tables.journal_entries(day) end) end

    case String.split(ref, "/") do
      [day] ->
        if entries.(day) != [], do: :ok, else: :absent

      [day, n] ->
        with {number, ""} <- Integer.parse(n),
             %{} <- Enum.find(entries.(day), &(&1.number == number)) do
          :ok
        else
          _absent -> :absent
        end

      _other ->
        :absent
    end
  end

  def exists(resident_id, kind, id) do
    if Service.resolves?(resident_id, kind, id), do: :ok, else: :absent
  end
end

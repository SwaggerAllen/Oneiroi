defmodule Oneiroi.Brain.Plugins.RecallRecords do
  @moduledoc """
  The records recall reads (kumbukumbu/retrieval#5): journal rows,
  scenes, positions and open letters, each kind built into the candidate
  default context scores, with its words and its labels, by one builder
  per kind. A turn reads only the ones some evidence named and its
  admission lets in, a kind a statement, each labelled and checked in
  the statement that reads it (`admitted/2`); the record-chunk worker
  reads every one of them, off the turn
  (`Oneiroi.Brain.Plugins.Recall.embeddable/1`), and no admission.
  """

  alias Oneiroi.Eunomia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Retrieval.CommonRecall.Candidate
  alias Oneiroi.Seshat

  @epoch ~U[1970-01-01 00:00:00Z]

  @doc """
  The records `by_kind` names (`"journal"`, `"scenes"`, `"position"`
  and `"letter"`, each to its citations) that the turn's admission lets
  in (kumbukumbu/retrieval#5), as candidates: each kind read in one
  statement that labels its rows and checks them against the room, so
  none refused is read. `reading` is the turn's: `id`, `admission`,
  `today` and `locked`.
  """
  def admitted(reading, by_kind) do
    %{id: id, admission: admission, today: today, locked: locked} = reading
    locked = Enum.to_list(locked)
    pairs = fn kind -> for c <- by_kind[kind] || [], p = pair(c), do: p end
    numbers = fn kind -> for c <- by_kind[kind] || [], n = number(c), do: n end
    read = &Kumbukumbu.common_recall_admitted(id, &1, &2, admission)

    journal =
      for r <- read.(:journal, Seshat.journal_recall_query(id, pairs.("journal"), today, locked)),
          do: journal_candidate(r, r.labels)

    scenes =
      scene_candidates(id, read.(:range, Seshat.scenes_recall_query(id, pairs.("scenes"), today)))

    positions =
      for p <- read.(:turn, Eunomia.positions_recall_query(id, numbers.("position"))),
          do: candidate("position", p.number, p.statement, p.labels, p.taken_at)

    letters =
      for l <- read.(:letter, Kumbukumbu.letters_recall_query(id, numbers.("letter"), locked)),
          do: candidate("letter", l.number, l.text, l.labels, l.sent_at)

    journal ++ scenes ++ positions ++ letters
  end

  defp pair(citation) do
    with [_, day, n] <- String.split(citation, "/"),
         {number, ""} <- Integer.parse(n),
         do: {day, number},
         else: (_ -> nil)
  end

  defp number(citation) do
    with [_, n] <- String.split(citation, "/"),
         {number, ""} <- Integer.parse(n),
         do: number,
         else: (_ -> nil)
  end

  # The scenes that add something beyond their turns, each with the
  # labels its range gave it.
  defp scene_candidates(_id, []), do: []

  defp scene_candidates(id, scenes) do
    facts = Kumbukumbu.scene_facts_for_scenes(id, scenes)

    for s <- scenes,
        f = facts[Kumbukumbu.scene_facts_owner(s)],
        f && adds_information?(s, f),
        do: scene_candidate(s, s.labels)
  end

  @doc """
  Prior plan, note, todo and wrap rows before `today`, none of a locked
  session, every one, for the record-chunk worker.
  """
  def journal(id, today, locked, :all) do
    entries = Seshat.journal_entries_since(id, @epoch)
    rows = Kumbukumbu.memory_with_derived(id, "journal", entries, &"#{&1.day}/#{&1.number}")
    origins = Kumbukumbu.common_recall_labels(id, Enum.map(rows, & &1.turn_ref))

    for r <- rows,
        r.day < today,
        r.kind in ~w(plan note todo wrap),
        not MapSet.member?(locked, r.session_key),
        do: journal_candidate(r, inherited(r.labels, origins[r.turn_ref]))
  end

  defp journal_candidate(r, labels) do
    status = if r.done_at, do: "done", else: r.kind

    candidate(
      "journal",
      "#{r.day}/#{r.number}",
      "#{status} — #{r.text}",
      labels,
      r.done_at || r.at
    )
  end

  @doc """
  Scenes up to `today` that add something beyond their turns, each with
  its derived labels (kumbukumbu#240), every one, for the worker.
  """
  def scenes(id, today, :all) do
    scenes = Seshat.scenes(id, "1970-01-01", today) |> Enum.flat_map(& &1.scenes)
    facts = Kumbukumbu.scene_facts_for_scenes(id, scenes)

    for s <- scenes,
        f = facts[Kumbukumbu.scene_facts_owner(s)],
        [_ | _] = labels <- [f && f.labels],
        adds_information?(s, f),
        do: scene_candidate(s, labels)
  end

  defp scene_candidate(s, labels) do
    people = Enum.join(s.people || [], ", ")
    text = "#{s.title} #{s.from_turn}–#{s.to_turn} #{people} #{s.mood} #{s.summary}"

    revision =
      Enum.max(Enum.reject([s.mood_corrected_at, s.corrected_at, s.at], &is_nil/1), DateTime)

    row = candidate("scenes", "#{s.day}/#{s.number}", text, labels, revision)
    links = for person <- s.people || [], do: %{origin: "people", person: person, path: []}
    %{row | evidence: links}
  end

  # A structured annotation or a new summary adds information. Repeating a
  # passage verbatim, including with different punctuation, does not: a
  # reordered quotation or a splice across messages adds no new concepts
  # when every term of the summary is a word of the range, which the
  # derived check holds (kumbukumbu#240).
  defp adds_information?(s, facts),
    do: Kumbukumbu.scene_facts_normalize(s.summary) != "" and not facts.restated

  @doc "Her held positions, every one, for the worker."
  def positions(id, :all) do
    positions = Eunomia.held_positions(id)

    labels = Kumbukumbu.common_recall_labels(id, Enum.map(positions, & &1.turn_ref))

    for p <- positions,
        do: candidate("position", p.number, p.statement, labels[p.turn_ref], p.taken_at)
  end

  @doc "Her open letters, none sealed and none of a locked session, every one, for the worker."
  def letters(id, locked, :all) do
    letters = Kumbukumbu.with_derived(id, "letter", Kumbukumbu.letters(id), & &1.number)
    origins = Kumbukumbu.common_recall_labels(id, Enum.map(letters, & &1.turn_ref))
    kept = for l <- letters, not l.sealed, not MapSet.member?(locked, l.from_session), do: l
    own = Kumbukumbu.letters_labels(id, kept)

    for l <- kept do
      candidate(
        "letter",
        l.number,
        l.text,
        inherited(own[l.number], origins[l.turn_ref]),
        l.sent_at
      )
    end
  end

  defp inherited(nil, _), do: nil
  defp inherited(labels, nil), do: labels
  defp inherited(labels, origins), do: Enum.uniq(labels ++ origins)

  @doc """
  A candidate of `kind` at `ref` with its words, labels and revision:
  the one builder of a record's candidate. A record not yet classified
  keeps no labels where they are kept (none in its row, none derived, a
  turn with no messages); its candidate carries an empty list, never
  none, as a house unit's does, so every reader of a candidate's labels
  reads a list.
  """
  def candidate(kind, ref, text, labels, revision) do
    %Candidate{
      kind: kind,
      citation: "#{kind}/#{ref}",
      excerpt: String.slice(text, 0, 480),
      source: text,
      words: text,
      labels: listed(labels),
      revision: to_string(revision)
    }
  end

  @doc "A candidate's labels as it carries them: a list, empty for an unclassified record."
  def listed(labels) when is_list(labels), do: labels
  def listed(nil), do: []
end

defmodule Oneiroi.Brain.Plugins.RecallRecords do
  @moduledoc """
  The records recall reads (kumbukumbu/retrieval#5): journal rows,
  scenes, positions and open letters, each kind built into the candidate
  default context scores, with its words and its labels, by one builder
  per kind. A turn reads only the ones some evidence named, a kind a
  statement; the record-chunk worker reads every one of them, off the
  turn (`Oneiroi.Brain.Plugins.Recall.embeddable/1`). Admission is the
  caller's: these say what a record is, never whether it may be shown.
  """

  alias Oneiroi.Eunomia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Retrieval.CommonRecall.Candidate
  alias Oneiroi.Seshat

  @epoch ~U[1970-01-01 00:00:00Z]

  @doc """
  Prior plan, note, todo and wrap rows before `today`, none of a locked
  session: every one (`:all`) or those at the `{day, number}` pairs.
  """
  def journal(_id, _today, _locked, []), do: []

  def journal(id, today, locked, only) do
    entries =
      if only == :all,
        do: Seshat.journal_entries_since(id, @epoch),
        else: Seshat.journal_entries_at(id, only)

    rows = Kumbukumbu.memory_with_derived(id, "journal", entries, &"#{&1.day}/#{&1.number}")
    origins = Kumbukumbu.common_recall_labels(id, Enum.map(rows, & &1.turn_ref))

    for r <- rows,
        r.day < today,
        r.kind in ~w(plan note todo wrap),
        not MapSet.member?(locked, r.session_key) do
      status = if r.done_at, do: "done", else: r.kind

      candidate(
        "journal",
        "#{r.day}/#{r.number}",
        "#{status} — #{r.text}",
        inherited(r.labels, origins[r.turn_ref]),
        r.done_at || r.at
      )
    end
  end

  @doc """
  Scenes up to `today` that add something beyond their turns, each with
  its derived labels (kumbukumbu#240): every one or those at the pairs.
  """
  def scenes(_id, _today, []), do: []

  def scenes(id, today, only) do
    scenes =
      if only == :all,
        do: Seshat.scenes(id, "1970-01-01", today) |> Enum.flat_map(& &1.scenes),
        else: Enum.filter(Seshat.scenes_at(id, only), &(&1.day <= today))

    facts = Kumbukumbu.scene_facts_for_scenes(id, scenes)

    for s <- scenes,
        f = facts[Kumbukumbu.scene_facts_owner(s)],
        [_ | _] = labels <- [f && f.labels],
        adds_information?(s, f) do
      people = Enum.join(s.people || [], ", ")
      text = "#{s.title} #{s.from_turn}–#{s.to_turn} #{people} #{s.mood} #{s.summary}"

      revision =
        Enum.max(Enum.reject([s.mood_corrected_at, s.corrected_at, s.at], &is_nil/1), DateTime)

      row = candidate("scenes", "#{s.day}/#{s.number}", text, labels, revision)
      links = for person <- s.people || [], do: %{origin: "people", person: person, path: []}
      %{row | evidence: links}
    end
  end

  # A structured annotation or a new summary adds information. Repeating a
  # passage verbatim, including with different punctuation, does not: a
  # reordered quotation or a splice across messages adds no new concepts
  # when every term of the summary is a word of the range, which the
  # derived check holds (kumbukumbu#240).
  defp adds_information?(s, facts),
    do: Kumbukumbu.scene_facts_normalize(s.summary) != "" and not facts.restated

  @doc "Her held positions: every one or those numbered."
  def positions(_id, []), do: []

  def positions(id, only) do
    positions =
      if only == :all, do: Eunomia.held_positions(id), else: Eunomia.held_positions(id, only)

    labels = Kumbukumbu.common_recall_labels(id, Enum.map(positions, & &1.turn_ref))

    for p <- positions,
        do: candidate("position", p.number, p.statement, labels[p.turn_ref], p.taken_at)
  end

  @doc "Her open letters, none sealed and none of a locked session: every one or those numbered."
  def letters(_id, _locked, []), do: []

  def letters(id, locked, only) do
    read =
      if only == :all, do: Kumbukumbu.letters(id), else: Kumbukumbu.letters_numbered(id, only)

    letters = Kumbukumbu.with_derived(id, "letter", read, & &1.number)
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

  @doc "A candidate of `kind` at `ref` with its words, labels and revision."
  def candidate(kind, ref, text, labels, revision) do
    %Candidate{
      kind: kind,
      citation: "#{kind}/#{ref}",
      excerpt: String.slice(text, 0, 480),
      source: text,
      words: text,
      labels: labels,
      revision: to_string(revision)
    }
  end
end

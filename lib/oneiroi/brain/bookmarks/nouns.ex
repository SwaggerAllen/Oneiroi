defmodule Oneiroi.Brain.Bookmarks.Nouns do
  @moduledoc "Her noun documents, with the same per-part reach for a search and a read."
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Toolkit

  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat

  def reference(asked, turn) do
    slug = Map.get(turn, :slug)
    ref = if slug, do: String.replace_prefix(asked, slug <> ":", ""), else: asked

    if String.starts_with?(ref, [
         "noun/",
         "observation/",
         "alias/",
         "statement/",
         "candidate/",
         "portraits/"
       ]),
       do: hd(String.split(ref, ~r/[@#]/))
  end

  def specs do
    str = %{type: "string"}
    refs = %{type: "array", items: str}

    [
      Toolkit.spec_new(
        "noun_record",
        "Create a placeholder with text (name), kind (person, place, group, project, goal, idea, event or other), source; for a goal or project that came up in what your witness said, add quote: his whole sentence, verbatim, with source the turn it is in, and it is recorded as a quoted candidate, unconfirmed until he confirms, rewrites or dismisses it (a date in it schedules nothing). Candidate records such a quote (text, source) on an existing goal or project. His statement on a goal or project (what it is, why, done looks like, status), his GOALS.md list, confirming a candidate and adopting a migrated line are his alone: propose_wording (noun, part: his statement part's id, text) proposes a new wording for him to accept; propose_side (noun, part, side) proposes where a part he wrote after a merge goes when it is split. Merge two nouns that both carry his statement only by propose_merge. For observe or alias give noun, text and source (transcript/session/turn, journal/day/number, seed/number or a citation). Optional observed date, narrower domain and person, inference, supersedes or disagrees observation id, links to noun ids. Grow at will. Summary takes text and cites observation ids. Merge into noun from other, propose_merge with text explaining why, or decline_merge. After merge write using the side's noun id for a later split. Narrow a part by id. Propose_kind takes kind. Ephemeral takes text. Events: pattern takes rule (every day, week, month or year; interval, weekdays, day, last_day, nth with weekday, month, times HH:MM, minutes; an all-day one lasts whole days, minutes a multiple of 1440), from and until local days, and supersedes for a correction or changes for a change from a day; time takes when (at YYYY-MM-DDTHH:MM, day, from and to, or approx from and to); cite takes occurrence or at and returns the occurrence's citation; status takes occurrence, status (moved, postponed or cancelled) and when, and supersedes (an earlier status of the occurrence) to correct one; status reinstated takes back the status supersedes names and needs supersedes; extra takes when; attach takes part (an observation) and occurrences, none detaching it to the event as a whole; confirm_placement takes part (a placement); remap takes occurrence and slot; join takes occurrence and with; accept or decline take proposal; end takes part (a version) and at; zone takes an IANA zone; quiet and unquiet. A pass's pattern or time names its evidence (citations). Observe takes about (occurrence citations or days) or refers (the words it is about, as next thursday or the last three).",
        %{
          op: %{
            type: "string",
            enum:
              ~w(create alias observe grow ephemeral retire restore kind merge split propose_merge decline_merge summary narrow propose_kind pattern time cite status extra attach confirm_placement remap join accept decline end zone quiet unquiet candidate propose_wording propose_side)
          },
          noun: str,
          text: str,
          kind: str,
          source: str,
          observed: str,
          other: str,
          inference: %{type: "boolean"},
          supersedes: str,
          disagrees: str,
          domain: str,
          person: str,
          part: str,
          links: refs,
          cites: refs,
          rule: %{type: "object"},
          from: str,
          until: str,
          changes: str,
          when: %{type: "object"},
          at: str,
          occurrence: str,
          occurrences: refs,
          status: %{type: "string", enum: ~w(moved postponed cancelled reinstated)},
          with: str,
          zone: str,
          slot: %{type: "object"},
          proposal: str,
          about: refs,
          refers: str,
          evidence: refs,
          quote: str,
          side: str
        },
        [:op],
        kind: :write
      ),
      Toolkit.spec_new(
        "noun_read",
        "Read a noun by its noun, observation, statement or candidate id, including its current reading and history; a goal or project shows his statement, quoted candidates and your observations, each labelled. An event's occurrence citation (noun/<id>#<occurrence>) reads that occurrence: its time, whether it is due, and what was said about it.",
        %{noun: str},
        [:noun],
        kind: :read
      ),
      Toolkit.spec_new(
        "noun_search",
        "Find names, aliases, observations and cited nouns by phrase. An empty phrase lists active nouns and growth offers. For events: day, or from and to (YYYY-MM-DD, your days), lists each occurrence meeting them once; linked (a noun id) lists the events citing it, retired true includes retired ones.",
        %{q: str, day: str, from: str, to: str, linked: str, retired: %{type: "boolean"}},
        [],
        kind: :read
      )
    ]
  end

  def call("noun_record", args, turn) do
    pass = if Map.get(turn, :mode) == :housekeeping, do: "people/#{turn.session_key}"

    case Seshat.noun_write(turn.resident_id, args, turn.resident, pass) do
      {:ok, rows} -> Jason.encode!(rows)
      {:error, why} when is_binary(why) -> Toolkit.not_done() <> why
      other -> other
    end
  end

  def call("noun_read", %{"noun" => "noun/" <> _ = asked}, turn) when is_binary(asked) do
    case String.split(asked, "#", parts: 2) do
      [noun, occurrence] when occurrence != "" -> occurrence_read(turn, noun, occurrence, asked)
      _ -> noun_read(%{"noun" => asked}, turn)
    end
  end

  def call("noun_read", args, turn), do: noun_read(args, turn)

  def call("noun_search", %{"linked" => noun} = args, turn) when is_binary(noun) and noun != "" do
    {docs, _} = book(turn)
    home = Seshat.event_home(turn.resident_id)

    parts =
      for doc <- Seshat.event_by_linked(docs, noun, args["retired"] == true) do
        text = Seshat.event_summary(doc, home, Clock.now(), his_dates(turn))
        evidence = %{origins: [%{origin: "linked", target: doc.noun, path: [noun]}]}
        Toolkit.delivery_unit(text, doc.noun, :hit, evidence)
      end

    if parts == [], do: "No events cite that noun.", else: Toolkit.delivery_join(parts, "\n")
  end

  def call("noun_search", args, turn) do
    case span(args) do
      nil -> search(turn, args["q"] || "", "No matching nouns.")
      {:invalid, why} -> Toolkit.not_done() <> why
      {first, last} -> by_time(turn, first, last)
    end
  end

  # The days a time recall asks for, in her zone (kumbukumbu/memory#17).
  defp span(%{"day" => day}) when is_binary(day) and day != "",
    do: span(%{"from" => day, "to" => day})

  defp span(%{"from" => from} = args) when is_binary(from) and from != "" do
    with {:ok, a} <- Date.from_iso8601(from),
         {:ok, b} <- Date.from_iso8601(args["to"] || from),
         :lt <- if(Date.compare(b, a) == :lt, do: :gt, else: :lt) do
      {a, b}
    else
      :gt -> {:invalid, "to is before from."}
      _ -> {:invalid, "Give day, from and to as YYYY-MM-DD."}
    end
  end

  defp span(_args), do: nil

  defp by_time(turn, first, last) do
    {docs, _} = book(turn)
    home = Seshat.event_home(turn.resident_id)
    {a, _} = Seshat.event_day_span(first, home)
    {_, b} = Seshat.event_day_span(last, home)

    parts =
      for e <- Seshat.event_by_time(docs, home, a, b, by_day: first == last) do
        Toolkit.delivery_unit(e.line, e.why.target, :hit, %{origins: [e.why]})
      end

    if parts == [], do: "No events fall then.", else: Toolkit.delivery_join(parts, "\n")
  end

  def search(turn, q, empty) do
    {docs, filings} = book(turn)
    hits = matches(docs, q)

    parts =
      for h <- hits do
        doc = Seshat.noun_find(docs, h.noun)
        offer = if doc.growth_offered, do: " Growth offered.", else: ""

        text =
          "[#{h.noun}] #{h.name} matched #{h.words} #{h.match["id"]}: #{h.match["text"]}.#{offer}"

        note(turn, h.match)
        note(turn, hd(doc.names))
        evidence = %{origins: [%{origin: origin(h.match), target: h.match["id"], path: []}]}
        Toolkit.delivery_unit(text, h.match["id"], :hit, evidence)
      end

    answer = if parts == [], do: empty, else: Toolkit.delivery_join(parts, "\n")

    acted(answer, filings, turn, fn before ->
      Enum.map(matches(before, q), & &1.match["id"])
    end)
  end

  defp matches(docs, "") do
    for doc <- docs,
        not doc.retired,
        do: %{noun: doc.noun, name: doc.name, match: hd(doc.names), words: "name"}
  end

  defp matches(docs, q), do: Seshat.noun_matches(docs, q)

  # Which kind of words matched, in the retrieval record (kumbukumbu/memory#10).
  defp origin(%{"op" => "state"}), do: "statement"
  defp origin(%{"op" => op}), do: op

  # Only in the resident's composing context, and only in a composition
  # made for a named audience on purpose (kumbukumbu/memory#3): an
  # ordinary turn reads every part. No placeholder is added to a reader's view.
  defp hints(%{composed_for: %{kind: _} = audience} = turn, asked, doc) do
    {all, _} = Seshat.noun_book(turn.resident_id, :resident, :outside)
    original = Seshat.noun_find(all, asked)
    visible = MapSet.new(doc.history, & &1["id"])

    for part <- original.history,
        not MapSet.member?(visible, part["id"]),
        domains =
          Kumbukumbu.ledger_withheld(
            turn.resident_id,
            Kumbukumbu.labels_ledger(part["labels"]),
            audience
          ),
        domains != [],
        into: "" do
      ref = part["fragment"] || part["id"]
      "\n(withheld: #{ref}, in conflict with this audience: #{Enum.join(domains, ", ")})"
    end
  end

  defp hints(_, _, _), do: ""

  defp note(turn, part) do
    Kumbukumbu.note_read_labelled(
      turn.resident_id,
      Map.get(turn, :turn_ref),
      part["id"],
      part["id"],
      part["labels"],
      part["text"] || part["op"]
    )
  end

  defp book(%{composed_for: %{kind: _} = audience} = turn),
    do: Seshat.noun_book(turn.resident_id, audience, :outside)

  defp book(turn) do
    room = Kumbukumbu.domain_now(turn.resident_id, Map.get(turn, :session_key))
    labels = if room, do: [%{"domain" => room.domain, "person" => room.person}], else: []
    Seshat.noun_book(turn.resident_id, :resident, labels)
  end

  defp acted(answer, [], _, _), do: answer

  defp acted(answer, filings, turn, targets) do
    {before, _} = Seshat.noun_book(turn.resident_id, :resident, :outside)
    ids = targets.(before)

    reports =
      for f <- filings,
          f.effect["state"] == "active",
          f.subject in ids,
          do: Toolkit.uses_report(f.number, f.subject, "held")

    Toolkit.delivery_held(answer, reports)
  end

  # A trial mints disposable ids. Loading the book could migrate portraits,
  # and a source may itself be a record only simulated earlier in this trial.
  def answered("noun_record", args, turn) do
    by = "resident:" <> turn.resident_id
    {Jason.encode!(trial_rows(args["op"], args, by)), turn}
  end

  defp trial_rows("create", args, by),
    do: Seshat.noun_creation_rows(by, args["text"], args["kind"], trial_source(args))

  defp trial_rows(op, args, by) when op in ~w(ephemeral propose_kind),
    do: [Seshat.noun_book_row(op, nil, by, Map.take(args, ~w(text kind)))]

  defp trial_rows(op, args, by) do
    fields = Map.take(args, ~w(text kind other part cites inference supersedes disagrees))
    fields = Map.put(fields, "requires", [])

    fields =
      if op in ~w(alias observe),
        do: Map.merge(fields, Map.put(trial_source(args), "links", args["links"] || [])),
        else: fields

    [Seshat.noun_book_row(op, args["noun"], by, fields)]
  end

  defp trial_source(args) do
    %{
      "source" => args["source"],
      "observed" => args["observed"] || DateTime.to_iso8601(Clock.now()),
      "sources" => []
    }
  end

  # An event read whole carries what a recall shows of it: its next and
  # last occurrences, and her witness's dates it cites (kumbukumbu/memory#17,
  # #21), counted on this read.
  defp summarized(%{event: _} = doc, turn) do
    home = Seshat.event_home(turn.resident_id)
    Map.put(doc, :event_summary, Seshat.event_summary(doc, home, Clock.now(), his_dates(turn)))
  end

  defp summarized(doc, _turn), do: doc

  # His dates reach her and him alone (kumbukumbu/memory#21): never a
  # composition made for an audience.
  defp his_dates(%{composed_for: %{kind: _}}), do: []
  defp his_dates(turn), do: Oneiroi.Sunna.today(turn.resident_id).dates

  # An occurrence read directly (kumbukumbu/memory#14): one the reader's
  # view does not reach reads as the event alone, with no date.
  defp occurrence_read(turn, noun, occurrence, asked) do
    {docs, _} = book(turn)
    doc = Seshat.noun_find(docs, noun)
    occ = doc && Seshat.event_occurrence(doc, occurrence, Seshat.event_home(turn.resident_id))

    cond do
      occ -> Toolkit.delivery_unit(Jason.encode!(occ, pretty: true), asked, :returned)
      doc -> noun_read(%{"noun" => noun}, turn)
      true -> "No such noun."
    end
  end

  defp noun_read(args, turn) do
    {docs, filings} = book(turn)
    doc = Seshat.noun_find(docs, args["noun"])

    answer =
      if doc do
        Enum.each(doc.history, &note(turn, &1))

        Toolkit.delivery_unit(
          Jason.encode!(summarized(doc, turn), pretty: true) <> hints(turn, args["noun"], doc),
          doc.noun,
          :returned
        )
      else
        "No such noun."
      end

    acted(answer, filings, turn, fn before ->
      original = Seshat.noun_find(before, args["noun"])
      if original, do: Enum.map(original.history, & &1["id"]), else: []
    end)
  end
end

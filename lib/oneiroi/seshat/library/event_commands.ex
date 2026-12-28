defmodule Oneiroi.Seshat.Library.EventCommands do
  @moduledoc """
  An event's own acts (kumbukumbu/memory#12 to #22), each the rows it
  appends to her noun history. Time and patterns are sourced
  observations; an occurrence is minted only by something that holds it
  (an observation attached or placed on it, a status on it, a report on
  it, or her asking for its citation), never by a read; a pass proposes
  and never decides; her witness writes nothing.
  """
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Library.EventTime, as: T
  alias Oneiroi.Seshat.Library.EventView
  alias Oneiroi.Seshat.Library.NounBook
  alias Oneiroi.Seshat.Library.NounView

  @common [%{"kind" => "common_room"}]
  @pass_ops ~w(pattern time place candidate propose_remap propose_join)
  @hers ~w(accept decline end zone cite status extra attach confirm remap join quiet unquiet)

  @doc "The ops a pass may make on an event (kumbukumbu/memory#22)."
  def pass_ops, do: @pass_ops

  @doc "Every op an event takes beyond a noun's."
  def ops, do: @pass_ops ++ @hers

  defp refuse(named),
    do: {:error, Error.new(:seshat_noun_invalid, :seshat_event_command, named: named)}

  @doc "The event's zone: its own, else hers."
  def zone(c), do: c.doc[:event][:zone] || AgathosDaimon.local_zone(c.id)

  defp pass?(c), do: String.starts_with?(c.by, "pass:")

  # ---- dispatch ----

  @doc "Runs an event op on `c` (the noun command's context); `sourced` checks a source as an observation's is."
  def edit(%{doc: %{kind: kind}}, _op, _a, _sourced) when kind != "event",
    do: refuse("Only an event takes this.")

  def edit(c, op, a, sourced) do
    cond do
      pass?(c) and op not in @pass_ops ->
        refuse("A pass proposes; this is hers.")

      not pass?(c) and op in ~w(place candidate) ->
        refuse("Attach it yourself: placement is the platform's or a pass's.")

      true ->
        run(c, op, a, sourced)
    end
  end

  defp run(c, "pattern", a, sourced) do
    with :ok <- evidenced(c, a),
         {:ok, rule} <- checked(T.rule(a["rule"] || %{})),
         {:ok, from} <- from(c, a["from"]),
         {:ok, until} <- optional_bound(a["until"]),
         {:ok, old} <- earlier(c, a, from),
         {:ok, fields} <- sourced.(a) do
      fields =
        fields
        |> Map.merge(%{"rule" => rule, "from" => from, "until" => until, "text" => T.words(rule)})
        |> Map.merge(old)
        |> proposed(c, a)

      row = row(c, "pattern", fields, [])
      {:ok, pattern_rows(c, row, [row])}
    end
  end

  defp run(c, "time", a, sourced) do
    with :ok <- evidenced(c, a),
         {:ok, w} <- checked(T.once(a["when"] || %{})),
         {:ok, supersedes} <- earlier_time(c, a["supersedes"]),
         {:ok, fields} <- sourced.(a) do
      fields =
        fields
        |> Map.merge(%{"when" => w, "text" => T.once_words(w)})
        |> put_some("supersedes", supersedes)
        |> proposed(c, a)

      row = row(c, "time", fields, [])
      {:ok, if(pass?(c), do: [row], else: time_rows(c, row, [row]))}
    end
  end

  # Accept and decline name the proposal (the tool's field); part is
  # the older spelling and still read.
  defp run(c, op, %{"proposal" => proposal} = a, sourced)
       when op in ~w(accept decline) and is_binary(proposal),
       do: run(c, op, a |> Map.delete("proposal") |> Map.put("part", proposal), sourced)

  # A declined proposal of any kind is refused by name; she can still
  # record, remap or join it herself (kumbukumbu/memory#22).
  defp run(c, "accept", %{"part" => part}, _) do
    p = Enum.find(c.doc.history, &(&1["id"] == part))

    cond do
      p != nil and declined?(c, part) ->
        refuse("That proposal was declined; record it yourself if it holds.")

      match?(%{"proposed" => true}, p) ->
        accept_proposal(c, p)

      match?(%{"op" => "propose_remap"}, p) ->
        run(
          c,
          "remap",
          %{"occurrence" => p["occurrence"], "slot" => p["slot"], "proposal" => part},
          nil
        )

      match?(%{"op" => "propose_join"}, p) ->
        if joined?(c, p["occurrence"], p["with"]),
          do: refuse("Those two occurrences are already joined."),
          else: run(c, "join", %{"occurrence" => p["occurrence"], "with" => p["with"]}, nil)

      true ->
        refuse("Name a pending proposal.")
    end
  end

  defp run(c, "decline", %{"part" => part}, _) do
    p = Enum.find(c.doc.history, &(&1["id"] == part))

    cond do
      p != nil and declined?(c, part) ->
        refuse("Already declined.")

      match?(%{"proposed" => true}, p) ->
        if accepted?(c, part),
          do: refuse("Already accepted: it is yours now; end or correct it instead."),
          else: {:ok, [row(c, "decline", %{"part" => part}, [p])]}

      match?(%{"op" => "propose_remap"}, p) ->
        {:ok, [row(c, "decline_remap", %{"part" => part}, [p])]}

      match?(%{"op" => "propose_join"}, p) ->
        {:ok, [row(c, "decline_join", %{"part" => part}, [p])]}

      true ->
        refuse("Name a pending proposal: a pattern, a time, a remap or a join.")
    end
  end

  defp run(c, "end", %{"part" => part} = a, _) do
    with %{in_force: true} = v <- EventView.version(c.doc.event, part),
         {:ok, at} <- from(c, a["at"]) do
      {:ok, [row(c, "end", %{"part" => part, "at" => at}, [find(c, v.id)])]}
    else
      {:error, _} = e -> e
      _ -> refuse("Name a version in force.")
    end
  end

  defp run(c, "zone", %{"zone" => zone}, _) when is_binary(zone) do
    case DateTime.now(zone) do
      {:ok, _} -> {:ok, [row(c, "zone", %{"zone" => zone}, [main(c)])]}
      _ -> refuse("Name an IANA zone, as Europe/London.")
    end
  end

  defp run(c, "cite", a, _) do
    case occurrence(c, a["occurrence"] || a["at"]) do
      {:ok, id, []} -> {:ok, [cited(c, id)]}
      {:ok, id, mints} -> {:ok, Enum.map(mints, &Map.put(&1, "citation", c.noun <> "#" <> id))}
      error -> error
    end
  end

  defp run(c, "status", %{"status" => status} = a, sourced)
       when status in ~w(moved cancelled postponed reinstated) do
    with {:ok, w} <- status_when(status, a["when"]),
         {:ok, id, mints} <- occurrence(c, a["occurrence"] || a["at"]),
         {:ok, earlier} <- earlier_status(c, id, status, a["supersedes"]),
         {:ok, fields} <- sourced.(a) do
      minted = mints |> Enum.map(& &1["id"]) |> List.first() || minting_row(c, id)

      fields =
        fields
        |> Map.merge(%{"occurrence" => id, "status" => status, "requires" => [minted]})
        |> put_some("when", w)
        |> put_some("supersedes", earlier)
        |> Map.put("text", status_words(status, w))

      status = NounBook.row("status", c.noun, c.by, superseding(c, fields, earlier))
      {:ok, held_for(mints, status) ++ [status]}
    end
  end

  defp run(c, "extra", a, sourced) do
    with {:ok, w} <- checked(T.once(a["when"] || %{})),
         {:ok, fields} <- sourced.(a) do
      fields =
        Map.merge(fields, %{
          "occurrence" => Ecto.UUID.generate(),
          "when" => w,
          "text" => "An extra occurrence " <> T.once_words(w)
        })

      {:ok, [NounBook.row("extra", c.noun, c.by, fields)]}
    end
  end

  defp run(c, "attach", %{"part" => part} = a, _) do
    with %{} = obs <- Enum.find(c.doc.observations, &(&1["id"] == part)),
         {:ok, ids, mints} <- occurrences(c, List.wrap(a["occurrences"])) do
      # It carries the narrowest of what it touches: the observation and
      # each occurrence it names (kumbukumbu/memory#19).
      held = mints ++ Enum.map(existing_rows(c, ids), &find(c, &1))
      attach = row(c, "attach", %{"part" => part, "occurrences" => ids}, [obs | held])
      {:ok, held_for(mints, attach) ++ [attach]}
    else
      nil -> refuse("Name an observation of this event.")
      e -> e
    end
  end

  defp run(c, "confirm", %{"part" => part}, _) do
    case Enum.find(c.doc.history, &(&1["id"] == part and &1["op"] == "place")) do
      nil -> refuse("Name a placement.")
      p -> {:ok, [row(c, "confirm", %{"part" => part}, [p])]}
    end
  end

  # A remap made by accepting a proposal rests on that proposal too, so
  # a reader who cannot reach it never sees that she accepted it
  # (kumbukumbu/memory#19).
  defp run(c, "remap", a, _) do
    with {:ok, id} <- minted(c, a["occurrence"]),
         {:ok, slot, v} <- slot(c, a["slot"] || a["at"]) do
      fields = %{"occurrence" => id, "slot" => slot}
      fields = put_some(fields, "proposal", a["proposal"])
      proposal = if a["proposal"], do: [find(c, a["proposal"])], else: []
      refs = [find(c, minting_row(c, id)) | in_force_refs(c.rows, v.id)] ++ proposal
      {:ok, [row(c, "remap", fields, refs)]}
    end
  end

  defp run(c, "join", a, _) do
    with {:ok, one} <- minted(c, a["occurrence"]),
         {:ok, other} <- minted(c, a["with"]),
         true <- one != other do
      requires = [find(c, minting_row(c, one)), find(c, minting_row(c, other))] ++ c.doc.names
      {:ok, [row(c, "join", %{"occurrence" => one, "with" => other}, requires)]}
    else
      false -> refuse("Name two occurrences.")
      e -> e
    end
  end

  defp run(c, op, a, _) when op in ~w(propose_remap propose_join) do
    with {:ok, one} <- minted(c, a["occurrence"]), do: propose(c, op, one, a)
  end

  defp run(c, "candidate", %{"part" => part, "considered" => [_, _ | _] = considered}, _) do
    with %{} = obs <- Enum.find(c.doc.observations, &(&1["id"] == part)),
         slots = Enum.map(considered, &slot_key(c, &1)),
         true <- Enum.all?(slots, &match?({:ok, _}, &1)) do
      keys = Enum.map(slots, &elem(&1, 1))
      # It carries and requires what it considered, each slot's version
      # and any occurrence minted there (kumbukumbu/memory#19).
      considered = for k <- keys, ref <- considered_rows(c, k), uniq: true, do: ref
      {:ok, [row(c, "candidate", %{"part" => part, "considered" => keys}, [obs | considered])]}
    else
      _ -> refuse("Name the observation and the occurrences considered, by local day and time.")
    end
  end

  defp run(c, "place", %{"part" => part, "refers" => words}, _) do
    case Enum.find(c.doc.observations, &(&1["id"] == part)) do
      nil -> refuse("Name an observation of this event.")
      obs -> {:ok, placement(c, obs, words)}
    end
  end

  defp run(c, op, _, _) when op in ~w(quiet unquiet), do: {:ok, [row(c, op, %{}, [main(c)])]}
  defp run(_, _, _, _), do: refuse("Missing or invalid event fields.")

  # ---- an observation of an event ----

  @doc """
  What an observation of an event adds when it is written: its explicit
  attachment (`about`), whose occurrences it mints, or else a placement
  where its stated reference (`refers`) resolves to exactly one
  occurrence or a definite set (kumbukumbu/memory#16).
  """
  def observed(c, a) do
    case a["about"] do
      about when is_list(about) and about != [] ->
        with {:ok, ids, mints} <- occurrences(c, about), do: {:ok, %{"about" => ids}, mints}

      _ ->
        {:ok, Map.take(a, ~w(refers)), []}
    end
  end

  @doc "The placement rows for a written observation with a stated reference: none when it does not resolve cleanly."
  def place_written(c, %{"refers" => words} = obs) when is_binary(words),
    do: placement(c, obs, words)

  def place_written(_, _), do: []

  defp placement(c, obs, words) do
    words_said = String.downcase(String.trim(words))
    rows = c.doc.history

    case resolve_in(c, rows, words_said, obs) do
      {:ok, entries, _} ->
        {ids, mints} = hold(c, entries)
        {relied, version} = relied_on(c, rows, words_said, obs, idents(entries))

        reason = %{
          "words" => words,
          "source_time" => obs["observed"],
          "version" => version
        }

        place =
          NounBook.row("place", c.noun, if(pass?(c), do: c.by, else: "platform"), %{
            "part" => obs["id"],
            "occurrences" => ids,
            "reason" => reason,
            "labels" => union([obs, main(c) | mints] ++ relied),
            "requires" =>
              Enum.uniq(
                [obs["id"] | Enum.map(mints, & &1["id"])] ++
                  existing_rows(c, ids) ++ Enum.map(relied, & &1["id"])
              )
          })

        held_for(mints, place) ++ [place]

      _ ->
        []
    end
  end

  # ---- what a placement relied on (kumbukumbu/memory#19) ----

  # The acts on an event's time a reader may be kept from: every one
  # whose domain is narrower than the common room's.
  @time_ops ~w(pattern time accept end zone extra status remap join)

  # A reader sees a placement only where the rows that reader reaches
  # resolve the same words to the same occurrences. Each act on the
  # event's time narrower than the common room is taken away in turn,
  # with what requires it; one whose absence leaves the answer the same
  # is not relied on and stays away, so a private act that made no
  # difference never hides the placement. What is left, a cancellation
  # passed over, a move to or away from the day, a version or an end
  # that decided it, is what the placement carries and requires; its
  # reason names the version as the narrowest such reader resolves it.
  defp relied_on(c, rows, words, obs, answer) do
    narrow = Enum.filter(rows, &(&1["op"] in @time_ops and not common?(&1)))

    kept =
      narrow
      |> Enum.reverse()
      |> Enum.reduce(rows, fn r, kept ->
        trial = without(kept, [r["id"]])
        if same?(resolve_in(c, trial, words, obs), answer), do: trial, else: kept
      end)

    ids = MapSet.new(kept, & &1["id"])
    {:ok, _, version} = resolve_in(c, kept, words, obs)
    {Enum.filter(narrow, &MapSet.member?(ids, &1["id"])), version}
  end

  defp resolve_in(c, rows, words, obs) do
    event = EventView.fold(rows, c.doc.event.retired_at, [])
    zone = event.zone || AgathosDaimon.local_zone(c.id)
    resolve(event, zone, words, EventView.source_span(obs["observed"], zone))
  end

  defp idents(entries), do: Enum.map(entries, &(&1.occurrence || &1.key))

  defp same?({:ok, entries, _}, answer), do: idents(entries) == answer
  defp same?(_, _answer), do: false

  # The rows without those named and whatever requires them, as a reader
  # kept from those would have them.
  defp without(rows, []), do: rows

  defp without(rows, gone) do
    gone = MapSet.new(gone)
    kept = Enum.reject(rows, &MapSet.member?(gone, &1["id"]))

    without(
      kept,
      for(r <- kept, Enum.any?(r["requires"] || [], &MapSet.member?(gone, &1)), do: r["id"])
    )
  end

  defp common?(r), do: (r["labels"] || []) -- @common == []

  # A mint written for what holds the occurrence names it, so a reader
  # who reaches nothing holding it never sees that it was picked out
  # (kumbukumbu/memory#19).
  @doc "The mints written for `holder`, each naming it as what it was minted for."
  def held_for(mints, holder), do: Enum.map(mints, &Map.put(&1, "for", holder["id"]))

  defp propose(c, "propose_remap" = op, one, a) do
    with {:ok, slot, v} <- slot(c, a["slot"] || a["at"]),
         do:
           {:ok,
            [
              row(
                c,
                op,
                %{"occurrence" => one, "slot" => slot, "text" => a["text"]},
                [find(c, minting_row(c, one)) | in_force_refs(c.rows, v.id)]
              )
            ]}
  end

  defp propose(c, op, one, a) do
    with {:ok, other} <- minted(c, a["with"]),
         do:
           {:ok,
            [
              row(c, op, %{"occurrence" => one, "with" => other, "text" => a["text"]}, [
                find(c, minting_row(c, one)),
                find(c, minting_row(c, other))
              ])
            ]}
  end

  defp existing_rows(c, ids) do
    for id <- ids, row = minting_row(c, id), row != nil, do: row
  end

  # The words a placement resolves, against the source time, never the
  # recording time: today, tonight, tomorrow, yesterday, this, next or
  # last with a weekday, last time, next time, the last n, and a day. A
  # source time given as a day is that local day in the event's zone;
  # words it cannot settle alone (the last time, on a day the event also
  # fell) resolve to nothing (kumbukumbu/memory#16).
  defp resolve(_event, _zone, _words, nil), do: :none

  defp resolve(event, zone, words, {at, at}),
    do: resolve_words(words, event, zone, at, T.local_day(at, zone))

  defp resolve(event, zone, words, {first, next}) do
    day = T.local_day(first, zone)
    early = resolve_words(words, event, zone, first, day)
    if early == resolve_words(words, event, zone, next, day), do: early, else: :none
  end

  defp resolve_words(words, event, zone, _at, day)
       when words in ["today", "tonight", "this evening"],
       do: on_day(event, zone, day)

  defp resolve_words("tomorrow", event, zone, _at, day), do: on_day(event, zone, Date.add(day, 1))

  defp resolve_words("yesterday", event, zone, _at, day),
    do: on_day(event, zone, Date.add(day, -1))

  defp resolve_words(words, event, zone, at, _day) when words in ["last time", "the last one"],
    do: one(EventView.last_before(event, zone, at))

  defp resolve_words(words, event, zone, at, _day) when words in ["next time", "the next one"],
    do: one(EventView.next_from(event, zone, at))

  defp resolve_words(words, event, zone, at, day) do
    cond do
      match = Regex.run(~r/^(this|next|last) (mon|tue|wed|thu|fri|sat|sun)[a-z]*$/, words) ->
        weekday(event, zone, day, match)

      match = Regex.run(~r/^(?:the )?last (\d+|two|three|four|five|six)(?: times)?$/, words) ->
        last_n(event, zone, at, match)

      match?({:ok, _}, Date.from_iso8601(words)) ->
        on_day(event, zone, Date.from_iso8601!(words))

      true ->
        :none
    end
  end

  defp weekday(event, zone, day, [_, which, wd]) do
    target = Enum.find_index(T.weekdays(), &(&1 == wd)) + 1
    dow = Date.day_of_week(day)

    date =
      case which do
        "this" -> Date.add(day, target - dow)
        "next" -> Date.add(day, 7 - dow + target)
        "last" -> Date.add(day, -(rem(dow - target + 6, 7) + 1))
      end

    on_day(event, zone, date)
  end

  defp last_n(event, zone, at, [_, n]) do
    n =
      Map.get(%{"two" => 2, "three" => 3, "four" => 4, "five" => 5, "six" => 6}, n) ||
        String.to_integer(n)

    found =
      event
      |> EventView.within(zone, DateTime.add(at, -400, :day), at, uncancelled: true)
      |> Enum.filter(&(DateTime.compare(&1.interval.from, at) == :lt))
      |> Enum.take(-n)

    if length(found) == n, do: {:ok, found, versions(found)}, else: :none
  end

  defp on_day(event, zone, day) do
    {a, b} = T.day_span(day, zone)

    case EventView.within(event, zone, a, b) do
      [one] -> {:ok, [one], versions([one])}
      _ -> :none
    end
  end

  defp one(nil), do: :none
  defp one(entry), do: {:ok, [entry], versions([entry])}

  defp versions(entries), do: entries |> Enum.map(& &1.source) |> Enum.uniq() |> Enum.join(", ")

  # The occurrences entries name, minting those nobody has held.
  defp hold(c, entries) do
    Enum.reduce(entries, {[], []}, fn e, {ids, mints} ->
      case e.occurrence do
        nil ->
          mint = mint_row(c, e.key)
          {ids ++ [mint["occurrence"]], mints ++ [mint]}

        id ->
          {ids ++ [id], mints}
      end
    end)
  end

  # ---- occurrences ----

  # An occurrence named by its identity, its citation, or a local day or
  # time of one she names: `{:ok, id, mints}`, the mint rows when nobody
  # has held it yet.
  defp occurrence(_c, nil), do: refuse("Name the occurrence, or its local day and time.")

  defp occurrence(c, ref) do
    case minted(c, ref) do
      {:ok, id} -> {:ok, id, []}
      _ -> with {:ok, entry} <- at(c, ref), do: entry_occurrence(c, entry)
    end
  end

  defp entry_occurrence(c, %{occurrence: nil, key: key}) do
    mint = mint_row(c, key)
    {:ok, mint["occurrence"], [mint]}
  end

  defp entry_occurrence(_c, %{occurrence: id}), do: {:ok, id, []}

  defp occurrences(c, refs) do
    Enum.reduce_while(refs, {:ok, [], []}, fn ref, {:ok, ids, mints} ->
      c2 = %{c | rows: c.rows ++ mints}

      case occurrence(with_mints(c2, mints), ref) do
        {:ok, id, more} -> {:cont, {:ok, Enum.uniq(ids ++ [id]), mints ++ more}}
        e -> {:halt, e}
      end
    end)
  end

  defp with_mints(c, []), do: c

  defp with_mints(c, _mints) do
    docs = NounView.project(c.rows, fn _ -> true end)
    %{c | docs: docs, doc: NounView.find(docs, c.noun)}
  end

  defp minted(c, ref) when is_binary(ref) do
    id = ref |> String.split("#") |> List.last()

    if EventView.occurrence(c.doc.event, id),
      do: {:ok, id},
      else: refuse("No such occurrence of this event: ask for its citation first.")
  end

  defp minted(_, _), do: refuse("Name the occurrence.")

  defp at(c, ref) do
    zone = zone(c)

    {a, b, exact} = ref_range(ref, zone)

    case entries_in(c, zone, a, b, exact) do
      [one] -> {:ok, one}
      [] -> refuse("No occurrence of this event falls then.")
      _ -> refuse("More than one occurrence falls that day: name its time too.")
    end
  end

  defp ref_range(ref, zone) do
    case T.local(ref) do
      {:ok, n} ->
        i = T.instant(n, zone)
        {i, DateTime.add(i, 1, :minute), n}

      _ ->
        day_range(ref, zone)
    end
  end

  defp day_range(ref, zone) do
    case Date.from_iso8601(to_string(ref)) do
      {:ok, d} ->
        {a, b} = T.day_span(d, zone)
        {a, b, nil}

      _ ->
        {nil, nil, nil}
    end
  end

  defp entries_in(_c, _zone, nil, _b, _exact), do: []

  defp entries_in(c, zone, a, b, exact) do
    Enum.filter(EventView.within(c.doc.event, zone, a, b), &(is_nil(exact) or &1.start == exact))
  end

  # A mint rests on what its slot derives from: the time or version,
  # and the accept that put it in force when it was a proposal
  # (kumbukumbu/memory#19).
  defp mint_row(c, "once") do
    t = EventView.current_time(c.doc.event)
    refs = in_force_refs(c.rows, t.id)

    NounBook.row("mint", c.noun, c.by, %{
      "occurrence" => Ecto.UUID.generate(),
      "slot" => %{"once" => true},
      "labels" => union(refs ++ [main(c)]),
      "requires" => Enum.map(refs, & &1["id"])
    })
  end

  defp mint_row(c, key) do
    [vid, start] = String.split(key, "@", parts: 2)
    refs = in_force_refs(c.rows, vid)

    NounBook.row("mint", c.noun, c.by, %{
      "occurrence" => Ecto.UUID.generate(),
      "slot" => %{"version" => vid, "start" => start},
      "labels" => union(refs ++ [main(c)]),
      "requires" => Enum.map(refs, & &1["id"])
    })
  end

  @doc "The row that minted an occurrence."
  def minting_row(c, id) do
    case EventView.occurrence(c.doc.event, id) do
      nil -> nil
      occ -> occ.row
    end
  end

  defp cited(c, id) do
    # Already held: the citation, with nothing written.
    %{
      "op" => "cite",
      "noun" => c.noun,
      "occurrence" => id,
      "citation" => c.noun <> "#" <> id,
      "written" => false
    }
  end

  defp slot(c, ref) do
    with {:ok, key} <- slot_key(c, ref) do
      [vid, start] = String.split(key, "@", parts: 2)
      {:ok, %{"version" => vid, "start" => start}, EventView.version(c.doc.event, vid)}
    end
  end

  defp slot_key(_c, %{"version" => _, "start" => _} = s),
    do: {:ok, "#{s["version"]}@#{s["start"]}"}

  defp slot_key(c, ref) do
    with {:ok, entry} <- at(c, ref) do
      if String.contains?(entry.key, "@"),
        do: {:ok, entry.key},
        else: refuse("Name a slot of a pattern version in force.")
    end
  end

  # ---- patterns and kind changes ----

  # What a new version stands to: a correction supersedes one over its
  # whole validity; a change ends, at its own start, every version still
  # in force then or after (the fold does it, kumbukumbu/memory#13), and
  # names the last of them.
  defp earlier(c, %{"supersedes" => old}, _from) when is_binary(old) do
    case EventView.version(c.doc.event, old) do
      %{in_force: true} -> {:ok, %{"supersedes" => old}}
      _ -> refuse("Name a version in force to correct.")
    end
  end

  defp earlier(c, a, from) do
    open = in_force_from(c.doc.event, from, nil)

    case {a["changes"], open} do
      {old, _} when is_binary(old) ->
        if EventView.version(c.doc.event, old),
          do: {:ok, %{"changes" => old}},
          else: refuse("Name the version it changes.")

      {_, []} ->
        {:ok, %{}}

      {_, list} ->
        {:ok, %{"changes" => List.last(list).id}}
    end
  end

  defp earlier_time(_c, nil), do: {:ok, nil}

  defp earlier_time(c, old) do
    if Enum.any?(c.doc.event.times, &(&1.id == old and is_nil(&1.superseded_by))),
      do: {:ok, old},
      else: refuse("Name the one-off time it corrects.")
  end

  # The versions in force at `from` or after it, `except` aside.
  defp in_force_from(event, from, except) do
    at = T.bound(from)

    Enum.filter(
      event.versions,
      &(&1.in_force and &1.id != except and
          (is_nil(&1.to) or NaiveDateTime.compare(T.bound(&1.to), at) == :gt))
    )
  end

  # Recurring to one-off: the open versions end at the change. Each end
  # rests on the time, or the accept, that caused it, so a reader who
  # cannot reach that never sees the pattern stop (kumbukumbu/memory#19).
  defp ends(%{doc: %{event: %{form: "recurring"} = event}} = c, cause) do
    now =
      Clock.now()
      |> DateTime.shift_zone!(zone(c))
      |> DateTime.to_naive()
      |> NaiveDateTime.truncate(:second)

    at = NaiveDateTime.to_iso8601(%{now | second: 0})

    for v <- event.versions,
        v.in_force,
        is_nil(v.to) or NaiveDateTime.compare(T.bound(v.to), now) == :gt do
      row(c, "end", %{"part" => v.id, "at" => at}, [find(c, v.id), cause])
    end
  end

  defp ends(_, _), do: []

  # One-off to recurring: its held occurrence binds to the first
  # version's slot at that time if one falls there, else stays explicit.
  # The remap rests on the occurrence, the time it bound by, the version
  # and the act that recorded or accepted it (kumbukumbu/memory#19).
  defp binds(
         %{doc: %{event: %{form: "one_off"} = event}} = c,
         %{"rule" => rule, "from" => from} = v,
         accepting,
         cause
       ) do
    with %{} = occ <- Enum.find(event.occurrences, &(&1.slot == %{"once" => true})),
         %{} = t <- EventView.current_time(event),
         start = T.once_start(t.when),
         true <-
           (accepting or v["proposed"] != true) and T.valid?(start, T.bound(from), nil) and
             T.slot?(rule, start, T.bound(from)) do
      slot = %{"version" => v["id"], "start" => NaiveDateTime.to_iso8601(start)}

      [
        NounBook.row("remap", c.noun, c.by, %{
          "occurrence" => occ.id,
          "slot" => slot,
          "labels" => union([v, find(c, occ.row), cause | in_force_refs(c.rows, t.id)]),
          "requires" =>
            Enum.uniq([
              occ.row,
              v["id"],
              cause["id"] | Enum.map(in_force_refs(c.rows, t.id), & &1["id"])
            ])
        })
      ]
    else
      _ -> []
    end
  end

  defp binds(_, _, _, _), do: []

  # What recording a pattern does beside its own row: the one-off's held
  # occurrence bound to its slot, and a remap proposed for each minted
  # occurrence it stops generating (kumbukumbu/memory#13, #14).
  # Both rest on the act that made the change, the pattern or the
  # accept, which leads `rows` (kumbukumbu/memory#19).
  defp pattern_rows(c, pattern, rows, accepting \\ false) do
    cause = hd(rows)
    rows = rows ++ binds(c, pattern, accepting, cause)
    rows ++ remap_proposals(c, rows, pattern, cause)
  end

  # What recording a one-off time does beside its own row: a recurring
  # event's open versions end at the change (kumbukumbu/memory#13).
  defp time_rows(c, time, rows) do
    if time["supersedes"], do: rows, else: ends(c, hd(rows)) ++ rows
  end

  # Accepting works out again what the proposal changes from what is in
  # force now, so the result is what her recording it now would give; a
  # correction of a version or time no longer in force is refused. What
  # it decided is on the accept; the proposal stays as written
  # (kumbukumbu/memory#22).
  defp accept_proposal(c, p) do
    if accepted?(c, p["id"]) do
      refuse("Already accepted.")
    else
      with {:ok, decided, touched} <- decided(c, p) do
        fields = Map.merge(%{"part" => p["id"], "decided" => true}, decided)
        {:ok, accepting(c, p, row(c, "accept", fields, [p | touched]))}
      end
    end
  end

  defp decided(c, %{"op" => "pattern", "supersedes" => old}) when is_binary(old) do
    case EventView.version(c.doc.event, old) do
      %{in_force: true} ->
        {:ok, %{"supersedes" => old}, [find(c, old)]}

      %{superseded_by: by} when is_binary(by) ->
        refuse(
          "The version it corrects is no longer in force: #{by} has corrected it since. Record a new correction if this one still holds."
        )

      _ ->
        refuse("The version it corrects is no longer in force.")
    end
  end

  # A change ends every version in force from its start on, each only
  # where a reader reaches it (the fold, kumbukumbu/memory#13), so the
  # accept rests on the proposal alone, as her recording it would; the
  # version it names is a pointer the read drops where it is not reached.
  defp decided(c, %{"op" => "pattern"} = p) do
    case List.last(in_force_from(c.doc.event, p["from"], p["id"])) do
      nil -> {:ok, %{"changes" => nil}, []}
      v -> {:ok, %{"changes" => v.id}, []}
    end
  end

  defp decided(c, %{"op" => "time", "supersedes" => old}) when is_binary(old) do
    case Enum.find(c.doc.event.times, &(&1.id == old)) do
      %{superseded_by: nil, proposed: false} ->
        {:ok, %{"supersedes" => old}, [find(c, old)]}

      %{superseded_by: by} when is_binary(by) ->
        refuse(
          "The one-off time it corrects is no longer in force: #{by} has corrected it since. Record a new correction if this one still holds."
        )

      _ ->
        refuse("The one-off time it corrects is no longer in force.")
    end
  end

  defp decided(_c, _p), do: {:ok, %{}, []}

  # Accepting a pass's proposal records it as hers (kumbukumbu/memory#22),
  # so it does what her recording it does, by the same code.
  defp accepting(c, %{"op" => "pattern"} = p, accept), do: pattern_rows(c, p, [accept], true)
  defp accepting(c, %{"op" => "time"} = p, accept), do: time_rows(c, p, [accept])
  defp accepting(_c, _p, accept), do: [accept]

  # A pass proposes a pattern or a time only naming its evidence
  # (kumbukumbu/memory#22).
  defp evidenced(c, a) do
    if pass?(c) and Enum.reject(List.wrap(a["evidence"]), &(&1 in [nil, ""])) == [],
      do:
        refuse("A pass's proposal names its evidence: give evidence, the citations it rests on."),
      else: :ok
  end

  # A status correcting an earlier one on the same occurrence supersedes
  # it (kumbukumbu/memory#14, #23); reinstated takes back the one it
  # names and adds no status of its own. The earlier must still stand.
  defp earlier_status(_c, _id, "reinstated", nil),
    do: refuse("Reinstated takes back an earlier status: give supersedes, its id.")

  defp earlier_status(_c, _id, _status, nil), do: {:ok, nil}

  defp earlier_status(c, id, _status, old) do
    cond do
      not Enum.any?(
        c.doc.history,
        &(&1["id"] == old and &1["op"] == "status" and &1["occurrence"] == id)
      ) ->
        refuse("Name an earlier status of this occurrence to correct.")

      Enum.any?(c.doc.history, &(&1["op"] == "status" and &1["supersedes"] == old)) ->
        refuse("That status is already superseded; record a new status instead.")

      true ->
        {:ok, old}
    end
  end

  # A status that supersedes another touches it, so it carries the
  # narrowest of both and requires it (kumbukumbu/memory#19): a reader
  # who cannot reach the earlier one never sees the correction.
  defp superseding(_c, fields, nil), do: fields

  defp superseding(c, fields, old) do
    earlier = find(c, old)

    fields
    |> Map.put("labels", union([fields, earlier]))
    |> Map.update!("requires", &Enum.uniq(&1 ++ [old]))
  end

  defp considered_rows(c, key) do
    [vid, start] = String.split(key, "@", parts: 2)
    slot = %{"version" => vid, "start" => start}
    minted = for occ <- c.doc.event.occurrences, occ.slot == slot, do: find(c, occ.row)
    in_force_refs(c.rows, vid) ++ minted
  end

  # A minted occurrence no version generates any more: the platform
  # proposes the nearest slot from where the change takes effect on, so
  # a slot of what is in force there, within a week and nearer than any
  # other, or nothing; it never makes the remap. The proposal rests on
  # the act that stopped the occurrence being generated
  # (kumbukumbu/memory#14, #19).
  defp remap_proposals(c, new, pattern, cause) do
    before = c.doc.event
    rows = c.rows ++ new
    docs = NounView.project(rows, fn _ -> true end)
    changed = NounView.find(docs, c.noun)
    zone = zone(c)
    effective = effective(changed.event, pattern, zone)

    for occ <- changed.event.occurrences,
        match?(%{"version" => _}, occ.slot),
        was = EventView.derive(before, EventView.occurrence(before, occ.id) || occ, zone),
        now = EventView.derive(changed.event, occ, zone),
        was.generated and not now.generated,
        not Enum.any?(new, &(&1["op"] == "remap" and &1["occurrence"] == occ.id)),
        {:ok, nearest} <- [nearest(changed.event, zone, now.interval.from, effective)] do
      refs = [find_in(rows, occ.row), cause | in_force_refs(rows, nearest["version"])]

      NounBook.row("propose_remap", c.noun, "platform", %{
        "occurrence" => occ.id,
        "slot" => nearest,
        "text" => "Not generated since the change; the nearest slot from when it takes effect.",
        "labels" => union(refs),
        "requires" => refs |> Enum.map(& &1["id"]) |> Enum.uniq()
      })
    end
  end

  # The instant a change takes effect: the new version's start.
  defp effective(event, pattern, zone) do
    case EventView.version(event, pattern["id"]) do
      %{from: from} when is_binary(from) -> T.instant(T.bound(from), zone)
      _ -> nil
    end
  end

  defp nearest(_event, _zone, _at, nil), do: :none

  defp nearest(event, zone, at, effective) do
    found =
      event
      |> EventView.within(zone, DateTime.add(at, -7, :day), DateTime.add(at, 7, :day))
      |> Enum.filter(
        &(&1.occurrence == nil and String.contains?(&1.key, "@") and
            DateTime.compare(&1.interval.from, effective) != :lt)
      )
      |> Enum.map(&{abs(DateTime.diff(&1.interval.from, at)), &1})
      |> Enum.sort_by(&elem(&1, 0))

    case found do
      [{d, e} | rest] when rest == [] or elem(hd(rest), 0) > d ->
        [vid, start] = String.split(e.key, "@", parts: 2)
        {:ok, %{"version" => vid, "start" => start}}

      _ ->
        :none
    end
  end

  # ---- shared ----

  defp from(c, nil) do
    today = Clock.now() |> DateTime.shift_zone!(zone(c)) |> DateTime.to_date()
    {:ok, Date.to_iso8601(today)}
  end

  defp from(_c, text) do
    case T.bound(text) do
      nil -> refuse("Give from as a local day or day and time.")
      _ -> {:ok, text}
    end
  end

  defp optional_bound(nil), do: {:ok, nil}

  defp optional_bound(text),
    do: if(T.bound(text), do: {:ok, text}, else: refuse("Give until as a local day."))

  defp status_when("cancelled", _), do: {:ok, nil}
  defp status_when("postponed", nil), do: {:ok, nil}
  defp status_when("reinstated", _), do: {:ok, nil}
  defp status_when(_, nil), do: refuse("A move gives the new time as when.")
  defp status_when(_, w), do: checked(T.once(w))

  # A time or a pattern the rules refuse is refused by name, its words the
  # check that fired.
  defp checked({:invalid, why}), do: refuse(why)
  defp checked(ok), do: ok

  defp status_words("cancelled", _), do: "Cancelled"
  defp status_words("reinstated", _), do: "Reinstated: the status it supersedes no longer stands"
  defp status_words("postponed", nil), do: "Postponed, new time not known"
  defp status_words("postponed", w), do: "Postponed to " <> T.once_words(w)
  defp status_words("moved", w), do: "Moved to " <> T.once_words(w)

  defp proposed(fields, c, a) do
    if pass?(c),
      do:
        Map.merge(fields, %{
          "proposed" => true,
          "inference" => true,
          "evidence" => List.wrap(a["evidence"])
        }),
      else: fields
  end

  defp accepted?(c, part),
    do: Enum.any?(c.doc.history, &(&1["op"] == "accept" and &1["part"] == part))

  defp declined?(c, part),
    do:
      Enum.any?(
        c.doc.history,
        &(&1["op"] in ~w(decline decline_remap decline_join) and &1["part"] == part)
      )

  defp joined?(c, one, other) do
    case EventView.occurrence(c.doc.event, one) do
      %{joined: %{with: ^other}} -> true
      _ -> false
    end
  end

  defp find(c, id), do: find_in(c.rows, id)

  # A row and, when it is a proposal, the accept that put it in force.
  defp in_force_refs(rows, id) do
    r = find_in(rows, id)

    accepts =
      if r["proposed"] == true,
        do: Enum.filter(rows, &(&1["op"] == "accept" and &1["part"] == id)),
        else: []

    [r | accepts]
  end

  # The event's own name, whose domain its acts carry beside their own.
  defp main(c),
    do:
      Enum.find(c.doc.names, &(&1["op"] == "create" and &1["noun"] == c.noun)) || hd(c.doc.names)

  defp find_in(rows, id), do: Enum.find(rows, &(&1["id"] == id)) || %{"id" => id, "labels" => []}

  defp put_some(map, _key, nil), do: map
  defp put_some(map, key, value), do: Map.put(map, key, value)

  # A row that carries the narrowest of what it touches.
  defp row(c, op, fields, refs) do
    refs = Enum.reject(refs, &is_nil/1)

    NounBook.row(
      op,
      c.noun,
      c.by,
      Map.merge(fields, %{
        "labels" => Map.get(fields, "labels") || union(refs),
        "requires" => Enum.map(refs, & &1["id"]) |> Enum.uniq()
      })
    )
  end

  defp union(refs) do
    labels = refs |> Enum.reject(&is_nil/1) |> Enum.flat_map(&(&1["labels"] || [])) |> Enum.uniq()
    if length(labels) > 1, do: labels -- @common, else: labels
  end
end

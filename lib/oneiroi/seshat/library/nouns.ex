defmodule Oneiroi.Seshat.Library.Nouns do
  @moduledoc "Noun commands. A successful command appends facts to the repository, never rewriting an observation."
  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat.Citations
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Library.EventCommands
  alias Oneiroi.Seshat.Library.Goals
  alias Oneiroi.Seshat.Library.NounBook
  alias Oneiroi.Seshat.Library.NounView
  alias Oneiroi.Seshat.Library.WitnessWritePort

  # Event is a starting kind for every resident (kumbukumbu/memory#12).
  @kinds ~w(person place group project goal idea event other)

  # His acts on a goal or project (kumbukumbu/memory#5 to #9), each refused
  # to her and to a pass with what she may do instead.
  @his %{
    "state" => "That statement part is his: propose a wording (propose_wording) and he decides.",
    "withdraw" => "Only he withdraws a part of his statement.",
    "domain" => "His parts' domains are his to set.",
    "answer_wording" => "He answers a proposed wording.",
    "confirm" => "Only he confirms a quoted candidate.",
    "rewrite" => "Only he rewrites a quoted candidate.",
    "dismiss" => "Only he dismisses a quoted candidate.",
    "adopt" => "Only he adopts a migrated line as his words.",
    "decline_offer" => "Only he declines a migrated line.",
    "list" => "His GOALS.md list and its order are his.",
    "framing" => "His GOALS.md framing text is his.",
    "sign_side" => "He signs off on a statement part's side: propose one with propose_side."
  }
  @statement_parts ~w(what why done status)
  @statuses ~w(open met set_aside replaced)
  @common [%{"kind" => "common_room"}]
  @event_ops ~w(pattern time place candidate propose_remap propose_join accept decline end zone status extra attach confirm remap join quiet unquiet)
  @unknown [%{"kind" => "unclassified"}]
  # An op both an event and his statement name: on an event it is hers
  # (kumbukumbu/memory#19), on a goal or project his (kumbukumbu/memory#5).
  @shared_ops Enum.filter(@event_ops, &is_map_key(@his, &1))

  def write(id, attrs, actor, pass \\ nil) do
    with {rows, _} = book <- NounBook.load(id),
         live = NounBook.live(id, rows),
         {:ok, by} <- recorder(id, actor, pass, attrs["op"], his(live, attrs)),
         {:ok, changes} <- change(id, live, attrs, by) do
      save(id, book, changes, actor)
    end
  end

  defp save(id, book, changes, actor) do
    case Enum.split_with(changes, &(&1["written"] == false)) do
      # A held occurrence's citation asked again: nothing is written.
      {said, []} ->
        {:ok, said}

      {_, rows} ->
        with {:ok, _} <- NounBook.save(id, book, rows, actor) do
          told(id, rows, actor)
          Goals.refresh(id)
          {:ok, rows}
        end
    end
  end

  # A change of his to a goal or project tells her (kumbukumbu/memory#5),
  # through the notice his writes to her documents give (seshat#137).
  defp told(id, [%{"noun" => noun} | _] = changes, %Actor{kind: :witness} = actor)
       when is_binary(noun) do
    "noun/" <> ref = noun
    WitnessWritePort.impl().witness_wrote(id, "nouns/" <> ref, Jason.encode!(changes), actor)
  end

  defp told(_, _, _), do: :ok

  @doc "The two rows a new placeholder returns, also used for a trial's answer."
  def creation_rows(by, name, kind, fields) do
    noun = NounBook.new_id("noun")

    create =
      NounBook.row("create", noun, by, Map.merge(fields, %{"text" => name, "kind" => kind}))
      |> Map.put("id", noun)

    first = NounBook.row("first", noun, by, Map.put(fields, "text", "First seen"))
    [create, first]
  end

  defp refuse(named),
    do: {:error, Error.new(:seshat_noun_invalid, :seshat_noun_command, named: named)}

  # His words, refused to her and to a pass (kumbukumbu/memory#7).
  defp recorder(_, %Actor{kind: :resident}, _, op, his) when is_map_key(his, op),
    do: refuse(his[op])

  defp recorder(id, %Actor{kind: :resident, id: id}, nil, op, _)
       when op not in ~w(approve_kind refuse_kind), do: {:ok, "resident:" <> id}

  defp recorder(id, %Actor{kind: :resident, id: id}, pass, op, his) when is_binary(pass) do
    if op in ~w(create observe propose_merge) or op in EventCommands.pass_ops(),
      do: {:ok, "pass:" <> pass},
      else: recorder(nil, nil, nil, op, his)
  end

  defp recorder(id, %Actor{kind: :witness, id: account}, nil, op, his)
       when op in ~w(approve_kind refuse_kind merge split create) or is_map_key(his, op) do
    case AgathosDaimon.fetch(id) do
      {:ok, %{account_id: ^account}} -> {:ok, "witness:" <> account}
      _ -> refuse("Only her witness writes his statement or decides a kind.")
    end
  end

  # What he says otherwise reaches a noun when she records it (kumbukumbu/memory#7).
  defp recorder(_, %Actor{kind: :witness}, nil, _, _),
    do:
      refuse(
        "He writes his own statement on a goal or project and no other part: she records the rest as an observation citing what he said."
      )

  defp recorder(_, _, _, _, _),
    do: refuse("She records her nouns. Passes only create, observe or propose a merge.")

  # His acts, less those an event names when the noun is an event.
  defp his(rows, %{"op" => op, "noun" => noun}) when op in @shared_ops do
    if Enum.any?(
         NounView.project(rows, fn _ -> true end),
         &(noun in &1.sides and &1.kind == "event")
       ),
       do: Map.drop(@his, @shared_ops),
       else: @his
  end

  defp his(_, _), do: @his

  defp change(_, _, %{"op" => "ephemeral", "text" => text}, by) when is_binary(text),
    do: {:ok, [NounBook.row("ephemeral", nil, by, %{"text" => text})]}

  defp change(_, rows, %{"op" => op, "kind" => kind}, by)
       when op in ~w(propose_kind approve_kind refuse_kind) and is_binary(kind) do
    pending =
      Enum.find(
        Enum.reverse(rows),
        &(&1["kind"] == kind and &1["op"] in ~w(propose_kind approve_kind refuse_kind))
      )

    proposed = match?(%{"op" => "propose_kind"}, pending)

    if String.trim(kind) != "" and kind not in kinds(rows) and
         op == "propose_kind" != proposed do
      {:ok, [NounBook.row(op, nil, by, %{"kind" => kind})]}
    else
      refuse("Name a new kind or a pending proposal.")
    end
  end

  # A goal or project he starts himself (64.8/q2, kumbukumbu/memory#7): its
  # name, its kind and a first statement part of his, in effect at once,
  # the part in the screen's domain unless he names one (kumbukumbu/memory#9).
  defp change(id, rows, %{"op" => "create"} = a, "witness:" <> _ = by) do
    name = a["name"]
    docs = NounView.project(rows, fn _ -> true end)

    with true <-
           is_binary(name) and String.trim(name) != "" and a["kind"] in ~w(goal project),
         {:ok, fields} <- part_fields(a),
         {:ok, labels} <- his_labels(id, by, a),
         {:ok, links} <-
           links(%{docs: docs}, %{
             "text" => fields["text"],
             "links" => List.wrap(a["links"]) ++ List.wrap(fields["replaced_by"])
           }) do
      [create, first] =
        creation_rows(by, name, a["kind"], %{
          "labels" => labels,
          "observed" => DateTime.to_iso8601(Clock.now()),
          "sources" => []
        })

      noun = create["noun"]

      part =
        new_part(
          %{noun: noun, by: by, doc: %{statement_versions: [], sides: [noun]}},
          Map.merge(fields, %{"labels" => labels, "links" => links})
        )

      {:ok, [create, first, part, joins_list(rows, %{"noun" => noun}, by)]}
    else
      false -> refuse("Name the goal or project, say which it is, and write its first part.")
      e -> e
    end
  end

  defp change(id, rows, %{"op" => "create", "text" => name, "kind" => kind} = a, by)
       when is_binary(name) do
    with true <- kind in kinds(rows) and String.trim(name) != "",
         {:ok, fields} <- sourced(id, a),
         {:ok, quoted} <- quoted(id, a, kind, by) do
      [create, first] = creation_rows(by, name, kind, fields)
      {:ok, [create, first | Enum.map(quoted, &Map.put(&1, "noun", create["noun"]))]}
    else
      false -> refuse("Name the noun and use an approved kind, or other.")
      error -> error
    end
  end

  # His GOALS.md list (agathos-daimon#78): its entries in his order, each a
  # goal or project noun (with the heading line it renders under) or a
  # part of his framing text.
  # An entry already on his list stays acceptable as it is (a withdrawn
  # framing part, a line of hers still on offer), so the page can send
  # the list back whole; a new entry is a goal or project noun or a
  # current framing part of his.
  defp change(_, rows, %{"op" => "list", "entries" => entries}, by) when is_list(entries) do
    docs = NounView.project(rows, fn _ -> true end)
    kept = Goals.list(rows)
    framing = MapSet.new(Goals.framing(rows), & &1["statement"])
    framing = MapSet.union(framing, MapSet.new(for(%{"framing" => f} <- kept, do: f)))
    listed = MapSet.new(for %{"noun" => n} <- kept, do: n)

    valid =
      Enum.all?(entries, fn
        %{"noun" => n} = e ->
          (is_nil(e["heading"]) or is_binary(e["heading"])) and
            (MapSet.member?(listed, n) or
               Enum.any?(docs, &(n in &1.sides and &1.kind in ~w(goal project))))

        %{"framing" => f} ->
          MapSet.member?(framing, f)

        _ ->
          false
      end)

    if valid,
      do: {:ok, [NounBook.row("list", nil, by, %{"entries" => entries, "labels" => []})]},
      else: refuse("List goal and project nouns, and his framing parts, by their ids.")
  end

  defp change(id, rows, %{"op" => "framing", "text" => text} = a, by) when is_binary(text) do
    docs = NounView.project(rows, fn _ -> true end)

    with :ok <- words(text),
         {:ok, prior} <- framing_prior(rows, a["revises"]),
         {:ok, labels} <- his_labels(id, by, a, prior),
         {:ok, links} <- links(%{docs: docs}, %{"text" => text, "links" => named(prior, a)}) do
      fields = %{"text" => text, "labels" => labels, "links" => links}

      case prior do
        nil ->
          fid = NounBook.new_id("framing")

          {:ok,
           [
             NounBook.row(
               "framing",
               nil,
               by,
               Map.merge(fields, %{"id" => fid, "statement" => fid, "group" => a["group"] == true})
             ),
             joins_list(rows, %{"framing" => fid}, by)
           ]}

        v ->
          {:ok, revise(v, fields, by)}
      end
    end
  end

  defp change(_, rows, %{"op" => "withdraw", "part" => part} = a, by)
       when not is_map_key(a, "noun") do
    case Enum.find(Goals.framing(rows), &(part in [&1["id"], &1["statement"]])) do
      nil -> refuse("No current framing part with that id.")
      current -> {:ok, [withdrawal(current, by)]}
    end
  end

  # A framing line of hers the migration offered him (kumbukumbu/memory#11).
  defp change(_, rows, %{"op" => op, "part" => part} = a, by)
       when op in ~w(adopt decline_offer) and not is_map_key(a, "noun") do
    answered = for e <- rows, e["op"] in ~w(adopt decline_offer), do: e["part"]

    case Enum.find(
           Goals.limited(rows),
           &(&1["op"] == "framing" and &1["offer"] == true and &1["id"] == part and
               part not in answered)
         ) do
      %{} = f ->
        {:ok,
         [
           NounBook.row(op, nil, by, %{
             "part" => part,
             "labels" => f["labels"],
             "requires" => [part]
           })
         ]}

      _ ->
        refuse("No line offered to him with that id.")
    end
  end

  defp change(id, rows, %{"op" => "domain", "part" => part} = a, by)
       when not is_map_key(a, "noun") do
    # Each version in the domain his narrowing left it, so a widening of a
    # narrowed part is a new version (kumbukumbu/memory#9).
    with %{} = version <- Enum.find(Goals.framing_all(rows), &(&1["id"] == part)),
         {:ok, labels} <- his_labels(id, by, a) do
      his_domain(Map.delete(version, "state"), labels, version["state"] == "current", by)
    else
      nil -> refuse("No framing part with that id.")
      e -> e
    end
  end

  defp change(id, rows, %{"noun" => noun} = a, by) do
    docs = NounView.project(rows, fn _ -> true end)

    case Enum.find(docs, &(noun in &1.sides)) do
      nil -> refuse("No such noun.")
      doc -> edit(%{id: id, rows: rows, docs: docs, doc: doc, by: by, noun: noun}, a["op"], a)
    end
  end

  defp change(_, _, _, _), do: refuse("Name the noun and the operation.")

  # What he starts, a goal, a project or a framing part, joins the end of
  # his GOALS.md list at once (64.8/q3, answered: agree with lean). The
  # order stays his to change.
  defp joins_list(rows, entry, by),
    do: NounBook.row("list", nil, by, %{"entries" => Goals.list(rows) ++ [entry], "labels" => []})

  # A kind approved before it became a starting one (an `event` kind,
  # kumbukumbu/memory#12) folds into the starting name: one kind, its
  # nouns carried over.
  def kinds(rows),
    do: Enum.uniq(@kinds ++ for(e <- rows, e["op"] == "approve_kind", do: e["kind"]))

  # A retired goal or project still takes his statement events
  # (kumbukumbu/memory#6): her retirement is her lifecycle alone.
  defp edit(%{doc: %{retired: true, kind: "event"}}, op, _) when op not in ~w(restore narrow),
    do: refuse("Restore this retired noun first.")

  defp edit(%{doc: %{retired: true}}, op, _)
       when op not in ~w(restore narrow) and not is_map_key(@his, op),
       do: refuse("Restore this retired noun first.")

  # An event's own ops reach the event, never his statement (kumbukumbu/memory#12).
  defp edit(%{doc: %{kind: "event"}} = c, op, a) when op in @event_ops,
    do: EventCommands.edit(c, op, a, &sourced(c.id, &1))

  defp edit(c, op, a)
       when is_map_key(@his, op) or op in ~w(candidate propose_wording propose_side),
       do: statement(c, op, a)

  defp edit(c, op, a) when op in ["cite" | @event_ops],
    do: EventCommands.edit(c, op, a, &sourced(c.id, &1))

  defp edit(c, op, %{"text" => text} = a) when op in ~w(alias observe) and is_binary(text) do
    with :ok <- space(c.doc, op, text),
         {:ok, fields} <- sourced(c.id, a),
         {:ok, refs} <- dependencies(c, a),
         {:ok, links} <- links(c, Map.put(a, "source", fields["source"])),
         {:ok, dates} <- dates(c, text),
         {:ok, about, mints} <- about(c, op, a) do
      fields = Map.merge(fields, Map.take(a, ~w(text inference supersedes disagrees)))
      fields = if op == "alias", do: Map.put(fields, "kind", c.doc.kind), else: fields

      fields =
        fields
        |> Map.merge(about)
        |> then(&if(dates == [], do: &1, else: Map.put(&1, "dates", dates)))

      with {:ok, [row]} <-
             add(c, op, Map.put(fields, "links", links), refs ++ active_merge(c.doc)) do
        {:ok, EventCommands.held_for(mints, row) ++ [row] ++ placed_observation(c, row)}
      end
    end
  end

  defp edit(c, op, a) when op in ~w(merge propose_merge decline_merge) do
    with %{sides: [_], retired: false} = other <- Enum.find(c.docs, &(&1.noun == a["other"])),
         true <- length(c.doc.sides) == 1 and other.noun != c.noun,
         true <- decision?(op, c.doc, other, a),
         :ok <- who_merges(op, c, other) do
      add(c, op, Map.take(a, ~w(other text)), c.doc.names ++ other.names)
    else
      {:error, _} = e -> e
      _ -> refuse("Name two separate active nouns and give the proposal's reason or decision.")
    end
  end

  defp edit(c, "split", _) do
    case active_merge(c.doc) do
      [merge] ->
        with :ok <- who_splits(c, merge),
             :ok <- placed(c, merge),
             do: add(%{c | noun: c.doc.noun}, "split", %{"other" => merge["other"]}, [merge])

      [] ->
        refuse("This noun is separate.")
    end
  end

  defp edit(c, "summary", %{"text" => text, "cites" => [_ | _] = ids}) when is_binary(text) do
    refs = Enum.filter(c.doc.observations, &(&1["id"] in ids))

    if c.doc.full and length(refs) == length(ids),
      do: add(c, "summary", %{"text" => text, "cites" => ids}, refs ++ active_merge(c.doc)),
      else: refuse("A current reading cites observations of a full document.")
  end

  defp edit(c, "narrow", %{"part" => part, "domain" => domain} = a) when is_binary(domain) do
    with %{} = row <- Enum.find(c.doc.history, &(&1["id"] == part)),
         :ok <- hers(row),
         {:ok, labels} <- narrow(c.id, row["labels"], a) do
      add(c, "narrow", %{"part" => part, "labels" => labels}, [row])
    else
      nil -> refuse("No such part.")
      e -> e
    end
  end

  defp edit(c, "kind", %{"kind" => kind}) do
    if kind in kinds(c.rows),
      do: add(c, "kind", %{"kind" => kind}, c.doc.names),
      else: refuse("Use an approved kind.")
  end

  defp edit(c, op, _) when op in ~w(grow retire restore), do: add(c, op, %{}, c.doc.names)
  defp edit(_, _, _), do: refuse("Missing or invalid noun fields.")

  # An observation of an event: her explicit attachment, or a stated
  # reference the platform places only where it resolves cleanly
  # (kumbukumbu/memory#16).
  defp about(%{doc: %{kind: "event"}} = c, "observe", a), do: EventCommands.observed(c, a)
  defp about(_c, _op, _a), do: {:ok, %{}, []}

  defp placed_observation(%{doc: %{kind: "event"}}, %{"op" => "observe", "about" => [_ | _]}),
    do: []

  defp placed_observation(%{doc: %{kind: "event"}} = c, %{"op" => "observe"} = row),
    do: EventCommands.place_written(c, row)

  defp placed_observation(_c, _row), do: []

  # Her witness's dates an observation cites (kumbukumbu/memory#21): each
  # resolves now, and the link converts neither into the other.
  defp dates(c, text) do
    case for(%{kind: "date", ref: ref} <- Citations.extract(text), uniq: true, do: "date/" <> ref) do
      [] ->
        {:ok, []}

      refs ->
        {:ok, r} = AgathosDaimon.fetch(c.id)
        scope = %{id: r.id, slug: r.slug}

        if Enum.all?(
             refs,
             &match?({:ok, _}, Citations.follow(scope, r.slug <> ":" <> &1, write: true))
           ),
           do: {:ok, refs},
           else: refuse("Unresolved date citation.")
    end
  end

  defp hers(%{"op" => op}) when op in ~w(state framing),
    do: refuse("His parts' domains are his to set.")

  defp hers(_), do: :ok

  # Two nouns that both carry his statement are merged by him alone, and
  # any other merge by her (kumbukumbu/memory#8); either may be proposed.
  defp who_merges("merge", c, other) do
    both = his?(c.doc) and his?(other)

    case {String.starts_with?(c.by, "witness:"), both} do
      {true, true} ->
        :ok

      {false, false} ->
        :ok

      {false, true} ->
        refuse(
          "Both carry his statement: only he merges them. Propose the merge (propose_merge)."
        )

      {true, false} ->
        refuse("She merges these: only two nouns that both carry his statement are his to merge.")
    end
  end

  defp who_merges(_, _, _), do: :ok

  defp who_splits(c, merge) do
    if String.starts_with?(merge["actor"], "witness:") == String.starts_with?(c.by, "witness:"),
      do: :ok,
      else: refuse("A merge is split by whoever may make it.")
  end

  # A statement part he first wrote after the merge waits for his
  # sign-off on its side before the split is made (kumbukumbu/memory#8).
  defp placed(c, merge) do
    signed =
      for e <- c.rows, e["op"] == "sign_side", e["merge"] == merge["id"], do: e["statement"]

    case for(
           v <- c.doc.statement_versions,
           v["merge"] == merge["id"],
           v["id"] == v["statement"],
           v["id"] not in signed,
           do: v["id"]
         ) do
      [] ->
        :ok

      waiting ->
        refuse(
          "Each statement part he wrote after the merge needs his sign-off on its side first: she proposes it (propose_side), he confirms or moves it (sign_side). Waiting: #{Enum.join(waiting, ", ")}."
        )
    end
  end

  defp his?(doc), do: doc.statement_versions != []

  # ---- his statement, quoted candidates and her proposals (kumbukumbu/memory#5 to #9) ----

  defp statement(c, "state", a) do
    with :ok <- goal(c.doc),
         {:ok, fields} <- part_fields(a),
         {:ok, prior} <- part_prior(c.doc, a["revises"]),
         {:ok, labels} <- his_labels(c.id, c.by, a, prior),
         {:ok, links} <-
           links(c, %{
             "text" => fields["text"],
             "links" => named(prior, a) ++ List.wrap(fields["replaced_by"])
           }) do
      fields = Map.merge(fields, %{"labels" => labels, "links" => links})

      case prior do
        nil -> {:ok, [new_part(c, fields)]}
        v -> {:ok, revise(v, fields, c.by)}
      end
    end
  end

  defp statement(c, "withdraw", a) do
    case current(c.doc, a["part"]) do
      nil -> refuse("No current part of his statement with that id.")
      v -> {:ok, [withdrawal(v, c.by)]}
    end
  end

  defp statement(c, "domain", a) do
    with %{} = v <- Enum.find(c.doc.statement_versions, &(&1["id"] == a["part"])),
         {:ok, labels} <- his_labels(c.id, c.by, a) do
      his_domain(v, labels, Enum.any?(c.doc.statement, &(&1["id"] == v["id"])), c.by)
    else
      nil -> refuse("No version of his statement with that id.")
      e -> e
    end
  end

  defp statement(c, "propose_wording", a) do
    with :ok <- words(a["text"]),
         %{} = v <- current(c.doc, a["part"]),
         {:ok, links} <- links(c, %{"text" => a["text"]}) do
      {:ok,
       [
         NounBook.row("propose_wording", v["noun"], c.by, %{
           "part" => v["statement"],
           "statement" => v["statement"],
           "text" => a["text"],
           "links" => links,
           "labels" => v["labels"],
           "requires" => [v["id"]]
         })
       ]}
    else
      nil -> refuse("Name a current part of his statement to propose a wording for.")
      e -> e
    end
  end

  defp statement(c, "answer_wording", a) do
    with %{} = p <- Enum.find(c.doc.wordings, &(&1["id"] == a["part"] and &1["state"] == "open")),
         %{} = v <- current(c.doc, p["statement"]) do
      accept = a["accept"] == true

      answer =
        NounBook.row("answer_wording", v["noun"], c.by, %{
          "part" => p["id"],
          "accept" => accept,
          "statement" => v["statement"],
          "labels" => p["labels"],
          "requires" => [p["id"]]
        })

      if accept,
        do: {:ok, [answer | revise(v, accepted(p, v), c.by)]},
        else: {:ok, [answer]}
    else
      nil -> refuse("No open proposed wording with that id on a current part.")
    end
  end

  defp statement(c, "candidate", a) do
    with :ok <- goal(c.doc),
         {:ok, [row]} <- quoted(c.id, Map.put(a, "quote", a["text"]), c.doc.kind, c.by) do
      {:ok, [Map.put(row, "noun", c.noun)]}
    end
  end

  defp statement(c, op, a) when op in ~w(confirm rewrite dismiss) do
    case Enum.find(c.doc.candidates, &(&1["id"] == a["part"] and &1["state"] == "live")) do
      nil -> refuse("No live quoted candidate with that id.")
      candidate -> answer(c, op, candidate, a)
    end
  end

  defp statement(c, op, a) when op in ~w(adopt decline_offer) do
    case Enum.find(c.doc.offers, &(&1["id"] == a["part"] and &1["state"] == "offered")) do
      nil -> refuse("No line offered to him with that id.")
      o -> adoption(c, op, o)
    end
  end

  defp statement(c, op, a) when op in ~w(propose_side sign_side) do
    with [merge] <- active_merge(c.doc),
         %{} = v <-
           Enum.find(
             c.doc.statement_versions,
             &(&1["id"] == a["part"] and &1["statement"] == &1["id"] and
                 &1["merge"] == merge["id"])
           ),
         true <- a["side"] in [merge["noun"], merge["other"]],
         true <-
           op == "propose_side" or Enum.any?(c.doc.placements, &(&1["statement"] == v["id"])) do
      {:ok,
       [
         NounBook.row(op, v["noun"], c.by, %{
           "statement" => v["id"],
           "side" => a["side"],
           "merge" => merge["id"],
           "labels" => v["labels"],
           "requires" => [v["id"]]
         })
       ]}
    else
      _ ->
        refuse(
          "Name a statement part he wrote after this merge and one of its two sides; he signs off on a side she has proposed."
        )
    end
  end

  defp part_prior(_doc, nil), do: {:ok, nil}

  defp part_prior(doc, root) do
    case current(doc, root) do
      nil -> refuse("No current part of his statement with that id.")
      v -> {:ok, v}
    end
  end

  defp framing_prior(_rows, nil), do: {:ok, nil}

  defp framing_prior(rows, root) do
    case Enum.find(Goals.framing(rows), &(&1["statement"] == root)) do
      nil -> refuse("No current framing part with that id.")
      v -> {:ok, v}
    end
  end

  # The noun links he names apart from the text: those he gives now, or
  # else those the version he revises carried apart from its own text
  # (kumbukumbu/memory#9).
  defp named(_prior, %{"links" => links}), do: List.wrap(links)
  defp named(nil, _), do: []
  defp named(v, _), do: carried(v)

  # An accepted wording links what the proposal's text cites, which
  # propose_wording checked exist, and the links the version it replaces
  # named apart from its text.
  defp accepted(p, v),
    do: %{
      "text" => p["text"],
      "labels" => v["labels"],
      "links" => Enum.uniq((p["links"] || []) ++ carried(v))
    }

  defp carried(v),
    do: (v["links"] || []) -- (NounView.cited(v["text"]) ++ List.wrap(v["replaced_by"]))

  defp answer(c, "dismiss", candidate, _) do
    {:ok,
     [
       NounBook.row("dismiss", candidate["noun"], c.by, %{
         "part" => candidate["id"],
         "labels" => candidate["labels"],
         "requires" => [candidate["id"]]
       })
     ]}
  end

  # Confirming makes a statement part of his in the candidate's domain at
  # that moment (kumbukumbu/memory#9); the part cites nothing of the
  # candidate, so his widening it carries no quote with it.
  defp answer(c, "confirm", candidate, _) do
    with {:ok, links} <- links(c, %{"text" => candidate["text"]}) do
      part =
        new_part(%{c | noun: candidate["noun"]}, %{
          "part" => "what",
          "text" => candidate["text"],
          "labels" => candidate["labels"],
          "links" => links
        })

      {:ok, [made(c, "confirm", candidate, part, candidate["labels"]), part]}
    end
  end

  defp answer(c, "rewrite", candidate, a) do
    kind = a["statement_part"] || "what"

    with :ok <- words(a["text"]),
         true <- kind in (@statement_parts -- ["status"]),
         {:ok, labels} <- his_labels(c.id, c.by, a),
         {:ok, links} <- links(c, %{"text" => a["text"]}) do
      part =
        new_part(%{c | noun: candidate["noun"]}, %{
          "part" => kind,
          "text" => a["text"],
          "labels" => labels,
          "links" => links
        })

      {:ok, [made(c, "rewrite", candidate, part, narrowest([candidate["labels"], labels])), part]}
    else
      false -> refuse("A rewrite becomes what it is, why it matters or its done line.")
      e -> e
    end
  end

  defp made(c, op, candidate, part, labels) do
    NounBook.row(op, candidate["noun"], c.by, %{
      "part" => candidate["id"],
      "made" => part["id"],
      "labels" => labels,
      "requires" => [candidate["id"]]
    })
  end

  defp adoption(c, op, o) do
    answer =
      NounBook.row(op, o["noun"], c.by, %{
        "part" => o["id"],
        "labels" => o["labels"],
        "requires" => [o["id"]]
      })

    with "adopt" <- op,
         {:ok, links} <- links(c, %{"text" => o["text"]}) do
      part =
        new_part(%{c | noun: o["noun"]}, %{
          "part" => o["line_part"] || "what",
          "text" => o["text"],
          "labels" => o["labels"],
          "links" => links,
          "adopted" => o["id"]
        })

      {:ok, [answer, if(o["order"], do: Map.put(part, "order", o["order"]), else: part)]}
    else
      "decline_offer" -> {:ok, [answer]}
      e -> e
    end
  end

  defp new_part(c, fields) do
    sid = NounBook.new_id("statement")
    order = Enum.max([0 | Enum.map(c.doc.statement_versions, &(&1["order"] || 0))]) + 1

    fields =
      case active_merge(c.doc) do
        [merge] -> Map.put(fields, "merge", merge["id"])
        [] -> fields
      end

    NounBook.row(
      "state",
      c.noun,
      c.by,
      Map.merge(%{"order" => order}, Map.merge(fields, %{"id" => sid, "statement" => sid}))
    )
  end

  defp current(doc, ref), do: Enum.find(doc.statement, &(ref in [&1["statement"], &1["id"]]))

  @doc false
  # A new version of a statement or framing part: a marker in the old
  # version's domain says it is no longer current, so a reader who
  # reaches the old one and not the new reads the part as absent, never
  # as its earlier words (kumbukumbu/memory#9). Every caller names its
  # links: there is no default, so a revision never links a noun that
  # does not exist (a missing noun's citation would hide the part from
  # every reader, kumbukumbu/memory#11).
  def revise(v, %{"links" => links} = fields, by) when is_list(links) do
    marker =
      NounBook.row("revised", v["noun"], by, %{
        "part" => v["id"],
        "statement" => v["statement"],
        "labels" => v["labels"],
        "requires" => [v["id"]]
      })

    prefix = if v["op"] == "framing", do: "framing", else: "statement"

    version =
      NounBook.row(
        v["op"],
        v["noun"],
        by,
        v
        |> Map.take(~w(part status replaced_by order group heading))
        |> Map.merge(fields)
        |> Map.merge(%{"id" => NounBook.new_id(prefix), "statement" => v["statement"]})
      )

    [marker, version]
  end

  defp withdrawal(v, by) do
    NounBook.row("withdraw", v["noun"], by, %{
      "part" => v["id"],
      "statement" => v["statement"],
      "labels" => v["labels"],
      "requires" => [v["id"]]
    })
  end

  # His narrowing applies to the version in place; his widening is a new
  # version in the wider domain, so a reader it newly reaches finds a
  # history that begins at the widening (kumbukumbu/memory#9).
  defp his_domain(v, labels, current?, by) do
    cond do
      narrower?(labels, v["labels"]) ->
        {:ok,
         [
           NounBook.row("narrow", v["noun"], by, %{
             "part" => v["id"],
             "statement" => v["statement"],
             "labels" => labels
           })
         ]}

      current? ->
        # Widening changes no words, so it carries the version's own
        # links unchanged (kumbukumbu/memory#9, #11).
        {:ok,
         revise(
           v,
           %{
             "text" => v["text"],
             "labels" => labels,
             "links" => v["links"] || [],
             "widened" => true
           },
           by
         )}

      true ->
        refuse("Widen his current wording, not an earlier one.")
    end
  end

  defp narrower?(new, old),
    do: Enum.all?(old -- @common, &(&1 in new)) and (new != @common or old == @common)

  defp narrowest(sets) do
    case sets |> Enum.flat_map(&(&1 -- @common)) |> Enum.uniq() do
      [] -> @common
      labels -> labels
    end
  end

  defp part_fields(%{"part" => "status", "status" => status} = a) when status in @statuses do
    replaced = if status == "replaced", do: a["replaced_by"]

    if status == "replaced" and not is_binary(replaced),
      do: refuse("A replaced goal names the noun that replaces it (replaced_by)."),
      else:
        {:ok,
         %{
           "part" => "status",
           "status" => status,
           "replaced_by" => replaced,
           "text" => a["text"] || "Status: " <> String.replace(status, "_", " ")
         }}
  end

  defp part_fields(%{"part" => part, "text" => text}) when part in ~w(what why done) do
    with :ok <- words(text), do: {:ok, %{"part" => part, "text" => text}}
  end

  defp part_fields(_),
    do:
      refuse(
        "A statement part is what, why or done with its text, or status (open, met, set_aside or replaced)."
      )

  defp goal(%{kind: kind}) when kind in ~w(goal project), do: :ok
  defp goal(_), do: refuse("His statement and quoted candidates belong to a goal or project.")

  defp words(text) do
    if is_binary(text) and String.trim(text) != "", do: :ok, else: refuse("Give the words.")
  end

  # A new part of his starts in the screen's domain, the common room,
  # unless he names one; he may set any domain the agreement declares
  # (kumbukumbu/memory#9).
  defp his_labels(_, _, %{"domain" => "common_room"}), do: {:ok, @common}

  defp his_labels(id, "witness:" <> account, %{"domain" => domain} = a) when is_binary(domain) do
    person = a["person"] || "account:" <> account

    if AgathosDaimon.domain_declared?(id, person, domain),
      do: {:ok, [%{"domain" => domain, "person" => person}]},
      else: refuse("Name a domain the agreement declares, or common_room.")
  end

  defp his_labels(_, _, _), do: {:ok, @common}

  # A new version keeps the domain of the version it replaces unless he
  # names another (kumbukumbu/memory#9).
  defp his_labels(id, by, a, prior) do
    if is_nil(prior) or is_binary(a["domain"]),
      do: his_labels(id, by, a),
      else: {:ok, prior["labels"]}
  end

  # A quoted candidate: his whole sentence, verbatim, citing the turn
  # (kumbukumbu/memory#5), in the turn's domain or narrower.
  defp quoted(id, %{"quote" => quote} = a, kind, by) when is_binary(quote) do
    cond do
      String.starts_with?(by, "pass:") ->
        refuse("A pass never records a quoted candidate.")

      kind not in ~w(goal project) ->
        refuse("A quoted candidate is a goal or project.")

      true ->
        with :ok <- words(quote),
             {:ok, fields} <- sourced(id, a),
             :ok <- verbatim(id, fields["source"], quote) do
          {:ok,
           [
             NounBook.row(
               "candidate",
               nil,
               by,
               Map.merge(Map.take(fields, ~w(source observed labels sources)), %{
                 "id" => NounBook.new_id("candidate"),
                 "text" => quote
               })
             )
           ]}
        end
    end
  end

  defp quoted(_, _, _, _), do: {:ok, []}

  # Checked against the turn's captured words only: an open turn's are
  # not yet recorded, so nothing is quoted from it until they are.
  defp verbatim(id, "transcript/" <> ref, quote) do
    [key, turn] = String.split(ref, "/", parts: 2)
    quote = String.trim(quote)

    case Enum.filter(Kumbukumbu.turn_messages(id, turn), &(&1.session_key == key)) do
      [] ->
        refuse("The turn it cites is not captured yet; quote him once his words are recorded.")

      messages ->
        his = his_messages(id, key, turn, messages)

        cond do
          not Enum.any?(his, &String.contains?(&1.content || "", quote)) ->
            refuse(
              "A quoted candidate is his words, verbatim, from his own message in the turn it cites."
            )

          not Enum.any?(his, &whole_sentences?(&1.content || "", quote)) ->
            refuse("A quoted candidate is his whole sentence, not part of one.")

          true ->
            :ok
        end
    end
  end

  defp verbatim(_, _, _), do: refuse("A quoted candidate cites the turn it quotes.")

  # His own messages: the user role written as her witness, in a turn
  # that did not open on the platform's words. A work run's prompt or a
  # letter delivered to the turn is the platform's; an adapter captures
  # the user role as the witness's, so a turn answering a wake
  # (kumbukumbu#169) has none of his.
  defp his_messages(id, key, turn, messages) do
    account =
      case AgathosDaimon.fetch(id) do
        {:ok, r} -> r.account_id
        _ -> nil
      end

    if match?(%{speaker: "platform"}, Kumbukumbu.turn_record(id, key, turn)),
      do: [],
      else: Enum.filter(messages, &his_message?(&1, account))
  end

  defp his_message?(m, account),
    do: to_string(m.role) == "user" and m.actor_kind == "witness" and m.actor_id in [nil, account]

  # One or more whole sentences of the message: the quote starts where a
  # sentence, line or list item starts, and ends where a sentence ends,
  # its closing mark given or left off.
  @sentence_start ~r/(?:\A|\n)[ \t]*(?:(?:[-*•]|\d+[.)])[ \t]+)?\z|[.!?…]["'”’)\]]*\s+\z/u
  @closed ~r/[.!?…]["'”’)\]]*\z/u
  @after_closed ~r/\A(?:\s|\z)/u
  @after_open ~r/\A(?:[.!?…]+["'”’)\]]*(?:\s|\z)|[ \t]*(?:\n|\z))/u

  defp whole_sentences?(content, quote) do
    after_end = if Regex.match?(@closed, quote), do: @after_closed, else: @after_open

    content
    |> :binary.matches(quote)
    |> Enum.any?(fn {at, len} ->
      Regex.match?(@sentence_start, binary_part(content, 0, at)) and
        Regex.match?(after_end, binary_part(content, at + len, byte_size(content) - at - len))
    end)
  end

  defp decision?("propose_merge", _, _, a),
    do: is_binary(a["text"]) and String.trim(a["text"]) != ""

  defp decision?("decline_merge", doc, other, _),
    do: Enum.any?(doc.history, &(&1["op"] == "propose_merge" and &1["other"] == other.noun))

  defp decision?(_, _, _, _), do: true

  defp active_merge(%{sides: [_]}), do: []
  defp active_merge(doc), do: [Enum.find(Enum.reverse(doc.history), &(&1["op"] == "merge"))]

  defp space(doc, op, text) do
    count = Enum.count(doc.observations, &(&1["op"] == "observe"))

    cond do
      String.trim(text) == "" ->
        refuse("Give the words.")

      op == "observe" and not doc.full and
          (count >= Config.fetch!(:kumbukumbu, :noun_placeholder_lines) or
             String.contains?(text, "\n")) ->
        refuse("Grow the placeholder before adding more lines.")

      true ->
        :ok
    end
  end

  defp dependencies(c, a) do
    ids = Enum.reject([a["supersedes"], a["disagrees"]], &is_nil/1)
    refs = Enum.filter(c.doc.observations, &(&1["id"] in ids))

    if length(refs) == length(ids) and length(ids) <= 1,
      do: {:ok, refs},
      else: refuse("Name one observation to supersede or disagree with.")
  end

  defp links(c, a) do
    embedded = NounView.cited(a["text"])

    sources =
      case a["source"] do
        "noun/" <> _ = ref -> [ref]
        _ -> []
      end

    refs = Enum.uniq(embedded ++ sources ++ List.wrap(a["links"]))

    if Enum.all?(refs, fn ref -> Enum.any?(c.docs, &(ref in &1.sides)) end),
      do: {:ok, refs},
      else: refuse("Unresolved noun citation.")
  end

  defp add(c, op, fields, refs) do
    labels = Enum.uniq((fields["labels"] || []) ++ Enum.flat_map(refs, & &1["labels"]))
    labels = if length(labels) > 1, do: labels -- @common, else: labels

    row =
      NounBook.row(
        op,
        c.noun,
        c.by,
        Map.merge(fields, %{"labels" => labels, "requires" => Enum.map(refs, & &1["id"])})
      )

    {:ok, [row]}
  end

  @doc false
  def sourced(id, %{"source" => source} = a) when is_binary(source) and source != "" do
    with {:ok, r} <- AgathosDaimon.fetch(id),
         {:ok, ref, meta} <- resolve(r, source),
         {:ok, labels} <- narrow(id, meta.labels || @unknown, a),
         {:ok, observed} <-
           observed(a["observed"] || meta[:at] || DateTime.to_iso8601(Clock.now())) do
      fields = %{
        "source" => ref,
        "observed" => observed,
        "labels" => labels,
        "sources" => Map.get(meta, :sources, [])
      }

      # Her own reasoning is kept marked as hers (kumbukumbu/memory#13).
      cond do
        a["inference"] != true -> {:ok, fields}
        String.starts_with?(ref, "transcript/") -> {:ok, Map.put(fields, "inference", true)}
        true -> refuse("An inference cites your reasoning turn.")
      end
    end
  end

  def sourced(_, _), do: refuse("An observation must cite its source.")

  defp resolve(r, source) do
    ref = String.replace_prefix(source, r.slug <> ":", "")

    case String.split(ref, "/", parts: 3) do
      ["transcript", key, turn] -> transcript(r.id, key, turn)
      _ -> record(r, ref)
    end
  end

  defp transcript(id, key, turn) do
    case Enum.find(Kumbukumbu.turn_messages(id, turn), &(&1.session_key == key)) do
      nil ->
        open_turn(id, key, turn)

      m ->
        {:ok, "transcript/#{key}/#{turn}",
         %{labels: Kumbukumbu.turn_label_set(id, turn), at: DateTime.to_iso8601(m.sent_at)}}
    end
  end

  defp open_turn(id, key, turn) do
    if Kumbukumbu.turn_open?(id, key, turn) do
      labels =
        case Kumbukumbu.domain_now(id, key) do
          nil -> @common
          %{person: p, domain: d} -> [%{"domain" => d, "person" => p}]
        end

      {:ok, "transcript/#{key}/#{turn}", %{labels: labels}}
    else
      refuse("The cited turn does not resolve.")
    end
  end

  defp record(r, "seed/" <> number = ref) do
    with {n, ""} <- Integer.parse(number), {:ok, seed} <- Oneiroi.Ethos.seed(r.id, n) do
      {:ok, ref, seed_source(r.id, seed)}
    else
      _ -> refuse("The cited seed does not resolve.")
    end
  end

  defp record(r, ref) do
    case Citations.follow(%{id: r.id, slug: r.slug}, r.slug <> ":" <> ref, write: true) do
      {:ok, _} -> {:ok, ref, Citations.record_targets_metadata(r.id, ref) || %{labels: @unknown}}
      _ -> refuse("The cited source does not resolve.")
    end
  end

  defp seed_source(id, %{origin_session: key, origin_turn: turn})
       when is_binary(key) and is_binary(turn) do
    %{labels: Kumbukumbu.turn_label_set(id, turn), sources: ["transcript/#{key}/#{turn}"]}
  end

  defp seed_source(_, _), do: %{labels: @unknown}

  defp observed(date) do
    if is_binary(date) and
         (match?({:ok, _}, Date.from_iso8601(date)) or
            match?({:ok, _, _}, DateTime.from_iso8601(date))),
       do: {:ok, date},
       else: refuse("Use an ISO date or instant.")
  end

  defp narrow(id, labels, %{"domain" => domain} = a) do
    person = a["person"] || "resident:" <> id
    wanted = %{"domain" => domain, "person" => person}

    cond do
      domain == "common_room" and labels == @common ->
        {:ok, labels}

      is_binary(domain) and is_binary(person) and
          AgathosDaimon.domain_declared?(id, person, domain) ->
        {:ok, Enum.uniq((labels -- @common) ++ [wanted])}

      true ->
        refuse("Cannot widen or leave the source domain #{inspect(labels)}.")
    end
  end

  defp narrow(_, labels, _), do: {:ok, labels}
end

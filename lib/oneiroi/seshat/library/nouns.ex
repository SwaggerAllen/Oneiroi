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
  alias Oneiroi.Seshat.Library.NounBook
  alias Oneiroi.Seshat.Library.NounView

  # Event is a starting kind for every resident (kumbukumbu/memory#12).
  @kinds ~w(person place group project idea event other)
  @common [%{"kind" => "common_room"}]
  @event_ops ~w(pattern time place candidate propose_remap propose_join accept decline end zone status extra attach confirm remap join quiet unquiet)
  @unknown [%{"kind" => "unclassified"}]

  def write(id, attrs, actor, pass \\ nil) do
    with {:ok, by} <- recorder(id, actor, pass, attrs["op"]),
         {rows, _} = book <- NounBook.load(id),
         {:ok, changes} <- change(id, rows, attrs, by) do
      save(id, book, changes, actor)
    end
  end

  defp save(id, book, changes, actor) do
    case Enum.split_with(changes, &(&1["written"] == false)) do
      # A held occurrence's citation asked again: nothing is written.
      {said, []} -> {:ok, said}
      {_, rows} -> with {:ok, _} <- NounBook.save(id, book, rows, actor), do: {:ok, rows}
    end
  end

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

  defp recorder(id, %Actor{kind: :resident, id: id}, nil, op)
       when op not in ~w(approve_kind refuse_kind), do: {:ok, "resident:" <> id}

  defp recorder(id, %Actor{kind: :resident, id: id}, pass, op) when is_binary(pass) do
    if op in ~w(create observe propose_merge) or op in EventCommands.pass_ops(),
      do: {:ok, "pass:" <> pass},
      else: recorder(nil, nil, nil, op)
  end

  defp recorder(id, %Actor{kind: :witness, id: account}, nil, op)
       when op in ~w(approve_kind refuse_kind) do
    case AgathosDaimon.fetch(id) do
      {:ok, %{account_id: ^account}} -> {:ok, "witness:" <> account}
      _ -> refuse("Only her witness decides a kind.")
    end
  end

  defp recorder(_, _, _, _),
    do: refuse("She records her nouns. Passes only create, observe or propose a merge.")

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

  defp change(id, rows, %{"op" => "create", "text" => name, "kind" => kind} = a, by)
       when is_binary(name) do
    with true <- kind in kinds(rows) and String.trim(name) != "",
         {:ok, fields} <- sourced(id, a) do
      {:ok, creation_rows(by, name, kind, fields)}
    else
      false -> refuse("Name the noun and use an approved kind, or other.")
      error -> error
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

  # A kind approved before it became a starting one (an `event` kind,
  # kumbukumbu/memory#12) folds into the starting name: one kind, its
  # nouns carried over.
  def kinds(rows),
    do: Enum.uniq(@kinds ++ for(e <- rows, e["op"] == "approve_kind", do: e["kind"]))

  defp edit(%{doc: %{retired: true}}, op, _) when op not in ~w(restore narrow),
    do: refuse("Restore this retired noun first.")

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
        {:ok, EventCommands.held_for(mints, row) ++ [row] ++ placed(c, row)}
      end
    end
  end

  defp edit(c, op, a) when op in ~w(merge propose_merge decline_merge) do
    with %{sides: [_], retired: false} = other <- Enum.find(c.docs, &(&1.noun == a["other"])),
         true <- length(c.doc.sides) == 1 and other.noun != c.noun,
         true <- decision?(op, c.doc, other, a) do
      add(c, op, Map.take(a, ~w(other text)), c.doc.names ++ other.names)
    else
      _ -> refuse("Name two separate active nouns and give the proposal's reason or decision.")
    end
  end

  defp edit(c, "split", _) do
    case active_merge(c.doc) do
      [merge] -> add(%{c | noun: c.doc.noun}, "split", %{"other" => merge["other"]}, [merge])
      [] -> refuse("This noun is separate.")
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

  defp placed(%{doc: %{kind: "event"}}, %{"op" => "observe", "about" => [_ | _]}), do: []

  defp placed(%{doc: %{kind: "event"}} = c, %{"op" => "observe"} = row),
    do: EventCommands.place_written(c, row)

  defp placed(_c, _row), do: []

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
    embedded = for %{kind: "noun", ref: ref} <- Citations.extract(a["text"]), do: "noun/" <> ref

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

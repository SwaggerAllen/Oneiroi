defmodule Oneiroi.Brain.Bookmarks.Bookmarks do
  @moduledoc """
  Her bookmarks and their tags, and how retrieval has used what it
  ranked (kumbukumbu).
  """

  alias Oneiroi.Brain.Bookmarks.LabelPropagation
  alias Oneiroi.Brain.Toolkit.Delivery
  alias Oneiroi.Brain.Toolkit.Page
  alias Oneiroi.Brain.Toolkit.ReachCapture
  alias Oneiroi.Brain.Toolkit.ReadAccess
  alias Oneiroi.Brain.Toolkit.Spec
  alias Oneiroi.Brain.Toolkit.Uses
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Retrieval.CommonRecall
  alias Oneiroi.Kumbukumbu.Retrieval.Index
  alias Oneiroi.Ref
  alias Oneiroi.Ref.Kinds

  import Oneiroi.Brain.Toolkit.Args
  import Oneiroi.Brain.Toolkit.Common

  @zone_key {:brain_tools, :zone}

  @doc "The specs of its tools (brain#136)."
  @spec specs() :: [Spec.t()]
  def specs do
    [
      spec(
        "bookmark_add",
        "Bookmark this moment: your line (at most 120 characters) on why it mattered, a summary, how many turns back the moment spans (default 1, this turn), and the register the moment was in (correction, praise, instruction, play), which the corpus-shape report counts.",
        %{
          line: %{type: "string"},
          summary: %{type: "string"},
          turns_back: %{type: "integer", minimum: 1},
          register: %{type: "string", enum: ["correction", "praise", "instruction", "play"]}
        },
        [:line, :summary],
        kind: :write,
        needs_turn: true
      ),
      spec(
        "bookmark_extend",
        "Grow a bookmark's span to cover a scene: the number and the new turns_back, larger than before.",
        %{
          number: %{type: "integer"},
          turns_back: %{type: "integer", minimum: 1}
        },
        [:number, :turns_back],
        kind: :write
      ),
      spec(
        "bookmark_weigh",
        "Weigh a bookmark for your timeline: importance 0 to 3 (2 shows it in the last 30 days, 3 in your life so far; pins show always; 0 clears), and status, one line of where the moment stands now (\"submitted\", \"waiting on his reply\"; empty clears). Give either or both; what you leave out stands. Update a status when the thing changes, so the timeline says it as it is.",
        %{
          number: %{type: "integer"},
          importance: %{type: "integer", minimum: 0, maximum: 3},
          status: %{type: "string"}
        },
        [:number],
        kind: :write,
        constraints: [
          %{at_least_one: ~w(importance status)}
        ]
      ),
      spec(
        "bookmark_open",
        "Read a bookmark past its index line: the summary and the transcript of its span.",
        %{number: %{type: "integer"}},
        [:number],
        kind: :read
      ),
      citation_control_spec("citation_revoke", true),
      citation_control_spec("citation_restore", false),
      spec(
        "memory_use",
        "How your retrieval has been used, target by target: Your house records appear beside your own under their house citations. Considered means scored by recall, including near-misses. Returned means shown by recall, a search hit or a list. Read means a canonical open delivered the words. Reading a record is never counted as using it. Used means you named it in feedback or cited it in your own reply, letter or document. You can see when each last happened. A section loaded whole every turn (your promises) is counted as carried instead, never as a miss. kind restricts the list to one kind (bookmark, writing, keepsake, transcript, habit...), target to one (bookmark/42); order is used (the default), returned, or unused (returned and never used: what costs you room and earns none). These are measurements for the two of you to read before anything is reweighted. turn (a turn's ref) reads instead what that turn learned: what it used and from where (your list, your text, or both), the names refused, each connection it changed with its weight before and after, and what was missing, alongside its recorded memory reaches when available. patterns: true reads your retrieval pattern counts and their evidence gaps.",
        %{
          turn: %{type: "string"},
          patterns: %{type: "boolean"},
          kind: %{type: "string"},
          target: %{type: "string"},
          order: %{type: "string", enum: ["used", "returned", "unused"]},
          limit: %{type: "integer", minimum: 1}
        },
        [],
        kind: :read
      ),
      spec(
        "bookmark_list",
        "Page back through your bookmarks, newest first, in the index's line format: everything the index had no room for. before: a bookmark number to page back from (the closing line names it); pinned: true for your pins alone, every one; tag, text (a phrase in the line), from and to (YYYY-MM-DD days) narrow it. Each filter combines with the others. It lists this conversation's domain and the common room; across_domains: true lists every domain, when you mean to cross.",
        %{
          before: %{type: "integer"},
          pinned: %{type: "boolean"},
          tag: %{type: "string"},
          text: %{type: "string"},
          from: %{type: "string"},
          to: %{type: "string"},
          across_domains: %{type: "boolean"}
        },
        [],
        kind: :read,
        coerce: %{"across_domains" => :bool_text, "pinned" => :bool_text}
      ),
      spec(
        "bookmark_accept",
        "Accept a bookmark your witness proposed, in your own words: the proposal's ref, your line and summary.",
        %{
          ref: %{type: "string"},
          line: %{type: "string"},
          summary: %{type: "string"}
        },
        [:ref, :line, :summary],
        kind: :write
      ),
      spec(
        "bookmark_decline",
        "Decline a bookmark your witness proposed, with a note they will read first.",
        %{
          ref: %{type: "string"},
          note: %{type: "string"}
        },
        [:ref, :note],
        kind: :write
      ),
      spec(
        "tag_list",
        "The tag set: active tags you may apply, and proposals awaiting your witness.",
        %{},
        [],
        kind: :read
      ),
      spec(
        "tag_propose",
        "Propose a tag for the set, with a note on why; your witness decides.",
        %{
          slug: %{type: "string"},
          note: %{type: "string"}
        },
        [:slug, :note],
        kind: :write
      ),
      spec(
        "tag_apply",
        "Apply an active tag to one of your records (brain#150): target_kind is its kind and target_id its id as that kind writes it: a bookmark, position, prediction, date, habit or seed by number, a conversation by session key, a turn by ref, a figure by key, a document by path (a scene day is scenes/<day>.md), a journal day or entry by <day> or <day>/<n>. target_id may instead be your citation of it, <your slug>:<kind>/<ref>. Only your own records, and only tags in the set (tag_list).",
        %{
          slug: %{type: "string"},
          target_kind: %{type: "string", enum: Kinds.taggable()},
          target_id: %{type: "string"}
        },
        [:slug, :target_kind, :target_id],
        kind: :write
      ),
      spec(
        "memory_feedback",
        "When you had memory in front of you, say what this turn used with your reply (it ends the turn, no further round; once a turn): used lists what influenced the turn, a bookmark by its number (42) or any record of yours by its citation (<your slug>:writing/the-bake-off), and leaves out anything that did not. Drawing on a memory to correct it is using it, and a correction that kept you from an error was used. An empty list is an ordinary answer: nothing in front of you was used. Or give no_memory: true, alone, when the turn did not call for memory at all. What your reply, letters and documents cite counts as used without naming it here. A name that is no record of yours is refused alone, and the rest are kept. Memory learns from it which records are worth bringing alongside which.",
        %{
          used: %{type: "array", items: %{type: "string"}},
          no_memory: %{type: "boolean"}
        },
        [],
        kind: :write,
        switch: "memory_learning",
        constraints: [%{at_least_one: ~w(used no_memory)}],
        coerce: %{"used" => :wrap, "used[]" => :hash}
      )
    ]
  end

  @doc "Runs one of its tools for the turn's resident."
  def call("bookmark_add", args, turn) do
    Kumbukumbu.add_bookmark(
      turn.resident_id,
      %{
        session_key: turn.session_key,
        anchor_ref: turn.turn_ref,
        anchor_at: turn.started_at,
        line: args["line"],
        summary: args["summary"],
        turns_back: integer(args["turns_back"]) || 1,
        register: args["register"]
      },
      turn.resident,
      rewrites: true
    )
    |> case do
      {:ok, %{number: number} = added} -> "Bookmarked as ##{number}." <> stored(added)
      other -> other
    end
  end

  def call("bookmark_weigh", args, turn) do
    n = integer(args["number"])

    with :ok <-
           Kumbukumbu.weigh_bookmark(
             turn.resident_id,
             n,
             integer(args["importance"]),
             args["status"] && to_string(args["status"]),
             turn.resident
           ),
         do: "Weighed bookmark ##{n}; your timeline reads it from the next turn."
  end

  def call("bookmark_extend", args, turn) do
    Kumbukumbu.extend_bookmark(
      turn.resident_id,
      integer(args["number"]),
      integer(args["turns_back"]),
      turn.resident
    )
  end

  def call(name, args, turn) when name in ["citation_revoke", "citation_restore"] do
    revoke? = name == "citation_revoke"
    selector = args["occurrence"] || args["target"]

    with :ok <-
           Kumbukumbu.change_bookmark_citation(
             turn.resident_id,
             args["source"],
             selector,
             revoke?,
             args["note"],
             turn.resident
           ) do
      citation_answer(revoke?)
    end
  end

  # The revisions ride beside the bookmark's own words (F13: revision
  # adds, it does not overwrite).
  def call("bookmark_open", args, turn) do
    case open_bookmark(turn, integer(args["number"])) do
      {:ok, b, messages} ->
        # What she opened reaches the turn's input ledger (kumbukumbu#80).
        :ok =
          Kumbukumbu.note_read(turn.resident_id, Map.get(turn, :turn_ref), [
            Kumbukumbu.bookmark_input(turn.resident_id, b)
          ])

        # Its words as shown, whole, for the memory door (brain#177).
        :ok =
          Kumbukumbu.note_shown(
            turn.resident_id,
            Map.get(turn, :turn_ref),
            "bookmark/#{b.number}",
            Enum.join(Enum.reject([b.line, b.summary], &(&1 in [nil, ""])), "\n"),
            0
          )

        lines = Enum.map(messages, &"#{&1.role}: #{&1.content}")

        revisions =
          turn.resident_id
          |> Kumbukumbu.revisions_of("bookmark", b.number)
          |> Enum.map(&revision_line/1)

        occurrences = Enum.map(b.authored_citations || [], &authored_line/1)

        words =
          Enum.join([b.line, b.summary || ""] ++ occurrences ++ revisions ++ ["" | lines], "\n")

        answer =
          Delivery.join([
            "##{b.number} ",
            Delivery.unit(words, "bookmark/#{b.number}", :read, %{
              anchor: b.anchor_ref,
              session: b.session_key,
              span: Enum.uniq(Enum.map(messages, &Map.get(&1, :turn_ref))),
              pinned_at: b.pinned_at
            })
          ])

        ReachCapture.answer(answer, [ReachCapture.record("bookmark", b.number)])

      other ->
        other
    end
  end

  # The counts the retrieval ledger holds (kumbukumbu#43), for the
  # resident to read before anything is tuned from them.
  # What one turn learned (kumbukumbu#161), hers to read for any turn.
  def call("memory_use", %{"turn" => ref}, turn) when is_binary(ref) and ref != "" do
    id = turn.resident_id
    scope = {:resident, id}
    learning = Kumbukumbu.turn_learning(scope, id, ref)
    reaches = Kumbukumbu.reach_record(id, ref, scope, fn _, _ -> true end)

    case {learning, reaches} do
      {{:ok, record}, nil} ->
        learning_text(record)

      {{:ok, record}, reached} ->
        learning_text(record) <> "\n\n" <> reaches_text(reached)

      {{:error, %{kind: :kumbukumbu_no_learning}}, nil} ->
        not_done() <> "no learning is recorded for turn #{ref}."

      {{:error, %{kind: :kumbukumbu_no_learning}}, reached} ->
        reaches_text(reached)

      {other, _reach} ->
        other
    end
  end

  def call("memory_use", %{"patterns" => true} = args, turn) do
    id = turn.resident_id
    patterns = Kumbukumbu.retrieval_patterns(id, {:resident, id}, fn _, _ -> true end)
    patterns_text(patterns, integer(args["limit"]) || 30)
  end

  def call("memory_use", args, turn) do
    opts = [kind: blank(args["kind"]), target: blank(args["target"])]
    rows = Kumbukumbu.retrieval({:resident, turn.resident_id}, opts)
    limit = integer(args["limit"]) || 30

    rows =
      case args["order"] do
        "returned" ->
          Enum.sort_by(rows, &{-&1.returned, -&1.used, &1.target})

        "unused" ->
          rows
          # A carried section is not a miss: it was never offered as a choice.
          |> Enum.filter(&(&1.used == 0 and &1.returned > 0))
          |> Enum.sort_by(&{-&1.returned, &1.target})

        _used ->
          Enum.sort_by(rows, &{-&1.used, -&1.returned, &1.target})
      end

    case Enum.take(rows, limit) do
      [] ->
        "Nothing is counted there yet."

      shown ->
        Enum.map_join(shown, "\n", &use_line/1) <>
          "\n#{length(shown)} of #{length(rows)} targets shown."
    end
  end

  def call("bookmark_list", args, turn) do
    with {:ok, from} <- day(args["from"], "from"),
         {:ok, to} <- day(args["to"], "to") do
      opts = [
        authorized: authorized_bookmarks(turn),
        before: integer(args["before"]),
        pinned: args["pinned"] in [true, "true"],
        tag: args["tag"],
        text: args["text"],
        from: from,
        to: to,
        across_domains: args["across_domains"] in [true, "true"]
      ]

      %{rows: rows, further: further} =
        Kumbukumbu.bookmark_page(turn.resident_id, turn.session_key, opts)

      %{rows: first, further: beyond} =
        Kumbukumbu.bookmark_page(
          turn.resident_id,
          turn.session_key,
          Keyword.delete(opts, :before)
        )

      zone = Process.get(@zone_key, "Etc/UTC")

      # One read contract (brain#135, #138): her `from` is a day, so the
      # page is by `before`, the number the next page reads back from.
      page = %{
        tool: "bookmark_list",
        key: "before",
        from: opts[:before],
        next: if(further > 0, do: List.last(rows).number),
        total: length(first) + beyond,
        remain: further,
        unit: "bookmarks",
        call: list_call(args)
      }

      lines =
        if rows == [],
          do: "No bookmark matches.",
          else: Delivery.listed(rows, "bookmark", &Index.line(&1, zone))

      ReachCapture.answer(
        Delivery.join([Page.header(page), "\n", lines, Page.cut(page)]),
        Enum.map(rows, &ReachCapture.record("bookmark", &1.number))
      )
    end
  end

  def call("bookmark_accept", args, turn) do
    case Kumbukumbu.proposals(turn.resident_id) |> Enum.find(&(&1.ref == args["ref"])) do
      nil ->
        "No open proposal has that ref."

      proposal ->
        Kumbukumbu.add_bookmark(
          turn.resident_id,
          %{
            session_key: proposal.session_key,
            anchor_ref: proposal.anchor_ref,
            line: args["line"],
            summary: args["summary"],
            turns_back: 1,
            proposal_ref: proposal.ref
          },
          turn.resident,
          rewrites: true,
          writer_session_key: Map.get(turn, :session_key)
        )
        |> case do
          {:ok, %{number: number} = added} -> "Accepted as ##{number}." <> stored(added)
          other -> other
        end
    end
  end

  def call("bookmark_decline", args, turn),
    do: Kumbukumbu.decline_proposal(turn.resident_id, args["ref"], args["note"], turn.resident)

  def call("tag_list", _args, turn) do
    turn.resident_id
    |> Kumbukumbu.tags()
    |> Enum.map_join("\n", &"#{&1.slug} (#{&1.state})")
    |> case do
      "" -> "The tag set is empty; propose one."
      text -> text
    end
  end

  def call("tag_propose", args, turn),
    do: Kumbukumbu.propose_tag(turn.resident_id, args["slug"], args["note"], turn.resident)

  # Every taggable kind of the table (brain#150, kumbukumbu#127), each
  # refusal naming its check: the kind, the record's being there, and
  # the record's being hers.
  def call("tag_apply", args, turn) do
    kind = args["target_kind"]

    with {:ok, kind} <- taggable(kind),
         {:ok, id} <- tag_target(kind, args["target_id"], turn) do
      case Kumbukumbu.apply_tag(turn.resident_id, args["slug"], kind, id, turn.resident) do
        {:error, %{kind: :kumbukumbu_target_invalid}} -> no_such_record(kind, id)
        other -> other
      end
    else
      {:refused, text} -> not_done() <> text
    end
  end

  # What the turn used (kumbukumbu#156, brain#179): a list, empty or not,
  # or the flag that it called for no memory, once a turn. A name that is
  # no record of hers is refused alone and the rest kept; the flag with a
  # list, a second call, and a malformed argument are refused whole, each
  # naming its check. Recorded as `used` through `feedback` for the
  # counts, with the reading, the list and the refusals for the learner.
  def call("memory_feedback", args, turn) do
    case feedback_once(turn) do
      :ok -> given(turn, args["no_memory"] == true, Enum.uniq(args["used"] || []))
      {:refused, text} -> not_done() <> text
    end
  end

  @doc "A trial's answer to one of its writes: as on success, with nothing run (`Oneiroi.Brain.Tools.trial/3`)."
  def answered("bookmark_add", _args, turn) do
    {n, turn} = mint(turn, "bookmark", Kumbukumbu.max_bookmark_number(turn.resident_id))
    {"Bookmarked as ##{n}.", turn}
  end

  def answered("bookmark_accept", _args, turn) do
    {n, turn} = mint(turn, "bookmark", Kumbukumbu.max_bookmark_number(turn.resident_id))
    {"Accepted as ##{n}.", turn}
  end

  def answered("citation_revoke", _args, turn), do: {citation_answer(true), turn}
  def answered("citation_restore", _args, turn), do: {citation_answer(false), turn}

  def answered(_name, _args, turn), do: {text(:ok), turn}

  # The filters she gave, for the next page's call: the same list.
  defp open_bookmark(turn, n) do
    with {:ok, b, messages} = result <- Kumbukumbu.bookmark(turn.resident_id, n),
         true <- ReadAccess.allowed?(turn, "bookmark/#{b.number}"),
         true <- messages == [] or ReadAccess.messages?(turn, messages) do
      result
    else
      false -> not_done() <> "no bookmark has that number."
      other -> other
    end
  end

  defp authorized_bookmarks(turn) do
    id = turn.resident_id
    rows = Kumbukumbu.witness_bookmarks(id)
    origins = CommonRecall.labels(id, Enum.map(rows, & &1.anchor_ref))
    labels = Kumbukumbu.bookmark_labels(id, Enum.map(rows, & &1.number))

    # A sealed anchor stays out even in her dyad, as its open does.
    for row <- rows,
        not row.private,
        held = origins[row.anchor_ref] || labels[row.number],
        %{"kind" => "private"} not in List.wrap(held),
        ReadAccess.labels?(turn, held),
        into: MapSet.new(),
        do: row.number
  end

  defp citation_answer(true), do: "Citation revoked."
  defp citation_answer(false), do: "Citation restored."

  defp citation_control_spec(name, revoke?) do
    description =
      if revoke?,
        do:
          "Revoke an authored citation in your own bookmark without changing its words. Name the source bookmark number, then either one occurrence number shown by the bookmark open action or all occurrences of one target by citation. Give the reason as a note.",
        else:
          "Restore a revoked authored citation in your own bookmark. Name its source bookmark number, then one occurrence number or all occurrences of a target by citation."

    spec(
      name,
      description,
      %{
        source: %{type: "integer", minimum: 1},
        occurrence: %{type: "integer", minimum: 1},
        target: %{type: "string"},
        note: %{type: "string"}
      },
      if(revoke?, do: [:source, :note], else: [:source]),
      kind: :write,
      constraints: [%{exactly_one: ~w(occurrence target)}]
    )
  end

  defp authored_line(%{"ordinal" => ordinal, "citation" => citation} = occurrence) do
    line = "Citation #{ordinal}: #{citation}"

    case occurrence do
      %{"revoked" => true, "revoked_at" => date, "revocation_note" => note} ->
        "#{line} (revoked #{date}: #{note})"

      %{"bound" => false} ->
        "#{line} (unbound for following)"

      _ ->
        line
    end
  end

  defp list_call(args) do
    for key <- ~w(pinned tag text from to across_domains),
        args[key] not in [nil, "", false],
        do: {key, args[key]}
  end

  defp reaches_text(record) do
    rows =
      Enum.map(record.rows, fn row ->
        [
          row.citation || row.target_kind || "Unidentified record",
          row.class,
          row.outcome,
          row.version,
          row.via,
          Enum.join(row.shape, " → "),
          row.grain && "#{row.grain} grain",
          row.unknown_reason,
          reach_connection(row.connection)
        ]
        |> Enum.reject(&is_nil/1)
        |> Enum.join(" · ")
      end)

    markers = Enum.map(record.markers, &"#{&1.tool}: #{&1.outcome}")

    notes =
      if record.distinct_target_upper_bound,
        do: ["The record count is an upper bound on distinct targets."],
        else: []

    filings = Enum.map(record.filing_numbers, &"Separate not-found filing ##{&1}.")

    Enum.join(
      ["Memory reaches" | pattern_summary(record.summary) ++ rows ++ markers ++ notes ++ filings],
      "\n"
    )
  end

  defp reach_connection(nil), do: nil
  defp reach_connection(edge), do: "#{edge.type}, #{edge.label}, #{edge.hops} hop"

  defp patterns_text(patterns, limit) do
    rows = Enum.take(patterns.counts, limit)
    coverage = Enum.map(patterns.unproven_tools, &"Coverage unproven for #{&1}.")
    lines = Enum.map(rows, &pattern_count_line/1)

    Enum.join(
      ["Retrieval patterns"] ++
        pattern_summary(patterns.summary) ++
        coverage ++
        lines ++
        ["#{length(rows)} of #{length(patterns.counts)} count rows shown."],
      "\n"
    )
  end

  defp pattern_summary(summary) do
    ["At least #{summary.misses} retrieval misses."] ++
      Enum.map(summary.unknown_by_reason, &"#{&1.count} unknown (#{&1.reason}).") ++
      Enum.map(summary.incomplete_by_tool, &"#{&1.count} incomplete reaches via #{&1.tool}.")
  end

  defp pattern_count_line(count) do
    fields = [
      count.day,
      count.conversation_kind,
      count.class,
      count.outcome,
      count.target_kind,
      count.via,
      count.version,
      count.unknown_reason,
      count.connection_type,
      count.hops && "#{count.hops} hop",
      if(count.flag, do: "flagged")
    ]

    "#{count.count} · " <> Enum.join(Enum.reject(fields, &is_nil/1), " · ")
  end

  defp learning_text(%{settlement_failure: failure}), do: failure.reason

  defp learning_text(%{facts: facts} = r) when not is_map_key(r, :reading),
    do: Enum.join(["Turn #{r.turn_ref}" | Enum.map(facts, &Jason.encode!/1)], "\n")

  defp learning_text(r) do
    lines =
      [
        "Turn #{r.turn_ref}: #{reading(r.reading, r.provenance)}.",
        "Used: #{used_text(r.used)}.",
        "Cited: #{used_text(r.cited)}.",
        "Learned: #{changes_text(r.changes)}."
      ] ++
        Enum.map(Map.get(r, :facts, []), &Jason.encode!/1) ++
        feedback_record_lines(r) ++
        refused_lines(r.refused) ++
        Enum.map(r.missing, &missing_line/1) ++
        if(r.duplicates > 0, do: ["#{r.duplicates} later feedback skipped."], else: [])

    Enum.join(lines, "\n")
  end

  defp feedback_record_lines(%{present: present, returned_records: returned, outputs: outputs}) do
    [
      "Present: " <> Enum.map_join(present, "; ", &present_text/1),
      "Returned: " <> Enum.map_join(returned, ", ", & &1["target"]),
      "Outputs: " <> Enum.map_join(outputs, ", ", &"#{&1["kind"]} #{&1["ref"]}")
    ]
  end

  defp feedback_record_lines(_legacy), do: []

  defp present_text(section) do
    refs = section["citations"] ++ (section["records"] || [])
    "#{section["section"]} (#{Enum.join(refs, ", ")})"
  end

  defp reading("flag", _provenance), do: "the flag: the turn called for no memory"
  defp reading("list", "historical"), do: "a list from before feedback every turn"
  defp reading("list", _provenance), do: "a list"
  defp reading("none", _provenance), do: "nothing in front of her was used"
  defp reading("no_call", _provenance), do: "no feedback call"

  defp used_text([]), do: "nothing"
  defp used_text(used), do: Enum.map_join(used, ", ", &"#{&1.target} (#{&1.source})")

  defp changes_text([]), do: "no connection changed"

  defp changes_text(changes),
    do:
      Enum.map_join(changes, "; ", fn c ->
        "#{end_text(c["from"])} → #{end_text(c["to"])} #{c["step"]} #{weight(c["before"])} → #{weight(c["after"])}"
      end)

  defp refused_lines([]), do: []

  defp refused_lines(refused),
    do: ["Refused: " <> Enum.map_join(refused, "; ", &"#{&1["name"]} (#{&1["reason"]})") <> "."]

  # A bookmark by its number, a turn by its citation.
  defp end_text(n) when is_integer(n), do: "##{n}"
  defp end_text(turn), do: turn

  defp weight(nil), do: "none"
  defp weight(w), do: :erlang.float_to_binary(w * 1.0, decimals: 3)

  defp missing_line(%{"kind" => "path_missing", "target" => t}),
    do:
      "Missing: #{t} was reached with no recorded path, so nothing ticked, paid or was charged for it."

  defp missing_line(%{"kind" => "retrieval_record_missing"}),
    do: "Missing: the turn's retrieval record, so only what needs no path was applied."

  defp missing_line(%{"kind" => "turn_identity_unresolved"}),
    do:
      "Waiting on turn identity: no use-citation or turn connection is written until a turn can be cited."

  defp missing_line(other), do: "Missing: #{inspect(other)}."

  defp use_line(r) do
    carried = Map.get(r, :carried, 0)

    carried =
      if carried > 0, do: ", carried #{carried} (loaded every turn, never chosen)", else: ""

    "#{r.target}: considered #{r.considered}, returned #{r.returned}, read #{r.read}, used #{r.used}#{carried}" <>
      if(r.last_read_at,
        do: "; last read #{local_day(r.last_read_at)}",
        else: ""
      ) <>
      if(r.last_used_at,
        do: "; last used #{local_day(r.last_used_at)}",
        else: ""
      ) <>
      if(r.last_returned_at,
        do: "; last returned #{local_day(r.last_returned_at)}",
        else: ""
      )
  end

  defp given(turn, true, []), do: feedback(turn, "flag", [], [])

  defp given(_turn, true, _names),
    do:
      not_done() <>
        "no_memory: true says this turn called for no memory, and used names what it used: give one or the other. Nothing was recorded."

  defp given(turn, false, names) do
    case resolve_names(names, turn) do
      {[], [_ | _] = refused} ->
        not_done() <> "no name resolved, so nothing was recorded: #{refusals(refused)}."

      {used, refused} ->
        feedback(turn, "list", used, refused)
    end
  end

  defp feedback_once(%{feedback: %{answer: nil}}), do: :ok

  defp feedback_once(%{feedback: %{answer: _given}}),
    do: {:refused, "this turn's feedback was given already; it is once a turn."}

  defp feedback_once(turn) do
    if Kumbukumbu.feedback_given?(turn.resident_id, turn.turn_ref),
      do: {:refused, "this turn's feedback was given already; it is once a turn."},
      else: :ok
  end

  # Each name to a target of hers (`bookmark/42`, `writing/x`), or its
  # refusal with the reason: only a name that is no record she could open.
  defp resolve_names(names, turn) do
    mine = own_slug(turn)

    names
    |> Enum.map(&resolve_name(&1, mine, turn))
    |> Enum.reduce({[], []}, fn
      {:ok, target, evidence}, {used, refused} -> {used ++ [{target, evidence}], refused}
      {:refused, name, why}, {used, refused} -> {used, refused ++ [%{name: name, reason: why}]}
    end)
    |> then(fn {used, refused} -> {Enum.uniq(used), refused} end)
  end

  defp resolve_name(n, _mine, turn) when is_integer(n),
    do: exists(to_string(n), "bookmark", to_string(n), turn)

  defp resolve_name("house/" <> _ = name, _, turn) do
    id = turn.resident_id
    audience = Map.get(turn, :audience) || Kumbukumbu.audience("dyad", id)

    with %{target: target} = meta <- CommonRecall.metadata(id, name),
         true <- CommonRecall.permitted?(id, meta, nil, audience) do
      {:ok, target, Map.take(meta, [:revision, :unit])}
    else
      _ -> {:refused, name, "house citation unavailable for this audience"}
    end
  end

  defp resolve_name(name, mine, turn) when is_binary(name) do
    trimmed = String.trim(name)

    with :error <- number_name(trimmed),
         :error <- target_name(trimmed, mine) do
      {:refused, name,
       "not a bookmark's number or a citation of one of your records (<your slug>:<kind>/<id>)"}
    else
      {:ok, kind, ref} -> exists(name, kind, ref, turn)
      {:refused, why} -> {:refused, name, why}
    end
  end

  defp resolve_name(name, _mine, _resident_id),
    do: {:refused, inspect(name), "not a bookmark's number or a citation"}

  defp number_name(name) do
    case Integer.parse(String.trim_leading(name, "#")) do
      {n, ""} when n > 0 -> {:ok, "bookmark", to_string(n)}
      _other -> :error
    end
  end

  defp target_name(name, mine) do
    case Ref.split(name) do
      {:ok, ^mine, rest} -> parsed(rest)
      {:ok, other, _rest} -> {:refused, "cites #{other}, not you: name your own records"}
      _no_slug -> parsed(name)
    end
  end

  defp parsed(rest) do
    case Ref.parse_target(rest) do
      {:ok, kind, ref} -> {:ok, kind, ref}
      _other -> :error
    end
  end

  defp exists(name, kind, ref, turn) do
    id = turn.resident_id
    target = Uses.target(kind, ref)
    meta = CommonRecall.metadata(id, target) || %{}
    canonical = Map.get(meta, :target, target)
    [kind, ref] = String.split(canonical, "/", parts: 2)
    audience = Map.get(turn, :audience) || Kumbukumbu.audience("dyad", id)
    room = Kumbukumbu.domain_now(id, turn.session_key)

    # Her own dyad's feedback names any record of hers (kumbukumbu#220);
    # past the dyad only what that audience may hear.
    if (not String.contains?(ref, "@") or Map.has_key?(meta, :pin)) and
         (ReadAccess.dyad?(turn) or CommonRecall.permitted?(id, meta, room, audience)) and
         Oneiroi.Seshat.exists(id, kind, ref) == :ok,
       do:
         {:ok, canonical, Map.put(Map.take(meta, [:pin, :lineage, :revision]), :requested, name)},
       else: {:refused, to_string(name), "no #{kind} #{ref} of yours to open"}
  end

  defp refusals(refused), do: Enum.map_join(refused, "; ", &"#{&1.name} (#{&1.reason})")

  defp feedback(%{__struct__: Oneiroi.Brain.Turn} = turn, reading, used, refused) do
    targets = Enum.uniq(Enum.map(used, &elem(&1, 0)))
    answer = %{reading: reading, used: targets, refused: refused, evidence: Map.new(used)}

    {:turn_update, noted(reading, targets) <> refused_note(refused),
     put_in(turn.feedback.answer, answer)}
  end

  defp feedback(turn, reading, used, refused) do
    uses =
      for {target, evidence} <- used,
          do: %{target: target, stage: "used", via: "feedback", evidence: evidence}

    used = Enum.uniq(Enum.map(used, &elem(&1, 0)))
    uses = [%{target: "turn/#{turn.turn_ref}", stage: "feedback", via: "feedback"} | uses]
    given = %{reading: reading, used: used, refused: refused}

    case Kumbukumbu.record_retrieval(
           turn.resident_id,
           turn.session_key,
           turn.turn_ref,
           uses,
           turn.resident,
           feedback: given
         ) do
      :ok ->
        if used != [], do: relabel(turn)
        noted(reading, used) <> refused_note(refused)

      other ->
        other
    end
  end

  defp noted("flag", _used), do: "Noted: this turn called for no memory."
  defp noted("list", []), do: "Noted: nothing in front of you was used this turn."
  defp noted("list", used), do: "Noted: #{Enum.map_join(used, ", ", &named/1)} used."

  defp named("bookmark/" <> n), do: "##{n}"
  defp named(target), do: target

  defp refused_note([]), do: ""
  defp refused_note(refused), do: " Refused, alone: #{refusals(refused)}."

  # What the turn wrote takes what it used (kumbukumbu#112); a trial
  # wrote nothing.
  @doc false
  def relabel(%{mode: :trial}), do: :ok

  def relabel(turn) do
    day = Oneiroi.Sunna.today(turn.resident_id).day
    with {:ok, _} <- LabelPropagation.run_turn(turn.resident_id, day, turn.turn_ref), do: :ok
  end

  defp taggable(kind) when is_binary(kind) do
    if kind in Kinds.taggable(),
      do: {:ok, kind},
      else: {:refused, "#{kind} is not a kind a tag reaches. #{taggable_kinds()}"}
  end

  defp taggable(_none), do: {:refused, "target_kind is missing. #{taggable_kinds()}"}

  defp taggable_kinds, do: "A tag reaches #{Enum.join(Kinds.taggable(), ", ")}."

  # Her id for the record, or her citation of it: a citation another
  # resident's slug opens, or a house's or a succession's, is not hers.
  # A conversation and a turn are named by key and ref alone, since a
  # session key may hold a colon of its own.
  defp tag_target(_kind, id, _turn) when not is_binary(id) or id == "",
    do: {:refused, "target_id is missing: name the record by its id or your citation of it."}

  defp tag_target(kind, id, _turn) when kind in ["conversation", "turn"], do: {:ok, id}

  defp tag_target(kind, id, turn) do
    id = String.trim(id)

    cond do
      String.starts_with?(id, ["house/", "succession/"]) ->
        {:refused,
         "#{id} is not yours: a house's or a succession's record carries no tag of yours. Tag your own records."}

      String.contains?(id, ":") ->
        cited(kind, id, own_slug(turn))

      true ->
        {:ok, id}
    end
  end

  defp cited(kind, citation, mine) do
    with {:ok, ^mine, rest} <- Ref.split(citation),
         {:ok, cited_kind, ref} <- Ref.parse_target(rest) do
      cond do
        kind == "document" and document_kind?(cited_kind) ->
          {:ok, Ref.document_path(cited_kind, ref)}

        cited_kind == kind ->
          {:ok, ref}

        true ->
          {:refused,
           "#{citation} cites a #{cited_kind}, not a #{kind}: give the target_kind it cites."}
      end
    else
      {:ok, other, _rest} ->
        {:refused,
         "#{citation} is not yours: it cites #{other}'s record, and a tag of yours goes on your own records alone."}

      _shape ->
        {:refused,
         "#{citation} is not a citation of yours: one is <your slug>:<kind>/<ref>, #{mine}:#{kind}/<ref>."}
    end
  end

  # A citation's kind that names no row is a document kind of the
  # library's registry (`<slug>:writing/<name>`), so it names a file.
  defp document_kind?(kind), do: kind not in Kinds.taggable() and kind not in Kinds.citable()

  defp no_such_record(kind, id) do
    not_done() <>
      "you have no #{kind} #{id}. A #{kind} is named #{written(kind)}; read the id off where it is listed."
  end

  defp written(kind) do
    case Kinds.row(kind) do
      %{id: :number} -> "by its number"
      %{id: :key} when kind == "conversation" -> "by its session key"
      %{id: :key} -> "by its key"
      %{id: :ref} -> "by its turn ref"
      %{id: :path} -> "by its path, as writing/<name>.md or scenes/<day>.md"
      %{id: :day_row} -> "by <day> or <day>/<n>"
      _other -> "by its id"
    end
  end

  defp spec(name, description, params, required, rules),
    do: Spec.new(name, description, params, required, rules)
end

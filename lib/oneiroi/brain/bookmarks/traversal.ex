defmodule Oneiroi.Brain.Bookmarks.Traversal do
  @moduledoc """
  Her traversal (brain#178; kumbukumbu#148 to #155): one tool that takes
  an expression and answers with the run, every hop's citations with
  their routes, the documents of its `( )` terms and each cut named,
  under the read contract every paged tool keeps (#135, #139): a header,
  a refusal named, and, short of the end, the exact call that reads on.
  A cut is continued by `continue`, a long answer read on by `run` and
  `from`.

  What it returned is counted as returned, through this tool, by the
  turn's uses (`Oneiroi.Brain.Toolkit.Uses`), never used and never learned from;
  with no turn open it answers and counts nothing. A search finds
  starting points; this follows connections from them.
  """

  alias Oneiroi.Brain.Toolkit
  alias Oneiroi.Brain.Toolkit.Spec
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu
  @tool "memory_traverse"

  @doc "The specs of its tools (brain#136)."
  @spec specs() :: [Spec.t()]
  def specs do
    [
      spec(
        @tool,
        "Follow connections in your memory in one call: from these records, along these connections, to records like these, filtered and ranked. A search finds starting points; this follows connections from them. expression: a start (a citation such as lily:bookmark/42, or a selector: * one element, ** zero or more, as lily:bookmark/*), then up to 5 hops, each | and a term; [a, b] is an array (a fork after |, a merge before it); ( ) around a term also returns its records' documents; a {key=value, ...} block before a term filters that hop: citation and memory (a minimum score, inclusive, or positive, all, off), dir (out, in, both), results (keep the top N). A block before the start sets the defaults for every hop; with none, {citation=all, memory=positive, dir=out}. Every kind default context recalls is reached: bookmarks, turns (lily:transcript/<conversation>/<turn>), journal rows, scenes, positions, documents, letters, noun parts and the house units you can read. The answer lists every hop's citations, each with the route it came by, and names each cut with the call that continues it: continue with the run's number. run and from read a long answer on. Give expression, continue or run.",
        %{
          expression: %{type: "string"},
          continue: %{type: "integer", minimum: 1},
          run: %{type: "integer", minimum: 1},
          from: %{type: "integer", minimum: 0}
        },
        [],
        kind: :read,
        constraints: [
          %{exactly_one: ~w(expression continue run)},
          %{when: {"from", :any}, all: ~w(run)}
        ]
      )
    ]
  end

  @doc "Runs a call."
  def call(@tool, args, turn), do: Toolkit.delivery_text(deliver(args, turn))

  def deliver(args, turn) do
    case which(args) do
      {:ok, :expression, text} ->
        answer(Kumbukumbu.traversal_run(turn.resident_id, text, ctx(turn)), turn, 0)

      {:ok, :continue, n} ->
        answer(Kumbukumbu.traversal_continue(turn.resident_id, n, ctx(turn)), turn, 0)

      {:ok, :run, n, from} ->
        page(turn, n, from)

      {:refused, why} ->
        "Not done: " <> why
    end
  end

  # Exactly one of expression, continue and run; malformed arguments are
  # refused by name, never guessed at.
  defp which(args) do
    given = for k <- ["expression", "continue", "run"], Map.has_key?(args, k), do: k

    case given do
      ["expression"] ->
        with :ok <- no_from(args, "expression"),
             {:ok, t} <- text(args["expression"]),
             do: {:ok, :expression, t}

      ["continue"] ->
        with :ok <- no_from(args, "continue"),
             {:ok, n} <- number(args["continue"], "continue"),
             do: {:ok, :continue, n}

      ["run"] ->
        with {:ok, n} <- number(args["run"], "run"),
             {:ok, from} <- offset(args["from"]),
             do: {:ok, :run, n, from}

      given ->
        neither_or_both(given)
    end
  end

  defp neither_or_both([]),
    do:
      {:refused,
       "give expression (a new traversal), continue (a run's number, to continue its cut) or run (a run's number, with from, to read its answer on)"}

  defp neither_or_both(many),
    do: {:refused, "give one of expression, continue and run, not #{Enum.join(many, " and ")}"}

  defp text(t) when is_binary(t) and t != "", do: {:ok, t}

  defp text(_other),
    do: {:refused, "expression is the traversal as text, e.g. lily:bookmark/42 | lily:bookmark/*"}

  defp no_from(%{"from" => from}, what) when not is_nil(from),
    do: {:refused, "from reads a run's answer on, with run; a call with #{what} starts from 0"}

  defp no_from(_args, _what), do: :ok

  defp number(n, _key) when is_integer(n) and n > 0, do: {:ok, n}

  defp number(n, key),
    do: {:refused, "#{key} is a run's number, a whole number from 1: #{inspect(n)} is not one"}

  defp offset(nil), do: {:ok, 0}
  defp offset(n) when is_integer(n) and n >= 0, do: {:ok, n}

  defp offset(n),
    do: {:refused, Toolkit.page_bad_from(n) |> String.replace_prefix("Not done: ", "")}

  defp ctx(turn),
    do: %{
      session_key: Map.get(turn, :session_key),
      turn_ref: Map.get(turn, :turn_ref),
      actor: turn.resident,
      record: Map.get(turn, :mode) != :trial
    }

  defp answer({:refused, reason}, _turn, _from),
    do:
      "Not done: the expression is refused before it ran: #{reason}. Nothing was returned or counted."

  defp answer({:ok, %{number: n, view: view}}, turn, from) do
    note_reads(turn, view)
    bounded(turn, n, view, from)
  end

  defp page(turn, n, from) do
    case Kumbukumbu.traversal_get(turn.resident_id, n) do
      nil ->
        "Not done: no run #{n} of yours: a traversal's answer names its run."

      %{refused: reason} when is_binary(reason) ->
        "Not done: run #{n} was refused before it ran (#{reason}); it has no answer to read."

      row ->
        view = Kumbukumbu.traversal_her_view(row)

        if Map.has_key?(view, :whose),
          do: splat_answer(turn, n, view, from),
          else: readback(turn, n, view, from)
    end
  end

  # A run read back in a later turn is a deliberate read
  # (kumbukumbu/domains#17, T273): what it shows joins this turn's ledger.
  defp readback(turn, n, view, from) do
    note_reads(turn, view)
    bounded(turn, n, view, from)
  end

  @doc """
  A splat's run as she reads it (brain/bookmarks#2, kumbukumbu/traversal#6),
  the tool's answer and its readback alike: a header, the expression and
  whose it is, the audience, the anchors with why each came and its
  labels, the reached records each with its route, the cut, the doors and
  the withheld line, under the read contract (brain#135, brain#139), read
  on by `memory_traverse` with `run` and `from`. Each anchor and
  reached record joins the turn's ledger under the labels it was
  returned with, and any that apply now (kumbukumbu/domains#17); the
  withheld line joins nothing. Each is one returned unit, its routes its
  evidence.
  """
  @spec splat_answer(map(), pos_integer() | nil, map(), non_neg_integer() | nil) :: term()
  def splat_answer(turn, n, view, from) do
    slug = Kumbukumbu.traversal_slug(turn.resident_id)
    note_splat(turn, view, slug)
    items = Enum.flat_map(view.hops, & &1.items)
    # Each record's words as she can open it now (brain/bookmarks#2).
    words =
      Kumbukumbu.splat_record_lines(
        turn.resident_id,
        Enum.map(view.start ++ items, & &1.citation)
      )

    lines = splat_lines(view, n, slug, words)
    text = Toolkit.delivery_join(lines, "\n")
    bound = Config.fetch!(:brain, :tool_result_chars)
    from = if from in [nil, 0], do: nil, else: from
    call = if n, do: [{"run", n}], else: []
    page = Toolkit.page_answer_window(@tool, call, text, from, bound)
    page.text
  end

  # Each anchor, reached record, waypoint a route names and drawn record a
  # shown route starts from or passes joins the turn's ledger under its own
  # labels (kumbukumbu/domains#17).
  defp note_splat(turn, view, slug) do
    waypoints =
      for w <- Map.get(view, :waypoints, []) ++ Map.get(view, :draws, []),
          do: %{citation: w["citation"], labels: w["labels"]}

    for item <- view.start ++ Enum.flat_map(view.hops, & &1.items) ++ waypoints do
      target = String.replace_prefix(item.citation, slug <> ":", "")

      :ok =
        Kumbukumbu.note_read_labelled(
          turn.resident_id,
          Map.get(turn, :turn_ref),
          "read/" <> target,
          target,
          Map.get(item, :labels) || [],
          item.citation
        )
    end

    :ok
  end

  defp splat_lines(view, n, slug, words) do
    items = Enum.flat_map(view.hops, & &1.items)
    run = if n, do: " · run: #{n}", else: ""
    run = if view[:continues], do: run <> " · continues run #{view.continues}", else: run
    whose = if view.whose == "hers", do: "yours", else: "the platform's"

    head = [
      "[memory_splat#{run} · anchors: #{length(view.start)} · reached: #{length(items)}]",
      "Expression (#{whose}): #{view.expression}"
    ]

    audience = if view.audience, do: ["Audience: #{view.audience}"], else: []

    anchors =
      case view.start do
        [] -> ["No anchors."]
        start -> ["Anchors:" | Enum.map(start, &splat_unit(&1, anchor_words(&1, words), slug))]
      end

    head ++
      audience ++
      anchors ++
      splat_reached(view, items, slug, words) ++ splat_cuts(view, n) ++ splat_notices(view)
  end

  defp splat_reached(view, items, slug, words) do
    case {items, view.cuts, view.time_cut, Map.get(view, :failed, false)} do
      {[], [], true, _} ->
        [Kumbukumbu.traversal_splat_time_line()]

      {[], [], _, true} ->
        [Kumbukumbu.traversal_splat_failed_line()]

      {[], [], false, false} when view.start != [] ->
        [Kumbukumbu.traversal_splat_nothing_line()]

      {[], _cuts, _, _} ->
        []

      _ ->
        ["Reached from them:" | Enum.map(items, &splat_unit(&1, reached_words(&1, words), slug))]
    end
  end

  # Default context's shape (brain/bookmarks#2): the record's own line,
  # then why it came.
  defp anchor_words(a, words) do
    why =
      case a do
        %{why: "cited"} -> "cited in this turn"
        %{why: "report", filing: n} when not is_nil(n) -> "brought by report #{n}"
        %{why: "report"} -> "brought by a report"
        %{similarity: s} when is_number(s) -> "similar #{fmt(s)}"
        _ -> "similar"
      end

    paragraph = if a[:paragraph], do: " (paragraph #{a.paragraph})", else: ""
    "  #{words[a.citation] || a.citation} — #{why}#{paragraph}#{labels_words(a[:labels])}"
  end

  defp reached_words(i, words) do
    why =
      case Map.get(i, :why) do
        why when is_binary(why) ->
          why

        _none ->
          others = if i.route_count == 1, do: "", else: " (#{i.route_count} routes)"
          route_text(i.route) <> others
      end

    "  #{words[i.citation] || i.citation} — #{why}#{labels_words(i[:labels])}"
  end

  defp labels_words(nil), do: ""
  defp labels_words([]), do: ""

  defp labels_words(labels),
    do: " · labels: " <> Enum.map_join(labels, ", ", &label_word/1)

  defp label_word(%{"kind" => "common_room"}), do: "common room"
  defp label_word(%{"domain" => d}) when is_binary(d), do: d
  defp label_word(%{kind: "common_room"}), do: "common room"
  defp label_word(%{domain: d}) when is_binary(d), do: d
  defp label_word(%{"kind" => k}), do: to_string(k)
  defp label_word(other), do: inspect(other)

  # Each placed record one returned unit, its routes its evidence, so the
  # turn's retrieval record holds every path it came by
  # (kumbukumbu/edges#3).
  defp splat_unit(item, words, slug) do
    case String.split(item.citation, ":", parts: 2) do
      [^slug, target] ->
        Toolkit.delivery_unit(words, target, :returned, %{paths: splat_paths(item, slug)})

      _house ->
        Toolkit.delivery_unit(words, item.citation, :returned, %{paths: splat_paths(item, slug)})
    end
  end

  defp splat_paths(item, slug) do
    local = &String.replace_prefix(&1, slug <> ":", "")

    routes =
      case Map.get(item, :all_routes) do
        [_ | _] = all -> all
        _ -> [Map.get(item, :route) | Map.get(item, :routes) || []]
      end

    for r <- routes,
        is_map(r),
        r.steps != [],
        do:
          Enum.map(r.steps, fn s ->
            %{
              "from" => local.(s.from),
              "to" => local.(s.to),
              "type" => s.type,
              "label" => s.label
            }
          end)
  end

  defp splat_cuts(%{cuts: []}, _n), do: []

  defp splat_cuts(view, n) do
    by = Enum.group_by(view.cuts, & &1.source)
    total = view.cuts |> Enum.map(& &1.held_back) |> Enum.sum()

    counts =
      Enum.map_join(by, ", ", fn {s, cs} ->
        "#{Enum.sum(Enum.map(cs, & &1.held_back))} from #{s}"
      end)

    # One call a branch that left records out, from the anchors it left
    # them out of (kumbukumbu/retrieval#11).
    first =
      view.expression
      |> to_string()
      |> String.split("\n")
      |> hd()
      |> String.split(" | ", parts: 2)
      |> List.last()

    cuts = Enum.map(view.cuts, &%{anchor: &1.source, branch: Map.get(&1, :branch)})

    calls =
      cuts
      |> Kumbukumbu.traversal_splat_continuations(first)
      |> Enum.map(&"memory_traverse with expression: #{inspect(&1)}")

    # Its own continuation teaches as the splat does (kumbukumbu/edges#3);
    # a run not kept (a trial) offers the written traversals instead.
    calls = if n, do: ["memory_splat with continue: #{n}"], else: calls
    verb = if length(calls) == 1, do: "continues", else: "continue"
    ["Left out: #{total} reached (#{counts}). #{Enum.join(calls, " and ")} #{verb} them."]
  end

  defp splat_notices(view) do
    doors =
      Enum.map(
        view.doors,
        &"Nearby in another domain: #{&1["citation"]} (#{&1["domain"]}), a door, opened by hand."
      )

    doors ++ withheld_line(view.withheld)
  end

  defp withheld_line([]), do: []

  defp withheld_line(withheld) do
    shown = Config.fetch!(:kumbukumbu, :splat_reached_lines)
    {named, rest} = Enum.split(withheld, shown)

    entries =
      Enum.map_join(
        named,
        "; ",
        &"#{&1["citation"]} (#{Enum.join(List.wrap(&1["domains"]), ", ")}; decision #{&1["decision"]})"
      )

    more = if rest == [], do: "", else: "; and #{length(rest)} more"

    [
      "Withheld for the audience, told to you alone (kumbukumbu/retrieval#15): #{entries}#{more}. None of their words are here; open one yourself if you want it."
    ]
  end

  defp bounded(turn, n, view, from) do
    lines = render_lines(turn, n, view)
    text = Toolkit.delivery_join(Enum.map(lines, &line_body/1), "\n")
    bound = Config.fetch!(:brain, :tool_result_chars)
    from = if from == 0, do: nil, else: from
    page = Toolkit.page_answer_window(@tool, [{"run", n}], text, from, bound)
    slug = Kumbukumbu.traversal_slug(turn.resident_id)

    records =
      lines
      |> Enum.map_reduce(0, &line_interval/2)
      |> elem(0)
      |> Enum.flat_map(&line_records(&1, page, slug))
      |> Enum.uniq_by(& &1.target)

    Toolkit.reach_capture_answer(page.text, records)
  end

  defp line_body({line, _citation}), do: line
  defp line_body(line), do: line

  defp line_text(line), do: Toolkit.delivery_text(line_body(line))

  defp line_interval(line, at), do: {{line, at}, at + String.length(line_text(line)) + 1}

  defp line_records({{line, citation}, at}, page, slug) do
    if page.start <= at and
         at + String.length(Toolkit.delivery_text(line)) <= page.start + page.length do
      Enum.reject([Toolkit.reach_capture_citation(citation, slug)], &is_nil/1)
    else
      []
    end
  end

  defp line_records(_line, _page, _slug), do: []

  # What it returned joins her turn's reads, as a direct read's does
  # (kumbukumbu/domains#14, kumbukumbu#84, kumbukumbu/traversal#3).
  defp note_reads(turn, view) do
    slug = Kumbukumbu.traversal_slug(turn.resident_id)
    cits = returned(view)
    docs = MapSet.new(view.documents)

    inputs =
      turn.resident_id
      |> Kumbukumbu.readback_inputs(slug, cits)
      |> Enum.map(fn i ->
        text =
          if MapSet.member?(docs, i.id),
            do: Kumbukumbu.readback_document(turn.resident_id, slug, i.id),
            else: i.id

        Map.put(i, :text, text || i.id)
      end)

    :ok = Kumbukumbu.note_read(turn.resident_id, Map.get(turn, :turn_ref), inputs)
  end

  defp returned(view),
    do:
      (Enum.map(view.start, & &1.citation) ++
         Enum.flat_map(view.hops, fn h -> Enum.map(h.items, & &1.citation) end) ++ view.documents)
      |> Enum.uniq()

  @doc """
  The answer as she reads it: a header, the start, each hop's citations
  (`[k] <citation>` lines, each with its rating, first route, route count
  and up to P other routes), the cuts with the call that continues them,
  the tallies, and the documents (`=== <citation> ===`).
  """
  @spec render(map(), pos_integer() | nil, map()) :: String.t()
  def render(turn, n, view), do: Toolkit.delivery_text(delivery(turn, n, view))

  defp delivery(turn, n, view),
    do: Toolkit.delivery_join(Enum.map(render_lines(turn, n, view), &line_body/1), "\n")

  defp render_lines(turn, n, view) do
    slug = Kumbukumbu.traversal_slug(turn.resident_id)
    total = length(returned(view))
    run = if n, do: " · run: #{n}", else: ""

    head =
      "[#{@tool}#{run} · hops: #{length(view.hops)} · returned: #{total} records]\nExpression: #{view.expression}"

    start = start_lines(view.start, slug)

    hops =
      Enum.flat_map(view.hops, &["", "Hop #{&1.hop} · #{&1.term}:" | hop_lines(&1.items, slug)])

    cuts = cut_lines(view.cuts, n)

    tallies = [
      "",
      "Reached #{view.reached} records; #{view.filtered} connections filtered; #{view.revisits} revisits stopped."
    ]

    notices = if view.notices == [], do: [], else: ["" | view.notices]

    documents =
      Enum.flat_map(view.documents, fn c ->
        words = Kumbukumbu.readback_document(turn.resident_id, slug, c) || "(no longer opens)"
        ["", {"=== #{c} ===", c}, returned_unit(slug, c, words, %{run: n})]
      end)

    [head | start] ++ hops ++ cuts ++ tallies ++ notices ++ documents
  end

  defp start_lines([], _), do: ["Start: nothing you can open."]

  defp start_lines(items, slug),
    do: [
      "Start:"
      | Enum.with_index(items, 1) |> Enum.map(fn {i, k} -> item_entry(i, k, slug) end)
    ]

  defp hop_lines([], _), do: ["  (nothing)"]

  defp hop_lines(items, slug),
    do:
      items
      |> Enum.with_index(1)
      |> Enum.flat_map(fn {i, k} -> [item_entry(i, k, slug) | other_routes(i)] end)

  defp cut_lines([], _n), do: []

  defp cut_lines(cuts, n),
    do:
      [""] ++
        Enum.map(cuts, &cut_line/1) ++
        if(n, do: ["Continue: #{@tool} with continue: #{n}."], else: [])

  defp item_entry(item, k, slug), do: {item_line(item, k, slug), item.citation}

  defp item_line(i, k, slug) do
    rating = if i.rating, do: " · rating #{fmt(i.rating)}", else: ""

    routes =
      case i.route_count do
        1 -> ""
        c -> " · #{c} routes"
      end

    line = "[#{k}] #{i.citation}#{rating} · #{route_text(i.route)}#{routes}"
    returned_unit(slug, i.citation, line, %{routes: [i.route | i.routes]})
  end

  defp returned_unit(slug, citation, words, evidence) do
    case String.split(citation, ":", parts: 2) do
      [^slug, target] -> Toolkit.delivery_unit(words, target, :returned, evidence)
      _ -> words
    end
  end

  defp other_routes(i), do: Enum.map(i.routes, &"      also: #{route_text(&1)}")

  defp route_text(%{start: s, steps: []}), do: "start #{s}"

  defp route_text(%{start: s, steps: steps}),
    do: s <> Enum.map_join(steps, "", &" → #{step_label(&1)} #{fmt(&1.score)} → #{&1.to}")

  defp step_label(%{label: l, via: nil}), do: l
  defp step_label(%{label: l, via: via}), do: "#{l} #{via}"

  defp cut_line(%{kind: "fanout", hop: h, held_back: c, source: s}),
    do: "Cut: fan-out at hop #{h} held back #{c} from #{s}."

  defp cut_line(%{kind: "results", hop: h, held_back: c}),
    do: "Cut: results= at hop #{h} held back #{c}."

  defp cut_line(%{kind: "total", hop: 0, held_back: c}),
    do: "Cut: the run's total held back #{c} of the start."

  defp cut_line(%{kind: "total", hop: h, held_back: c}),
    do: "Cut: the run's total held back #{c} at hop #{h}."

  defp fmt(x) when is_number(x), do: :erlang.float_to_binary(x * 1.0, decimals: 3)
  defp fmt(x), do: to_string(x)

  defp spec(name, description, params, required, rules),
    do: Toolkit.spec_new(name, description, params, required, rules)
end

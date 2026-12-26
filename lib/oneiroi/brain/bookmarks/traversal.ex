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
        "Follow connections in your memory in one call: from these records, along these connections, to records like these, filtered and ranked. A search finds starting points; this follows connections from them. expression: a start (a citation such as lily:bookmark/42, or a selector: * one element, ** zero or more, as lily:bookmark/*), then up to 5 hops, each | and a term; [a, b] is an array (a fork after |, a merge before it); ( ) around a term also returns its records' documents; a {key=value, ...} block before a term filters that hop: citation and memory (a minimum score, inclusive, or positive, all, off), dir (out, in, both), results (keep the top N). A block before the start sets the defaults for every hop; with none, {citation=all, memory=positive, dir=out}. Bookmarks and turns (lily:transcript/<conversation>/<turn>) are reached for now. The answer lists every hop's citations, each with the route it came by, and names each cut with the call that continues it: continue with the run's number. run and from read a long answer on. Give expression, continue or run.",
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
        bounded(turn, n, view, from)
    end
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

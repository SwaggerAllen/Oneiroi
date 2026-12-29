defmodule Oneiroi.Seshat.Library.Goals do
  @moduledoc """
  GOALS.md as goal and project nouns (kumbukumbu/memory#11,
  agathos-daimon#78): the one migration that turns the file into nouns
  and cuts it over, and the rendering of GOALS.md from his statements,
  one view for each audience.

  ## What a section is

  The file is read by its ATX headings. Text before the first heading is
  his framing, and so is the file's title ("# GOALS" and its comment): a
  top heading at the file's start with words of its own over deeper
  headings. A heading with no words of its own over deeper headings,
  or over bare bullets alone, only groups: it is kept as a framing part
  marked as a group, rendered while anything it groups is. Each bare
  bullet under a grouping heading is a goal or project of its own, named
  by its words without the marker, rendered under no heading. Any other
  heading with words is a noun section, the heading line kept on his
  list as the line it renders under. A heading naming what lies outside
  ("Life outside the projects") is framing, verbatim. The nearest heading
  that says goal or project decides a section's kind: its own, then each
  grouping heading over it, then the title; a project when none does. A
  bullet goal is named by its whole item, unwrapped. Each whole
  paragraph or list item of a section becomes a part, verbatim with the
  blank lines after it, so the rendering is the file again; a part is
  split only where the author changes or a line opens with a part's
  label. A part that opens "Done looks like", "Status" or "Why" is that
  part, any other what the goal or project is; a wrapped line inside it
  decides nothing.

  ## Whose a line is

  Each line takes its author from GOALS.md's history (the seed, her own
  edits, his accepted proposals). A line seeded by an upload carries no
  author of its own. A line the text itself marks as hers ("[Entry added
  by <her name> ...]", "[Added by the resident ...]") is hers, whoever's
  version wrote it, and the mark reaches the whole entry it closes, back
  to the mark before it in the section or to the section's heading: each
  line of it written by the same version as the mark, or by an upload. A line the history shows another
  version of his wrote stays his. Her
  lines are offered to him as observations and never made his words.

  ## One cutover

  Every row the migration makes carries its id, which is the file's
  SHA-256 with hers, and is invisible (`NounBook.live/2`) until the
  resident's GOALS.md is cut over to that same migration by one command
  of the aggregate (`AgathosDaimon.cut_over_goals/5`), which refuses
  if the file changed since it was read. The rows' ids are derived from
  the migration and the line, so a retry over the same file saves
  nothing new, and one over a changed file makes a new migration whose
  rows alone the cutover shows.
  """
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Seshat.Library.NounBook
  alias Oneiroi.Seshat.Library.NounView

  @common [%{"kind" => "common_room"}]
  @heading ~r/\A([#]{1,6})[ \t]+(.*?)[ \t#]*\n?\z/
  @bullet ~r/\A[-*+][ \t]+/
  @item ~r/\A[ \t]*(?:[-*+]|\d+[.)])[ \t]+/
  @label ~r/\A[*_]*(?:Done looks like|Status|Why)[*_]*[ \t]*:/
  @near 0.85

  # ---- reading ----

  @doc """
  `rows` with his narrowing of each framing version applied in place, as
  a statement part's is in the projection (kumbukumbu/memory#9): the one
  place every framing read and act takes a version's labels from, so a
  change, a withdrawal or a widening starts from the domain he set.
  """
  def limited(rows) do
    limits =
      for %{"op" => "narrow"} = e <- rows,
          is_nil(e["noun"]),
          into: %{},
          do: {e["part"], e["labels"]}

    if limits == %{}, do: rows, else: Enum.map(rows, &limit(&1, limits))
  end

  defp limit(e, limits) do
    case Map.fetch(limits, e["id"]) do
      {:ok, labels} -> Map.put(e, "labels", labels)
      :error -> e
    end
  end

  @doc "His current framing parts among `rows`: the latest version of each, not withdrawn, not waiting for his adoption, each in the domain his narrowing left it."
  def framing(rows) do
    rows = limited(rows)

    replaced =
      for e <- rows,
          e["op"] in ~w(revised withdraw),
          is_nil(e["noun"]),
          into: MapSet.new(),
          do: e["part"]

    withdrawn =
      for e <- rows,
          e["op"] == "withdraw",
          is_nil(e["noun"]),
          into: MapSet.new(),
          do: e["statement"]

    adopted =
      for e <- rows, e["op"] == "adopt", is_nil(e["noun"]), into: MapSet.new(), do: e["part"]

    Enum.filter(rows, fn e ->
      e["op"] == "framing" and not MapSet.member?(replaced, e["id"]) and
        not MapSet.member?(withdrawn, e["statement"]) and
        (e["offer"] != true or MapSet.member?(adopted, e["id"]))
    end)
  end

  @doc "Every framing version, each marked current, offered (a line of hers waiting for him) or past, in the domain his narrowing left it."
  def framing_all(rows) do
    rows = limited(rows)

    current = MapSet.new(framing(rows), & &1["id"])

    adopted =
      for e <- rows,
          e["op"] in ~w(adopt decline_offer),
          is_nil(e["noun"]),
          into: %{},
          do: {e["part"], e["op"]}

    for e <- rows, e["op"] == "framing" do
      state =
        cond do
          MapSet.member?(current, e["id"]) -> "current"
          e["offer"] == true and not Map.has_key?(adopted, e["id"]) -> "offered"
          true -> "past"
        end

      Map.put(e, "state", state)
    end
  end

  @doc "His GOALS.md list: the latest list's entries, in his order."
  def list(rows) do
    case Enum.find(Enum.reverse(rows), &(&1["op"] == "list")) do
      nil -> []
      row -> row["entries"]
    end
  end

  @doc """
  GOALS.md rendered for `reader`: `:dyad`, her and him, reads every
  part; any other audience only what it reaches (kumbukumbu/memory#9),
  an absent part, section or group leaving no heading, blank or marker.
  """
  def render(id, reader \\ :dyad) do
    {events, _} = NounBook.load(id)
    rows = NounBook.live(id, events)
    render_rows(rows, NounBook.reach_predicate(id, reader, rows))
  end

  @doc "The rendering of `rows` as `reachable` admits them."
  def render_rows(rows, reachable) do
    docs = NounView.project(rows, reachable)
    nouns = MapSet.new(Enum.flat_map(docs, & &1.sides))

    # A framing part citing a noun the reader cannot reach is absent
    # whole, as a statement part is (kumbukumbu/memory#9); its links are
    # computed from its text on every path, the migration's included.
    framing =
      rows
      |> limited()
      |> Enum.filter(
        &(is_nil(&1["noun"]) and &1["op"] in ~w(framing revised withdraw adopt) and reachable.(&1) and
            Enum.all?(&1["links"] || [], fn n -> n in nouns end))
      )
      |> framing()
      |> Map.new(&{&1["statement"], &1})

    rows
    |> list()
    |> Enum.map(fn
      %{"framing" => f} ->
        {:framing, framing[f]}

      %{"noun" => n} = e ->
        {:noun, Enum.find(docs, &(n in &1.sides)), e["heading"], e["tail"] || ""}
    end)
    |> sections()
    |> Enum.join()
  end

  # Each entry's text; a group only while something after it, up to the
  # next framing part, is rendered, every group still open over it kept
  # (a deeper group closes none above it); a merged noun once.
  defp sections(entries) do
    {out, _seen, pending} =
      Enum.reduce(entries, {[], MapSet.new(), []}, fn
        {:framing, nil}, acc ->
          acc

        {:framing, %{"group" => true} = f}, {out, seen, pending} ->
          level = level(f["text"])
          {out, seen, Enum.reject(pending, &(level(&1) >= level)) ++ [f["text"]]}

        {:framing, f}, {out, seen, _} ->
          {[joined(out, f["text"]) | out], seen, []}

        {:noun, nil, _, _}, acc ->
          acc

        {:noun, doc, heading, tail}, {out, seen, pending} ->
          if doc.statement == [] or MapSet.member?(seen, doc.noun),
            do: {out, seen, pending},
            else: {section(out, pending, doc, heading, tail), MapSet.put(seen, doc.noun), []}
      end)

    _ = pending
    Enum.reverse(out)
  end

  defp section(out, pending, doc, heading, tail) do
    head = if is_nil(heading), do: "## #{doc.name}\n\n", else: heading
    body = Enum.reduce(doc.statement, head, &(&2 <> joined([&2], &1["text"])))
    body = if tail == "", do: body, else: body <> joined([body], tail)
    out = Enum.reduce(pending, out, &[joined(&2, &1) | &2])
    [joined(out, body) | out]
  end

  defp level(text) do
    case Regex.run(~r/\A#+/, text) do
      [hashes] -> String.length(hashes)
      _ -> 7
    end
  end

  # Text after text that does not end its line starts on a line of its own.
  defp joined([prev | _], text) when is_binary(prev) and is_binary(text) do
    if prev == "" or String.ends_with?(prev, "\n"), do: text, else: "\n" <> text
  end

  defp joined(_, text), do: text

  @doc "GOALS.md rendered again for her and him after a change to his statements, once it is cut over."
  def refresh(id) do
    case AgathosDaimon.goals_cut_over(id) do
      nil -> :ok
      _cut -> AgathosDaimon.render_goals(id, render(id))
    end
  end

  # ---- the migration ----

  @doc """
  Migrates her GOALS.md and cuts it over, once (kumbukumbu/memory#11).
  `:ok` when cut over (now or before), or the refusal that stopped it,
  leaving GOALS.md a file and nothing of the migration visible.
  """
  def migrate(id) do
    with {:ok, r} <- AgathosDaimon.fetch(id),
         nil <- AgathosDaimon.goals_cut_over(id) do
      content = content(id)

      migration =
        "goals/" <> String.slice(AgathosDaimon.goals_sha(id <> "\0" <> (content || "")), 0, 32)

      {events, _} = book = NounBook.load(id)

      staged =
        case Enum.filter(events, &(&1["migration"] == migration)) do
          [] -> rows(id, r, content, migration, NounBook.live(id, events))
          done -> {:saved, done}
        end

      with {:ok, made} <- stage(id, book, staged),
           :ok <- cut_over(id, migration, content, events, made),
           do: published(id, migration)
    else
      :error -> :absent
      cut when is_binary(cut) -> unpublished(id, cut)
      e -> e
    end
  end

  defp cut_over(id, migration, content, events, made) do
    live = NounBook.live_as(Enum.uniq_by(events ++ made, & &1["id"]), migration)
    rendered = render_rows(live, fn _ -> true end)
    # The sections it made: an entry of his kept from before has no name.
    sections =
      for e <- list(made),
          e["noun"],
          e["name"],
          do: %{"heading" => e["name"], "noun" => e["noun"]}

    AgathosDaimon.cut_over_goals(
      id,
      migration,
      AgathosDaimon.goals_sha(content),
      rendered,
      sections
    )
  end

  defp stage(_id, _book, {:saved, rows}), do: {:ok, rows}

  defp stage(id, book, rows) do
    with {:ok, _} <- NounBook.save(id, book, rows, Oneiroi.Actor.platform()), do: {:ok, rows}
  end

  # A cutover whose publishing failed is published by the next run.
  defp unpublished(id, migration) do
    {rows, _} = NounBook.load(id)

    if Enum.any?(rows, &(&1["op"] == "cut" and &1["migration"] == migration)),
      do: :ok,
      else: published(id, migration)
  end

  # The cutover recorded in her history, and every noun's readable copy
  # written now that the migration's rows are visible.
  defp published(id, migration) do
    cut = NounBook.row("cut", nil, "platform", %{"migration" => migration, "labels" => []})

    case NounBook.save(id, NounBook.load(id), [cut], Oneiroi.Actor.platform(), all_copies: true) do
      {:ok, _} -> :ok
      error -> error
    end
  end

  defp content(id) do
    case AgathosDaimon.file(id, "GOALS.md") do
      {:ok, %{content: content}} -> content
      _ -> nil
    end
  end

  @doc false
  # The migration's rows: nouns, his parts, her offered lines, his
  # framing and list, and the summary, every id derived from the
  # migration so a retry over the same file is the same rows.
  def rows(id, r, content, migration, existing) do
    {authors, history} = blame(id, content || "")
    lines = String.split(content || "", ~r/(?<=\n)/, trim: true)
    hers = hers(r, lines, authors, blocks(lines))
    blocks = blocks(lines, &{MapSet.member?(hers, &1), Map.get(authors, &1, %{})[:by]})
    docs = NounView.project(existing, fn _ -> true end)
    nouns = MapSet.new(Enum.flat_map(docs, & &1.sides))
    mint = minter(migration)

    {rows, entries, summary} =
      Enum.reduce(blocks, {[], [], %{"lines" => [], "possible" => []}}, fn block, acc ->
        block_rows(block, acc, %{
          hers: hers,
          authors: authors,
          docs: docs,
          nouns: nouns,
          mint: mint,
          migration: migration,
          history: history
        })
      end)

    list =
      NounBook.row("list", nil, "platform", %{
        "id" => mint.("list", 0),
        "entries" => kept(Enum.reverse(entries), list(existing)),
        "labels" => [],
        "migration" => migration
      })

    summary =
      NounBook.row("migrated", nil, "platform", %{
        "id" => mint.("migrated", 0),
        "lines" => Enum.reverse(summary["lines"]),
        "possible" => Enum.reverse(summary["possible"]),
        "labels" => [],
        "migration" => migration
      })

    Enum.reverse(rows) ++ [summary, list]
  end

  # What he put on his list before the cutover stays on it, after the
  # migrated entries, each once (kumbukumbu/memory#11).
  defp kept(migrated, before) do
    key = &(&1["noun"] || {:framing, &1["framing"]})
    seen = MapSet.new(migrated, key)
    migrated ++ Enum.uniq_by(Enum.reject(before, &MapSet.member?(seen, key.(&1))), key)
  end

  # The nouns a migrated line cites, from its text, only those that exist:
  # a link to a missing noun would hide his words from every reader
  # (kumbukumbu/memory#9, #11).
  defp cites(text, ctx),
    do: Enum.filter(Enum.uniq(NounView.cited(text)), &MapSet.member?(ctx.nouns, &1))

  defp minter(migration) do
    fn prefix, n ->
      <<a::binary-size(8), b::binary-size(4), c::binary-size(4), d::binary-size(4),
        e::binary-size(12), _::binary>> =
        AgathosDaimon.goals_sha("#{migration}/#{prefix}/#{n}")

      "#{prefix}/#{a}-#{b}-#{c}-#{d}-#{e}"
    end
  end

  defp block_rows(%{type: :framing} = b, {rows, entries, summary}, ctx) do
    {his, her} = Enum.split_with(b.chunks, &(not MapSet.member?(ctx.hers, &1.line)))
    framed = for c <- his ++ her, do: framing_row(c, b, MapSet.member?(ctx.hers, c.line), ctx)
    offered = for row <- framed, row["offer"], do: row["id"]
    ordered = Enum.sort_by(framed, & &1["order"])

    {Enum.reverse(ordered) ++ rows,
     Enum.reverse(for(f <- ordered, do: %{"framing" => f["id"]})) ++ entries,
     %{summary | "lines" => Enum.reverse(offered) ++ summary["lines"]}}
  end

  defp block_rows(%{type: :section} = b, {rows, entries, summary}, ctx) do
    {noun, made, possible} = noun(b, ctx)
    {b, tail} = tail(b)

    parts =
      for c <- b.chunks do
        fields = %{
          "id" => nil,
          "text" => c.text,
          "order" => c.line,
          "labels" => @common,
          "migration" => ctx.migration,
          "written_by" => Map.get(ctx.authors, c.line, %{})[:by],
          "written_at" => at(Map.get(ctx.authors, c.line, %{})[:at])
        }

        if MapSet.member?(ctx.hers, c.line) do
          NounBook.row(
            "observe",
            noun,
            "resident:migrated",
            Map.merge(fields, %{
              "id" => ctx.mint.("observation", c.line),
              "offer" => true,
              "line_part" => part(c.text),
              "source" => "GOALS.md",
              "observed" => at(Map.get(ctx.authors, c.line, %{})[:at]) || "1970-01-01",
              "sources" => [],
              "links" => cites(c.text, ctx)
            })
          )
        else
          sid = ctx.mint.("statement", c.line)

          NounBook.row(
            "state",
            noun,
            "platform",
            Map.merge(fields, %{
              "id" => sid,
              "statement" => sid,
              "part" => part(c.text),
              "links" => cites(c.text, ctx)
            })
          )
        end
      end

    offered = for p <- parts, p["op"] == "observe", do: p["id"]
    entry = %{"noun" => noun, "heading" => b.heading, "name" => b.name, "tail" => tail}

    {Enum.reverse(made ++ parts ++ possible) ++ rows, [entry | entries],
     %{
       summary
       | "lines" => Enum.reverse(offered) ++ summary["lines"],
         "possible" =>
           Enum.reverse(for(p <- possible, do: %{"noun" => p["noun"], "other" => p["other"]})) ++
             summary["possible"]
     }}
  end

  # The blank lines that end a section are the section's, not its last
  # line's, so a line of hers there leaves the file's spacing whole.
  defp tail(%{chunks: []} = b), do: {b, ""}

  defp tail(%{chunks: chunks} = b) do
    last = List.last(chunks)
    words = String.trim_trailing(last.text, "\n") <> "\n"
    tail = String.replace_prefix(last.text, words, "")
    {%{b | chunks: List.replace_at(chunks, -1, %{last | text: words})}, tail}
  end

  defp framing_row(c, b, hers?, ctx) do
    fid = ctx.mint.("framing", c.line)

    NounBook.row("framing", nil, if(hers?, do: "resident:migrated", else: "platform"), %{
      "id" => fid,
      "statement" => fid,
      "text" => c.text,
      "group" => b.group and c.line == hd(b.chunks).line,
      "order" => c.line,
      "offer" => hers?,
      "labels" => @common,
      "links" => cites(c.text, ctx),
      "migration" => ctx.migration,
      "written_by" => Map.get(ctx.authors, c.line, %{})[:by],
      "written_at" => at(Map.get(ctx.authors, c.line, %{})[:at])
    })
  end

  # A definite match (one noun of the kind by name or alias, ignoring
  # case) takes his statement; anything short of it makes a new noun and
  # records the possible match for her (kumbukumbu/memory#11).
  defp noun(b, ctx) do
    key = String.downcase(b.name)

    named =
      Enum.filter(ctx.docs, fn d ->
        Enum.any?(d.names, &(String.downcase(&1["text"] || "") == key))
      end)

    case Enum.filter(named, &(&1.kind == b.kind)) do
      [doc] when length(named) == 1 ->
        {doc.noun, [], []}

      _ ->
        noun = ctx.mint.("noun", b.line)

        fields = %{
          "source" => "GOALS.md",
          "observed" => "1970-01-01",
          "labels" => @common,
          "sources" => [],
          "migration" => ctx.migration
        }

        create =
          NounBook.row(
            "create",
            noun,
            "platform",
            Map.merge(fields, %{"id" => noun, "text" => b.name, "kind" => b.kind})
          )

        first =
          NounBook.row(
            "first",
            noun,
            "platform",
            Map.merge(fields, %{
              "id" => ctx.mint.("observation", -b.line - 1),
              "text" => "First seen in GOALS.md"
            })
          )

        possible =
          for d <- ctx.docs,
              not d.retired,
              Enum.any?(d.names, &near?(&1["text"], b.name)),
              do:
                NounBook.row("propose_merge", noun, "platform", %{
                  "id" =>
                    ctx.mint.(
                      "propose_merge",
                      b.line * 1000 + Enum.find_index(ctx.docs, &(&1 == d))
                    ),
                  "other" => d.noun,
                  "text" =>
                    "GOALS.md's section \"#{b.name}\" may be #{d.name}; the migration does not guess (kumbukumbu/memory#11).",
                  "labels" =>
                    Enum.uniq(@common ++ Enum.flat_map(d.names, & &1["labels"])) |> common_only(),
                  "requires" => Enum.map(d.names, & &1["id"]) ++ [noun],
                  "migration" => ctx.migration
                })

        {noun, [create, first], possible}
    end
  end

  defp common_only(labels), do: if(length(labels) > 1, do: labels -- @common, else: labels)

  defp near?(a, b) when is_binary(a) do
    a = String.downcase(a)
    b = String.downcase(b)
    a == b or String.jaro_distance(a, b) >= @near
  end

  defp near?(_, _), do: false

  defp part(text) do
    t =
      text
      |> String.replace(@bullet, "")
      |> String.trim_leading("*")
      |> String.trim_leading("_")
      |> String.trim_leading()

    cond do
      Regex.match?(~r/\Adone looks like/i, t) -> "done"
      Regex.match?(~r/\Astatus\b/i, t) -> "status"
      Regex.match?(~r/\Awhy\b/i, t) -> "why"
      true -> "what"
    end
  end

  defp at(nil), do: nil
  defp at(%DateTime{} = at), do: DateTime.to_iso8601(at)
  defp at(at), do: to_string(at)

  # ---- the file's shape ----

  @doc false
  # The file's blocks in order: framing and sections, each with its
  # chunks (a line and the blank lines after it), the line numbers
  # counting from 0.
  # `owner` gives each line's author, a part never spanning two.
  def blocks(lines, owner \\ fn _ -> nil end) do
    indexed = Enum.with_index(lines)
    {pre, rest} = Enum.split_while(indexed, fn {l, _} -> not heading?(l) end)
    {title, heads, groups} = title(pre, split_heads(rest), owner)

    pre_block =
      if pre == [], do: [], else: [%{type: :framing, group: false, chunks: chunks(pre, owner)}]

    pre_block ++ title ++ classify(heads, groups, owner)
  end

  # The file's title ("# GOALS" and its comment): a top heading at its
  # start with words of its own over deeper headings is his framing, and
  # gives a kind only where no nearer heading does.
  defp title(pre, [s | rest] = heads, owner) do
    {_lead, after_lead} = Enum.split_while(s.body, &blank?/1)

    if Enum.all?(pre, &blank?/1) and s.level == 1 and after_lead != [] and
         not bullets?(after_lead) and match?([%{level: l} | _] when l > 1, rest) do
      {[%{type: :framing, group: false, chunks: chunks([{s.head, s.line} | s.body], owner)}],
       rest, [s]}
    else
      {[], heads, []}
    end
  end

  defp title(_pre, heads, _owner), do: {[], heads, []}

  defp blank?({l, _}), do: String.trim(l) == ""

  defp heading?(line), do: Regex.match?(@heading, line)

  defp split_heads([]), do: []

  defp split_heads([{h, i} | rest]) do
    {body, more} = Enum.split_while(rest, fn {l, _} -> not heading?(l) end)
    [_, hashes, title] = Regex.run(@heading, h)

    [
      %{line: i, level: String.length(hashes), title: title, head: h, body: body}
      | split_heads(more)
    ]
  end

  defp classify([], _groups, _owner), do: []

  defp classify([s | rest], groups, owner) do
    groups = Enum.reject(groups, &(&1.level >= s.level))
    words = Enum.reject(s.body, fn {l, _} -> String.trim(l) == "" end)
    deeper = match?([%{level: l} | _] when l > s.level, rest)
    {lead, after_lead} = Enum.split_while(s.body, fn {l, _} -> String.trim(l) == "" end)
    head_text = s.head <> Enum.map_join(lead, &elem(&1, 0))
    kind = kind(s.title, groups)

    cond do
      Regex.match?(~r/outside/i, s.title) ->
        [
          %{type: :framing, group: false, chunks: chunks([{s.head, s.line} | s.body], owner)}
          | classify(rest, groups, owner)
        ]

      words == [] and deeper ->
        [
          %{type: :framing, group: true, chunks: [%{line: s.line, text: head_text}]}
          | classify(rest, [s | groups], owner)
        ]

      words == [] ->
        [
          %{type: :framing, group: false, chunks: [%{line: s.line, text: head_text}]}
          | classify(rest, groups, owner)
        ]

      bullets?(after_lead) ->
        group = %{type: :framing, group: true, chunks: [%{line: s.line, text: head_text}]}
        items = for item <- items(after_lead), do: bullet(item, kind, owner)
        [group | items] ++ classify(rest, groups, owner)

      true ->
        section = %{
          type: :section,
          kind: kind,
          name: s.title,
          heading: head_text,
          line: s.line,
          chunks: chunks(after_lead, owner)
        }

        [section | classify(rest, groups, owner)]
    end
  end

  # The nearest heading saying project or goal decides: its own, then
  # each group over it, the title last; a project when none does.
  defp kind(title, groups) do
    Enum.find_value([title | Enum.map(groups, & &1.title)], "project", fn t ->
      cond do
        Regex.match?(~r/project/i, t) -> "project"
        Regex.match?(~r/goal/i, t) -> "goal"
        true -> nil
      end
    end)
  end

  # Bullets alone: each line blank, an item, indented, or a wrapped
  # line straight after another line.
  defp bullets?([{first, _} | _] = lines) do
    texts = Enum.map(lines, &elem(&1, 0))

    Regex.match?(@bullet, first) and
      Enum.all?(Enum.zip(["" | texts], texts), fn {prev, l} ->
        String.trim(l) == "" or Regex.match?(@item, l) or Regex.match?(~r/\A[ \t]+\S/, l) or
          String.trim(prev) != ""
      end)
  end

  defp bullets?(_), do: false

  defp items(lines) do
    lines
    |> Enum.chunk_while(
      [],
      fn {l, _} = x, acc ->
        if Regex.match?(@bullet, l) and acc != [],
          do: {:cont, Enum.reverse(acc), [x]},
          else: {:cont, [x | acc]}
      end,
      fn acc -> {:cont, Enum.reverse(acc), []} end
    )
  end

  # A bullet goal is named by its whole item, unwrapped, up to a blank
  # line or a nested item.
  defp bullet([{first, i} | more] = item, kind, owner) do
    wrapped =
      more
      |> Enum.map(&elem(&1, 0))
      |> Enum.take_while(&(String.trim(&1) != "" and not Regex.match?(@item, &1)))

    name = Enum.map_join([String.replace(first, @bullet, "") | wrapped], " ", &String.trim/1)
    %{type: :section, kind: kind, name: name, heading: "", line: i, chunks: chunks(item, owner)}
  end

  # Parts: each whole paragraph or list item with the blank lines after
  # it, a heading on its own, a new one begun by a line opening with a
  # part's label ("Done looks like:", "Status:", "Why:") or where the
  # author changes, never by a wrapped line.
  defp chunks(lines, owner) do
    lines
    |> Enum.chunk_while(
      {[], nil},
      fn {l, _} = x, {acc, last} ->
        cond do
          String.trim(l) == "" -> {:cont, {[x | acc], last}}
          acc != [] and begins?(x, hd(acc), last, owner) -> {:cont, Enum.reverse(acc), {[x], x}}
          true -> {:cont, {[x | acc], x}}
        end
      end,
      fn
        {[], _} -> {:cont, {[], nil}}
        {acc, _} -> {:cont, Enum.reverse(acc), {[], nil}}
      end
    )
    |> Enum.map(fn [{_, i} | _] = c -> %{line: i, text: Enum.map_join(c, &elem(&1, 0))} end)
  end

  defp begins?({l, i}, {prev, _}, last, owner) do
    String.trim(prev) == "" or is_nil(last) or heading?(elem(last, 0)) or heading?(l) or
      Regex.match?(@item, l) or Regex.match?(@label, l) or owner.(i) != owner.(elem(last, 1))
  end

  # ---- whose each line is ----

  @doc false
  # Each line's author from GOALS.md's history: a line keeps the author of
  # the version that first wrote it, as a diff of each version against the
  # one before carries it.
  def blame(id, content) do
    history = AgathosDaimon.goals_history(id)

    authors =
      Enum.reduce(history, {[], []}, fn v, {prev, owners} ->
        lines = String.split(v.content || "", ~r/(?<=\n)/, trim: true)
        {lines, carry(prev, owners, lines, v)}
      end)

    {final_lines, owners} = authors
    current = String.split(content, ~r/(?<=\n)/, trim: true)

    owners =
      if final_lines == current,
        do: owners,
        else: carry(final_lines, owners, current, %{by: "unknown", at: nil, origin: "unknown"})

    {owners |> Enum.with_index() |> Map.new(fn {o, i} -> {i, o} end), history}
  end

  defp carry(prev, owners, lines, v) do
    kept = lcs(prev, lines)
    owner_of = Map.new(kept, fn {a, b} -> {b, Enum.at(owners, a)} end)

    for i <- 0..(length(lines) - 1)//1,
        do: Map.get(owner_of, i) || %{by: v.by, at: v.at, origin: v.origin}
  end

  # The pairs of line indexes a longest common subsequence keeps.
  defp lcs(a, b) do
    a = List.to_tuple(a)
    b = List.to_tuple(b)
    n = tuple_size(a)
    m = tuple_size(b)

    table =
      for i <- (n - 1)..0//-1, j <- (m - 1)..0//-1, reduce: %{} do
        t ->
          v =
            if elem(a, i) == elem(b, j),
              do: Map.get(t, {i + 1, j + 1}, 0) + 1,
              else: max(Map.get(t, {i + 1, j}, 0), Map.get(t, {i, j + 1}, 0))

          Map.put(t, {i, j}, v)
      end

    walk(a, b, table, 0, 0, [])
  end

  defp walk(a, b, _t, i, j, acc) when i >= tuple_size(a) or j >= tuple_size(b),
    do: Enum.reverse(acc)

  defp walk(a, b, t, i, j, acc) do
    cond do
      elem(a, i) == elem(b, j) -> walk(a, b, t, i + 1, j + 1, [{i, j} | acc])
      Map.get(t, {i + 1, j}, 0) >= Map.get(t, {i, j + 1}, 0) -> walk(a, b, t, i + 1, j, acc)
      true -> walk(a, b, t, i, j + 1, acc)
    end
  end

  # Her lines: those her own edits wrote, and the lines of the entry her
  # mark closes (back to the mark before it or the section's heading)
  # that the history gives no other author: written by the same version
  # as the mark, or by one that names no author (an upload).
  defp hers(r, lines, authors, blocks) do
    own = "resident:" <> r.id

    written =
      for {i, %{by: by}} <- authors, by == own, into: MapSet.new(), do: i

    marked =
      for b <- blocks,
          range = block_range(b),
          marks = Enum.filter(range, &mark?(r, Enum.at(lines, &1))),
          i <- marks,
          j <- entry(lines, i, range, marks),
          unknown?(authors[j]) or authors[j] == authors[i],
          into: MapSet.new(),
          do: j

    MapSet.union(written, marked)
    |> lines_to_chunks(blocks)
  end

  defp unknown?(%{origin: origin, by: by}),
    do: origin in ["uploaded", "unknown"] or by == "platform"

  defp unknown?(_), do: true

  defp mark?(r, line) when is_binary(line) do
    case Regex.run(~r/\[(?:entry\s+)?added\s+by\s+([^\]\n]*)\]/i, line) do
      [_, who] ->
        who = String.downcase(who)

        String.starts_with?(who, "the resident") or
          String.starts_with?(who, String.downcase(r.name || "\0"))

      _ ->
        false
    end
  end

  defp mark?(_, _), do: false

  defp block_range(%{chunks: chunks} = b) do
    first = Map.get(b, :line, hd(chunks).line)

    last =
      chunks
      |> List.last()
      |> then(&(&1.line + length(String.split(&1.text, ~r/(?<=\n)/, trim: true)) - 1))

    first..last
  end

  # The entry a mark closes: every line back to the mark before it in
  # the same section, or to the section's heading.
  defp entry(lines, i, range, marks) do
    first = if heading?(Enum.at(lines, range.first)), do: range.first + 1, else: range.first

    start =
      case Enum.filter(marks, &(&1 < i)) do
        [] -> first
        before -> List.last(before) + 1
      end

    Enum.to_list(min(start, i)..i)
  end

  # A chunk is hers when its own line is.
  defp lines_to_chunks(hers, _blocks), do: hers
end

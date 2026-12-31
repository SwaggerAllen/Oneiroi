defmodule Oneiroi.Seshat.Household.Changes do
  @moduledoc """
  What changed in the house since her delivered coverage (seshat#154,
  #155): the change set an index is built from, the index itself, what
  rides inline beside it, and her household read asked for the changes.

  **Items.** A thread's trunk is item 0 and each reply its number; a
  shared document is an item at its revision (its blob). An item is
  outside her coverage until its content reached a running wake or turn
  of hers; her own writes are hers, never listed. The set names each
  item pinned at its blob, in a fixed order: threads by their first
  unread item's time, each thread's items in order with a new thread's
  trunk first, then the documents by path. A set names at most
  400 items; what it leaves out is still unread, so it is in her
  next index.

  **Inline under a budget** (seshat#154): what one household read page
  holds, the brain's page size. Every post that mentions her rides
  inline, and the whole set when it fits; above the budget, the index
  and her mentions alone.

  **Reading the changes.** Against a set's id with a cursor, in its
  order, restricted to one thread or document if asked; each page grows
  her coverage by what it returned (seshat#155). A set whose turn,
  digest or mention wake ended is refused with the reason, and adds
  nothing.

  Its public functions are reached through `Oneiroi.Seshat.Household`
  and `Oneiroi.Seshat.Sheet`.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Config
  alias Oneiroi.Gaia
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Household.Units
  alias Oneiroi.Seshat.Library
  alias Oneiroi.Seshat.Turns
  alias Oneiroi.Seshat.Words
  alias Oneiroi.Seshat.Workspace
  alias Oneiroi.SimaQian

  @cap 400
  @room 600
  @actor Actor.new(:job, "household_sheet")
  @trunk "trunk.md"

  @doc "The inline budget (seshat#154): what one household read page holds, in characters."
  def budget,
    do:
      min(
        Config.fetch!(:brain, :library_read_chars),
        max(Config.fetch!(:brain, :tool_result_chars) - @room, 1_000)
      )

  @doc """
  Everything outside her coverage, as change-set items in their fixed
  order (seshat#154): at most #{@cap}.
  """
  def items(view, household_id, resident_id) do
    c = Gaia.coverage(household_id, resident_id)
    me = Enum.find(Gaia.household_members(household_id), &(&1.id == resident_id))

    threads =
      for id <- Workspace.house_thread_ids(view),
          thread = "threads/" <> id,
          {:ok, t} <- [Workspace.load_thread(view, thread)],
          items = thread_items(view, household_id, me, thread, t, c),
          items != [],
          do: items

    docs =
      for d <- Workspace.documents(view),
          sha = Map.get(Workspace.file_shas(view), d.path),
          is_binary(sha),
          (d.edited_by_id || d.by_id) != resident_id,
          not Gaia.coverage_covered?(c, %{"k" => "doc", "p" => d.path, "s" => sha}),
          not classified_only?(view, d.path, Map.get(c.docs, d.path), sha),
          do: doc_item(view, c, d, sha)

    threads
    |> Enum.sort_by(fn [first | _] -> first["a"] || "" end)
    |> Enum.concat()
    |> Enum.concat(Enum.sort_by(docs, & &1["p"]))
    |> authorized(view, household_id, resident_id)
    |> Enum.take(@cap)
  end

  # A queued set carries immutable blob ids. A changed document must
  # come through a new set with its own classification.
  # A member reads the whole house (kumbukumbu/domains#3): an item is
  # kept while its blob is the one queued and its unit is still there,
  # and no label or classification state drops it.
  def authorized(items, view, house, id) do
    actor = Actor.new(:resident, id)

    case Workspace.participate(actor) do
      {:ok, %{id: ^house} = w} -> visible_items(items, view, w)
      _ -> []
    end
  end

  defp visible_items(items, view, w) do
    if Units.governed?(w, view) do
      allowed = MapSet.new(Units.enumerate(w, view), & &1.unit)
      files = Workspace.file_shas(view)

      Enum.filter(
        items,
        &((files[&1["p"]] == &1["s"] or classified_only?(view, &1["p"], &1["s"], files[&1["p"]])) and
            MapSet.member?(allowed, unit(&1)))
      )
    else
      items
    end
  end

  defp unit(%{"k" => "doc", "p" => path}), do: "doc/" <> path
  defp unit(%{"t" => "threads/" <> name, "n" => n}) when n > 0, do: "thread/#{name}/#{n}"
  defp unit(%{"t" => "threads/" <> name}), do: "thread/" <> name
  defp unit(_), do: nil

  defp thread_items(view, household_id, me, thread, t, c) do
    title = t.trunk.meta["title"]
    muted = me && Gaia.household_muted?(household_id, me.id, thread)

    trunk =
      item("trunk", thread, 0, t.trunk.path, t.trunk.meta["by"], t.trunk.meta["by_id"], title)
      |> Map.put("a", t.trunk.meta["posted_at"])
      |> mark(household_id, me, t.trunk.body, muted)

    replies =
      for r <- t.replies,
          n = reply_number(r),
          is_integer(n),
          do:
            item("reply", thread, n, r.path, r.meta["by"], r.meta["by_id"], title)
            |> Map.put("a", r.meta["at"])
            |> Map.put("v", r.meta["vote"])
            |> mark(household_id, me, r.body, muted)

    [trunk | Enum.sort_by(replies, & &1["n"])]
    |> Enum.map(&Map.put(&1, "s", Map.get(Workspace.file_shas(view), &1["p"])))
    |> Enum.reject(
      &(is_nil(&1["s"]) or (me && &1["i"] == me.id) or Gaia.coverage_covered?(c, &1))
    )
  end

  defp reply_number(%{meta: %{"reply" => n}}) when is_binary(n) do
    case Integer.parse(n) do
      {i, ""} -> i
      _bad -> nil
    end
  end

  defp reply_number(_reply), do: nil

  defp item(k, thread, n, path, by, by_id, title),
    do: %{"k" => k, "t" => thread, "n" => n, "p" => path, "b" => by, "i" => by_id, "x" => title}

  # Whether the post names her, and whether its thread is muted to her.
  defp mark(item, household_id, me, body, muted) do
    named? = me && Enum.any?(Turns.mentions_named_in(household_id, body || ""), &(&1.id == me.id))

    item
    |> Map.put("m", named? == true)
    |> Map.put("u", muted == true)
  end

  # A document at its revision: who changed it and when, and the size of
  # the change against the revision she was last shown.
  defp doc_item(view, c, d, sha) do
    now = Workspace.file(view, d.path) |> to_string() |> body_of()

    delta =
      case Map.get(c.docs, d.path) do
        nil ->
          nil

        before ->
          case blob_text(view, d.path, before) do
            nil -> nil
            bytes -> String.length(now) - String.length(body_of(bytes))
          end
      end

    %{
      "k" => "doc",
      "p" => d.path,
      "s" => sha,
      "x" => d.title,
      "b" => d.edited_by || d.by,
      "i" => d.edited_by_id || d.by_id,
      "a" => d.edited_at || d.posted_at,
      "new" => not Map.has_key?(c.docs, d.path),
      "size" => String.length(now),
      "delta" => delta
    }
  end

  defp body_of(text), do: text |> Words.front_matter() |> elem(1)

  # Whether a file's blob `now` differs from `before` only in the
  # platform's front matter: a classification act changed it, which
  # changes nothing she was shown (seshat/household#23).
  defp classified_only?(view, path, before, now)
       when is_binary(before) and is_binary(now) and before != now do
    with old when is_binary(old) <- blob_text(view, path, before),
         new when is_binary(new) <- blob_text(view, path, now) do
      Library.platform_matter_strip(old) == Library.platform_matter_strip(new)
    else
      _unread -> false
    end
  end

  defp classified_only?(_view, _path, _before, _now), do: false

  # A file's text at a blob (seshat#154, as amended by seshat#162): an
  # imported space's from its rows, which hold a blob by its sha, the
  # repository's only for a blob no row holds (a revision since
  # replaced); a space not yet imported, the repository's by blob.
  defp blob_text(%{model: _w} = view, path, sha),
    do: Workspace.file(Map.put(view, :files, %{path => sha}), path)

  defp blob_text(view, _path, sha) do
    case SimaQian.repo_blob(view.repo, sha) do
      {:ok, bytes} -> bytes
      _gone -> nil
    end
  end

  # Items' texts read together before they are rendered: an imported
  # space's from its rows in one read, held for the process (`Files.warm/2`,
  # handed the blobs keyed by themselves, since an item names its blob).
  defp warm_items(%{model: _w} = view, items) do
    blobs =
      for i <- items, is_binary(i["p"]) and is_binary(i["s"]), into: %{}, do: {i["s"], i["s"]}

    Workspace.warm(Map.put(view, :files, blobs), Map.keys(blobs))
  end

  defp warm_items(_view, _items), do: :ok

  # ---- the index (seshat#154) ----

  @doc """
  The index of a change set, without content: threads with unread
  replies by title, their numbers as ranges, authors and count, which
  mention her; new threads; a muted thread by count alone; documents
  changed and new; the house's open ballots.
  """
  def index(household_id, view, set_id, items) do
    {muted, open} = Enum.split_with(items, &(&1["u"] == true and &1["k"] != "doc"))
    threads = open |> Enum.filter(&(&1["k"] != "doc")) |> Enum.group_by(& &1["t"])
    docs = Enum.filter(items, &(&1["k"] == "doc"))
    {fresh, changed} = Enum.split_with(docs, & &1["new"])

    {new_threads, unread} =
      threads
      |> Enum.sort_by(fn {_t, [first | _]} -> first["a"] || "" end)
      |> Enum.split_with(fn {_t, [first | _]} -> first["k"] == "trunk" end)

    [
      "Change set #{set_id}: #{length(items)} #{plural(length(items), "item")} outside what you have been shown. household (action: \"read\", changes: \"#{set_id}\") reads them in this order, a page at a time (cursor to go on; thread or doc to narrow); each page you are shown counts as seen, and nothing else does.",
      section("New threads", Enum.map(new_threads, &new_thread_line/1)),
      section("Threads with unread replies", Enum.map(unread, &unread_line/1)),
      muted_line(muted),
      section("Documents changed", Enum.map(changed, &doc_line/1)),
      section("New documents", Enum.map(fresh, &doc_line/1)),
      ballots_line(household_id, view)
    ]
    |> Enum.reject(&(&1 == ""))
    |> Enum.join("\n\n")
  end

  defp section(_title, []), do: ""
  defp section(title, lines), do: title <> ":\n" <> Enum.join(lines, "\n")

  defp new_thread_line({thread, [trunk | replies]}) do
    mention = if Enum.any?([trunk | replies], & &1["m"]), do: "; it mentions you", else: ""

    "- #{thread} \"#{trunk["x"]}\" by #{trunk["b"]}, #{length(replies)} #{plural(length(replies), "reply")}#{mention}"
  end

  defp unread_line({thread, items}) do
    [first | _] = items
    numbers = items |> Enum.map(& &1["n"]) |> ranges()
    authors = items |> Enum.map(& &1["b"]) |> Enum.uniq() |> Enum.join(", ")
    named = for i <- items, i["m"], do: i["n"]
    mention = if named == [], do: "", else: "; mentions you in #{ranges(named)}"

    "- #{thread} \"#{first["x"]}\": #{plural_word(length(items), "reply", "replies")} #{numbers} by #{authors} (#{length(items)})#{mention}"
  end

  defp muted_line([]), do: ""

  defp muted_line(items) do
    threads = items |> Enum.map(& &1["t"]) |> Enum.uniq() |> length()
    "Muted: #{threads} #{plural(threads, "thread")} with #{length(items)} unread."
  end

  defp doc_line(d) do
    change =
      cond do
        d["new"] -> "#{d["size"]} characters"
        is_integer(d["delta"]) and d["delta"] >= 0 -> "+#{d["delta"]} characters"
        is_integer(d["delta"]) -> "#{d["delta"]} characters"
        true -> "changed"
      end

    "- #{d["p"]} \"#{d["x"]}\", by #{d["b"]} at #{d["a"]}, #{change}"
  end

  defp ballots_line(household_id, view) do
    open =
      for id <- Workspace.house_thread_ids(view),
          thread = "threads/" <> id,
          %{closed_at: nil} = b <- [Gaia.household_ballot_for_thread(household_id, thread)],
          do: "- #{thread}: ballot ##{b.number}, closes #{Words.iso(b.closes_at)}"

    section("Open ballots", open)
  end

  defp ranges(numbers) do
    numbers
    |> Enum.sort()
    |> Enum.chunk_while(
      [],
      fn n, acc ->
        case acc do
          [] -> {:cont, [n]}
          [last | _] when n == last + 1 -> {:cont, [n | acc]}
          _gap -> {:cont, Enum.reverse(acc), [n]}
        end
      end,
      fn
        [] -> {:cont, []}
        acc -> {:cont, Enum.reverse(acc), []}
      end
    )
    |> Enum.map_join(", ", fn
      [one] -> "##{one}"
      run -> "##{List.first(run)}-#{List.last(run)}"
    end)
  end

  defp plural(1, word), do: word
  defp plural(_n, "reply"), do: "replies"
  defp plural(_n, word), do: word <> "s"

  defp plural_word(1, one, _many), do: one
  defp plural_word(_n, _one, many), do: many

  # ---- inline, and the pages (seshat#154, #155) ----

  @doc """
  What rides inline beside an index: every item that mentions her, and
  the whole set when it fits the budget. Answers `{text, items}`, the
  items whose content it carries.
  """
  def inline(view, items, budget \\ nil) do
    budget = budget || budget()
    whole = render_items(view, items)

    if String.length(whole) <= budget do
      {whole, items}
    else
      mentions = Enum.filter(items, & &1["m"])
      {render_items(view, mentions), mentions}
    end
  end

  @doc "Items' content, each pinned at its blob, as a page shows them."
  def render_items(_view, []), do: ""

  def render_items(view, items) do
    :ok = warm_items(view, items)
    Enum.map_join(items, "\n\n", &render_item(view, &1))
  end

  defp render_item(view, i) do
    body =
      case blob_text(view, i["p"], i["s"]) do
        nil -> "(not found at its revision)"
        bytes -> body_of(bytes)
      end

    "### " <> heading(i) <> "\n\n" <> String.trim(body)
  end

  defp heading(%{"k" => "trunk"} = i), do: "#{i["t"]} \"#{i["x"]}\": the post, by #{i["b"]}"

  defp heading(%{"k" => "reply", "v" => vote} = i) when is_binary(vote),
    do: "#{i["t"]} \"#{i["x"]}\": reply ##{i["n"]}, #{i["b"]} voted #{vote}"

  defp heading(%{"k" => "reply"} = i),
    do: "#{i["t"]} \"#{i["x"]}\": reply ##{i["n"]}, by #{i["b"]}"

  defp heading(%{"k" => "doc"} = i), do: "#{i["p"]} \"#{i["x"]}\", by #{i["b"]} at #{i["a"]}"

  @doc """
  Her household read asked for the changes (seshat#154): the page of
  the set from `cursor`, restricted by `filter` (a thread's path or a
  document's), within `budget`; the items it returned grow her
  coverage (seshat#155). Refused for a set that is not hers or whose
  turn, digest or mention wake ended.
  """
  def read(%Actor{kind: :resident, id: id} = actor, set_id, cursor, filter, budget) do
    with {:ok, w} <- Workspace.participate(actor),
         {:ok, view} <- Workspace.read_view(w),
         {:ok, set} <- open_set(w.id, id, set_id) do
      items = set.items |> authorized(view, w.id, id) |> restricted(filter)
      from = max(cursor || 0, 0)
      :ok = warm_items(view, Enum.drop(items, from))
      {page, next} = take_page(view, Enum.drop(items, from), budget || budget(), [])

      _ =
        if page != [],
          do: Gaia.coverage_grow(w.id, id, set_id, page, "read", @actor)

      shown = from + length(page)

      {:ok,
       %{
         path: "changes/#{set_id}",
         kind: "changes",
         title: "Change set #{set_id}",
         set_id: set_id,
         items: length(items),
         from: from,
         shown: length(page),
         units: Enum.map(page, &unit/1),
         cursor: next && shown,
         content: page_text(view, set_id, page, from, length(items), next && shown, filter)
       }}
    end
  end

  def read(%Actor{}, _set_id, _cursor, _filter, _budget),
    do: {:error, Error.new(:seshat_household_invalid, :seshat_household_changes_resident)}

  defp open_set(household_id, resident_id, set_id) do
    case Map.get(Gaia.coverage(household_id, resident_id).sets, set_id) do
      nil ->
        {:error,
         Error.new(:seshat_change_set_unknown, :seshat_household_changes_unknown, named: set_id)}

      %{open: false} = set ->
        {:error,
         %{
           Error.new(:seshat_change_set_ended, :seshat_household_changes_ended, named: set_id)
           | remedy:
               "Change set #{set_id} ended with its #{set.kind} (#{set.closed}); nothing is read against it, and what it named that you were not shown stays unread, in your next index. household (action: \"register\") signs you up for a turn."
         }}

      set ->
        {:ok, set}
    end
  end

  defp restricted(items, nil), do: items
  defp restricted(items, ""), do: items

  defp restricted(items, filter) do
    thread = Words.thread_path(filter)
    Enum.filter(items, &(&1["t"] == thread or &1["p"] == filter))
  end

  # Whole items to the budget, at least one: a page never cuts an item.
  defp take_page(_view, [], _budget, acc), do: {Enum.reverse(acc), nil}

  defp take_page(view, [i | rest], budget, acc) do
    used = acc |> Enum.map(&String.length(render_item(view, &1))) |> Enum.sum()
    size = String.length(render_item(view, i))

    if acc != [] and used + size > budget,
      do: {Enum.reverse(acc), :more},
      else: take_page(view, rest, budget, [i | acc])
  end

  defp page_text(_view, set_id, [], _from, total, _next, _filter),
    do: "Change set #{set_id}: nothing more to read (#{total} #{plural(total, "item")} in all)."

  defp page_text(view, set_id, page, from, total, next, filter) do
    restricted = if filter in [nil, ""], do: "", else: ", restricted to #{filter}"

    more =
      if next,
        do:
          "\n\nMore: household (action: \"read\", changes: \"#{set_id}\", cursor: #{next})#{if restricted == "", do: "", else: ", with the same narrowing"}.",
        else: "\n\nThat is the end of the set."

    "Change set #{set_id}#{restricted}: items #{from + 1} to #{from + length(page)} of #{total}.\n\n" <>
      render_items(view, page) <> more
  end

  @doc """
  A plain household read that returned a whole thread or document on
  one page (seshat#155): its items reach her coverage, at the revisions
  it showed, against her open change set; with none open, or past one
  page, nothing.
  """
  def cover_read(household_id, resident_id, view, doc, only \\ nil)

  def cover_read(household_id, resident_id, view, %{content: content} = doc, only) do
    c = Gaia.coverage(household_id, resident_id)

    open =
      c.sets
      |> Map.values()
      |> Enum.filter(& &1.open)
      |> Enum.max_by(&DateTime.to_unix(&1.taken_at, :microsecond), fn -> nil end)

    # `only`, a reply's number: a followed reply alone (seshat#171).
    items =
      view
      |> read_items(resident_id, doc)
      |> Enum.filter(&(is_nil(only) or (&1["k"] == "reply" and &1["n"] == only)))

    if open && items != [] && String.length(to_string(content)) <= budget(),
      do: Gaia.coverage_grow(household_id, resident_id, open.set_id, items, "read", @actor),
      else: :ok
  end

  def cover_read(_household_id, _resident_id, _view, _doc, _only), do: :ok

  defp read_items(view, resident_id, %{kind: "thread", path: thread}) do
    case Workspace.load_thread(view, thread) do
      {:ok, t} ->
        trunk = %{
          "k" => "trunk",
          "t" => thread,
          "n" => 0,
          "p" => t.trunk.path,
          "i" => t.trunk.meta["by_id"]
        }

        replies =
          for r <- t.replies,
              n = reply_number(r),
              is_integer(n),
              do: %{
                "k" => "reply",
                "t" => thread,
                "n" => n,
                "p" => r.path,
                "i" => r.meta["by_id"]
              }

        for i <- [trunk | replies],
            i["i"] != resident_id,
            do: Map.put(i, "s", Map.get(Workspace.file_shas(view), i["p"]))

      _none ->
        []
    end
  end

  defp read_items(view, _resident_id, %{path: path}) when is_binary(path) do
    case Map.get(Workspace.file_shas(view), path) do
      sha when is_binary(sha) -> [%{"k" => "doc", "p" => path, "s" => sha}]
      _none -> []
    end
  end

  defp read_items(_view, _resident_id, _doc), do: []

  @doc false
  # A thread's trunk path, as an item names it.
  def trunk_path(thread), do: Path.join(thread, @trunk)
end

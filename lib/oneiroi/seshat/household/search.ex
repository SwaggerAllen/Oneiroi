defmodule Oneiroi.Seshat.Household.Search do
  @moduledoc """
  The house searched (seshat#80): threads, documents and the charter,
  each hit with the words around its first match.

  Its public functions are reached through `Oneiroi.Seshat.Household`,
  which carries their docs.
  """

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Gaia
  alias Oneiroi.Ref
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Household.HouseIndexWorker
  alias Oneiroi.Seshat.Household.PassageIndex
  alias Oneiroi.Seshat.Household.Retrieval
  alias Oneiroi.Seshat.Household.Units
  alias Oneiroi.Seshat.Words
  alias Oneiroi.Seshat.Workspace

  alias Oneiroi.SimaQian

  @contract "CONTRACT.md"
  @sheet "SHEET.md"

  @doc false
  # `space:` names the workspace (seshat#114): the house, the default, or
  # `{:succession, id}`, whose charter is WORKSPACE.md.
  # The succession workspace retains its own deliberate phrase search.
  # In the house the same canonical units supply both kinds of hit.
  def search(%Actor{} = actor, q, scope \\ "everything", opts \\ []) do
    terms = q |> to_string() |> String.downcase() |> String.split(~r/\s+/u, trim: true)

    case Keyword.get(opts, :space, :house) do
      :house -> house(actor, q, scope, terms)
      space -> Workspace.reading(actor, space, &search_in(&1, q, scope, terms))
    end
  end

  defp house(actor, q, scope, terms) do
    with {:ok, w, id, rows, head, charter, meaning?} <- prepare(actor, scope, terms) do
      {visible, scores, status} = matches(actor, w, id, {rows, head}, meaning?, q)
      status = if Enum.any?(rows, &(&1.state == "unresolved")), do: :degraded, else: status

      hits =
        visible |> visible_links() |> Enum.filter(&in_scope?(&1, scope)) |> hits(terms, scores)

      hits = Enum.map(hits, &drift(&1, actor))

      results =
        (hits ++ charter)
        |> Enum.sort_by(&{-&1.score, &1.path, &1[:unit]})
        |> Enum.take(50)
        |> Enum.map(&Map.delete(&1, :score))

      {:ok, %{q: q, scope: scope, results: results, meaning: status}}
    end
  end

  # The snapshot, the payer and the charter share a read transaction.
  # Provider calls and their subsequent authorization check run outside it.
  defp prepare(actor, scope, terms) do
    Workspace.reading(actor, &snapshot(&1, actor, scope, terms))
  end

  defp snapshot(w, actor, scope, terms) do
    with {:ok, id} <- search_payer(actor, w),
         {:ok, view} <- Workspace.read_view(w),
         {:ok, head} <- Workspace.head(view) do
      rows = Units.enumerate(w, view)

      charter =
        if scope in ["everything", "charter"], do: charter_hits(w, view, terms), else: []

      meaning? =
        cond do
          terms == [] or Units.reachable(rows) == [] -> nil
          configured?(actor) -> :embed
          true -> :phrase
        end

      {:ok, w, id, rows, head, charter, meaning?}
    end
  end

  # The meaning pass embeds the query, so it runs only when there are
  # current units to match and a provider key to embed it with. Without
  # either the search is by phrase alone and says degraded; checked once in
  # the snapshot, never by a provider call that would fail.
  defp configured?(%Actor{kind: :witness, id: account}), do: Gaia.key_status(account).present

  defp configured?(%Actor{kind: :resident, id: id}) do
    case AgathosDaimon.fetch(id) do
      {:ok, %{account_id: account}} when is_binary(account) -> Gaia.key_status(account).present
      _ -> false
    end
  end

  # A member searches the whole house (kumbukumbu/domains#3): no label,
  # classification state or audience hides a unit from her. A unit whose
  # provenance does not resolve is no hit, and the search says degraded.
  defp matches(actor, w, id, {rows, head}, meaning, q) do
    rows = Enum.reject(rows, &(&1.state == "unresolved"))

    case meaning do
      :embed ->
        {scores, status} = PassageIndex.search(id, actor, w, rows, {:text, q})
        if status == :degraded, do: HouseIndexWorker.queue_house(w)
        {still_current(actor, rows, head), scores, status}

      # No key to embed the query with: no provider call, and so nothing to
      # recheck, but a unit still waiting for its vectors queues a pass.
      :phrase ->
        if PassageIndex.status(w, Units.reachable(rows)) == :degraded,
          do: HouseIndexWorker.queue_house(w)

        {rows, %{}, :degraded}

      nil ->
        {rows, %{}, :degraded}
    end
  end

  # The provider call ran outside the snapshot's read, so the rows are
  # rechecked after it: by the house's head alone while it has not moved,
  # reloaded only when it has.
  defp still_current(actor, rows, head) do
    case Units.head(actor) do
      {:ok, ^head} -> rows
      _moved -> Retrieval.current(actor, rows)
    end
  end

  # Preserve #80's one phrase hit per legacy thread, including terms split
  # across replies. Quote only the matching unit, with its own pin (#191).
  defp hits(rows, terms, scores) do
    rows
    |> Enum.group_by(& &1.path)
    |> Enum.flat_map(fn
      {_, [%{kind: "thread"} | _] = posts} ->
        if Enum.all?(posts, &(&1.state == "unclassified")),
          do: legacy_thread(posts, terms),
          else: unit_hits(posts, terms, scores)

      {_, units} ->
        unit_hits(units, terms, scores)
    end)
  end

  defp unit_hits(rows, terms, scores),
    do: for(r <- rows, h = result(r, terms, scores[r.unit]), do: h)

  defp legacy_thread(posts, terms) do
    thread = %{hd(posts) | text: Enum.map_join(posts, "\n\n", & &1.text)}

    case hit(thread, terms) do
      nil ->
        []

      match ->
        row = Enum.find(posts, &hit(&1, terms)) || Enum.find(posts, &hit(&1, [hd(terms)]))
        [%{result(row, [hd(terms)], nil) | score: match.score}]
    end
  end

  defp search_payer(actor, w) do
    case Retrieval.payer(actor, w) do
      nil ->
        {:error,
         %{
           Error.new(:seshat_household_invalid, :seshat_house_search_no_resident)
           | meaning: "House search requires a resident you witness in this house.",
             remedy: "Search in a house with a resident you witness."
         }}

      id ->
        {:ok, id}
    end
  end

  # Only the source's owner inspects its present state: her own record,
  # read whole in every turn (kumbukumbu/domains#3).
  defp drift(%{kind: "shared", source: source} = hit, %Actor{kind: :resident, id: id}) do
    with {:ok, %{slug: slug}} <- AgathosDaimon.fetch(id),
         [^slug, rest] <- String.split(source, ":", parts: 2),
         {file, pin} when is_binary(pin) <- Ref.split_pin(rest) do
      repo = {:resident, id}
      old = SimaQian.repo_text_at(repo, pin, file)

      state =
        cond do
          is_nil(old) -> :unresolved
          old == SimaQian.repo_text(repo, file) -> :unchanged
          true -> :changed
        end

      Map.put(hit, :drift, state)
    else
      _ -> hit
    end
  end

  defp drift(hit, _), do: hit

  defp visible_links(rows) do
    paths = MapSet.new(rows, & &1.path)

    Enum.map(rows, fn
      %{discussion: links} = r ->
        %{r | discussion: Enum.filter(links, &MapSet.member?(paths, &1))}

      %{document: path} = r ->
        if MapSet.member?(paths, path), do: r, else: %{r | document: nil, draft: nil}
    end)
  end

  defp charter_hits(w, view, terms),
    do: for(r <- file_rows(w, view, "charter"), h = hit(r, terms), do: h)

  defp in_scope?(r, scope),
    do:
      scope == "everything" or
        scope == if(r.kind in ["thread", "reply"], do: "threads", else: "records")

  defp result(r, terms, score) do
    item = Map.put(r, :type, if(r.kind in ["thread", "reply"], do: "thread", else: "document"))
    phrase = hit(item, terms)
    {i, similarity} = score || {0, 0}

    if phrase || similarity > 0 do
      chunks = PassageIndex.chunks(r)

      position =
        if phrase,
          do: Enum.find_index(chunks, &String.contains?(String.downcase(&1), hd(terms))) || 0,
          else: i

      snippet = if phrase, do: phrase.snippet, else: String.slice(Enum.at(chunks, i, ""), 0, 320)

      item
      |> Map.take([
        :type,
        :path,
        :kind,
        :title,
        :at,
        :author,
        :unit,
        :revision,
        :citation,
        :source,
        :document,
        :draft,
        :discussion,
        :current,
        :decision,
        :state
      ])
      |> Map.merge(%{
        snippet: snippet,
        passage: position,
        score: (phrase[:score] || 0) + similarity
      })
    end
  end

  defp search_in(w, q, scope, terms) do
    with {:ok, view} <- Workspace.read_view(w) do
      hits =
        w
        |> searchable(view, scope)
        |> Enum.map(&hit(&1, terms))
        |> Enum.reject(&is_nil/1)
        # By path first, so hits that tie are in one order however read.
        |> Enum.sort_by(& &1.path)
        |> Enum.sort_by(&{&1.score, &1.at || ""}, :desc)
        |> Enum.take(50)
        |> Enum.map(&Map.delete(&1, :score))

      {:ok, %{q: q, scope: scope, results: hits}}
    end
  end

  defp searchable(w, view, scope) do
    if Workspace.imported?(w),
      do: Workspace.search_rows(w, scope),
      else: file_rows(w, view, scope)
  end

  # `Model.search_rows/2`'s rows read from the files.
  defp file_rows(w, view, scope) do
    threads =
      if scope in ["everything", "threads"] do
        for id <- Workspace.house_thread_ids(view),
            {:ok, t} = Workspace.load_thread(view, "threads/" <> id) do
          %{
            type: "thread",
            path: "threads/" <> id,
            title: t.trunk.meta["title"],
            at: (List.last(t.replies) || t.trunk).meta["at"] || t.trunk.meta["posted_at"],
            text: Enum.map_join([t.trunk | t.replies], "\n\n", & &1.body),
            by_ids: Words.poster_ids(t)
          }
        end
      else
        []
      end

    documents =
      if scope in ["everything", "records"] do
        for d <- Workspace.documents(view) do
          {_meta, body} =
            view |> Workspace.file(d.path) |> to_string() |> Words.front_matter()

          %{
            type: "document",
            path: d.path,
            title: d.title,
            at: d.posted_at,
            text: body,
            by_ids: [d.by_id]
          }
        end
      else
        []
      end

    charter =
      if scope in ["everything", "charter"] do
        for {path, title} <- charter(w),
            text = Workspace.file(view, path),
            is_binary(text),
            do: %{type: "charter", path: path, title: title, at: nil, text: text, by_ids: []}
      else
        []
      end

    threads ++ documents ++ charter
  end

  defp charter(%{kind: :succession}), do: [{"WORKSPACE.md", "The succession's workspace"}]

  defp charter(_house),
    do: [{@contract, "The household contract"}, {@sheet, "The house's sign-up sheet"}]

  # Every term somewhere in its title or words; the score counts them.
  defp hit(_item, []), do: nil

  defp hit(item, terms) do
    haystack = String.downcase("#{item.title}\n#{item.text}")

    if Enum.all?(terms, &String.contains?(haystack, &1)) do
      score = Enum.sum(Enum.map(terms, &(length(String.split(haystack, &1)) - 1)))

      item
      |> Map.take([:type, :path, :title, :at])
      |> Map.put(:snippet, snippet(item.text, hd(terms)))
      |> Map.put(:score, score)
    end
  end

  # About 160 characters around the first match, on one line.
  defp snippet(text, term) do
    flat = String.replace(text, ~r/\s+/u, " ")

    case Regex.run(~r/#{Regex.escape(term)}/iu, flat, return: :index) do
      [{at, _}] ->
        from = max(String.length(binary_part(flat, 0, at)) - 60, 0)
        piece = flat |> String.slice(from, 160) |> String.trim()
        if from > 0, do: "…" <> piece <> "…", else: piece <> "…"

      nil ->
        flat |> String.slice(0, 160) |> String.trim()
    end
  end
end

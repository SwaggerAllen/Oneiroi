defmodule Oneiroi.Seshat.Search do
  @moduledoc """
  The one search's orchestration (kumbukumbu#59, spec F66): each scope
  run over its halves, the library's (`Index.search_within/5`) and
  memory's (`Kumbukumbu.search_words/4`, `search_words_page/4`,
  `search_bookmarks/4`, `search_letters/4`, `surfaced/5`), narrowed,
  sorted, interleaved for `everything`, and each hit shaped as the
  typed result the client opens. Here rather than in the web layer so it
  is reusable past HTTP; the controller parses the request and renders
  the answer. In the library because it reads memory, never the other
  way round.

  A request is what the controller parsed: `account_id` (whose
  sessions the words are read as), `actor` (the embedding's), `viewer`
  (a sealed letter's party), and per scope `narrow`, `sort`, `page`
  and `opts`.
  """

  use Boundary,
    deps: [
      Oneiroi.AgathosDaimon,
      Oneiroi.Kumbukumbu,
      Oneiroi.Seshat,
      Oneiroi.Seshat.Journal,
      Oneiroi.Seshat.Library
    ],
    exports: []

  use Oneiroi.Subsystem, system: :seshat, slug: :search

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat.Journal.Scenes
  alias Oneiroi.Seshat.Library.Index
  alias Oneiroi.Seshat.Library.NounBook
  alias Oneiroi.Seshat.Library.NounView

  # The interleaving's order, one of each a round.
  @everything [:records, :bookmarks, :scenes, :words]
  @page 50
  @snippet 200

  # Scenes are searched by meaning in their days' files, `scenes/<day>.md`,
  # rendered from the scene rows on every write (seshat#52) and indexed
  # like any document; a chunk can hold several scenes, so `ref.id` stays
  # null and the day locates them (seshat#53).
  @scenes "scenes/"

  @doc "At most this many results a scope, and a words page's size."
  @spec page_size() :: pos_integer()
  def page_size, do: @page

  @doc """
  Runs one scope for the resident: `{:ok, %{results: [...]}}`, with
  `page` and `more` for the words; `{:error, error}` when the library's
  half could not embed the query.
  """
  @spec run(String.t(), String.t(), String.t(), map()) :: {:ok, map()} | {:error, term()}
  def run(id, q, "words", req) do
    {rows, more} =
      Kumbukumbu.search_words_page(
        {:account, req.account_id},
        id,
        q,
        [witness: true, limit: @page, offset: (req.page - 1) * @page] ++ req.opts
      )

    {:ok, %{results: Enum.map(rows, &transcript(&1, q)), page: req.page, more: more}}
  end

  def run(id, q, "letters", req) do
    {:ok,
     %{
       results:
         id
         |> Kumbukumbu.search_letters(
           q,
           @page,
           [sort: req.sort, viewer: req.viewer] ++ req.narrow
         )
         |> Enum.map(&letter(&1, q))
     }}
  end

  # `read` says how the library's half was read (seshat#198): exact, or
  # approximate when its exact read ran past its bound.
  def run(id, q, scope, req) when scope in ["records", "bookmarks", "scenes"] do
    with {:ok, results, read} <- narrowed(req, id, q, scope, req.narrow),
         do: {:ok, %{results: sorted(results, req.sort), read: read}}
  end

  def run(id, q, scope, req) do
    with {:ok, results, read} <- unnarrowed(req, id, q, scope),
         do: {:ok, %{results: results, read: read}}
  end

  defp narrowed(req, id, q, "records", narrow) do
    with {:ok, library} <- library(req, id, q, [:records], reads?(id), narrow),
         do: {:ok, library.records, library.read}
  end

  defp narrowed(req, id, q, "scenes", narrow) do
    with {:ok, library} <- library(req, id, q, [:scenes], true, []),
         do: {:ok, scenes_kept(id, library.scenes, narrow), library.read}
  end

  defp narrowed(_req, id, q, "bookmarks", narrow) do
    {:ok,
     id
     |> Kumbukumbu.search_bookmarks(q, @page, narrow)
     |> Enum.map(&bookmark(&1.bookmark, &1.score, q)), :exact}
  end

  # A scene hit is a day's file: the day stays when it falls in the range
  # and one of its scenes has the mood and the person asked for.
  defp scenes_kept(_id, hits, []), do: hits

  defp scenes_kept(id, hits, narrow) do
    days = Enum.map(hits, & &1.ref.day)

    rows =
      case days do
        [] ->
          %{}

        days ->
          id |> Scenes.days(Enum.min(days), Enum.max(days)) |> Map.new(&{&1.day, &1.scenes})
      end

    Enum.filter(hits, fn %{ref: %{day: day}} ->
      in_range?(day, narrow) and scene_matches?(Map.get(rows, day, []), narrow)
    end)
  end

  defp in_range?(day, narrow) do
    from = narrow[:from] && narrow[:from] |> DateTime.to_date() |> Date.to_iso8601()
    to = narrow[:to] && narrow[:to] |> DateTime.to_date() |> Date.to_iso8601()
    (from == nil or day >= from) and (to == nil or day < to)
  end

  defp scene_matches?(scenes, narrow) do
    mood = narrow[:mood]
    person = narrow[:person]

    (mood == nil and person == nil) or
      Enum.any?(scenes, fn sc ->
        (mood == nil or String.contains?(String.downcase(sc.mood || ""), mood)) and
          (person == nil or Enum.any?(sc.people || [], &(String.downcase(&1) == person)))
      end)
  end

  # A result without an instant (a scene read from its file) sorts by its day.
  defp sorted(results, :relevance), do: results
  defp sorted(results, :newest), do: Enum.sort_by(results, &instant_key/1, :desc)
  defp sorted(results, :oldest), do: Enum.sort_by(results, &instant_key/1, :asc)

  defp instant_key(%{at: %DateTime{} = at}), do: DateTime.to_iso8601(at)
  defp instant_key(%{ref: %{day: day}}) when is_binary(day), do: day
  defp instant_key(_result), do: ""

  defp unnarrowed(req, id, q, "everything") do
    reads? = reads?(id)
    wanted = if reads?, do: @everything, else: @everything -- [:bookmarks]

    with {:ok, library} <- library(req, id, q, wanted, reads?) do
      lists =
        Enum.map(wanted, fn
          :records -> library.records
          :scenes -> library.scenes
          :bookmarks -> bookmarks(id, q)
          :words -> words(req, id, q)
        end)

      {:ok, lists |> interleave() |> Enum.take(@page), library.read}
    end
  end

  defp unnarrowed(req, id, q, "as-she-sees-it") do
    ranked? = AgathosDaimon.switch_on?(id, "ranked_memory")

    {:ok,
     id
     |> Kumbukumbu.surfaced(q, req.actor, ranked?, @page)
     |> Enum.map(&bookmark(&1.bookmark, &1.score, q)), :exact}
  end

  # Records and scenes in one embedding of the query. Records are every
  # indexed document but the scenes, and the journal's days too while
  # the agreement keeps the witness from reading the journal.
  defp library(req, id, q, wanted, reads?, narrow \\ []) do
    except = if reads?, do: [@scenes], else: [@scenes, "journal/"]
    date = Keyword.get(narrow, :date, :updated)

    filters =
      Enum.flat_map(wanted, fn
        :records -> [records: {:narrow, {:except, except}, narrow}]
        :scenes -> [scenes: {:prefix, @scenes}]
        _other -> []
      end)

    with {:ok, hits, read} <- Index.search_within(id, q, req.actor, filters, @page) do
      {:ok,
       %{
         records: records(hits, date) ++ nouns(id, req, q, wanted, narrow),
         scenes: Enum.map(Map.get(hits, :scenes, []), &scene/1),
         read: read
       }}
    end
  end

  defp records(hits, date) do
    for h <- Map.get(hits, :records, []),
        not String.starts_with?(h.path, ["portraits/", "nouns/"]),
        do: document(h, date)
  end

  defp nouns(id, req, q, wanted, []) do
    if :records in wanted and String.trim(q) != "" do
      {docs, _} = NounBook.read(id, {:witness, req.account_id}, :outside)

      for hit <- NounView.matches(docs, q) do
        {:ok, at, _} = DateTime.from_iso8601(hit.match["recorded"])

        %{
          type: "document",
          ref: %{path: hit.noun},
          title: hit.name,
          snippet: clip(hit.match["text"]),
          at: at,
          score: nil
        }
      end
    else
      []
    end
  end

  defp nouns(_, _, _, _, _), do: []

  defp bookmarks(id, q),
    do:
      id |> Kumbukumbu.search_bookmarks(q, @page) |> Enum.map(&bookmark(&1.bookmark, &1.score, q))

  defp words(req, id, q),
    do:
      {:account, req.account_id}
      |> Kumbukumbu.search_words(id, q, @page)
      |> Enum.map(&transcript(&1, q))

  # Round robin, in the scopes' order: each scope's first, then each
  # one's second. Scores are the scopes' own and never compared across.
  defp interleave(lists) do
    case Enum.reject(lists, &(&1 == [])) do
      [] -> []
      lists -> Enum.map(lists, &hd/1) ++ interleave(Enum.map(lists, &tl/1))
    end
  end

  defp reads?(id), do: AgathosDaimon.switch_on?(id, "witness_reads")

  # ---- shapes ----

  defp transcript({m, session}, q),
    do: %{
      type: "transcript",
      ref: %{
        session_key: m.session_key,
        turn_ref: m.turn_ref,
        cursor: "#{m.sequence}:#{m.position}"
      },
      title: Kumbukumbu.Conversation.title(session),
      snippet: around(m.content, q),
      at: m.sent_at,
      score: nil,
      # The turn's domain as tagged (kumbukumbu#109), null for the common room.
      domain: m.domain && %{slug: m.domain, person: m.domain_person}
    }

  # `at` is the date the reader filtered on: the last write, or with
  # `date=created` the registration (kumbukumbu#69).
  defp document(hit, date),
    do: %{
      type: "document",
      ref: %{path: hit.path},
      title: hit.title || hit.path,
      snippet: clip(hit.text),
      at: if(date == :created, do: Map.get(hit, :registered_at), else: hit.written_at),
      score: similarity(hit.distance)
    }

  defp scene(hit) do
    day = hit.path |> Path.basename(".md") |> String.slice(0, 10)

    %{
      type: "scene",
      ref: %{day: day, id: nil, path: hit.path},
      title: heading(hit.text) || hit.title || day,
      snippet: clip(hit.text),
      at: nil,
      score: similarity(hit.distance)
    }
  end

  defp letter(l, q),
    do: %{
      type: "letter",
      ref: %{number: l.number},
      title: "##{l.number} · #{l.from_name} → #{l.to_name}",
      snippet: around(l.text || "", q),
      at: l.sent_at,
      score: nil
    }

  defp bookmark(b, score, q),
    do: %{
      type: "bookmark",
      ref: %{number: b.number},
      title: b.line,
      snippet: bookmark_snippet(b, q),
      at: b.anchor_at,
      score: score && Float.round(score / 1, 3)
    }

  defp bookmark_snippet(b, q) do
    summary = b.summary || ""

    if String.contains?(String.downcase(summary), String.downcase(q)),
      do: around(summary, q),
      else: clip(if summary == "", do: b.line, else: summary)
  end

  defp similarity(distance) when is_number(distance), do: Float.round(1 - distance, 3)
  defp similarity(_distance), do: nil

  # The scene's own heading in the chunk, when the chunk holds one.
  # A scene paragraph can win independently of the day heading. Its
  # rendered row number belongs to the passage, outside the authored title.
  defp heading(text) do
    case Regex.run(~r/^(?:## \d+\. |#+[ \t]+)(.+)$/m, text || "") do
      [_line, title] -> String.trim(title)
      _none -> nil
    end
  end

  # A window of the text around the first match, case aside.
  defp around(text, q) do
    text = text || ""

    case Regex.run(~r/#{Regex.escape(q)}/iu, text, return: :index) do
      [{at, _len}] ->
        start = max(String.length(binary_part(text, 0, at)) - div(@snippet, 4), 0)
        lead = if start > 0, do: "…", else: ""
        clip(lead <> String.slice(text, start, @snippet * 2))

      _none ->
        clip(text)
    end
  end

  defp clip(nil), do: ""

  defp clip(text) do
    text = text |> String.replace(~r/\s+/u, " ") |> String.trim()
    if String.length(text) > @snippet, do: String.slice(text, 0, @snippet) <> "…", else: text
  end
end

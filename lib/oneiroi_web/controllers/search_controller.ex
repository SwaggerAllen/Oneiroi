defmodule OneiroiWeb.SearchController do
  @moduledoc """
  The one search (kumbukumbu#59, spec F66): `GET /v1/residents/:id/search`
  over the transcripts' words, the library's documents, the bookmarks
  and the scenes, each scope ranked by its own half and `everything`
  interleaved from them. Results are typed and carry what the client
  opens. The halves are the systems' (`Kumbukumbu.search_words/4`,
  `search_bookmarks/3`, `surfaced/5`; `Seshat.search_within/5`), and the
  orchestration over them is the library's (`Seshat.search_across/4`,
  `Oneiroi.Seshat.Search`); this controller bounds the query, keeps the
  parties' switches, parses the request and renders the answer.
  """
  use OneiroiWeb, :controller

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.AgathosDaimon.Error, as: ResidentError
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat
  alias OpenApiSpex.Schema

  tags(["search"])

  plug(:witnessed)

  @scopes ~w(everything records bookmarks scenes words letters as-she-sees-it)
  @min_chars 2

  @result %Schema{
    type: :object,
    required: [:type, :ref, :title, :snippet, :at, :score],
    properties: %{
      type: %Schema{type: :string, enum: ["transcript", "document", "bookmark", "scene"]},
      ref: %Schema{
        type: :object,
        description:
          "What the client opens: a transcript's `session_key`, `turn_ref` and message `cursor`; a document's `path`; a bookmark's `number`; a scene's `day`, `id` (null until scenes are rows) and `path`"
      },
      title: %Schema{type: :string},
      snippet: %Schema{type: :string},
      at: %Schema{type: :string, format: :"date-time", nullable: true},
      score: %Schema{
        type: :number,
        nullable: true,
        description:
          "The scope's own measure, comparable within a scope only: similarity for documents and scenes, the ranked index's score for what she would see, where the match fell for bookmarks; null where the scope is unweighted (words, newest first)"
      }
    }
  }

  operation(:search,
    summary:
      "One search across kinds (kumbukumbu#59): `scope` one of everything, records, bookmarks, scenes, words or as-she-sees-it (default everything); at most 50 typed results, ranked within the scope and interleaved for everything; `q` at least 2 characters. Never a private, unshared session's words",
    parameters: [
      id: [in: :path, type: :string],
      q: [in: :query, type: :string, required: true],
      scope: [in: :query, type: %Schema{type: :string, enum: @scopes}],
      page: [
        in: :query,
        type: :integer,
        description: "words only (kumbukumbu#67): the page, from 1, 50 a page"
      ],
      sort: [
        in: :query,
        type: %Schema{type: :string, enum: ["newest", "oldest"]},
        description: "words only: newest first (the default) or oldest"
      ],
      from: [
        in: :query,
        type: :string,
        description: "words only: an ISO 8601 instant; messages sent at or after it"
      ],
      to: [
        in: :query,
        type: :string,
        description: "words only: an ISO 8601 instant; messages sent before it"
      ]
    ],
    responses: [
      ok:
        {"the results", "application/json",
         %Schema{
           type: :object,
           required: [:q, :scope, :results],
           properties: %{
             q: %Schema{type: :string},
             scope: %Schema{type: :string, enum: @scopes},
             results: %Schema{type: :array, items: @result},
             page: %Schema{type: :integer, description: "words only"},
             more: %Schema{type: :boolean, description: "words only: another page follows"},
             read: %Schema{
               type: :string,
               enum: ["exact", "approximate"],
               description:
                 "the library's half: exact, or approximate when its exact read ran past its bound (seshat#198); not the words or letters"
             }
           }
         }},
      unprocessable_entity:
        "q shorter than 2 characters, a scope not listed, or a page, sort or range that does not read",
      forbidden: "the scope reads bookmarks and the agreement switches the witness's reads off"
    ]
  )

  def search(conn, %{"id" => id} = params) do
    q = String.trim(to_string(params["q"] || ""))
    scope = params["scope"] || "everything"
    # Words kept to a domain need no words (kumbukumbu#109): every turn in it.
    least = if scope == "words" and params["domain"] not in [nil, ""], do: 0, else: @min_chars

    with :ok <- check(conn, id, q, scope, least),
         {:ok, request} <- request(conn, scope, params),
         {:ok, results} <- Seshat.search_across(id, q, scope, request) do
      json(conn, Map.merge(%{q: q, scope: scope}, results))
    else
      %Plug.Conn{} = refused -> refused
      {:error, %{kind: _} = e} -> error(conn, 502, e)
    end
  end

  # The declared refusals, in order: the query's length, the scope's
  # name, and the witness's reads switch for the scopes that read
  # bookmarks.
  defp check(conn, id, q, scope, least) do
    cond do
      String.length(q) < least ->
        problem(
          conn,
          422,
          :query_too_short,
          :web_search_query_too_short,
          "q is at least #{@min_chars} characters"
        )

      scope not in @scopes ->
        problem(
          conn,
          422,
          :scope_unknown,
          :web_search_scope_unknown,
          "scope is one of #{Enum.join(@scopes, ", ")}"
        )

      scope in ["bookmarks", "as-she-sees-it"] and not reads?(id) ->
        problem(
          conn,
          403,
          :switched_off,
          :web_search_switched_off,
          "the witness's reads of the journal and bookmarks are switched off in the agreement; a version that turns them on, agreed by both, brings this scope back"
        )

      true ->
        :ok
    end
  end

  # ---- the request ----

  # What every scope's run reads of the caller, and per scope what the
  # parameters parse to; a parameter that does not read is refused here,
  # by the scope's own problem.
  defp request(conn, scope, params) do
    %{assigns: %{principal: p}} = conn
    base = %{account_id: p.account_id, actor: actor(conn), viewer: viewer(conn)}

    case parsed(scope, params) do
      {:ok, own} -> {:ok, Map.merge(base, own)}
      {:refused, what} -> refused(conn, scope, what)
    end
  end

  # Words pages, sorts and takes a date range (kumbukumbu#67); records,
  # bookmarks, scenes and letters narrow and sort (kumbukumbu#69); the
  # rest take none.
  defp parsed("words", params) do
    with {:ok, opts, page} <- paging(params),
         {:ok, narrow} <- narrow("words", params),
         do: {:ok, %{opts: opts ++ narrow, page: page}}
  end

  defp parsed("letters", params) do
    with {:ok, narrow} <- narrow("letters", params),
         {:ok, sort} <- letter_sort(params["sort"]),
         do: {:ok, %{narrow: narrow, sort: sort}}
  end

  defp parsed(scope, params) when scope in ["records", "bookmarks", "scenes"] do
    with {:ok, narrow} <- narrow(scope, params),
         {:ok, sort} <- sort_of(params["sort"]),
         do: {:ok, %{narrow: narrow, sort: sort}}
  end

  defp parsed(_scope, _params), do: {:ok, %{}}

  defp refused(conn, "words", what),
    do: problem(conn, 422, :search_paging_invalid, :web_search_paging_invalid, what)

  defp refused(conn, "letters", what),
    do: problem(conn, 422, :search_filter_invalid, :web_search_letters_filter_invalid, what)

  defp refused(conn, _scope, what),
    do: problem(conn, 422, :search_filter_invalid, :web_search_filter_invalid, what)

  # ---- the filters (kumbukumbu#69) ----

  @authors ~w(resident witness platform)
  @made_by ~w(resident witness)

  defp narrow(scope, params) do
    with {:ok, from} <- instant(params["from"], "from"),
         {:ok, to} <- instant(params["to"], "to"),
         {:ok, own} <- narrow_of(scope, params) do
      {:ok, Enum.reject([from: from, to: to] ++ own, &(elem(&1, 1) in [nil, []]))}
    end
  end

  defp narrow_of("words", params) do
    with {:ok, who} <- one_of(params["who"], @authors, "who"),
         {:ok, sent_to} <- one_of(params["sent_to"], @made_by, "sent_to"),
         {:ok, kinds} <-
           some_of(
             params["conversations"],
             Kumbukumbu.Conversation.kinds() ++ ["imported"],
             "conversations"
           ),
         do: {:ok, who: who, sent_to: sent_to, conversations: kinds, domain: domain_of(params)}
  end

  defp narrow_of("records", params) do
    with {:ok, date} <- one_of(params["date"], ~w(created updated), "date"),
         {:ok, author} <- one_of(params["author"], @authors, "author"),
         do:
           {:ok,
            date: date && String.to_existing_atom(date),
            kinds: list(params["kinds"]),
            status: blank(params["status"]),
            author: author}
  end

  defp narrow_of("bookmarks", params) do
    with {:ok, made_by} <- one_of(params["made_by"], @made_by, "made_by"),
         do:
           {:ok,
            pinned: params["pinned"] == "true" || nil, tag: blank(params["tag"]), made_by: made_by}
  end

  defp narrow_of("letters", params),
    do: {:ok, written_by: blank(params["written_by"]), sent_to: blank(params["sent_to"])}

  defp narrow_of("scenes", params),
    do: {:ok, mood: lower(params["mood"]), person: lower(params["person"])}

  defp one_of(raw, allowed, name) do
    case blank(raw) do
      nil ->
        {:ok, nil}

      value ->
        if value in allowed,
          do: {:ok, value},
          else: {:refused, "#{name} is one of #{Enum.join(allowed, ", ")}"}
    end
  end

  # A domain to keep to (kumbukumbu#109): `domain=common`, the common
  # room; `domain=undeclared`, any the agreement does not declare (the
  # witness, 2026-11-25: "filter for domains that aren't declared in the
  # contract so I can recategorize them"); or a domain by its slug, with
  # `domain_person` whose life it is.
  defp domain_of(%{"domain" => "common"}), do: :common

  defp domain_of(%{"domain" => "undeclared", "id" => id}),
    do: {:undeclared, AgathosDaimon.declared_domains(id)}

  defp domain_of(%{"domain" => d, "domain_person" => p})
       when d not in ["", nil] and p not in ["", nil],
       do: {:is, p, d}

  defp domain_of(_params), do: nil

  defp some_of(raw, allowed, name) do
    values = list(raw)

    case values -- allowed do
      [] -> {:ok, values}
      _unknown -> {:refused, "#{name} are among #{Enum.join(allowed, ", ")}"}
    end
  end

  defp list(nil), do: []

  defp list(raw),
    do:
      raw
      |> to_string()
      |> String.split(",", trim: true)
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))

  defp blank(nil), do: nil

  defp blank(raw),
    do: if(String.trim(to_string(raw)) == "", do: nil, else: String.trim(to_string(raw)))

  defp lower(raw), do: raw |> blank() |> then(&(&1 && String.downcase(&1)))

  defp letter_sort(nil), do: {:ok, :newest}
  defp letter_sort("newest"), do: {:ok, :newest}
  defp letter_sort("oldest"), do: {:ok, :oldest}
  defp letter_sort(_other), do: {:refused, "sort is newest or oldest"}

  defp sort_of(nil), do: {:ok, :relevance}
  defp sort_of("relevance"), do: {:ok, :relevance}
  defp sort_of("newest"), do: {:ok, :newest}
  defp sort_of("oldest"), do: {:ok, :oldest}
  defp sort_of(_other), do: {:refused, "sort is relevance, newest or oldest"}

  defp paging(params) do
    with {:ok, page} <- page(params["page"]),
         {:ok, sort} <- sort(params["sort"]),
         {:ok, from} <- instant(params["from"], "from"),
         {:ok, to} <- instant(params["to"], "to") do
      {:ok, [sort: sort, from: from, to: to], page}
    end
  end

  defp page(nil), do: {:ok, 1}

  defp page(raw) do
    case Integer.parse(to_string(raw)) do
      {n, ""} when n >= 1 -> {:ok, n}
      _other -> {:refused, "page is a whole number from 1"}
    end
  end

  defp sort(nil), do: {:ok, :newest}
  defp sort("newest"), do: {:ok, :newest}
  defp sort("oldest"), do: {:ok, :oldest}
  defp sort(_other), do: {:refused, "sort is newest or oldest"}

  defp instant(nil, _name), do: {:ok, nil}
  defp instant("", _name), do: {:ok, nil}

  defp instant(raw, name) do
    case DateTime.from_iso8601(to_string(raw)) do
      {:ok, at, _offset} -> {:ok, at}
      _other -> {:refused, "#{name} is an ISO 8601 instant with its offset"}
    end
  end

  defp reads?(id), do: AgathosDaimon.switch_on?(id, "witness_reads")

  defp witnessed(%{params: %{"id" => id}} = conn, _opts) do
    if witnesses?(conn, id),
      do: conn,
      else:
        conn
        |> error(
          404,
          ResidentError.new(
            :agathos_daimon_not_witnessed,
            :agathos_daimon_web_search_not_witnessed
          )
        )
        |> halt()
  end
end

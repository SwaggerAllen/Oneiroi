defmodule OneiroiWeb.ConversationController do
  use OneiroiWeb, :controller

  alias Oneiroi.AgathosDaimon.Error, as: ResidentError
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Gaia.Principal
  alias Oneiroi.Kumbukumbu
  alias OneiroiWeb.{ConversationJSON, Params, TraversalJSON}
  alias OpenApiSpex.{Reference, Schema}

  tags(["memory"])

  plug(:witnessed)

  # The adapter contract's routes (spec §8): an adapter with the brain
  # role, speaking for this resident, may open its session, start and
  # capture turns and read the context; a witness may do all of it.
  @adapter_actions ~w(create turn_start capture context end_session resume_session)a

  operation(:index,
    summary:
      "The resident's sessions this account was party to, last spoken in first, each with what it is called and whether you can write in it",
    parameters: [id: [in: :path, type: :string]],
    responses: [
      ok:
        {"sessions", "application/json",
         %Schema{type: :array, items: %Reference{"$ref": "#/components/schemas/Session"}}}
    ]
  )

  # Ordered by when each was last spoken in, not opened: a Claude Code
  # conversation opened in the morning and worked in all day is the
  # newest, and the client groups by `title` in this order (kumbukumbu
  # #40).
  def index(%{assigns: %{principal: p}} = conn, %{"id" => id}) do
    rows =
      {:account, p.account_id}
      |> Kumbukumbu.sessions()
      |> Enum.filter(&(&1.resident_id == id))
      |> Enum.sort_by(
        &DateTime.to_unix(Kumbukumbu.session_last_at(&1), :microsecond),
        :desc
      )

    json(conn, Enum.map(rows, &ConversationJSON.session/1))
  end

  operation(:create,
    summary:
      "Open a session, or return the main one between this account and the resident; an adapter's token always opens a new conversation of its own",
    description:
      "For a witness, `main` is the Oneiroi chat, opened once and found again. For an adapter's token the kind sent is not read: every session it opens is a new one of kind `adapter` (kumbukumbu#40), called by `label`, of which only the folder's base name is kept, and `runtime`. A plugin built before the kind existed sends `main` and still lands as an adapter's conversation.",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the kind", "application/json",
       %Schema{
         type: :object,
         properties: %{
           kind: %Schema{
             type: :string,
             enum: ["main", "free_time", "round", "work", "housekeeping", "hands", "encounter"]
           },
           domain: %Schema{
             type: :string,
             description:
               "refused (P23-R1, kumbukumbu#72): a conversation has no domain; each message carries one, named on the turn or by the tag route"
           },
           label: %Schema{
             type: :string,
             description:
               "an adapter's: the folder the runtime runs in, of which the server keeps the base name alone"
           },
           runtime: %Schema{
             type: :string,
             description:
               "an adapter's: the runtime, such as claude-code. A coder adapter's runtime is the one its token is bound to (kumbukumbu#169): another is refused, none records it"
           }
         }
       }},
    responses: [created: {"the session key", "application/json", %Schema{type: :object}}]
  )

  def create(conn, %{"id" => id} = params) do
    {party, adapter_name} = party_of(conn, id)

    result =
      case {Map.get(params, "kind", "main"), adapter(conn)} do
        # The principal decides, never the body: the Oneiroi chat is the
        # canonical conversation and an adapter's is secondary to it
        # (kumbukumbu#40), and the plugin keeps sending `main` so it
        # still works against a server from before the kind.
        {_kind, %{}} ->
          with {:ok, runtime} <- bound_runtime(conn, params["runtime"]) do
            Kumbukumbu.open_adapter(id, adapter_name, [party], actor(conn),
              label: params["label"],
              runtime: runtime
            )
          end

        {"main", nil} ->
          Kumbukumbu.main_session(id, party, actor(conn))

        {kind, nil} ->
          Kumbukumbu.open_session(id, kind, adapter_name, [party], actor(conn),
            domain: Map.get(params, "domain")
          )
      end

    case result do
      {:ok, key} ->
        conn |> put_status(201) |> json(%{key: key})

      {:error, e} ->
        error(conn, 422, e)
    end
  end

  operation(:show,
    summary:
      "A session's transcript: whole, or with `limit` a page. `before` (a message's `cursor`) pages back from the newest, `more` saying whether earlier ones remain; `after` (a cursor) pages forward from it, `more` saying whether later ones remain; `around` (a turn ref, its first message, a cursor, or an ISO 8601 instant with its offset, the first message sent at or after it or else the last before, kumbukumbu#68) is the window of about `limit`/2 each side of that message, with `anchor` (its cursor), `more_before` and `more_after` (kumbukumbu#57). One of the three is read, `around` first, then `after`",
    parameters: [
      id: [in: :path, type: :string],
      key: [in: :path, type: :string],
      limit: [in: :query, type: :integer],
      before: [in: :query, type: :string],
      after: [in: :query, type: :string],
      around: [in: :query, type: :string]
    ],
    responses: [
      ok:
        {"the session and its messages", "application/json",
         %Reference{"$ref": "#/components/schemas/Transcript"}},
      not_found:
        {"no such session, or no message at `around`", "application/json", %Schema{type: :object}}
    ]
  )

  # A page when `limit` is given: the chat opens on the newest and pages
  # back as the reader scrolls up. A `before` that is not a cursor reads
  # as the newest page, never as an error, since it can only come from a
  # client that lost its place. `after` and `around` page too, with or
  # without `limit`.
  def show(%{assigns: %{principal: p}} = conn, %{"key" => key} = params)
      when is_map_key(params, "limit") or is_map_key(params, "after") or
             is_map_key(params, "around") do
    limit = params["limit"] |> integer() |> Kernel.||(50) |> max(1) |> min(500)

    cond do
      is_binary(params["around"]) -> show_around(conn, p, key, params["around"], limit)
      is_binary(params["after"]) -> show_after(conn, p, key, params["after"], limit)
      true -> show_before(conn, p, key, params, limit)
    end
  end

  def show(%{assigns: %{principal: p}} = conn, %{"key" => key}) do
    case Kumbukumbu.transcript({:account, p.account_id}, key) do
      {:ok, s, messages} ->
        json(conn, %{
          session: ConversationJSON.session(s),
          messages: messages(p, key, messages),
          # Each turn's count for "drew on N things", so a reply read
          # later, or in a conversation the witness did not send in,
          # opens the same inspector a reply just sent does.
          drew_on: drew_on(p, key, messages),
          turns: turns(p, s, key, messages)
        })

      {:error, %Kumbukumbu.Error{} = e} ->
        error(conn, 404, e)
    end
  end

  # Forward from a cursor (kumbukumbu#57): the navigator reading on from a
  # spot it jumped to. An `after` that is no cursor reads from the first.
  defp show_after(conn, p, key, after_text, limit) do
    case Kumbukumbu.transcript_after({:account, p.account_id}, key, cursor(after_text), limit) do
      {:ok, s, messages, more} ->
        json(conn, %{
          session: ConversationJSON.session(s),
          messages: messages(p, key, messages),
          more: more,
          drew_on: drew_on(p, key, messages),
          turns: turns(p, s, key, messages)
        })

      {:error, %Kumbukumbu.Error{} = e} ->
        error(conn, 404, e)
    end
  end

  # The window around a spot (kumbukumbu#57): a cursor, or else a turn ref,
  # so a jump to a bookmark's anchor or a scene's first turn loads there.
  defp show_around(conn, p, key, around, limit) do
    anchor =
      case {cursor(around), DateTime.from_iso8601(around)} do
        {nil, {:ok, at, _offset}} -> {:at, at}
        {nil, _not_an_instant} -> {:turn, around}
        {at, _instant} -> {:cursor, at}
      end

    case Kumbukumbu.transcript_around({:account, p.account_id}, key, anchor, limit) do
      {:ok, s, window} ->
        json(conn, %{
          session: ConversationJSON.session(s),
          messages: messages(p, key, window.messages),
          anchor: "#{window.anchor.sequence}:#{window.anchor.position}",
          more_before: window.more_before,
          more_after: window.more_after,
          drew_on: drew_on(p, key, window.messages),
          turns: turns(p, s, key, window.messages)
        })

      {:error, %Kumbukumbu.Error{} = e} ->
        error(conn, 404, e)
    end
  end

  defp show_before(conn, p, key, params, limit) do
    case Kumbukumbu.transcript_page(
           {:account, p.account_id},
           key,
           cursor(params["before"]),
           limit
         ) do
      {:ok, s, messages, more} ->
        json(conn, %{
          session: ConversationJSON.session(s),
          messages: messages(p, key, messages),
          more: more,
          drew_on: drew_on(p, key, messages),
          turns: turns(p, s, key, messages)
        })

      {:error, %Kumbukumbu.Error{} = e} ->
        error(conn, 404, e)
    end
  end

  operation(:turn,
    summary:
      "Send a message. With `client_ref` (brain#45) it is taken at once and answered 202 with `running`, `queued` or `duplicate`, the turn arriving on the channel; a retry under the same ref never runs twice. Without it, the call waits for the turn",
    parameters: [id: [in: :path, type: :string], key: [in: :path, type: :string]],
    request_body:
      {"the message", "application/json",
       %Schema{
         type: :object,
         required: [:text],
         properties: %{
           text: %Schema{type: :string},
           client_ref: %Schema{
             type: :string,
             description: "the client's id for this message: 8 to 64 of A–Z a–z 0–9 _ -"
           },
           domain: %Schema{
             type: :string,
             nullable: true,
             description:
               "with client_ref: the domain the message's turn is in (kumbukumbu#72), a slug, or null for the common room; left out, it takes the conversation's current domain"
           }
         }
       }},
    responses: [
      created:
        {"the captured turn", "application/json", %Reference{"$ref": "#/components/schemas/Turn"}},
      payment_required:
        {"stopped by a budget: the turn as kept, with `stopped`", "application/json",
         %Reference{"$ref": "#/components/schemas/Turn"}},
      accepted:
        {"taken: running, queued or duplicate", "application/json", %Schema{type: :object}}
    ]
  )

  def turn(%{assigns: %{principal: p}} = conn, %{"id" => id, "key" => key, "text" => text})
      when is_binary(text) do
    case {closed_to(p, id, key), read_only(p, key), conn.params["client_ref"]} do
      {%{} = refused, _s, _ref} -> error(conn, 403, refused)
      {nil, %{} = s, _ref} -> read_only_problem(conn, s)
      {nil, nil, nil} -> run_turn(conn, id, key, text)
      {nil, nil, ref} -> submit_turn(conn, id, key, text, ref, domain_opts(conn.params))
    end
  end

  def turn(conn, _params),
    do:
      problem(conn, 422, :text_required, :web_conversation_turn_text_required, "text is required")

  # The composer's domain (kumbukumbu#72): sent, the turn is named into
  # it as it starts (a slug, or null or "" for the common room); left
  # out, the turn takes the conversation's current domain.
  defp domain_opts(%{"domain" => domain}) when is_binary(domain) or is_nil(domain),
    do: [domain: if(domain in [nil, ""], do: nil, else: domain)]

  defp domain_opts(_params), do: []

  defp declared_domain(id, key, opts) do
    case Keyword.fetch(opts, :domain) do
      {:ok, domain} -> Kumbukumbu.check_domain(id, key, nil, domain)
      :error -> :ok
    end
  end

  # A witness's message into a session that is not his to write to: her
  # work session, by the check that refused (sunna/work#5: his own
  # resident's, open to him, on an open task), or any other private one she
  # has not shared (kumbukumbu#28), whose words are hers. An adapter's
  # token writes in its own conversations, as before.
  defp closed_to(%{account_id: account_id}, id, key) when is_binary(account_id) do
    case Oneiroi.Sunna.work_session_writable(account_id, id, key) do
      :ok -> nil
      {:error, refused} -> refused
      :not_work -> private_refusal(account_id, key)
    end
  end

  defp closed_to(_principal, _id, _key), do: nil

  defp private_refusal(account_id, key) do
    case Kumbukumbu.visible_session({:account, account_id}, key) do
      {:error, %{kind: :kumbukumbu_session_private} = e} -> e
      _open_or_absent -> nil
    end
  end

  # A conversation the witness replies in elsewhere (kumbukumbu#40): the
  # platform's brain answering in it would put the Oneiroi chat's turn in
  # a Claude Code conversation, the confusion the kind exists to end.
  defp read_only(%{account_id: account_id}, key) do
    # The session alone (kumbukumbu#132): her main conversation's whole
    # history read here held a connection past the pool's timeout.
    case Kumbukumbu.visible_session({:account, account_id}, key) do
      {:ok, s} -> if Kumbukumbu.writable_kind?(s.kind), do: nil, else: s
      {:error, _e} -> nil
    end
  end

  defp read_only(_principal, _key), do: nil

  defp read_only_problem(conn, s),
    do:
      problem(
        conn,
        409,
        :read_only,
        :web_conversation_turn_read_only,
        "#{title(s)} is read here: it is answered where it happens"
      )

  # Brain #45: the message is taken at once under the client's ref.
  @client_ref ~r/\A[A-Za-z0-9_-]{8,64}\z/

  defp submit_turn(conn, id, key, text, ref, opts) do
    with true <- is_binary(ref) and Regex.match?(@client_ref, ref),
         # A composer domain is a declared one (kumbukumbu#90), refused
         # before the message is taken, never after.
         :ok <- declared_domain(id, key, opts),
         {:ok, taken} <-
           Oneiroi.Brain.submit(
             id,
             key,
             text,
             actor(conn),
             ref,
             Keyword.put(opts, :surface_kind, opening_kind(id, key))
           ) do
      conn |> put_status(202) |> json(taken)
    else
      false ->
        problem(
          conn,
          422,
          :client_ref_invalid,
          :web_conversation_turn_client_ref_invalid,
          "client_ref is 8 to 64 of A-Z a-z 0-9 _ -"
        )

      # Forming, or not yet agreed (agathos-daimon#46): held, and why.
      {:error, %{kind: :brain_resident_guarded} = e} ->
        error(conn, 409, e)

      {:error, %{kind: :kumbukumbu_domain_undeclared} = e} ->
        error(conn, 422, e)

      {:error, e} ->
        error(conn, 503, e)
    end
  end

  defp opening_kind(id, key),
    do: Oneiroi.Brain.interactive_surface(id, key)

  defp run_turn(conn, id, key, text) do
    case Oneiroi.Brain.turn(id, key, text, actor(conn), surface_kind: opening_kind(id, key)) do
      {:ok, turn} ->
        conn |> put_status(201) |> json(turn)

      {:error, %{kind: :brain_budget_stopped, details: details}} ->
        conn
        |> put_status(402)
        |> json(Map.put(details[:turn], :stopped, stop_body(details[:stop])))

      {:error, %{kind: :brain_no_such_resident} = e} ->
        error(conn, 422, e)

      {:error, %{kind: :brain_resident_guarded} = e} ->
        error(conn, 409, e)

      {:error, e} ->
        error(conn, 502, e)
    end
  end

  operation(:tool_uses,
    summary:
      "How often she called the tools named (kumbukumbu#71): `names` comma-separated (default the citation tools, seed_cite, habit_cite and soul_cite), `days` back (default 14, at most 90); each row the tool, the UTC day, the conversation's kind and the count; never the call's arguments or answer",
    parameters: [
      id: [in: :path, type: :string],
      names: [in: :query, type: :string],
      days: [in: :query, type: :integer]
    ],
    responses: [ok: {"the counts", "application/json", %Schema{type: :array}}]
  )

  @citation_tools ~w(seed_cite habit_cite soul_cite)

  def tool_uses(%{assigns: %{principal: p}} = conn, %{"id" => id} = params) do
    names =
      case params["names"] do
        raw when is_binary(raw) and raw != "" ->
          raw |> String.split(",", trim: true) |> Enum.map(&String.trim/1)

        _none ->
          @citation_tools
      end

    days =
      case Integer.parse(to_string(params["days"] || "")) do
        {n, ""} when n in 1..90 -> n
        _default -> 14
      end

    since = DateTime.add(Clock.now(), -days * 86_400)

    selectors =
      for name <- names,
          %{family: family, action: action} <- [Oneiroi.Brain.previous_tool_action(name)],
          do: %{name: name, family: family, action: action}

    json(
      conn,
      {:account, p.account_id}
      |> Kumbukumbu.tool_uses(id, names, since, selectors)
      |> Enum.map(&%{&1 | day: Date.to_iso8601(&1.day)})
    )
  end

  operation(:search,
    summary: "Messages holding the text, newest first, unweighted",
    parameters: [id: [in: :path, type: :string], q: [in: :query, type: :string]],
    responses: [ok: {"messages", "application/json", %Schema{type: :array}}]
  )

  def search(%{assigns: %{principal: p}} = conn, %{"id" => id, "q" => q}) when is_binary(q) do
    rows =
      {:account, p.account_id}
      |> Kumbukumbu.search(q, 100)
      |> Enum.filter(&(&1.resident_id == id))

    json(conn, Enum.map(rows, &message/1))
  end

  def search(conn, _params),
    do:
      problem(
        conn,
        422,
        :query_required,
        :web_conversation_search_query_required,
        "q is required"
      )

  operation(:failures,
    summary: "The open capture failures, oldest first",
    parameters: [id: [in: :path, type: :string]],
    responses: [ok: {"failures", "application/json", %Schema{type: :array}}]
  )

  def failures(%{assigns: %{principal: p}} = conn, %{"id" => id}) do
    rows =
      {:account, p.account_id} |> Kumbukumbu.failures() |> Enum.filter(&(&1.resident_id == id))

    json(conn, Enum.map(rows, &failure/1))
  end

  operation(:tag_domain,
    summary:
      "Name the domain a turn is in (P23-R1, kumbukumbu#72): its messages, and every untagged one after it until another is named",
    parameters: [
      id: [in: :path, type: :string],
      key: [in: :path, type: :string],
      turn_ref: [in: :path, type: :string]
    ],
    request_body:
      {"the domain", "application/json",
       %Schema{
         type: :object,
         properties: %{
           domain: %Schema{
             type: :string,
             nullable: true,
             description: "a slug, or null for the common room"
           },
           person: %Schema{
             type: :string,
             description:
               "whose life, account:<id> or resident:<id>; left out, the conversation's counterpart"
           }
         }
       }},
    responses: [no_content: "tagged"]
  )

  def tag_domain(conn, %{"id" => id, "key" => key, "turn_ref" => turn_ref} = params) do
    domain = Map.get(params, "domain")
    domain = if domain in [nil, ""], do: nil, else: domain

    case Kumbukumbu.tag_domain(id, key, turn_ref, params["person"], domain, actor(conn)) do
      :ok -> send_resp(conn, 204, "")
      {:error, %{kind: :kumbukumbu_no_such_session} = e} -> error(conn, 404, e)
      {:error, e} -> error(conn, 422, e)
    end
  end

  operation(:resolve,
    summary: "Resolve a capture failure: retried or marked lost, with a note",
    parameters: [id: [in: :path, type: :string], turn_ref: [in: :path, type: :string]],
    request_body:
      {"how and why", "application/json",
       %Schema{
         type: :object,
         required: [:key, :how, :note],
         properties: %{
           key: %Schema{type: :string},
           how: %Schema{type: :string, enum: ["retried", "marked_lost"]},
           note: %Schema{type: :string}
         }
       }},
    responses: [
      no_content: "resolved",
      ok:
        {"already settled, from the chat or the bell (brain#143): nothing done, and how it was settled",
         "application/json", %Schema{type: :object}}
    ]
  )

  def resolve(conn, %{
        "id" => id,
        "turn_ref" => turn_ref,
        "key" => key,
        "how" => how,
        "note" => note
      }) do
    case Kumbukumbu.resolve_failure(id, key, turn_ref, how, note, actor(conn)) do
      :ok ->
        send_resp(conn, 204, "")

      # One failure, two views (brain#143): settled in the other already,
      # so there is nothing to do, and the answer says so.
      {:error, %{kind: :kumbukumbu_failure_settled, details: details}} ->
        json(conn, %{already: Keyword.get(details, :how)})

      {:error, %{kind: :kumbukumbu_no_such_failure} = e} ->
        error(conn, 404, e)

      {:error, e} ->
        error(conn, 422, e)
    end
  end

  def resolve(conn, _params),
    do:
      problem(
        conn,
        422,
        :fields_required,
        :web_conversation_resolve_fields_required,
        "key, how and note are required"
      )

  operation(:retry,
    summary:
      "Run a failed turn again (brain#89): free time and a round run now under a one-off slot, a check-in's wake again with its note, any other failure in the main chat a wake saying so; settled as retried at once, with every other open failure the same turn answers (brain#143), the turn started once in the background. 202 with what it does",
    parameters: [id: [in: :path, type: :string], turn_ref: [in: :path, type: :string]],
    responses: [
      accepted: {"what it does", "application/json", %Schema{type: :object}},
      not_found: "no failed turn has that ref",
      conflict:
        "already run again or dismissed, from the chat or the bell (brain#143): refused, nothing runs"
    ]
  )

  # A failure settled already, from either view: refused in words (brain#143).
  @settled [:brain_failure_retried, :brain_failure_dismissed]

  def retry(conn, %{"id" => id, "turn_ref" => turn_ref}) do
    case Oneiroi.Brain.retry_failure(id, turn_ref, actor(conn)) do
      {:ok, what} -> conn |> put_status(202) |> json(%{started: what})
      {:error, %{kind: :brain_no_such_failure} = e} -> error(conn, 404, e)
      {:error, %{kind: kind} = e} when kind in @settled -> error(conn, 409, e)
      {:error, e} -> error(conn, 422, e)
    end
  end

  operation(:retry_credits,
    summary:
      "Run every turn the provider refused for credit again, each purpose once (brain#89): after a top-up. 202 with what each does",
    parameters: [id: [in: :path, type: :string]],
    responses: [accepted: {"what each does", "application/json", %Schema{type: :object}}]
  )

  def retry_credits(conn, %{"id" => id}) do
    case Oneiroi.Brain.retry_credit_failures(id, actor(conn)) do
      {:ok, started} -> conn |> put_status(202) |> json(%{started: started})
      {:error, e} -> error(conn, 422, e)
    end
  end

  operation(:injections,
    summary: "What a turn drew on: the 'drew on N things' inspector",
    parameters: [id: [in: :path, type: :string], turn_ref: [in: :path, type: :string]],
    responses: [
      ok:
        {"injections", "application/json",
         %Schema{type: :array, items: %Reference{"$ref": "#/components/schemas/Injection"}}}
    ]
  )

  def injections(%{assigns: %{principal: p}} = conn, %{"id" => id, "turn_ref" => turn_ref}) do
    with {:ok, sections} <-
           Kumbukumbu.context_of({:account, p.account_id}, turn_ref),
         true <- Enum.all?(sections, &(&1.resident_id == id)) do
      json(conn, Enum.map(sections, &ConversationJSON.injection/1))
    else
      _unreadable ->
        problem(conn, 404, :not_found, :web_context_absent, "This turn's context was not found.")
    end
  end

  operation(:traversals,
    summary:
      "A turn's traversal runs read back (kumbukumbu#155, brain#178): default context's for its index and each one she wrote, projected under your read rights (kumbukumbu#152)",
    parameters: [id: [in: :path, type: :string], turn_ref: [in: :path, type: :string]],
    responses: [
      ok:
        {"the runs", "application/json", %Reference{"$ref": "#/components/schemas/TraversalRuns"}}
    ]
  )

  # A turn he cannot open (a private session's not shared, or a sealed
  # one) answers no runs, as a turn with none does (kumbukumbu#28, #95).
  def traversals(%{assigns: %{principal: p}} = conn, %{"id" => id, "turn_ref" => turn_ref}) do
    json(conn, TraversalJSON.runs(Kumbukumbu.witness_runs(p.account_id, id, turn_ref)))
  end

  operation(:preview,
    summary:
      "What the resident will see next in this session (brain#41): the next turn's assembly as a dry run, every section in order with its tokens and reason, its words only where you read them elsewhere; nothing recorded",
    parameters: [id: [in: :path, type: :string], key: [in: :path, type: :string]],
    request_body:
      {"the draft so far", "application/json",
       %Schema{type: :object, properties: %{text: %Schema{type: :string}}}},
    responses: [
      ok:
        {"the preview", "application/json",
         %Reference{"$ref": "#/components/schemas/ContextPreview"}}
    ]
  )

  # A POST that writes nothing: the draft rides the body, never the URL,
  # since a query string is what an access log keeps. Witness-only: an
  # adapter's token is not in `@adapter_actions` here, and the session
  # must be one this account reads, so a private session or another
  # account's is a 404 as its transcript is.
  def preview(%{assigns: %{principal: p}} = conn, %{"id" => id, "key" => key} = params) do
    text = if is_binary(params["text"]), do: params["text"], else: ""

    with {:ok, %{resident_id: ^id}} <-
           Kumbukumbu.visible_session({:account, p.account_id}, key),
         {:ok, preview} <-
           Oneiroi.Brain.preview(id, key, text, actor(conn), surface_kind: opening_kind(id, key)) do
      json(conn, preview)
    else
      {:ok, _elsewhere} ->
        problem(
          conn,
          404,
          :no_such_session,
          :web_conversation_preview_session_elsewhere,
          "no session with that key is this resident's"
        )

      {:error, %Kumbukumbu.Error{} = e} ->
        error(conn, 404, e)

      {:error, e} ->
        error(conn, 422, e)
    end
  end

  operation(:stop,
    summary:
      "Stop the turn running now in this session (brain#61): its call ends at the next chunk, what was said so far is kept, and nothing after it runs",
    parameters: [id: [in: :path, type: :string], key: [in: :path, type: :string]],
    responses: [no_content: "stopped", conflict: "nothing was running"]
  )

  # Witness-only, on a session this account reads, as the preview is. A
  # paused work run has no turn to stop, so its stop ends the run on her
  # line (sunna#165); nothing running elsewhere is refused as before.
  def stop(%{assigns: %{principal: p}} = conn, %{"id" => id, "key" => key}) do
    with {:ok, %{resident_id: ^id}} <-
           Kumbukumbu.visible_session({:account, p.account_id}, key),
         :ok <- stop_turn_or_paused_run(id, key) do
      send_resp(conn, 204, "")
    else
      {:ok, _elsewhere} ->
        problem(
          conn,
          404,
          :no_such_session,
          :web_conversation_stop_session_elsewhere,
          "no session with that key is this resident's"
        )

      {:error, %Kumbukumbu.Error{} = e} ->
        error(conn, 404, e)

      {:error, e} ->
        error(conn, 409, e)
    end
  end

  defp stop_turn_or_paused_run(id, key) do
    case Oneiroi.Brain.stop(id, key, :witness) do
      {:error, %{kind: :brain_nothing_running}} = nothing ->
        case Oneiroi.Sunna.work_stop_paused(id, key, :witness) do
          :ok -> :ok
          {:error, %{kind: :sunna_work_not_paused}} -> nothing
          {:error, _} = failed -> failed
        end

      stopped ->
        stopped
    end
  end

  operation(:capture,
    summary:
      "An adapter captures a turn (spec §8): idempotent on the session, the start instant and the content",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the turn", "application/json",
       %Schema{
         type: :object,
         required: [:session_key, :started_at, :messages],
         properties: %{
           session_key: %Schema{type: :string},
           turn_ref: %Schema{type: :string},
           started_at: %Schema{type: :string, format: :"date-time"},
           messages: %Schema{type: :array, items: %Schema{type: :object}},
           runtime_turn_id: %Schema{
             type: :string,
             description:
               "a coder's: the runtime's turn id; names the turn when `turn_ref` is absent (kumbukumbu#169)"
           },
           ending: %Schema{
             type: :string,
             enum: ["stop", "interrupted", "ended_without_stop"],
             description: "a coder's: how the turn ended; absent is stop"
           },
           reply_unavailable: %Schema{
             type: :boolean,
             description:
               "a coder's: no last assistant message came, his words alone are captured"
           },
           model: %Schema{
             type: :string,
             description:
               "a coder's: the model its runtime reported with the turn's end (Claude Code's Stop carries one); a turn whose start recorded none takes it, as reported, never verified (kumbukumbu#169)"
           }
         }
       }},
    responses: [created: {"the turn ref", "application/json", %Schema{type: :object}}]
  )

  def capture(
        conn,
        %{"id" => id, "session_key" => key, "started_at" => started, "messages" => messages} =
          params
      )
      when is_list(messages) do
    runtime_turn_id = string(params["runtime_turn_id"])

    turn_ref =
      Map.get(params, "turn_ref") || Kumbukumbu.turn_ref_of(id, key, runtime_turn_id) ||
        Kumbukumbu.turn_ref()

    with {:ok, started_at} <- parse_started(started),
         {:ok, built} <- build_messages(messages, actor(conn)),
         :ok <-
           Kumbukumbu.capture(
             id,
             key,
             turn_ref,
             started_at,
             built,
             actor(conn),
             capture_opts(conn, params, {runtime_turn_id, turn_ref})
           ) do
      conn |> put_status(201) |> json(%{turn_ref: turn_ref})
    else
      :started_at_invalid ->
        problem(
          conn,
          422,
          :started_at_invalid,
          :web_conversation_capture_started_at_invalid,
          "started_at is an ISO 8601 instant with its offset"
        )

      :message_invalid ->
        problem(
          conn,
          422,
          :message_invalid,
          :web_conversation_capture_message_invalid,
          "each message needs a role and content"
        )

      {:error, %{kind: kind} = e}
      when kind in [:kumbukumbu_no_such_session, :kumbukumbu_empty_turn] ->
        error(conn, 404, e)

      {:error, e} ->
        error(conn, 422, e)
    end
  end

  def capture(conn, _params),
    do:
      problem(
        conn,
        422,
        :fields_required,
        :web_conversation_capture_fields_required,
        "session_key, started_at and messages are required"
      )

  # A coder adapter's capture (kumbukumbu#169): how its turn ended, the
  # model its runtime reported, and the reply cut at the safe word by the
  # platform.
  defp capture_opts(conn, params, {runtime_turn_id, turn_ref}) do
    coder? =
      case adapter(conn) do
        %{adapter: name} -> Oneiroi.AgathosDaimon.adapter_runtime(name) != nil
        nil -> false
      end

    if coder?,
      do: [
        coder: true,
        dropped_call:
          Kumbukumbu.coder_dropped(
            params["id"],
            params["session_key"],
            turn_ref,
            nil
          ),
        runtime_turn_id: runtime_turn_id,
        ending: string(params["ending"]),
        reply_unavailable: params["reply_unavailable"] == true,
        model: string(params["model"])
      ],
      else: []
  end

  # The request's own fields, checked at the edge: a bare atom names the
  # problem/5 the capture answers with, and no component sees it.
  defp parse_started(iso) when is_binary(iso) do
    case DateTime.from_iso8601(iso) do
      {:ok, at, _offset} -> {:ok, at}
      {:error, _reason} -> :started_at_invalid
    end
  end

  defp parse_started(_other), do: :started_at_invalid

  operation(:turn_start,
    summary:
      "A turn begins (spec §8): the ref to capture it under and, for the resident's brain adapter, the turn's context assembled against the witness's words",
    description:
      "For an adapter's token the turn is assembled as a platform turn is (brain#42), against `text` in the session's room: the index and every section after the prefix, the once-only notices the runtime can be told, and any part of the prefix whose hash moved since `prefix_digest`; what is handed over is recorded as the turn's ContextAssembled. `limit` is how many characters the runtime takes at once: sections past it are left out whole and named. For a witness's token the turn is started and nothing is assembled.",
    parameters: [id: [in: :path, type: :string]],
    request_body:
      {"the session and the witness's words", "application/json",
       %Schema{
         type: :object,
         required: [:session_key],
         properties: %{
           session_key: %Schema{type: :string},
           text: %Schema{type: :string, description: "the witness's words opening the turn"},
           prefix_digest: %Schema{
             type: :string,
             description:
               "the digest of the prefix the runtime's session holds, as GET context gave it"
           },
           runtime: %Schema{
             type: :string,
             enum: ["claude-code", "codex"],
             description:
               "the runtime; a coder adapter's must be the one its token is bound to, or absent (kumbukumbu#169)"
           },
           limit: %Schema{type: :integer, description: "the characters the runtime takes at once"},
           runtime_turn_id: %Schema{
             type: :string,
             description:
               "the runtime's own id for the turn (Codex's turn_id); absent under Claude Code"
           },
           model: %Schema{
             type: :string,
             description:
               "the model the runtime reported at the turn's start; absent or empty, the turn takes the one its capture reports, else is recorded `model unreported`"
           },
           wake_nonce: %Schema{
             type: :string,
             description:
               "the pending wake's or continuation's nonce the turn-start hook found; a match makes the turn's words the platform's"
           }
         }
       }},
    responses: [
      created: {"the turn ref, and the context", "application/json", %Schema{type: :object}}
    ]
  )

  def turn_start(conn, %{"id" => id, "session_key" => key} = params) do
    result =
      case adapter(conn) do
        nil ->
          start_bare(id, key, actor(conn))

        %{adapter: adapter} ->
          with {:ok, runtime} <- bound_runtime(conn, params["runtime"]),
               do:
                 Oneiroi.Brain.adapter_turn(
                   id,
                   key,
                   text(params),
                   actor(conn),
                   [adapter: adapter] ++ opts(params, runtime)
                 )
      end

    case result do
      {:ok, turn} ->
        conn |> put_status(201) |> json(turn)

      {:error, %{kind: :kumbukumbu_no_such_session} = e} ->
        error(conn, 404, e)

      {:error, e} ->
        error(conn, 422, e)
    end
  end

  def turn_start(conn, _params),
    do:
      problem(
        conn,
        422,
        :session_key_required,
        :web_conversation_turn_start_session_key_required,
        "session_key is required"
      )

  # A witness's turn-start gives nobody a context, so it assembles and
  # records none: the turn is started and its ref returned.
  defp start_bare(id, key, actor) do
    turn_ref = Kumbukumbu.turn_ref()

    with :ok <- Kumbukumbu.start_turn(id, key, turn_ref, actor),
         do: {:ok, %{turn_ref: turn_ref}}
  end

  defp text(%{"text" => text}) when is_binary(text), do: text
  defp text(_params), do: ""

  # A coder's turn (kumbukumbu#169, #170): the runtime is the token's,
  # the runtime's turn id and reported model ride along, and a wake's
  # nonce, when the turn-start hook found one, says who spoke.
  defp opts(params, runtime),
    do: [
      runtime: runtime,
      limit: integer(params["limit"]),
      digest: params["prefix_digest"],
      runtime_turn_id: string(params["runtime_turn_id"]),
      model: string(params["model"]),
      wake_nonce: string(params["wake_nonce"])
    ]

  defp string(value) when is_binary(value), do: value
  defp string(_value), do: nil

  # The runtime a coder adapter is bound to at registration (kumbukumbu
  # #169): the server's word, never the request's. A request naming
  # another is refused; naming none records the bound one. An adapter
  # bound to no coder runtime keeps the request's word, as before.
  defp bound_runtime(conn, asked) do
    asked = string(asked)

    case adapter(conn) && Oneiroi.AgathosDaimon.adapter_runtime(adapter(conn).adapter) do
      nil ->
        {:ok, asked}

      bound when asked in [nil, ""] or asked == bound ->
        {:ok, bound}

      bound ->
        {:error,
         Kumbukumbu.Error.new(
           :kumbukumbu_runtime_mismatch,
           :kumbukumbu_web_conversation_runtime_mismatch,
           refusal: "runtime_mismatch",
           runtime: bound,
           asked: asked,
           shown: %{refusal: "runtime_mismatch", runtime: bound}
         )}
    end
  end

  operation(:end_session,
    summary:
      "A coder's conversation ended (kumbukumbu#169, sunna#219): its runtime's session-end hook; closes its open turn",
    parameters: [id: [in: :path, type: :string], key: [in: :path, type: :string]],
    request_body:
      {"the runtime's reason", "application/json",
       %Schema{type: :object, properties: %{reason: %Schema{type: :string}}}},
    responses: [ok: {"recorded, once", "application/json", %Schema{type: :object}}]
  )

  def end_session(conn, %{"id" => id, "key" => key} = params) do
    with :ok <- coder_only(conn),
         :ok <- Kumbukumbu.end_session(id, key, string(params["reason"]), actor(conn)) do
      json(conn, %{session_key: key, ended: true})
    else
      {:refused, conn} -> conn
      {:error, %{kind: :kumbukumbu_no_such_session} = e} -> error(conn, 404, e)
      {:error, e} -> error(conn, 422, e)
    end
  end

  operation(:resume_session,
    summary:
      "An ended coder's conversation resumed under its key (sunna#219): recorded only after its end, otherwise nothing",
    parameters: [id: [in: :path, type: :string], key: [in: :path, type: :string]],
    responses: [
      ok: {"recorded, or nothing to record", "application/json", %Schema{type: :object}}
    ]
  )

  def resume_session(conn, %{"id" => id, "key" => key}) do
    with :ok <- coder_only(conn),
         :ok <- Kumbukumbu.resume_session(id, key, actor(conn)) do
      json(conn, %{session_key: key, ended: false})
    else
      {:refused, conn} -> conn
      {:error, %{kind: :kumbukumbu_no_such_session} = e} -> error(conn, 404, e)
      {:error, e} -> error(conn, 422, e)
    end
  end

  # A coder adapter's alone (contract §9.1): a token whose adapter stands
  # for a coder runtime.
  defp coder_only(conn) do
    case adapter(conn) do
      %{adapter: name} ->
        if Oneiroi.AgathosDaimon.adapter_runtime(name),
          do: :ok,
          else: {:refused, coder_refused(conn)}

      nil ->
        {:refused, coder_refused(conn)}
    end
  end

  defp coder_refused(conn),
    do:
      problem(
        conn,
        404,
        :coder_only,
        :web_conversation_coder_only,
        "a coder adapter's route: its runtime's hooks send it"
      )

  operation(:context,
    summary:
      "The session prefix for the resident's brain adapter (spec §8, brain#42): the prompt, the identity files and the contract, as text in parts the runtime can print; records nothing",
    description:
      "What is the same for every turn of a session, by the function the platform's own turn assembles its prefix with. `limit` cuts it into parts at paragraph boundaries, `of` is how many the runtime prints and `part` which one this is; past `of` parts the rest is left out and the last part says how much. `digest` is what the runtime sends back with each turn so a changed section rides that turn. The per-turn part (the index and after) is the turn-start's answer. An adapter's token only: a witness reads the next turn's context through the preview.",
    parameters: [
      id: [in: :path, type: :string],
      runtime: [in: :query, type: :string],
      limit: [in: :query, type: :integer],
      part: [in: :query, type: :integer],
      of: [in: :query, type: :integer]
    ],
    responses: [ok: {"the prefix part", "application/json", %Schema{type: :object}}]
  )

  # The prefix carries the platform's prompt, which a witness under the
  # preview term reads nowhere (brain#41); the witness's route to what a
  # turn is given is the preview, so this one is the runtime's alone.
  # The token's adapter rides along (brain#191): a writing room runs
  # Claude Code too, and only a coder adapter's request carries a coder's
  # identity.
  def context(conn, %{"id" => id} = params) do
    opts = [
      runtime: params["runtime"],
      limit: integer(params["limit"]),
      part: integer(params["part"]),
      of: integer(params["of"])
    ]

    with %{adapter: adapter} <- adapter(conn),
         {:ok, prefix} <- Oneiroi.Brain.adapter_prefix(id, [adapter: adapter] ++ opts) do
      json(conn, prefix)
    else
      nil ->
        problem(
          conn,
          404,
          :adapter_only,
          :web_conversation_context_adapter_only,
          "the context is the resident's runtime's to read; yours is the preview of a session"
        )

      {:error, e} ->
        error(conn, 422, e)
    end
  end

  defp integer(value), do: Params.integer(value, nil)

  # Every route here is a resident's, read or written by its witness, or
  # by its brain-role adapter on the adapter contract's routes.
  defp witnessed(%{params: %{"id" => id}} = conn, _opts) do
    allowed? =
      case conn.assigns.principal do
        %{account_id: account_id} ->
          id in Oneiroi.Gaia.witnessed_residents(account_id)

        %{resident_id: ^id, role: "brain"} ->
          Phoenix.Controller.action_name(conn) in @adapter_actions

        _other ->
          false
      end

    cond do
      allowed? ->
        conn

      # A housemate's resident's work session (sunna/work#5): it exists,
      # and takes no message from him, said by its own check.
      (refused = other_witness(conn, id)) != nil ->
        conn |> error(403, refused) |> halt()

      true ->
        conn
        |> error(
          404,
          ResidentError.new(
            :agathos_daimon_not_witnessed,
            :agathos_daimon_web_conversation_not_witnessed
          )
        )
        |> halt()
    end
  end

  defp other_witness(%{assigns: %{principal: %{account_id: account_id}}} = conn, id)
       when is_binary(account_id) do
    with :turn <- Phoenix.Controller.action_name(conn),
         key when is_binary(key) <- conn.params["key"],
         {:error, %{kind: :sunna_work_session_other_witness} = refused} <-
           Oneiroi.Sunna.work_session_writable(account_id, id, key) do
      refused
    else
      _other -> nil
    end
  end

  defp other_witness(_conn, _id), do: nil

  # The account party to a session an adapter opens is the resident's
  # witness (spec §6.3: solo sessions are the witness's to read).
  defp party_of(conn, id) do
    case {conn.assigns.principal, Oneiroi.AgathosDaimon.fetch(id)} do
      {%{account_id: account_id}, _} -> {account_id, "brain"}
      {%{adapter: name}, {:ok, %{account_id: account_id}}} -> {account_id, name}
      {%{adapter: name}, :error} -> {nil, name}
    end
  end

  # A closed map rather than `String.to_existing_atom/1`: the atom is
  # created by the code that names it, and an adapter's capture once ran
  # in a process where nothing had loaded that code yet.
  @roles %{"user" => :user, "assistant" => :assistant, "system" => :system, "tool" => :tool}

  defp build_messages(messages, actor) do
    built =
      Enum.map(messages, fn
        %{"role" => role, "content" => content} = m
        when is_map_key(@roles, role) and is_binary(content) ->
          %{
            role: Map.fetch!(@roles, role),
            content: content,
            sent_at: parse_instant(m["sent_at"]),
            actor: message_actor(role, actor),
            refusal: m["refusal"] == true
          }

        _other ->
          :invalid
      end)

    if :invalid in built, do: :message_invalid, else: {:ok, built}
  end

  # An adapter captures as the resident; the user messages in its turn are
  # the witness's words, so they carry the witness's kind.
  defp message_actor("user", %{kind: :resident}), do: Oneiroi.Actor.new(:witness)
  defp message_actor(_role, actor), do: actor

  defp parse_instant(iso) when is_binary(iso) do
    case DateTime.from_iso8601(iso) do
      {:ok, at, _} -> at
      _ -> nil
    end
  end

  defp parse_instant(_), do: nil

  defp stop_body(stop),
    do: %{kind: Atom.to_string(stop.kind), meaning: stop.meaning, remedy: stop.remedy}

  # What each conversation is called and whether the witness writes in
  # it, decided here so the client holds none of the rule (kumbukumbu
  # #40): `title` names it and is what the client groups by, `place` is
  # the folder an adapter's ran in, `writable` says whether it takes a
  # message.
  # The "drew on N things" counts of the turns this answer shows
  # (kumbukumbu#122): every page once counted the whole session's.
  defp drew_on(p, key, messages),
    do:
      Kumbukumbu.drew_on(
        {:account, p.account_id},
        key,
        messages |> Enum.map(& &1.turn_ref) |> Enum.uniq()
      )

  # A coder's turns as recorded (kumbukumbu#169): the runtime, the model
  # as reported or `model unreported`, who spoke, how each ended; for an
  # adapter's conversation alone, by turn ref, for the turns shown. The
  # turn rows are the resident's (no account column), read under the
  # resident of the session the account's scope has already shown.
  defp turns(_p, %{kind: "adapter"} = s, key, messages) do
    shown = messages |> Enum.map(& &1.turn_ref) |> MapSet.new()

    {:resident, s.resident_id}
    |> Kumbukumbu.coder_turns(key)
    |> Enum.filter(fn {ref, _t} -> MapSet.member?(shown, ref) end)
    |> Map.new(fn {ref, t} ->
      {ref,
       %{
         runtime: s.runtime,
         model: t.model || "model unreported",
         speaker: t.speaker || "witness",
         ending: t.ending,
         reply_unavailable: t.reply_unavailable,
         stopped: t.stopped,
         closed: t.closed_how
       }}
    end)
  end

  defp turns(_p, _session, _key, _messages), do: %{}

  defp cursor(text) when is_binary(text) do
    with [s, p] <- String.split(text, ":"),
         {sequence, ""} <- Integer.parse(s),
         {position, ""} <- Integer.parse(p) do
      {sequence, position}
    else
      _not_a_cursor -> nil
    end
  end

  defp cursor(_none), do: nil

  defp title(s), do: Kumbukumbu.session_title(s)

  # Each message with the thread its turn is a reply in, or nil
  # (kumbukumbu#146): her chat shows such a reply read, minimized.
  defp messages(p, key, messages) do
    threads =
      Kumbukumbu.thread_replies(
        {:account, p.account_id},
        key,
        messages |> Enum.map(& &1.turn_ref) |> Enum.uniq()
      )

    reader = Principal.actor(p)

    Enum.map(messages, fn m ->
      view = Map.put(message(m), :thread, Map.get(threads, m.turn_ref))

      case m do
        %{role: "assistant", sealed: false} ->
          Map.put(
            view,
            :use_citations,
            OneiroiWeb.OutputCitations.for_turn(reader, m.resident_id, m.turn_ref, key)
          )

        _other ->
          view
      end
    end)
  end

  defp message(m) do
    %{
      cursor: "#{m.sequence}:#{m.position}",
      session_key: m.session_key,
      turn_ref: m.turn_ref,
      role: m.role,
      content: m.content,
      sent_at: m.sent_at,
      actor: %{kind: m.actor_kind, id: m.actor_id, model: m.model},
      refusal: m.refusal,
      instant_inferred: m.instant_inferred,
      domain: m.domain && %{slug: m.domain, person: m.domain_person},
      domain_tagged: m.domain_tagged
    }
  end

  defp failure(f),
    do: %{
      turn_ref: f.turn_ref,
      session_key: f.session_key,
      reason: f.reason,
      failed_at: f.failed_at
    }
end

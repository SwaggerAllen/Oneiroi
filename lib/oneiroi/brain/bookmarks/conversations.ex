defmodule Oneiroi.Brain.Bookmarks.Conversations do
  @moduledoc """
  Her conversations read back: a transcript by its key, a search by
  phrase or meaning, when the latest messages were said, and the
  turn's own extension of its rounds (brain#62, #99).
  """

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Toolkit
  alias Oneiroi.Brain.Toolkit.Spec
  alias Oneiroi.Brain.Tools

  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Retrieval.CommonRecall
  alias Oneiroi.Seshat

  import Oneiroi.Brain.Toolkit

  @zone_key {:brain_tools, :zone}

  # A soul line's cites name seeds that exist, open or closed (a line
  # cites the seed it grew from, which has usually graduated into it);
  # checked here because the resident system cannot read the character
  # system's rows (ethos#13).
  @phrase_page 20

  @transcript_page 30

  @transcript_message_chars 2_000

  # The transcripts by meaning (kumbukumbu#49, #96): the nearest
  # messages not already a phrase hit, ten a page and never fewer while
  # any are embedded, each with its score (how near, 1 the same words) so
  # a low rank reads as low, never as absent; and where its turn opens,
  # so transcript_read reads on from it.
  @meaning_page 10

  @doc "The specs of its tools (brain#136)."
  @spec specs() :: [Spec.t()]
  def specs do
    [
      spec(
        "rounds_extend",
        "Extend this turn's tool rounds when the work turns out deeper than the default allows: `to` is the turn's new total (not an increment), up to a ceiling, and `note` says why. Once a turn, callable any time in it; the call spends a round, and a line in the transcript, which your witness reads too, records the extension and your note.",
        %{to: %{type: "integer"}, note: %{type: "string"}},
        [:to, :note],
        kind: :write
      ),
      spec(
        "transcript_search",
        "Search your transcripts, past the index: for the exact phrase (20 a page, newest first, each hit its date and the words around it) and by meaning (the passages nearest what you describe, when you cannot recall the wording). `by` narrows to phrase or meaning; both by default. Both legs page and narrow alike (kumbukumbu#67, #96): `page` from 1; `sort` newest or oldest (the meaning leg is nearest first unless you ask, and there it orders each page's ten nearest by time, not which ten); `from` and `to` as YYYY-MM-DD days in your zone, both included; `whose`: mine or theirs. The meaning leg answers ten a page, never fewer while any are embedded, each with its score (how near, 1.00 the same words): a low score is a near miss, not an absence. Every hit names where its turn opens, so transcript_read with that from reads on from it. Every part of a long message is embedded, however long. It searches this conversation's domain and the common room; across_domains: true searches every domain, when you mean to cross (nothing walls your own search). Tool calls are not searched. The meaning leg is exact, the nearest there are; past its time limit it answers from the approximate passage index instead and says so, and approximate: true asks for that faster read outright (kumbukumbu#245). Cite a hit as <slug>:transcript/<session>/<turn>.",
        %{
          q: %{type: "string"},
          across_domains: %{type: "boolean"},
          by: %{type: "string", enum: ["both", "phrase", "meaning"]},
          page: %{type: "integer"},
          sort: %{type: "string", enum: ["newest", "oldest"]},
          from: %{type: "string"},
          to: %{type: "string"},
          whose: %{type: "string", enum: ["mine", "theirs"]},
          approximate: %{type: "boolean"}
        },
        [:q],
        kind: :read,
        coerce: %{"across_domains" => :bool_text, "approximate" => :bool_text}
      ),
      spec(
        "message_times",
        "When the latest messages of this conversation were said (brain#62): each with its time in your zone, who said it, its turn and its opening words, newest last, and the time now. For when you are unsure what came when; your transcript does not carry the times inline. limit is how many, 20 unless you say (at most 60).",
        %{limit: %{type: "integer", minimum: 1, maximum: 60}},
        [],
        kind: :read
      ),
      spec(
        "transcript_read",
        "Read one of your conversations by its key (a free-time run's, a search hit's [session/turn], a citation's transcript/<session>), oldest first, a page at a time; `from` is where the next page starts, as the page says. With `message` (the turn part of a search hit's [session/turn], or of a citation's transcript/<session>/<turn>), that turn's messages whole, with the message before and after them for context; past the bound on one answer they come in pages, `from` then a character offset into them, as the page says. With `message` and `call`, that turn's call by its number in the turn from 1, its record whole: the arguments as emitted and as received, their comparison, the keys the schema does not have, what you were shown back, the schema and the result as returned to you, paged the same way. Any of yours, in any domain: a deliberate read is never scoped.",
        %{
          session: %{type: "string"},
          from: %{type: "integer", minimum: 0},
          message: %{type: "string"},
          call: %{type: "integer", minimum: 1}
        },
        [:session],
        kind: :read
      )
    ]
  end

  @doc "Runs one of its tools for the turn's resident."
  def call("transcript_search", args, turn) do
    turn = Map.put(turn, :corrections, Seshat.transcript_corrections(turn))
    q = to_string(args["q"] || "")
    by = if args["by"] in ["phrase", "meaning"], do: args["by"], else: "both"

    case phrase_paging(args) do
      {:ok, opts, page} ->
        {phrase, more} =
          if by == "meaning",
            do: {[], false},
            else: phrase_page(turn, q, opts, page)

        across? = Keyword.get(opts, :across_domains, false)
        text = phrase_text(turn, phrase, q, page)

        {body, nearer?, semantic} =
          turn
          |> Map.put(:across_domains?, across?)
          |> Map.put(:meaning, meaning_opts(args, opts, page))
          |> transcript_search_text(q, by, phrase, text)

        Toolkit.reach_capture_answer(
          searched(args, q, page, body, more or nearer?),
          Enum.map(phrase ++ semantic, &reach_hit(turn, &1))
        )

      {:refused, why} ->
        not_done() <> why
    end
  end

  def call("message_times", args, turn) do
    limit = args["limit"] |> integer_or(20) |> max(1) |> min(60)
    {rows, total} = Kumbukumbu.latest(turn.resident_id, turn.session_key, limit)

    lines =
      Enum.map(Enum.reject(rows, & &1.sealed), fn m ->
        words = m.content |> to_string() |> String.replace(~r/\s+/, " ") |> String.slice(0, 80)

        message_unit(
          turn.session_key,
          m,
          "#{when_said(m)} · #{m.role} · [#{m.turn_ref}] #{words}",
          :returned
        )
      end)

    Toolkit.delivery_join([
      "Now: #{local_stamp(Clock.now())}. The last #{length(lines)} of this conversation's #{total} messages:\n",
      Toolkit.delivery_join(lines, "\n")
    ])
  end

  def call("transcript_read", %{"call" => number} = args, turn) when not is_nil(number) do
    with {:ok, from} <- offset(args["from"]),
         do: call_read(turn, to_string(args["session"] || ""), args["message"], number, from)
  end

  def call("transcript_read", args, turn) do
    key = to_string(args["session"] || "")

    with {:ok, from} <- offset(args["from"]),
         do: transcript_read(turn, key, args, from)
  end

  # The turn itself answers rounds_extend (brain#99); reached here, the
  # call came from a runtime whose rounds are its own, never the platform's.
  def call("rounds_extend", _args, _turn),
    do: not_done() <> "rounds belong to a platform turn; this runtime counts its own."

  @doc "A trial's answer to one of its writes: as on success, with nothing run (`Oneiroi.Brain.Tools.trial/3`)."
  def answered(_name, _args, turn), do: {text(:ok), turn}

  # The domains of a conversation read deliberately, each once, as ledger
  # inputs (kumbukumbu#80): none named is the common room.
  # One input per domain read, with the words read in it: what the
  # disclosure judge is shown if it holds a delivery back (kumbukumbu#82).
  defp transcript_inputs(key, messages) do
    messages
    |> Enum.group_by(&{&1.turn_ref, &1.domain && %{person: &1.domain_person, domain: &1.domain}})
    |> Enum.map(fn {{ref, pair}, read} ->
      %{
        id: "transcript/#{key}/#{ref}/#{inspect(pair)}",
        ref: "transcript/#{key}/#{ref}",
        labels: if(pair, do: [pair], else: :common_room),
        text: Enum.map_join(read, "\n", &"#{&1.role}: #{&1.content}")
      }
    end)
  end

  # The window a read shows: a turn with one message either side, or a
  # page from `from`.
  defp transcript_window(resident_id, key, ref, _from) when is_binary(ref) and ref != "" do
    scope = {:resident, resident_id}

    case Kumbukumbu.turn_place(scope, key, ref) do
      {at, n} ->
        offset = max(at - 1, 0)

        with {:ok, session, messages, total} <-
               Kumbukumbu.transcript_range(scope, key, offset, n + 1 + (at - offset)),
             do: {:ok, session, messages, offset, total, ref}

      nil ->
        if match?({:ok, _, _, _}, Kumbukumbu.transcript_range(scope, key, 0, 1)),
          do: :no_turn,
          else: :no_session

      other ->
        other
    end
  end

  defp transcript_window(resident_id, key, _ref, from) do
    with {:ok, session, messages, total} <-
           Kumbukumbu.transcript_range(
             {:resident, resident_id},
             key,
             from,
             transcript_page_size()
           ),
         do: {:ok, session, messages, from, total, nil}
  end

  defp authorized_window(turn, key, ref, from) do
    with {:ok, session, messages, _, _, _} = result <-
           transcript_window(turn.resident_id, key, ref, from),
         false <-
           session.private and not session.shared and key != turn.session_key and
             not Toolkit.read_access_dyad?(turn),
         true <- messages == [] or Toolkit.read_access_messages?(turn, messages) do
      result
    else
      :no_turn -> :no_turn
      _ -> :unavailable
    end
  end

  defp transcript_answer(session, messages, offset, total, ref, from) when is_binary(ref),
    do: transcript_message(session, messages, offset, total, ref, from)

  defp transcript_answer(session, messages, offset, total, nil, _from),
    do: transcript_page(session, messages, offset, total)

  # The messages of a page that fit the bound on one answer, at least one.
  defp fitted(session, messages) do
    budget = Toolkit.page_size(Config.fetch!(:brain, :tool_result_chars))

    {kept, _used} =
      Enum.reduce_while(messages, {[], 0}, fn m, {kept, used} ->
        size = String.length(Toolkit.delivery_text(page_line(session, m))) + 2

        if kept != [] and used + size > budget,
          do: {:halt, {kept, used}},
          else: {:cont, {[m | kept], used + size}}
      end)

    Enum.reverse(kept)
  end

  defp page_line(session, m),
    do:
      Toolkit.delivery_join([
        "[#{m.turn_ref}] #{m.role}, #{when_said(m)}: ",
        clipped_message(session, m)
      ])

  defp clipped_message(session, m) do
    words = String.slice(m.content || "", 0, @transcript_message_chars)
    cut = message_cut(session, m)

    Toolkit.delivery_join([
      message_unit(session.key, m, words, :read),
      String.replace_prefix(cut, words, "")
    ])
  end

  defp message_unit(key, %{turn_ref: ref} = m, words, stage) when is_binary(ref) do
    Toolkit.delivery_unit(words, "transcript/#{key}/#{ref}", stage, %{
      revision: Map.get(m, :sequence) || m.sent_at,
      role: m.role
    })
  end

  defp message_unit(_, _, words, _), do: words

  # Each leg's text, and whether either has a page after this one.
  defp transcript_search_text(turn, q, by, phrase, phrase_text) do
    case by do
      "phrase" ->
        {phrase_text, false, []}

      "meaning" ->
        meaning_text(turn, q, [])

      "both" ->
        seen = if turn.meaning.page > 1, do: [], else: phrase
        {near, more, records} = meaning_text(turn, q, seen)

        {Toolkit.delivery_join(["By phrase:\n", phrase_text, "\n\nBy meaning:\n", near]), more,
         records}
    end
  end

  defp reach_hit(turn, hit) do
    key = hit.session_key

    ref =
      if is_binary(hit.turn_ref) and
           Kumbukumbu.turn_exists?({:resident, turn.resident_id}, key, hit.turn_ref),
         do: hit.turn_ref

    reports =
      Enum.map(notes(turn, hit), &Toolkit.uses_report(&1.number, &1.target, "shown beside"))

    Toolkit.reach_capture_report(
      Toolkit.reach_capture_transcript(key, ref),
      "transcript/#{key}/#{hit.turn_ref}",
      reports
    )
  end

  # One read contract (brain#135, #138): her `from` is a day, so the
  # search pages by `page`, and the next page's call carries every
  # narrowing she gave. Neither leg counts its matches, so the header
  # has no total.
  defp searched(args, q, page, body, more?) do
    paged = %{
      tool: "transcript_search",
      key: "page",
      from: page,
      next: if(more?, do: page + 1),
      total: nil,
      unit: "matches",
      call: [
        {"q", q}
        | for(
            key <- ~w(by sort from to whose across_domains),
            args[key] not in [nil, "", false],
            do: {key, args[key]}
          )
      ]
    }

    Toolkit.delivery_join([Toolkit.page_header(paged), "\n", body, Toolkit.page_cut(paged)])
  end

  # Both search legs exclude sealed and unshared private records at source.
  defp phrase_page(turn, q, opts, page) do
    {across?, opts} = Keyword.pop(opts, :across_domains, false)
    within = Kumbukumbu.within(turn.resident_id, turn.session_key, across?)

    matches =
      Enum.filter(
        turn.corrections,
        &String.contains?(String.downcase(&1.new), String.downcase(q))
      )

    opts = Keyword.put(opts, :corrections, matches)

    {rows, more} =
      Kumbukumbu.search_words_page(
        {:resident, turn.resident_id},
        turn.resident_id,
        q,
        [witness: true, within: within, limit: @phrase_page, offset: (page - 1) * @phrase_page] ++
          opts
      )

    {visible_hits(Enum.map(rows, &elem(&1, 0)), turn), more}
  end

  defp visible_hits([], _), do: []

  defp visible_hits(rows, turn) do
    labels = CommonRecall.labels(turn.resident_id, Enum.map(rows, & &1.turn_ref))
    Enum.filter(rows, &Toolkit.read_access_labels?(turn, labels[&1.turn_ref]))
  end

  defp phrase_paging(args) do
    with {:ok, page} <- phrase_page_number(args["page"]),
         {:ok, sort} <- phrase_sort(args["sort"]),
         {:ok, from} <- local_bound(args["from"], 0),
         {:ok, to} <- local_bound(args["to"], 1),
         {:ok, role} <- whose_words(args["whose"]),
         do:
           {:ok,
            [
              sort: sort,
              from: from,
              to: to,
              across_domains: args["across_domains"] in [true, "true"]
            ] ++ if(role, do: [role: role], else: []), page}
  end

  # The meaning leg narrows and pages as the phrase leg does
  # (kumbukumbu#96): the same days, whose words and domains; its own
  # page of ten, nearest first unless a sort is asked for.
  defp meaning_opts(args, opts, page) do
    %{
      narrow: Keyword.take(opts, [:from, :to, :role]),
      page: page,
      sort: args["sort"] && Keyword.get(opts, :sort),
      approximate: args["approximate"] in [true, "true"]
    }
  end

  defp phrase_page_number(nil), do: {:ok, 1}

  defp phrase_page_number(n) when is_integer(n) and n >= 1, do: {:ok, n}

  defp phrase_page_number(_other), do: {:refused, "page is a whole number from 1."}

  defp phrase_sort(nil), do: {:ok, :newest}

  defp phrase_sort("newest"), do: {:ok, :newest}

  defp phrase_sort("oldest"), do: {:ok, :oldest}

  defp phrase_sort(_other), do: {:refused, "sort is newest or oldest."}

  # A YYYY-MM-DD day in her zone as the instant it starts, `shift` days
  # on: `to` is the start of the day after, so the day itself is in.
  defp local_bound(nil, _shift), do: {:ok, nil}

  defp local_bound("", _shift), do: {:ok, nil}

  defp local_bound(day, shift) when is_binary(day) do
    zone = Process.get(@zone_key, "Etc/UTC")

    with {:ok, date} <- Date.from_iso8601(day),
         {:ok, at} <- day_start(Date.add(date, shift), zone) do
      {:ok, DateTime.shift_zone!(at, "Etc/UTC")}
    else
      _bad -> {:refused, "from and to are days, YYYY-MM-DD."}
    end
  end

  defp local_bound(_other, _shift), do: {:refused, "from and to are days, YYYY-MM-DD."}

  defp day_start(date, zone) do
    case DateTime.new(date, ~T[00:00:00], zone) do
      {:ok, at} -> {:ok, at}
      {:ambiguous, first, _second} -> {:ok, first}
      {:gap, _before, after_gap} -> {:ok, after_gap}
      error -> error
    end
  end

  defp notes(turn, hit),
    do:
      Enum.filter(
        turn.corrections,
        &(&1.key == hit.session_key and &1.ref == hit.turn_ref and &1.role == hit.role and
            &1.hash == hit.hash)
      )

  defp beside(turn, hit), do: Enum.map_join(notes(turn, hit), "", &("\n  " <> &1.line))

  defp phrase_text(_turn, [], _q, 1), do: "No message holds that phrase."

  defp phrase_text(_turn, [], _q, page), do: "Page #{page} is past the last match."

  defp phrase_text(turn, rows, q, page) do
    lines =
      Enum.map(rows, fn m ->
        line =
          "[#{m.session_key}/#{m.turn_ref}] #{m.role}, #{local_day(m.sent_at)}#{opens_at(turn, m.session_key, m.turn_ref)}: " <>
            Toolkit.cut_around(m.content || "", q, 160) <> beside(turn, m)

        message_unit(m.session_key, m, line, :hit)
      end)

    Toolkit.delivery_join(["Page #{page}:\n", Toolkit.delivery_join(lines, "\n")])
  end

  defp near_text([], _turn, 1), do: "Nothing embedded comes near that yet."

  defp near_text([], _turn, page), do: "Page #{page} by meaning is past the last."

  defp near_text(near, turn, page) do
    lines =
      Enum.map(near, fn p ->
        line =
          "[#{p.session_key}/#{p.turn_ref}] #{p.role}, #{local_day(p.sent_at)}, score #{score(p.distance)}#{opens_at(turn, p.session_key, p.turn_ref)}: #{opening(p.text, 280)}"

        message_unit(p.session_key, p, line <> beside(turn, p), :hit)
      end)

    Toolkit.delivery_join([
      "Page #{page}, nearest first unless sorted:\n",
      Toolkit.delivery_join(lines, "\n")
    ])
  end

  # How near, from the cosine distance: 1 the same direction, 0 unrelated.
  defp score(distance) when is_number(distance),
    do: :erlang.float_to_binary(1.0 - distance, decimals: 2)

  defp score(_), do: "?"

  defp transcript_page_size, do: @transcript_page

  # A time the source never carried is said to be unknown (kumbukumbu#50),
  # never shown as the stand-in that only keeps the order.
  defp when_said(%{instant_inferred: true}), do: "time unknown"

  defp when_said(m), do: local_stamp(m.sent_at)

  # One turn whole (the witness, 2026-11-16: "one extra tool call as
  # opposed to a full-on oracle search", brain#104): every message the
  # turn's ref names, uncut, and the one either side cut as a page cuts
  # them, so the question it answered is in view.
  # The window holds the turn's messages with one either side (kumbukumbu#94).
  defp transcript_message(session, messages, offset, total, ref, from) do
    case for({m, i} <- Enum.with_index(messages), m.turn_ref == ref, do: i) do
      [] ->
        "Not done: conversation #{session.key} has no message #{ref}; a search hit's [session/turn] names one."

      [first | _] = at ->
        last = List.last(at)

        before =
          if first > 0,
            do: [context_line(session, "before", Enum.at(messages, first - 1))],
            else: []

        next = Enum.at(messages, last + 1)
        after_ = if next, do: [context_line(session, "after", next)], else: []

        whole =
          for i <- at do
            m = Enum.at(messages, i)

            Toolkit.delivery_join([
              "[#{m.turn_ref}] #{m.role}, #{when_said(m)}, message #{offset + i + 1} of #{total}, whole:\n",
              message_unit(session.key, m, m.content || "", :read)
            ])
          end

        # Past the bound on one answer, the turn's words a page at a time,
        # `from` a character offset into them (brain#139), where a message
        # past 60,000 characters was cut with only its count.
        Toolkit.page_answer(
          "transcript_read",
          [{"session", session.key}, {"message", ref}],
          Toolkit.delivery_join(
            [surface_header(session, ref) <> "Conversation #{session.key} (#{session.kind})"] ++
              before ++ whole ++ after_,
            "\n\n"
          ),
          if(from > 0, do: from),
          Config.fetch!(:brain, :tool_result_chars)
        )
    end
  end

  defp surface_header(session, ref) do
    case Kumbukumbu.turn_surface(session.resident_id, session.key, ref) do
      nil when session.adapter != "brain" ->
        ""

      nil ->
        "Tool surface was not kept for this turn.\n"

      surface ->
        additions = Enum.join(surface.additions, ", ")

        header =
          "Tool surface · kind #{surface.kind} · additions [#{additions}] · #{surface.notice}"

        header <> " · " <> presentation_text(surface) <> "\n"
    end
  end

  defp presentation_text(%{presentations: nil}), do: "Tool surface was not kept for this turn."

  defp presentation_text(surface) do
    entries =
      Enum.map(surface.presentations, fn entry -> entry["role"] <> " " <> entry["digest"] end)

    Enum.join(["model " <> (surface.capture_model || "unreported") | entries], " · ")
  end

  defp context_line(session, side, m),
    do:
      Toolkit.delivery_join([
        "(#{side}) [#{m.turn_ref}] #{m.role}, #{when_said(m)}: ",
        clipped_message(session, m)
      ])

  # One call of hers whole (brain#228): any turn of hers, unscoped, the
  # result as it was returned to her; paged by brain#135.
  defp call_read(_turn, _key, ref, _number, _from) when not is_binary(ref) or ref == "",
    do: not_done() <> "`call` names a call within a turn: give `message`, the turn, with it."

  defp call_read(_turn, _key, _ref, number, _from) when not is_integer(number) or number < 1,
    do: not_done() <> "`call` is the call's number in the turn, from 1."

  defp call_read(turn, key, ref, number, from) do
    reader = {:resident, turn.resident_id}

    case Tools.tool_call(reader, turn.resident_id, ref, number) do
      {:ok, %{session_key: ^key} = call} ->
        Toolkit.page_answer(
          "transcript_read",
          [{"session", key}, {"message", ref}, {"call", number}],
          Tools.tool_call_text(call),
          if(from > 0, do: from),
          Config.fetch!(:brain, :tool_result_chars)
        )

      {:past, 0} ->
        not_done() <> "turn #{ref} has no tool calls."

      {:past, count} ->
        not_done() <>
          "turn #{ref} has #{count} tool #{if count == 1, do: "call", else: "calls"}; there is no call #{number}."

      _absent ->
        "Not done: conversation #{key} has no message #{ref}; a search hit's [session/turn] names one."
    end
  end

  # Paged by the read contract (brain#135): from counts messages, and a
  # from past the last is refused with the count.
  defp transcript_read(turn, key, args, from) do
    # Her deliberate reach is never scoped (P23-R1 §2): any conversation
    # of hers, in any domain. A page is read in the database, never the
    # whole conversation (kumbukumbu#94): a long one is held a page at a
    # time, and only what the page shows joins the turn's ledger.
    case authorized_window(turn, key, args["message"], from) do
      {:ok, session, messages, offset, total, ref} ->
        # A page holds what fits the bound on one answer (brain#139), and
        # only what it shows joins the ledger.
        messages = if ref, do: messages, else: fitted(session, messages)

        :ok =
          Kumbukumbu.note_read(
            turn.resident_id,
            Map.get(turn, :turn_ref),
            transcript_inputs(key, messages)
          )

        shown_messages(turn, session, messages, ref)

        answer =
          Toolkit.delivery_join([
            transcript_answer(session, messages, offset, total, ref, from),
            annotated(turn, key, messages)
          ])

        records =
          if from > 0 and from >= total and is_nil(ref),
            do: [],
            else: [Toolkit.reach_capture_transcript(session.key, ref)]

        Toolkit.reach_capture_answer(answer, records)

      :no_turn ->
        "Not done: conversation #{key} has no message #{args["message"]}; a search hit's [session/turn] names one."

      _ ->
        "Not done: no conversation of yours has that key."
    end
  end

  defp transcript_page(session, _page, from, total) when from > 0 and from >= total,
    do: Toolkit.page_past_end(from, "conversation #{session.key}", total, "messages")

  defp transcript_page(session, page, from, total) do
    upto = from + length(page)

    lines =
      Toolkit.delivery_join(Enum.map(page, &page_line(session, &1)), "\n\n")

    paged = %{
      tool: "transcript_read",
      extra: [{"session", session.key}],
      from: from,
      next: if(upto < total, do: upto),
      total: total,
      unit: "messages",
      call: [{"session", session.key}]
    }

    Toolkit.delivery_join([
      Toolkit.page_header(paged),
      "\nConversation #{session.key} (#{session.kind}), messages #{from + 1}–#{upto} of #{total}:\n\n",
      lines,
      Toolkit.page_cut(paged)
    ])
  end

  # Each message as shown, for the memory door's read check (brain#177):
  # a turn read by its ref whole, a page's cut as the page cuts it.
  defp shown_messages(turn, session, messages, ref) do
    for m <- messages, is_binary(m.turn_ref) do
      words = if ref && m.turn_ref == ref, do: m.content || "", else: message_cut(session, m)

      Kumbukumbu.note_shown(
        turn.resident_id,
        Map.get(turn, :turn_ref),
        "transcript/#{session.key}##{m.turn_ref}",
        words,
        0
      )
    end

    :ok
  end

  # A message corrected through the memory door is annotated beside its
  # words, which stand (kumbukumbu#147): the page closes with them.
  defp annotated(turn, key, messages) do
    lines =
      messages
      |> Enum.map(& &1.turn_ref)
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()
      |> Enum.flat_map(fn ref ->
        for line <- Seshat.memory_annotations(turn.resident_id, "transcript/#{key}##{ref}", turn),
            do: "[#{ref}] #{line}"
      end)

    if lines == [],
      do: "",
      else:
        "\n\nAnnotated beside these messages (their words stand as said):\n" <>
          Enum.join(lines, "\n")
  end

  # A message cut on a page says the call that reads it whole (brain#135).
  defp message_cut(session, m) do
    text = m.content || ""

    case String.length(text) - @transcript_message_chars do
      over when over > 0 and is_binary(m.turn_ref) ->
        String.slice(text, 0, @transcript_message_chars) <>
          "\n[cut: #{over} more characters; transcript with action: read, session: #{inspect(session.key)}, message: #{inspect(m.turn_ref)} reads it whole]"

      _whole ->
        Toolkit.cut_cut(text, @transcript_message_chars)
    end
  end

  # A passage's opening on one line, an ellipsis where it goes on.
  defp opening(text, limit) do
    flat = text |> String.replace(~r/\s+/, " ") |> String.trim()
    if String.length(flat) > limit, do: String.slice(flat, 0, limit) <> "…", else: flat
  end

  # One message a check (kumbukumbu#245): why the meaning leg answered
  # nothing, the check named.
  @meaning_refusals %{
    kumbukumbu_search_timed_out:
      "the search ran past its time limit, exactly and through the passage index (kumbukumbu_search_timed_out). Narrow it with from and to, or whose, or search by phrase.",
    kumbukumbu_search_index_unbuilt:
      "the exact search ran past its time limit, or the approximate one was asked for, and the passage index it falls back on is not built yet (kumbukumbu_search_index_unbuilt). Narrow it with from and to, or whose, or search by phrase.",
    kumbukumbu_search_index_invalid:
      "the exact search ran past its time limit, or the approximate one was asked for, and the passage index it falls back on is invalid, left by a build that did not finish, until it is built again (kumbukumbu_search_index_invalid). Narrow it with from and to, or whose, or search by phrase.",
    kumbukumbu_search_index_unsupported:
      "the exact search ran past its time limit, or the approximate one was asked for, and this database's pgvector cannot scan the passage index for you alone (kumbukumbu_search_index_unsupported). Narrow it with from and to, or whose, or search by phrase."
  }

  defp meaning_text(turn, q, phrase) do
    seen = MapSet.new(phrase, & &1.turn_ref)

    m =
      Map.merge(
        %{narrow: [], page: 1, sort: nil, approximate: false},
        Map.get(turn, :meaning, %{})
      )

    want = m.page * @meaning_page

    case Kumbukumbu.search_meaning(
           turn.resident_id,
           turn.session_key,
           q,
           min(want * 3, 300),
           turn.resident,
           [
             witness: true,
             across_domains: Map.get(turn, :across_domains?, false),
             approximate: m.approximate
           ] ++ m.narrow
         ) do
      {:ok, rows, how} ->
        near =
          rows
          |> visible_hits(turn)
          |> Enum.reject(&MapSet.member?(seen, &1.turn_ref))
          |> Enum.uniq_by(&{&1.session_key, &1.turn_ref, &1.role})

        shown =
          near
          |> Enum.slice((m.page - 1) * @meaning_page, @meaning_page)
          |> meaning_sorted(m.sort)

        {Toolkit.delivery_join([read_as(how, m.approximate), near_text(shown, turn, m.page)]),
         length(near) > want, shown}

      {:error, %{kind: kind}} when is_map_key(@meaning_refusals, kind) ->
        {"Not searched by meaning: " <> Map.fetch!(@meaning_refusals, kind), false, []}

      {:error, _reason} ->
        {"Not searched by meaning: the embedding did not answer.", false, []}
    end
  end

  # How the meaning leg was read (kumbukumbu#245): exact says nothing;
  # approximate says so, and why.
  defp read_as(:exact, _asked), do: ""

  defp read_as(:approximate, true),
    do:
      "Approximate, as asked: the nearest the passage index found, which may miss a nearer one. Leave approximate out for the exact search.\n"

  defp read_as(:approximate, false),
    do:
      "Approximate: the exact search ran past its time limit, so these are the nearest the passage index found, which may miss a nearer one. Narrow it with from and to, or whose, for an exact search.\n"

  defp meaning_sorted(rows, :oldest), do: Enum.sort_by(rows, & &1.sent_at, DateTime)

  defp meaning_sorted(rows, :newest), do: Enum.sort_by(rows, & &1.sent_at, {:desc, DateTime})

  defp meaning_sorted(rows, _nearest), do: rows

  # Where a hit's turn opens in its conversation, for transcript_read.
  defp opens_at(turn, session_key, turn_ref) do
    case Kumbukumbu.turn_place({:resident, turn.resident_id}, session_key, turn_ref) do
      {at, _n} -> "; transcript with action: read, from: #{at} reads on from its turn"
      _ -> ""
    end
  end

  defp spec(name, description, params, required, rules),
    do: Toolkit.spec_new(name, description, params, required, rules)
end

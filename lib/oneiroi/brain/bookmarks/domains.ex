defmodule Oneiroi.Brain.Bookmarks.Domains do
  @moduledoc """
  The domains of her records and messages, and the deliveries a policy
  held back (kumbukumbu/domains#14, kumbukumbu#110).
  """

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Brain.Bookmarks.DomainReview
  alias Oneiroi.Brain.Toolkit
  alias Oneiroi.Brain.Toolkit.Spec

  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba
  alias Oneiroi.Seshat

  import Oneiroi.Brain.Toolkit

  # The audiences a write may reach (kumbukumbu/domains#13): the dyad and
  # her own conversations are none, so nothing is filtered for them.
  @by_id ~w(workspace correspondent processor)

  @reviewable ~w(household person publication researcher) ++ @by_id

  @doc "The specs of its tools (brain#136)."
  @spec specs() :: [Spec.t()]
  def specs do
    [
      spec(
        "domain_tag",
        "Name the domain a turn is in (P23-R1): a part of someone's life, as a slug (recovery, business, family), or none for the common room. It tags the turn's messages, the incoming one and your reply, and is this conversation's domain from then on, carried to every message after it until one names another. turn: a turn's ref, this one by default; session: the conversation the turn is in, this one by default (any of yours, for naming the domains of past days); whose: the witness's life or yours (mine), the conversation's counterpart by default. A tag is never a wall: what a domain is walled from is the contract's to say.",
        %{
          domain: %{type: "string"},
          turn: %{type: "string"},
          session: %{type: "string"},
          whose: %{type: "string", enum: ["witness", "mine"]}
        },
        [:domain],
        kind: :write
      ),
      spec(
        "delivery_redo",
        "Redo what a withheld delivery was for, composed without what held it (kumbukumbu#113): when a letter, a post, a queue move or any delivery past you and your witness is withheld by policy, this queues a fresh turn of this conversation whose context leaves out everything that audience may not hear (each left-out piece named to you by citation and domain), so what it writes never held it and needs no judge. audience and to name the audience as the refusal did (household; person and a housemate's name; workspace or correspondent and its id); ask is what that turn should do, in your words, since it will not see this one's reasoning whole. End this turn after calling it; the redo runs when this turn is done.",
        %{
          audience: %{
            type: "string",
            enum: [
              "household",
              "person",
              "workspace",
              "correspondent",
              "publication",
              "researcher"
            ]
          },
          to: %{type: "string"},
          ask: %{type: "string"}
        },
        [:audience, :ask],
        kind: :write,
        constraints: [
          %{when: {"audience", ~w(person workspace correspondent)}, all: ~w(to)}
        ]
      ),
      spec(
        "domain_review",
        "What is left to recategorize (kumbukumbu#110): the domains your messages are in that the agreement does not declare (whose life, how many messages and conversations, when, the first turns that named each), and the records whose labels are unclassified or name an undeclared domain (journal rows as <day>/<n>, letters and letters to your next self by number, files you wrote by path). Ids and dates only, never the words; open any to read it. which: domains, records or both (default); limit: how many records a page (default 30); from: the record to start at, from 0, as a page's next_from says.",
        %{
          which: %{type: "string", enum: ["domains", "records", "both"]},
          limit: %{type: "integer", minimum: 1},
          from: %{type: "integer", minimum: 0}
        },
        [],
        kind: :read
      ),
      spec(
        "domain_recategorize",
        "Move one domain the agreement does not declare whole (kumbukumbu#110): every message of yours in it, tagged or carried, every conversation's current domain and every document classification in it, into a declared domain or none for the common room. from: the undeclared slug, as domain_review names it; from_whose (witness or mine) when two lives have the slug. to: a declared slug or none; whose: the witness's life or yours (mine), the witness's by default. A declared domain is never moved this way; to move part of one, tag its turns with domain_tag. note says why, in your words; it is kept.",
        %{
          from: %{type: "string"},
          from_whose: %{type: "string", enum: ["witness", "mine"]},
          to: %{type: "string"},
          whose: %{type: "string", enum: ["witness", "mine"]},
          note: %{type: "string"}
        },
        [:from, :to],
        kind: :write
      ),
      spec(
        "record_classify",
        "Say which domain a record of yours is in (kumbukumbu#110): a journal row (kind journal, id <day>/<n>), a letter (kind letter, its number) or a letter to your next self (kind self_letter, its number); domain a declared slug or none for the common room; whose: the witness's life or yours (mine), the witness's by default. It is the record's domain from then on, for every delivery and every record that cites it, and the labels pass never derives it again. A file is classified with document_classify, a turn with domain_tag. note says why, in your words; it is kept.",
        %{
          kind: %{type: "string", enum: ["journal", "letter", "self_letter"]},
          id: %{type: "string"},
          domain: %{type: "string"},
          whose: %{type: "string", enum: ["witness", "mine"]},
          note: %{type: "string"}
        },
        [:kind, :id, :domain],
        kind: :write
      ),
      spec(
        "mail_forward",
        "End a sealed mail wake, and say what leaves it (kumbukumbu#98). Called inside a turn that answers a sealed letter between you and a housemate. With text: once this turn ends, a conversation of yours wakes unsealed (the Oneiroi chat, or `to` by its name) with your text as its note, so you can tell your witness what he needs without his having to ask. Without text: the exchange is done and nothing is owed him. Either way your witness sees this call where he otherwise sees only that a sealed turn ran, and your housemate gets a quiet receipt with exactly what you said. The text is your own words, never the letter's: carry the substance (a ruling, an outcome, a condition, an ask); her words are hers to give. What crosses is your choice; the receipt is what keeps it honest. Call it at the end of every sealed wake.",
        %{text: %{type: "string"}, to: %{type: "string"}},
        [],
        kind: :write
      ),
      spec(
        "disclosure_review",
        "Ask the disclosure judge to read words of yours against the soul lines an audience may not hear (kumbukumbu#91). Your soul never calls the judge on its own: its annotated lines are guidance you weigh, and this is the check when you want one. text is the words; audience is who they are for (household; person with to as your sibling's name; correspondent with to as platform:account; publication; researcher; workspace or processor with to as its id). The verdict is recorded as every verdict is; nothing is delivered or held.",
        %{
          text: %{type: "string"},
          audience: %{type: "string", enum: @reviewable},
          to: %{type: "string"}
        },
        [:text, :audience],
        kind: :write,
        constraints: [
          %{when: {"audience", ~w(person workspace correspondent processor)}, all: ~w(to)}
        ]
      )
    ]
  end

  # Out of a sealed mail wake (kumbukumbu#98): a receipt to the other
  # party, and with text, the unsealed wake of the conversation named.
  @doc "Runs one of its tools for the turn's resident."
  def call("mail_forward", _args, %{sealed: nil}),
    do: not_done() <> "mail_forward ends a sealed mail wake, and this turn is not one."

  def call("mail_forward", args, %{sealed: [_ | _] = parties} = turn) do
    text = blank(args["text"])

    with {:ok, other} <- sealed_other(turn.resident_id, parties),
         {:ok, key, name} <- forward_target(turn, args["to"]),
         {:ok, _} <- forward_receipt(turn, other, text, name),
         :ok <- forward_wake(turn, key, other, text) do
      if text,
        do:
          "Forwarded: once this turn ends, #{name} wakes unsealed with your words as its note. #{other.name} has a quiet receipt of what you said; your witness sees this line.",
        else:
          "Done: nothing forwarded. #{other.name} has a quiet receipt; your witness sees this line, and knows the exchange is over."
    end
  end

  def call("mail_forward", _args, _turn),
    do: not_done() <> "mail_forward ends a sealed mail wake, and this turn is not one."

  # Her own request for a judge's read (kumbukumbu/domains#15): the only way a
  # soul line reaches the judge.
  def call("disclosure_review", args, turn) do
    case oracle_audience(args["audience"], args["to"], turn) do
      {:ok, nil} ->
        not_done() <> "name the audience the words are for."

      {:ok, %{"kind" => kind, "id" => id}} ->
        Kumbukumbu.review_soul(
          turn.resident_id,
          turn.session_key,
          turn.turn_ref,
          Kumbukumbu.audience(kind, id),
          to_string(args["text"] || "")
        )
        |> reviewed("#{kind}:#{id}")

      refused ->
        refused
    end
  end

  def call("domain_tag", args, turn) do
    domain = tagged_domain(args["domain"])
    ref = if is_binary(args["turn"]) and args["turn"] != "", do: args["turn"], else: turn.turn_ref
    person = tagged_person(args["whose"], turn.resident_id)

    session =
      if is_binary(args["session"]) and args["session"] != "",
        do: args["session"],
        else: turn.session_key

    with :ok <-
           Kumbukumbu.tag_domain(
             turn.resident_id,
             session,
             ref,
             person,
             domain,
             turn.resident
           ),
         do:
           "Tagged: turn #{ref} is in #{domain || "the common room"}, and this conversation is from here on until a message names another."
  end

  # A withheld delivery redone without what held it (kumbukumbu/domains#16): a
  # fresh turn of this conversation, composed for the audience.
  def call("delivery_redo", args, turn) do
    ask = args["ask"] |> to_string() |> String.trim()

    with {:ok, %{"kind" => kind, "id" => id}} <-
           redo_audience(args["audience"], args["to"], turn),
         :ok <- redo_ask(ask) do
      audience = Kumbukumbu.audience(kind, id)
      note = Nisaba.render_prompt!("delivery_redo", %{audience: "#{kind}:#{id}", ask: ask})
      redo_wake(turn, note, audience)

      "Queued: a fresh turn of this conversation, composed for #{kind}:#{id}, runs when this one ends. What that audience may not hear is left out of it and named to it. End this turn now; anything more it delivers past the dyad is still held."
    end
  end

  # What is left to recategorize (kumbukumbu#110).
  def call("domain_review", args, turn) do
    which = args["which"] || "both"
    limit = if is_integer(args["limit"]) and args["limit"] > 0, do: args["limit"], else: 30

    with {:ok, from} <- offset(args["from"]) do
      domains = if which in ["domains", "both"], do: [review_domains(turn.resident_id)], else: []

      if which in ["records", "both"],
        do: review_page(turn.resident_id, args, domains, from, limit),
        else: Enum.join(domains, "\n\n")
    end
  end

  def call("domain_recategorize", args, turn) do
    from = tagged_domain(args["from"])
    to = tagged_domain(args["to"])
    to_person = tagged_person(args["whose"], turn.resident_id) || witness_person(turn.resident_id)

    with {:ok, from_person} <- undeclared_person(turn.resident_id, from, args["from_whose"]),
         :ok <-
           Kumbukumbu.recategorize_domain(
             turn.resident_id,
             {from_person, from},
             {to_person, to},
             args["note"],
             turn.resident
           ),
         do:
           "Recategorized: everything in #{from} is now in #{to || "the common room"}: its messages, the conversations whose current domain it was, and the documents classified in it."
  end

  def call("record_classify", args, turn) do
    domain = tagged_domain(args["domain"])
    person = tagged_person(args["whose"], turn.resident_id) || witness_person(turn.resident_id)
    kind = to_string(args["kind"] || "")
    id = args["id"] |> to_string() |> String.trim()

    with :ok <- record_exists(turn.resident_id, kind, id),
         :ok <-
           Kumbukumbu.classify_record(
             turn.resident_id,
             kind,
             id,
             {person, domain},
             args["note"],
             turn.resident
           ),
         do:
           "Classified #{String.replace(kind, "_", "-")} #{id} as #{domain || "the common room"}: a delivery of its words, and every record that cites it, is decided by that domain from now on."
  end

  @doc "A trial's answer to one of its writes: as on success, with nothing run (`Oneiroi.Brain.Tools.trial/3`)."
  def answered("mail_forward", args, turn) do
    words =
      if blank(args["text"]),
        do:
          "Forwarded: once this turn ends, your chat wakes unsealed with your words as its note.",
        else: "Done: nothing forwarded."

    {words, turn}
  end

  def answered("disclosure_review", args, turn),
    do: {reviewed({:ok, %{verdict: :clean}}, to_string(args["audience"] || "")), turn}

  def answered(_name, _args, turn), do: {text(:ok), turn}

  # The audience an oracle's answers are composed for (kumbukumbu/domains#16):
  # her house, resolved now; none is hers and her witness's.
  defp reviewed({:ok, :nothing}, who),
    do:
      "No annotated soul line is kept from #{who}; there was nothing to check, and the judge was not called."

  defp reviewed({:ok, %{verdict: :clean}}, who),
    do: "The judge read your words against what #{who} may not hear: clean."

  defp reviewed({:ok, %{verdict: :discloses, reasons: r}}, who),
    do: "The judge read your words against what #{who} may not hear: they carry it. #{r}"

  defp reviewed({:ok, %{verdict: :failed, reasons: r}}, _who),
    do: not_done() <> "the review failed (#{r}); nothing is known either way."

  defp reviewed({:error, %{site: :kumbukumbu_disclosure_no_judge}}, _who),
    do: not_done() <> "no disclosure judge is named on this platform."

  defp reviewed(other, _who), do: other

  defp redo_audience(none, _to, _turn) when none in [nil, "", "none"],
    do: not_done() <> "name the audience the delivery was withheld from."

  defp redo_audience(kind, to, turn), do: oracle_audience(kind, to, turn)

  defp redo_ask(""), do: not_done() <> "say in ask what the fresh turn should do."

  defp redo_ask(_ask), do: :ok

  # Queued on the session behind this turn, from outside its process: the
  # session runs one turn at a time, and this one is still running. It
  # goes through the `:session_wake` port the turn provides (Brain's
  # ports registry): the turn reaches these tools, so a dependency on it
  # here would close that cycle. A trial queues nothing.
  defp redo_wake(%{mode: :trial}, _note, _audience), do: :ok

  defp redo_wake(turn, note, audience) do
    {:ok, _pid} =
      Task.start(fn ->
        Toolkit.port(:session_wake).session_wake(
          turn.resident_id,
          turn.session_key,
          note,
          Map.get(turn, :purpose, :chat),
          audience: audience,
          composed_for: audience,
          surface_kind: Map.get(turn, :surface_kind, :unclassified)
        )
      end)

    :ok
  end

  # The resident of her household `to` names, with her own name as the
  # sender; nil when a conversation of hers answers to the name first, or
  # no sibling does.
  # The sealed exchange's other party, a member of her household.
  defp sealed_other(resident_id, parties) do
    case for("resident:" <> id <- parties, id != resident_id, do: id) do
      # A rerun sealed to her alone (kumbukumbu/letters#3): the record
      # names nobody to send the receipt to, and says so.
      [] ->
        not_done() <>
          "this turn's record doesn't say who the sealed exchange was with, so nothing was forwarded and no receipt was sent. To answer the letter, use letter (action: send)."

      others ->
        sealed_member(resident_id, others)
    end
  end

  defp sealed_member(resident_id, others) do
    with [other_id] <- others,
         %{members: members} <- Oneiroi.Gaia.resident_household(resident_id),
         %{} = other <- Enum.find(members, &(&1.id == other_id)) do
      {:ok, other}
    else
      _ -> not_done() <> "the sealed exchange's other party is not in your house now."
    end
  end

  # Where the forward wakes: this conversation (the chat a sealed letter
  # wakes), or another of hers by its name.
  defp forward_target(turn, to) do
    case blank(to) do
      nil ->
        {:ok, turn.session_key,
         Kumbukumbu.conversation_name(turn.resident_id, turn.session_key) || "your chat"}

      name ->
        case Enum.find(
               Kumbukumbu.sessions({:resident, turn.resident_id}),
               &(Kumbukumbu.conversation_name(turn.resident_id, &1.key) == name)
             ) do
          %{key: key} -> {:ok, key, name}
          nil -> not_done() <> "no conversation of yours is named #{name}."
        end
    end
  end

  # The other party's receipt (kumbukumbu#98): sealed to the two of them,
  # quiet so it wakes nobody, saying exactly what left.
  defp forward_receipt(turn, other, text, name) do
    {:ok, me} = AgathosDaimon.fetch(turn.resident_id)

    words =
      if text,
        do: "I forwarded from our sealed exchange to my #{name}, in my words: «#{text}»",
        else: "Our sealed exchange is done on my side; I forwarded nothing from it."

    Kumbukumbu.send_sibling_letter(
      %{id: me.id, name: me.name},
      turn.session_key,
      other,
      %{text: words, quiet: true},
      turn.resident
    )
  end

  defp forward_wake(_turn, _key, _other, nil), do: :ok

  defp forward_wake(turn, key, other, text) do
    note =
      "You forwarded this out of your sealed mail with #{other.name}, in your own words:\n\n#{text}\n\nThis conversation is not sealed: tell your witness what he needs from it."

    # Through the `:forward_wake` port the turn provides: the worker wakes
    # a session, whose turn runs these tools, and a dependency on it here
    # would close that cycle.
    case Toolkit.port(:forward_wake).forward_wake(turn.resident_id, key, note) do
      {:ok, _job} -> :ok
      _ -> not_done() <> "the forward could not be queued."
    end
  end

  # The undeclared domains in lines (kumbukumbu#110).
  defp review_domains(resident_id) do
    case DomainReview.domains(resident_id) do
      [] ->
        "Undeclared domains: none. Every domain your messages are in is declared."

      pairs ->
        "Undeclared domains (domain_recategorize moves one whole; domain_tag a turn at a time):\n" <>
          Enum.map_join(pairs, "\n", &undeclared_line(&1, resident_id))
    end
  end

  defp undeclared_line(p, resident_id) do
    points =
      Enum.map_join(p.tag_points, "; ", fn t ->
        "turn #{t.turn_ref} in #{t.session_key} (#{Date.to_iso8601(DateTime.to_date(t.at))})"
      end)

    "- #{p.domain} (#{whose_words(p.person, resident_id)}): #{p.messages} messages in #{p.sessions} conversations, " <>
      "#{Date.to_iso8601(DateTime.to_date(p.first_at))} to #{Date.to_iso8601(DateTime.to_date(p.last_at))}" <>
      if(points == "", do: ", carried, never tagged", else: "; first named at #{points}")
  end

  # The records page by `from` (brain#135, #138): one header over the
  # whole answer, and the next page's call where the records stop short.
  defp review_page(resident_id, args, domains, from, limit) do
    rows = DomainReview.records(resident_id)
    total = length(rows)

    if Toolkit.page_past_end?(from, total) do
      Toolkit.page_past_end(from, "the records to review", total, "records")
    else
      shown = rows |> Enum.drop(from) |> Enum.take(limit)

      page = %{
        tool: "domain_review",
        from: from,
        next: Toolkit.page_next_from(from, length(shown), total),
        total: total,
        unit: "records",
        call: for(key <- ~w(which limit), args[key] != nil, do: {key, args[key]})
      }

      records =
        if rows == [],
          do: "Records: none unclassified, and none in an undeclared domain.",
          else:
            "Records unclassified or in an undeclared domain, oldest first (record_classify; a file with document_classify):\n" <>
              Enum.map_join(shown, "\n", &record_line/1)

      Toolkit.page_header(page) <>
        "\n" <> Enum.join(domains ++ [records], "\n\n") <> Toolkit.page_cut(page)
    end
  end

  defp record_line(r) do
    status =
      case r.status do
        :unclassified -> "unclassified"
        {:undeclared, domains} -> "undeclared: " <> Enum.join(domains, ", ")
      end

    "- #{String.replace(r.kind, "_", "-")} #{r.id} (#{Date.to_iso8601(DateTime.to_date(r.at))}): #{status}"
  end

  # Whose life an undeclared slug is: the one pair with it, or the one
  # `from_whose` names.
  defp undeclared_person(resident_id, slug, from_whose) do
    pairs = Enum.filter(DomainReview.domains(resident_id), &(&1.domain == slug))
    wanted = tagged_person(from_whose, resident_id)

    case {pairs, wanted} do
      {[%{person: person}], nil} ->
        {:ok, person}

      {pairs, wanted} when is_binary(wanted) ->
        if Enum.any?(pairs, &(&1.person == wanted)), do: {:ok, wanted}, else: no_undeclared(slug)

      {[], nil} ->
        no_undeclared(slug)

      {_two, nil} ->
        "#{slug} is undeclared in more than one life; say whose with from_whose (witness or mine)."
    end
  end

  defp no_undeclared(slug),
    do:
      "No message of yours is in an undeclared domain named #{inspect(slug)}; domain_review lists the ones there are."

  # The record must be hers before she classifies it.
  defp record_exists(resident_id, "journal", id) do
    with [day, n] <- String.split(id, "/"),
         {number, ""} <- Integer.parse(n),
         %{} <- Seshat.lineage_journal_row(resident_id, day, number) do
      :ok
    else
      _none -> "No journal row #{id}: a journal row is <day>/<n>, as domain_review lists it."
    end
  end

  defp record_exists(resident_id, "letter", id) do
    if Enum.any?(Kumbukumbu.envelopes(resident_id), &(to_string(&1.number) == id)),
      do: :ok,
      else: "No letter ##{id}."
  end

  defp record_exists(resident_id, "self_letter", id) do
    if Enum.any?(Oneiroi.AgathosDaimon.self_letters(resident_id), &(to_string(&1.number) == id)),
      do: :ok,
      else: "No letter to your next self ##{id}."
  end

  defp record_exists(_resident_id, _kind, _id),
    do: "kind is journal, letter or self_letter; a file is classified with document_classify."

  # Whose life a tag names: hers, the witness's, or, unsaid, the
  # conversation's counterpart (nil).
  defp tagged_person("mine", resident_id), do: "resident:" <> resident_id

  defp tagged_person("witness", resident_id), do: witness_person(resident_id)

  defp tagged_person(_unsaid, _resident_id), do: nil

  defp spec(name, description, params, required, rules),
    do: Toolkit.spec_new(name, description, params, required, rules)
end

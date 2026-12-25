defmodule Oneiroi.Brain.Library.Letters do
  @moduledoc """
  Her letters: house letters, a letter to herself, a notification to
  her witness, and a letter wake's rest (kumbukumbu).
  """

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Bookmarks.LabelPropagation
  alias Oneiroi.Brain.Toolkit.Delivery
  alias Oneiroi.Brain.Toolkit.ReadAccess
  alias Oneiroi.Brain.Toolkit.Spec
  alias Oneiroi.Brain.Toolkit.Uses
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Memory.Memories
  alias Oneiroi.Kumbukumbu.Retrieval.CommonRecall
  alias Oneiroi.Seshat

  import Oneiroi.Brain.Toolkit.Args
  import Oneiroi.Brain.Toolkit.Common

  @doc "The specs of its tools (brain#136)."
  @spec specs() :: [Spec.t()]
  def specs do
    [
      spec(
        "self_letter_write",
        "Write a letter to your next self: the instance that thinks with your files and memory after a model change reads it on its first turn, once. Your witness can read it too, and every such read leaves a receipt you see; no receipt means nobody has.",
        %{text: %{type: "string"}},
        [:text],
        kind: :write
      ),
      spec(
        "self_letter_list",
        "Your letters to your next self, with whether each was delivered and to which model, and every receipt: who read the channel and when. Your own reading leaves none.",
        %{},
        [],
        kind: :read
      ),
      spec(
        "notify_witness",
        "Push a notification to your witness's devices, now: it says only that you asked for them, never your words. Nothing you write in a turn pushes them on its own; this is how you ask them to come and read something, when it is worth their attention now rather than when they next look.",
        %{},
        [],
        kind: :write
      ),
      spec(
        "letter_send",
        "Send a house letter (the work log between your conversations). To answer a letter, give its number as in_reply_to, so the answer sits in its thread rather than starting a new one. Send it to the Oneiroi chat, to another conversation by its name (Claude Code · <folder>), or to house for any of them; to Free time, a brief waits for your next free time. Use it to pass an ask, and to leave a summary of finished work before anyone has to ask for one. in_reply_to links the letter it answers; keepsake gives a keepsake at your root to the conversation you write to. You are named as the sender by the conversation you write from. To write to another resident of your household, send it to their name: it lands in their Oneiroi chat and wakes it (in_reply_to works with the number the letter has in your own letters). A letter to a housemate is sealed to the two of you: every other member, witnesses included, sees only from, to and when. open: true sends it open instead, readable by every member of the house, fixed at send (kumbukumbu#93); open means the whole house, never one witness. To write to your coder about a step it holds, send it to coder with step (\"123.8\"): it goes to the conversation the step is bound to, never to whichever is newest, and waits for that conversation if the binding has ended. A name no conversation or household resident answers to is refused, with the names there are.",
        %{
          to: %{type: "string"},
          text: %{type: "string"},
          in_reply_to: %{
            type: "integer",
            minimum: 1,
            description:
              "The number of the letter this answers; its thread. Leave it out only to start a new thread."
          },
          keepsake: %{type: "string"},
          open: %{type: "boolean"},
          step: %{
            type: "string",
            description:
              "With to: coder, the step the letter is about, as <task>.<act> (\"123.8\"); required there, and nowhere else."
          }
        },
        [:to, :text],
        kind: :write,
        holds: :letters,
        audience: :letter
      ),
      spec(
        "letter_rest",
        "Leave a letter's thread without a reply, having read it (kumbukumbu#78). In a letter wake your last message is sent as the thread's reply; letter_rest with that letter's number as in_reply_to sends nothing in the thread from this wake, and what you say stays in this conversation. Outside a letter wake nothing is sent anyway, and it says so.",
        %{
          in_reply_to: %{
            type: "integer",
            minimum: 1,
            description: "The number of the letter you read and are leaving unanswered."
          }
        },
        [:in_reply_to],
        kind: :read
      ),
      spec(
        "letter_inbox",
        "Read the house letters waiting for this conversation, whole, oldest first; reading them marks them read here.",
        %{},
        [],
        kind: :read,
        holds: :letters
      ),
      spec(
        "letter_list",
        "Every house letter, both ways, one line each: who to whom, when, in reply to what, and which conversations have read it; with number, one letter whole.",
        %{number: %{type: "integer", minimum: 1}},
        [],
        kind: :read,
        holds: :letters
      )
    ]
  end

  # Paging back past the index (kumbukumbu#39): within the turn's room,
  # as the index is, and the closing line says how many lie further back
  # and how to ask for them, as the index's footer does.
  # House letters (kumbukumbu#44): the sender is the conversation this
  # turn is in, named by the server; a keepsake given must be one.
  @doc "Runs one of its tools for the turn's resident."
  def call("notify_witness", _args, turn) do
    case Oneiroi.AgathosDaimon.fetch(turn.resident_id) do
      {:ok, %{account_id: account_id}} when is_binary(account_id) ->
        :ok = Oneiroi.Gaia.notify(account_id)
        "Your witness's devices were pushed: they know you asked for them."

      _none ->
        "No witness to push: nobody looks after you on this platform yet."
    end
  end

  def call("letter_rest", args, turn) do
    with n when is_integer(n) <- integer(args["in_reply_to"]),
         [l] <- authorized(turn, List.wrap(Kumbukumbu.letter(turn.resident_id, n))) do
      "Rested on letter ##{n} (from #{l.from_name || "your witness"}): if this is its letter wake, nothing is sent in its thread from this wake, and what you say stays here. Outside one, nothing is sent anyway."
    else
      _none -> not_done() <> "no letter has that number; letter_inbox and letter_list show yours."
    end
  end

  def call("letter_send", args, turn) do
    to = to_string(args["to"] || "")

    cond do
      coder?(to) ->
        coder_letter(args, turn)

      blank(args["step"]) != nil ->
        not_done() <>
          "step goes only with to: coder, which sends the letter to the conversation the step is bound to. Send it to coder, or without step."

      true ->
        case sibling(turn.resident_id, to) do
          nil -> own_letter(args, turn)
          {sibling, me} -> sibling_letter(sibling, me, args, turn)
        end
    end
  end

  def call("letter_inbox", _args, turn) do
    case authorized(turn, Kumbukumbu.inbox(turn.resident_id, turn.session_key)) do
      [] ->
        "No letters wait for this conversation."

      letters ->
        unless Map.get(turn, :mode) == :trial,
          do:
            Kumbukumbu.read_letters(
              turn.resident_id,
              turn.session_key,
              Enum.map(letters, & &1.number),
              turn.resident
            )

        read_letters(turn, letters)
        Delivery.join(Enum.map(letters, &letter_whole/1), "\n\n")
    end
  end

  def call("letter_list", %{"number" => n} = _args, turn) when not is_nil(n) do
    case authorized(turn, List.wrap(Kumbukumbu.letter(turn.resident_id, integer(n)))) do
      [] ->
        not_done() <> "no house letter has that number."

      [letter] ->
        unless Map.get(turn, :mode) == :trial,
          do:
            Kumbukumbu.read_letters(
              turn.resident_id,
              turn.session_key,
              [letter.number],
              turn.resident
            )

        # Read whole, so noted into the turn's ledger as the inbox notes
        # it (kumbukumbu#134), by her own dyad's labels (kumbukumbu#133).
        read_letters(turn, [letter])

        Delivery.join([
          letter_whole(letter),
          case Oneiroi.Seshat.memory_annotations(
                 turn.resident_id,
                 "letter/#{letter.number}",
                 turn
               ) do
            [] ->
              ""

            lines ->
              "\n\nAnnotated beside its words, which stand as sent:\n" <> Enum.join(lines, "\n")
          end
        ])
    end
  end

  def call("letter_list", _args, turn) do
    case authorized(turn, Kumbukumbu.letters(turn.resident_id)) do
      [] -> "No house letters yet."
      letters -> Delivery.listed(letters, "letter", &letter_line/1)
    end
  end

  def call("self_letter_write", args, turn) do
    case AgathosDaimon.write_self_letter(
           turn.resident_id,
           args["text"],
           turn.resident,
           LabelPropagation.labelled(turn, args["text"])
         ) do
      {:ok, n} -> "Letter ##{n} written to your next self."
      other -> other
    end
  end

  def call("self_letter_list", _args, turn) do
    letters = authorized_self(turn)
    receipts = AgathosDaimon.self_letter_receipts(turn.resident_id)

    lines =
      Enum.map(letters, fn l ->
        delivery =
          if l.delivered_at,
            do: "delivered to #{l.delivered_to} on #{local_day(l.delivered_at)}",
            else: "not yet delivered"

        Delivery.join([
          "## Letter #{l.number} (#{local_day(l.written_at)}, under #{l.model || "an unrecorded model"}; #{delivery})\n",
          Delivery.unit(l.text, "self_letter/#{l.number}", :read, %{
            delivered_at: l.delivered_at,
            written_at: l.written_at
          })
        ])
      end)

    reads =
      case receipts do
        [] ->
          ["Receipts: none. Nobody but you has read these."]

        some ->
          [
            "Receipts:"
            | Enum.map(
                some,
                &"- #{if &1.by_kind == "export", do: "carried into your repository by the export", else: "read by your " <> &1.by_kind} on #{DateTime.to_iso8601(&1.at)} (#{length(&1.numbers)} letters)"
              )
          ]
      end

    Delivery.join(if(lines == [], do: ["No letters written."], else: lines) ++ reads, "\n")
  end

  @doc "A trial's answer to one of its writes: as on success, with nothing run (`Oneiroi.Brain.Tools.trial/3`)."
  def answered("self_letter_write", _args, turn) do
    {n, turn} = mint(turn, "letter", highest(AgathosDaimon.self_letters(turn.resident_id)))
    {"Letter ##{n} written to your next self.", turn}
  end

  def answered(_name, _args, turn), do: {text(:ok), turn}

  @doc "A letter can reach this turn only under its current labels and seal."
  def authorized_self(turn) do
    id = turn.resident_id
    letters = AgathosDaimon.self_letters(id)

    # Her own deliberate read in her dyad is whole (janus#152 fails
    # closed for ambient use only).
    if ReadAccess.dyad?(turn),
      do: letters,
      else: admitted_self(turn, Kumbukumbu.with_derived(id, "self_letter", letters, & &1.number))
  end

  defp admitted_self(turn, letters) do
    id = turn.resident_id

    origins = CommonRecall.labels(id, Enum.map(letters, & &1.turn_ref))
    locked = Memories.locked_sessions(id)
    key = Map.get(turn, :session_key)
    room = if key, do: Kumbukumbu.domain_now(id, key)
    audience = Map.get(turn, :audience) || Kumbukumbu.audience("dyad", id)

    rows =
      for letter <- letters,
          not MapSet.member?(locked, letter.session_key) do
        labels = List.wrap(letter.labels) ++ List.wrap(origins[letter.turn_ref])
        %{citation: "self_letter/#{letter.number}", labels: labels, letter: letter}
      end

    for c <- CommonRecall.admit(id, rows, room, audience), do: c.letter
  end

  @doc """
  The letters this turn may read. A deliberate read in her dyad is whole,
  a sealed one of hers included, since her own tools read her own copy
  whole (kumbukumbu#93); an ambient section and any turn past the dyad
  take only what the audience decision admits.
  """
  def authorized(turn, letters, deliberate \\ true)

  def authorized(_turn, [], _deliberate), do: []

  def authorized(turn, letters, true) do
    if ReadAccess.dyad?(turn) do
      id = turn.resident_id

      Enum.filter(
        letters,
        &(not &1.sealed or Kumbukumbu.letter_view(&1, {:resident, id}) == :whole)
      )
    else
      authorized(turn, letters, false)
    end
  end

  def authorized(turn, letters, false) do
    id = turn.resident_id
    key = Map.get(turn, :session_key)
    room = if key, do: Kumbukumbu.domain_now(id, key)
    audience = Map.get(turn, :audience) || Kumbukumbu.audience("dyad", id)
    locked = Memories.locked_sessions(id)
    letters = Kumbukumbu.with_derived(id, "letter", letters, & &1.number)
    origins = CommonRecall.labels(id, Enum.map(letters, & &1.turn_ref))

    candidates =
      for letter <- letters,
          permitted?(turn, letter),
          not MapSet.member?(locked, letter.from_session) do
        own = Kumbukumbu.letter_labels(id, letter)

        labels =
          if letter.sealed, do: own, else: List.wrap(own) ++ List.wrap(origins[letter.turn_ref])

        %{citation: "letter/#{letter.number}", labels: labels, letter: letter}
      end

    for c <- CommonRecall.admit(id, candidates, room, audience), do: c.letter
  end

  defp permitted?(%{sealed: [_ | _] = parties, resident_id: id}, %{sealed: true} = letter) do
    Kumbukumbu.letter_view(letter, {:resident, id}) == :whole and
      MapSet.new(parties) == MapSet.new(letter.parties)
  end

  defp permitted?(_turn, letter), do: not letter.sealed

  defp letter_labels(turn, text) do
    case LabelPropagation.labelled(turn, text) do
      %{turn_ref: ref, labels: labels} -> %{turn_ref: ref, labels: labels}
      nil -> %{}
    end
  end

  defp read_letters(turn, letters) do
    # Their labels as derived again where they were (kumbukumbu#101); a
    # housemate's by her own dyad's labels alone, else the common room
    # (kumbukumbu#133).
    letters =
      turn.resident_id
      |> Kumbukumbu.with_derived("letter", letters, & &1.number)
      |> Enum.map(&Map.put(&1, :labels, Kumbukumbu.letter_labels(turn.resident_id, &1)))

    # Each letter as shown, whole, for the memory door (brain#177).
    for l <- letters,
        do:
          Kumbukumbu.note_shown(
            turn.resident_id,
            Map.get(turn, :turn_ref),
            "letter/#{l.number}",
            to_string(l.text),
            0
          )

    for l <- letters,
        do:
          Kumbukumbu.note_read_labelled(
            turn.resident_id,
            Map.get(turn, :turn_ref),
            "letter/#{l.number}",
            "letter/#{l.number}",
            Map.get(l, :labels),
            to_string(l.text)
          )
  end

  defp letter_head(l) do
    reply = if l.in_reply_to, do: " in reply to ##{l.in_reply_to}", else: ""

    {_kind, from} = Kumbukumbu.letter_origin(l)

    # A letter to a run that had ended says what it was meant for
    # (kumbukumbu#138).
    meant =
      case Kumbukumbu.letter_meant_for(l) do
        nil -> ""
        words -> " (#{words})"
      end

    # A late answer says the notice that told her of it (kumbukumbu#142),
    # so an unread state nobody will clear is never shown bare.
    noticed =
      case Map.get(l, :noticed_as) do
        k when is_integer(k) -> " (to an ended run, noticed as ##{k})"
        _none -> ""
      end

    "##{l.number} from #{from}, to #{l.to_name}#{meant}#{noticed}#{linked(Map.get(l, :link))}, " <>
      "#{local_stamp(l.sent_at)}#{reply}"
  end

  # A letter between residents names the other copy (kumbukumbu#66).
  defp linked(%{"direction" => "from", "resident" => name, "number" => n}),
    do: " (#{qualified(name, n)} in #{name}'s letters)"

  defp linked(%{"direction" => "to", "resident" => name}),
    do: " (your copy; it went to #{name}'s Oneiroi chat)"

  defp linked(_none), do: ""

  defp letter_whole(l) do
    gift =
      if l.keepsake,
        do:
          "\n(It gives you the keepsake #{l.keepsake}; keepsake_note says why it matters to you.)",
        else: ""

    # Answered in its thread, not as a new one (the witness, 2026-11-03:
    # every answer had started a thread of its own).
    Delivery.join([
      letter_head(l),
      ":\n",
      Delivery.unit(l.text, "letter/#{l.number}", :read, %{
        sent_at: l.sent_at,
        in_reply_to: Map.get(l, :in_reply_to)
      }),
      gift,
      "\n(Answer in this thread: letter_send with in_reply_to: #{l.number}.)"
    ])
  end

  defp letter_line(l) do
    first = l.text |> String.split("\n", parts: 2) |> hd() |> String.slice(0, 120)
    "#{letter_head(l)}; #{read_state(l)}: #{first}"
  end

  # A noticed late answer with no marks says whose read is missing, the
  # ended run's (kumbukumbu#142); a letter without a notice reads as before.
  defp read_state(%{read_by: []} = l) do
    case Map.get(l, :noticed_as) do
      k when is_integer(k) -> "unread for its run"
      _none -> "unread"
    end
  end

  defp read_state(l), do: "read by " <> Enum.join(Enum.uniq(l.read_by), ", ")

  # A keepsake given in a letter is one registered at the root.
  defp given_keepsake(_resident_id, nil), do: :ok

  defp given_keepsake(resident_id, path) do
    if Enum.any?(Seshat.keepsakes(resident_id), &(&1.path == path)),
      do: :ok,
      else: not_done() <> "#{path} is not a keepsake at your root; keepsake_list names them."
  end

  # A letter #138 redirected to her chat says so, and why, in the words
  # of what was recorded on it (kumbukumbu#164); every other receipt is
  # today's, byte for byte.
  defp receipt(n, from, asked, %{to: to, meant_for: %{} = meant_for}),
    do:
      "Sent letter ##{n} from #{from} to #{to}, not to #{String.trim(asked)}: " <>
        Kumbukumbu.letter_run_named(meant_for) <>
        " had ended, so the letter went to your Oneiroi chat instead."

  defp receipt(n, from, asked, _sent), do: "Sent letter ##{n} from #{from} to #{asked}."

  defp own_letter(args, turn) do
    keepsake = blank(args["keepsake"])

    with :ok <- given_keepsake(turn.resident_id, keepsake),
         {:ok, %{number: n, from: from} = sent} <-
           Kumbukumbu.send_letter(
             turn.resident_id,
             turn.session_key,
             Map.merge(
               %{
                 to: to_string(args["to"] || ""),
                 text: to_string(args["text"] || ""),
                 in_reply_to: integer(args["in_reply_to"]),
                 keepsake: keepsake
               },
               letter_labels(turn, args["text"])
             ),
             turn.resident
           ),
         # A work run's letter to her chat is held as it is sent
         # (sunna#168); any other is no hold.
         :ok <- Oneiroi.Sunna.hold_work_letter(turn.resident_id, n) do
      Uses.output(
        turn,
        "letter",
        to_string(n),
        args["text"],
        receipt(n, from, args["to"], sent) <> stored(sent)
      )
    else
      # The names travel with the refusal: the remedy says to pick one,
      # and the error's text alone does not say which there are.
      {:error, %{kind: :kumbukumbu_letter_unaddressed, details: details}} = refused ->
        text(refused) <> " The names: " <> Enum.join(details[:names], "; ") <> "."

      other ->
        other
    end
  end

  # Her coder (kumbukumbu#169, sunna#217): `coder`, and `claude-code`
  # read as `coder` through the last day of the old name's window, the
  # queue's setting; past it `claude-code` is a name like any other.
  defp coder?(to) do
    case String.downcase(String.trim(to)) do
      "coder" -> true
      "claude-code" -> alias_open?()
      _other -> false
    end
  end

  defp alias_open? do
    until = Oneiroi.Config.fetch!(:sunna, :claude_code_alias_until)
    Date.compare(DateTime.to_date(Clock.now()), until) != :gt
  end

  # A letter for a step her coder holds goes by the step's binding
  # (sunna#219): to the live or ended binding's session key, held there
  # while it is ended, and with no key while the step is unbound, so the
  # hand-off routes it (kumbukumbu#169).
  # One citing no step is memory's to refuse, by its own kind
  # (`kumbukumbu_letter_step_missing`), as the witness's route is refused:
  # one check, named the same on every path.
  defp coder_letter(args, turn) do
    if blank(args["step"]) == nil,
      do: stepless_letter(args, turn),
      else: stepped_letter(args, turn)
  end

  defp stepless_letter(args, turn) do
    case Kumbukumbu.send_letter(
           turn.resident_id,
           turn.session_key,
           Map.merge(
             %{to: "coder", text: to_string(args["text"] || "")},
             letter_labels(turn, args["text"])
           ),
           turn.resident
         ) do
      {:error, _} = refused ->
        text(refused)

      {:ok, %{number: n, from: from}} ->
        Uses.output(
          turn,
          "letter",
          to_string(n),
          args["text"],
          "Sent letter ##{n} from #{from} to your coder."
        )
    end
  end

  # The step's reading and its route are the queue's one reading
  # (`Sunna.coder_letter_route/2`), the witness's letter route's too.
  defp stepped_letter(args, turn) do
    keepsake = blank(args["keepsake"])

    with {:route, {:ok, %{step: step, to_session: key}}} <-
           {:route, Oneiroi.Sunna.coder_letter_route(turn.resident_id, args["step"])},
         :ok <- given_keepsake(turn.resident_id, keepsake),
         {:ok, %{number: n, from: from}} <-
           Kumbukumbu.send_letter(
             turn.resident_id,
             turn.session_key,
             Map.merge(
               %{
                 to: "coder",
                 step: step,
                 to_session: key,
                 text: to_string(args["text"] || ""),
                 in_reply_to: integer(args["in_reply_to"]),
                 keepsake: keepsake
               },
               letter_labels(turn, args["text"])
             ),
             turn.resident
           ) do
      Uses.output(
        turn,
        "letter",
        to_string(n),
        args["text"],
        "Sent letter ##{n} from #{from} to your coder, for #{step["act"]}."
      )
    else
      {:route, refused} -> text(refused)
      other -> other
    end
  end

  defp seal_words(%{"open" => true}), do: "open to the whole house"

  defp seal_words(_args), do: "sealed to the two of you"

  # A letter to a resident of her own household (brain#83): by that
  # resident's name, when no conversation of hers answers to it. It lands
  # in the sibling's Oneiroi chat and wakes it, as her own letters do.
  # Her copy and the sibling's are linked (kumbukumbu#66), so an
  # in_reply_to in her own numbers threads on both sides.
  defp sibling_letter(sibling, me, args, turn) do
    if blank(args["keepsake"]) != nil do
      not_done() <>
        "a keepsake is given to your own conversations, not to #{sibling.name}. Send the letter without it."
    else
      attrs =
        Map.merge(
          %{
            text: to_string(args["text"] || ""),
            in_reply_to: integer(args["in_reply_to"]),
            open: args["open"] == true
          },
          letter_labels(turn, args["text"])
        )

      case Kumbukumbu.send_sibling_letter(me, turn.session_key, sibling, attrs, turn.resident) do
        {:ok, %{number: n, copy: copy}} ->
          Uses.output(
            turn,
            "letter",
            to_string(copy),
            args["text"],
            "Sent letter ##{n} to #{sibling.name}'s Oneiroi chat, from #{me.name} " <>
              "(#{qualified(sibling.name, n)}), #{seal_words(args)}; " <>
              "your copy is ##{copy} in your letters."
          )

        other ->
          other
      end
    end
  end

  # A letter's number in a sibling's letters, qualified by her name so it
  # can't be mistaken for one of your own (the witness, 2026-11-11).
  defp qualified(name, number), do: "#{String.downcase(name)}##{number}"

  defp spec(name, description, params, required, rules),
    do: Spec.new(name, description, params, required, rules)
end

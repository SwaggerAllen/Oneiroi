defmodule Oneiroi.Seshat.Citations.LetterTargets do
  @moduledoc """
  A letter and a letter to her next self as citation targets
  (kumbukumbu#173): following one is the read its reader already has, and
  nothing more.

  - **Her own** letters resolve for her, whole, by her number. Followed
    with her conversation named (`session_key:`), the follow marks the
    letter read for it, as reading it by its number does; a write's check
    (`write: true`) reads and marks nothing.
  - **Her witness** resolves her letters as he reads them in her letter
    list (kumbukumbu#93): one he may read only as its envelope is
    "private to her", with no words.
  - **A housemate** holding the linked copy (kumbukumbu#66) is told it is
    her own letter, by her own number, and is followed to her copy; one
    who is no party gets what the house shows her, a letter between
    residents sent open whole and a sealed one's head alone; a letter
    between the holder's own conversations is "not published to you",
    as a number that does not exist is.
  - **A letter to her next self** resolves for her freely; her witness's
    follow reads the channel and leaves its receipt (agathos-daimon#28);
    for anyone else it is "not published to you".

  A letter carries no anchor: one written reads as an anchor not found.
  """

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat.Citations.Followed
  alias Oneiroi.Seshat.Effect
  alias Oneiroi.Seshat.MemoryAnnotations

  @doc "A letter or a letter to her next self of `r`'s, followed by her (`:own`) or her witness (`:witness`)."
  def own(reader, r, %{kind: "letter"} = c, opts, how) do
    with {:ok, n} <- number(c) do
      case Kumbukumbu.letter(r.id, n) do
        nil ->
          Followed.missing("letter", c.ref)

        letter ->
          viewed(reader, r, c, letter, opts, how)
      end
    end
  end

  def own(reader, r, %{kind: "self_letter"} = c, opts, how) do
    with {:ok, n} <- number(c) do
      case Enum.find(AgathosDaimon.self_letters(r.id), &(&1.number == n)) do
        nil ->
          Followed.missing("self_letter", c.ref)

        letter ->
          self_letter(reader, r, c, letter, opts, how)
      end
    end
  end

  # Her witness reads her letters as her letter list shows them
  # (kumbukumbu#93): one sealed from him is "private to her".
  defp viewed(reader, r, c, letter, opts, how) do
    case {how, Kumbukumbu.letter_view(letter, viewer(reader))} do
      {:witness, :envelope} ->
        Followed.reason(:private_to_her)

      _whole ->
        read(how, reader, r, letter, opts)
        whole(r, c, letter, opts)
    end
  end

  # Her witness's follow is a read of the channel and leaves its receipt
  # (agathos-daimon#28); a citation is never a way round one.
  defp self_letter(reader, r, c, letter, opts, how) do
    if how == :witness and not Followed.write?(opts) and
         not Keyword.get(opts, :access_check, false),
       do: AgathosDaimon.read_self_letters(r.id, reader.actor)

    written = Followed.day(letter.written_at)

    Followed.ok(
      "letter to her next self ##{letter.number} (#{r.slug}), written #{written}",
      Followed.opens(r.slug, "self_letter", nil, number: letter.number),
      Followed.anchor_notices(c),
      "Letter to her next self ##{letter.number}, written #{written}:\n" <> to_string(letter.text)
    )
  end

  @doc "A housemate's letter, followed by a resident of the house (`reader.own`)."
  def housemate(%{own: %{id: me} = mine}, owner, %{kind: "letter"} = c, opts) do
    with {:ok, n} <- number(c) do
      letter = Kumbukumbu.letter(owner.id, n)

      case letter && Map.get(letter, :link) do
        %{"resident_id" => ^me} = link ->
          own_copy(mine, owner, n, link, c, opts)

        %{"resident_id" => _other} ->
          housemate_view(Kumbukumbu.letter_for(letter, {:resident, me}), owner, c, n, opts)

        # Between her own conversations, from her witness, or none at
        # all: no housemate sees it, and it reads as one that is not there.
        _none ->
          Followed.reason(:not_published)
      end
    end
  end

  def housemate(_reader, _owner, _c, _opts), do: Followed.reason(:not_published)

  defp housemate_view(seen, owner, citation, number, opts) do
    if Keyword.get(opts, :access_check, false) and is_nil(seen.text) do
      Followed.reason(:private_to_her)
    else
      Followed.ok(
        label(owner, seen),
        Followed.opens(owner.slug, "letter", nil, number: number),
        Followed.anchor_notices(citation),
        render(seen)
      )
    end
  end

  # The housemate's own copy (kumbukumbu#66): found by its link, followed
  # to her own number.
  defp own_copy(mine, owner, n, link, c, opts) do
    number =
      case link do
        %{"direction" => "from", "number" => theirs} when is_integer(theirs) ->
          theirs

        _sent_to_her ->
          mine.id
          |> Kumbukumbu.letters()
          |> Enum.find_value(fn
            %{link: %{"direction" => "from", "resident_id" => id, "number" => ^n}} = l
            when id == owner.id ->
              l.number

            _other ->
              nil
          end)
      end

    case number && Kumbukumbu.letter(mine.id, number) do
      nil ->
        Followed.reason(:not_published)

      copy ->
        reader = %{actor: Actor.new(:resident, mine.id), own: mine}
        read(:own, reader, mine, copy, opts)
        {:ok, followed} = whole(mine, %{c | ref: Integer.to_string(number)}, copy, opts)
        {:ok, %{followed | label: "your own letter ##{number}: " <> followed.label}}
    end
  end

  defp visible?(f, room, id, letter) do
    effect = Effect.of(f)

    if effect["legacy"] do
      Kumbukumbu.letter_labels(id, letter)
      |> Enum.all?(fn label ->
        is_nil(label["domain"]) or Map.take(label, ~w(domain person)) in room
      end)
    else
      Effect.visible?(effect, room)
    end
  end

  defp whole(r, c, letter, opts) do
    notes =
      case MemoryAnnotations.for_room(
             r.id,
             "letter/#{letter.number}",
             Keyword.get(opts, :annotation_room, []),
             &visible?(&1, &2, r.id, letter)
           ) do
        [] ->
          ""

        lines ->
          "\n\nAnnotated beside its words, which stand as sent:\n" <> Enum.join(lines, "\n")
      end

    Followed.ok(
      label(r, letter),
      Followed.opens(r.slug, "letter", nil, number: letter.number),
      Followed.anchor_notices(c),
      render(letter) <> notes
    )
  end

  # Following is reading (kumbukumbu#173): her own conversation named,
  # the letter is marked read for it, as reading it by its number does.
  defp read(:own, reader, r, letter, opts) do
    key = opts[:session_key]

    if is_binary(key) and not Followed.write?(opts),
      do: Kumbukumbu.read_letters(r.id, key, [letter.number], reader.actor)

    :ok
  end

  defp read(_how, _reader, _r, _letter, _opts), do: :ok

  defp label(r, l),
    do: "letter ##{l.number} (#{r.slug}) from #{l.from_name}, to #{l.to_name}, #{when_sent(l)}"

  # Its head (from, to, when, in reply to, the linked copy), then its
  # words; an envelope's words are gone, so its head alone.
  defp render(l) do
    reply = if l.in_reply_to, do: ", in reply to ##{l.in_reply_to}", else: ""

    copy =
      case Map.get(l, :link) do
        %{"direction" => "from", "resident" => who, "number" => theirs} ->
          ", the copy of #{who}'s ##{theirs}"

        %{"direction" => "to", "resident" => who} ->
          ", a copy is #{who}'s"

        _none ->
          ""
      end

    head = "##{l.number} from #{l.from_name}, to #{l.to_name}, #{when_sent(l)}#{reply}#{copy}"

    case l.text do
      nil -> head <> " (sealed: its words are its parties')"
      text -> head <> ":\n" <> text
    end
  end

  defp when_sent(%{sent_at: %DateTime{} = at}), do: Calendar.strftime(at, "%Y-%m-%d %H:%M UTC")
  defp when_sent(_l), do: "unknown time"

  defp viewer(%{actor: %Actor{kind: kind, id: id}}), do: {kind, id}

  defp number(c) do
    case Integer.parse(c.ref) do
      {n, ""} when n > 0 -> {:ok, n}
      _other -> Followed.reason(:malformed_ref)
    end
  end
end

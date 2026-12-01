defmodule Oneiroi.Brain.Tools.Common do
  @moduledoc """
  What more than one family of the brain's tools uses (brain#136): the
  answer as text, the arguments read, her zone's times, and the lines
  several tools print.
  """

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.AgathosDaimon.Local
  alias Oneiroi.Brain.LabelPropagation
  alias Oneiroi.Brain.Page
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat

  @zone_key {:brain_tools, :zone}

  @not_done "Not done: "

  # The audiences a policy can filter for (kumbukumbu#92): the dyad and
  # her own conversations are hers, so nothing is filtered for them.
  @by_id ~w(workspace correspondent processor)
  # ---- taint on read (kumbukumbu#84) ----
  #
  # Reading a derived artifact brings the context that wrote it into this
  # turn: its kept labels join the turn's ledger, with its words for a
  # disclosure judge. One kept no labels (written before they were kept)
  # is unclassified, never inferred.

  # The labels an artifact keeps (kumbukumbu#112): its writing turn's
  # domain, what its words cite, and what the turn's feedback says it
  # used, never what merely sat in the turn's context; nil for a trial
  # or a call with no turn.
  def labelled(%{trial?: true}, _text), do: nil

  def labelled(turn, text) do
    key = Map.get(turn, :session_key)
    ref = Map.get(turn, :turn_ref)

    if is_binary(ref),
      do: %{
        session_key: key,
        turn_ref: ref,
        labels: LabelPropagation.written(turn.resident_id, key, ref, to_string(text || ""))
      }
  end

  def classified_words(path, domain),
    do:
      "Classified #{path} as #{domain || "the common room"}: a delivery of its words is decided by that domain from now on."

  def mint(turn, kind, current) do
    minted = Map.get(turn, :minted, %{})
    n = current + Map.get(minted, kind, 0) + 1
    {n, Map.put(turn, :minted, Map.update(minted, kind, 1, &(&1 + 1)))}
  end

  def highest(rows), do: rows |> Enum.map(& &1.number) |> Enum.max(&>=/2, fn -> 0 end)

  # The path as the library would store it, as written when it would not.
  def library_path(path) do
    case Seshat.Kinds.normalize(to_string(path || "")) do
      {:ok, normal} -> normal
      _refused -> to_string(path || "")
    end
  end

  def text(:ok), do: "Done."

  def text(text) when is_binary(text), do: text

  # Meaning and remedy as two sentences: joined by a space they read as
  # one, "a chain cannot fork replace the head of the chain" (fixture run
  # 41240586421, turn 12).
  # A refusal that can name what failed says it first (sunna#121): the
  # step, the document, what it lacks, before the rule it broke.
  def text({:error, %{meaning: meaning, remedy: remedy} = e}) do
    named =
      case e do
        %{details: details} when is_list(details) -> Keyword.get(details, :named)
        _none -> nil
      end

    lead =
      if is_binary(named),
        do: sentence(upcase_first(named)) <> " " <> sentence(upcase_first(meaning)),
        else: sentence(meaning)

    @not_done <> lead <> " " <> sentence(upcase_first(remedy))
  end

  def text({:error, reason}), do: @not_done <> "that did not work: #{inspect(reason)}"

  def sentence(text),
    do: if(String.ends_with?(text, [".", "?", "!"]), do: text, else: text <> ".")

  def upcase_first(<<first::utf8, rest::binary>>), do: String.upcase(<<first::utf8>>) <> rest

  def upcase_first(text), do: text

  # The movement a cite tool may carry (P34): the three fields as given,
  # the shape checked at the character layer's edge.
  def movement(args), do: Map.take(args, ~w(stance intention resume))

  def line_end(chunk, size) do
    case :binary.matches(chunk, "\n") do
      [] ->
        size

      found ->
        {at, 1} = List.last(found)
        stop = String.length(binary_part(chunk, 0, at + 1))
        if stop * 2 > size, do: stop, else: size
    end
  end

  def offset(nil), do: {:ok, 0}

  def offset(""), do: {:ok, 0}

  # An offset that is not one is refused with what was given (brain#135).
  def offset(from) do
    case integer(from) do
      n when is_integer(n) and n >= 0 -> {:ok, n}
      _other -> Page.bad_from(from)
    end
  end

  # A day the model names, or none; a day it misspells answers in words.
  def day(nil, _name), do: {:ok, nil}

  def day("", _name), do: {:ok, nil}

  def day(text, name) do
    case Date.from_iso8601(to_string(text)) do
      {:ok, date} -> {:ok, date}
      {:error, _reason} -> @not_done <> "#{name} is a day written YYYY-MM-DD."
    end
  end

  def integer(n) when is_integer(n), do: n

  def integer(s) when is_binary(s) do
    case Integer.parse(s) do
      {n, ""} -> n
      _other -> nil
    end
  end

  def integer(_other), do: nil

  # Whose words (kumbukumbu#96): hers, the other party's, or both.
  def whose_words(nil), do: {:ok, nil}

  def whose_words("mine"), do: {:ok, "assistant"}

  def whose_words("theirs"), do: {:ok, "user"}

  def whose_words(_other), do: {:refused, "whose is mine or theirs."}

  def own_slug(turn) do
    case AgathosDaimon.fetch(turn.resident_id) do
      {:ok, row} -> row.slug
      :error -> "resident"
    end
  end

  def integer_or(n, _default) when is_integer(n), do: n

  def integer_or(_other, default), do: default

  def blank(nil), do: nil

  def blank(text), do: if(String.trim(to_string(text)) == "", do: nil, else: to_string(text))

  def revision_line(r) do
    "Revision #{r.number} (#{r.kind}, #{r.state}, by the #{r.by_kind}) on #{r.target_kind}/#{r.target_id}: #{r.text} (#{r.note})"
  end

  # An audience she names (kumbukumbu#91, #92): any kind a policy can
  # filter for, resolved to its kind and id; the dyad and her own
  # conversations are hers and filter nothing. nil when it does not resolve.
  def named_audience("household", _to, turn) do
    case Oneiroi.Gaia.resident_household(turn.resident_id) do
      %{id: id} -> {"household", id}
      _none -> nil
    end
  end

  def named_audience("person", to, turn) do
    case sibling(turn.resident_id, to_string(to || "")) do
      {sibling, _me} -> {"person", "resident:" <> sibling.id}
      nil -> nil
    end
  end

  def named_audience("publication", to, _turn), do: {"publication", present(to) || "substack"}

  def named_audience("researcher", to, _turn), do: {"researcher", present(to) || "reader"}

  def named_audience(kind, to, _turn) when kind in @by_id do
    if id = present(to), do: {kind, id}
  end

  def named_audience(_kind, _to, _turn), do: nil

  def present(s) when is_binary(s), do: if(String.trim(s) == "", do: nil, else: String.trim(s))

  def present(_s), do: nil

  # Named and unresolved is refused, never read as hers (kumbukumbu#92).
  def oracle_audience(none, _to, _turn) when none in [nil, "", "none"], do: {:ok, nil}

  def oracle_audience(kind, to, turn) do
    case named_audience(kind, to, turn) do
      {kind, id} -> {:ok, %{"kind" => kind, "id" => id}}
      nil -> @not_done <> "no such audience: #{kind} #{to}. Nothing was dispatched."
    end
  end

  # A time as she reads it: in her schedule's zone with its abbreviation
  # (agathos-daimon#33), the zone `run/3` read for this call. A call made
  # without `run/3` (the trial's answers) reads UTC rather than guessing.
  def local_stamp(at), do: Local.stamp(Process.get(@zone_key, "Etc/UTC"), at)

  def local_day(at), do: Local.day(Process.get(@zone_key, "Etc/UTC"), at)

  def sibling(resident_id, to) do
    name = to |> String.trim() |> String.downcase()
    own = Enum.map(Kumbukumbu.letter_addresses(resident_id), &String.downcase/1)

    with false <- name == "" or name in own,
         %{members: members} <- Oneiroi.Gaia.resident_household(resident_id),
         %{} = me <- Enum.find(members, &resident?(&1, resident_id)),
         %{} = sibling <- Enum.find(members, &sibling?(&1, resident_id, name)),
         # One not yet in the house (agathos-daimon#51) gets no letter from it.
         false <- AgathosDaimon.held?(sibling.id) do
      {sibling, me}
    else
      _none -> nil
    end
  end

  def resident?(member, id), do: member.kind == "resident" and member.id == id

  def sibling?(member, id, name),
    do: member.kind == "resident" and member.id != id and String.downcase(member.name) == name

  # A citation of the turn named in `turn`, or of this one (brain#91: the
  # night passes cite the day's turns, not their own).
  def cited_turn(args, turn) do
    case args["turn"] do
      ref when is_binary(ref) and ref != "" -> ref
      _none -> turn.turn_ref
    end
  end

  # The witness's life, as a domain's person (kumbukumbu#72): his account.
  def witness_person(resident_id) do
    case Oneiroi.AgathosDaimon.fetch(resident_id) do
      {:ok, %{account_id: account}} when is_binary(account) -> "account:" <> account
      _none -> nil
    end
  end

  def whose_words("resident:" <> id, id), do: "your life"

  def whose_words("resident:" <> _other, _id), do: "another resident's life"

  def whose_words("account:" <> _account, _id), do: "the witness's life"

  def whose_words(_other, _id), do: "no one's named"

  # A tag's domain as she wrote it: a slug, or the common room.
  def tagged_domain(domain) do
    domain = domain |> to_string() |> String.trim()
    if domain in ["", "none", "common"], do: nil, else: domain
  end
end

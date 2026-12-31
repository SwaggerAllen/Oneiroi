defmodule Oneiroi.Brain.Toolkit.Common do
  @moduledoc """
  What more than one family of the brain's tools uses (brain#136): the
  answer as text, the arguments read, her zone's times, and the lines
  several tools print.
  """

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat

  import Oneiroi.Brain.Toolkit.Args

  @zone_key {:brain_tools, :zone}

  # The audiences a policy can filter for (kumbukumbu/domains#16): the dyad and
  # her own conversations are hers, so nothing is filtered for them.
  @by_id ~w(workspace correspondent processor)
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
    case Seshat.kind_normalize(to_string(path || "")) do
      {:ok, normal} -> normal
      _refused -> to_string(path || "")
    end
  end

  @doc """
  Each short form a write stored canonical (brain#180, seshat#148), and
  each citation that resolved with a notice (a section number several
  headings carry, seshat#171): a line after the write's answer for
  each, or nothing when there is neither. Takes the write's answer (its
  `rewrites`) or the rewrites themselves.
  """
  def stored(%{rewrites: rewrites}), do: stored(rewrites)

  def stored(entries) when is_list(entries) do
    {notices, rewrites} = Enum.split_with(entries, &is_binary(Map.get(&1, :notice)))
    canonical_line(rewrites) <> notices_line(notices)
  end

  def stored(_none), do: ""

  defp canonical_line([]), do: ""

  defp canonical_line(rewrites),
    do: " Stored canonical: " <> Enum.map_join(rewrites, "; ", &"#{&1.from} as #{&1.to}") <> "."

  defp notices_line([]), do: ""

  defp notices_line(notices),
    do:
      " Resolved with a notice: " <>
        Enum.map_join(notices, "; ", &"#{&1.to}: #{&1.notice}") <> "."

  @doc """
  When a pinned citation was opened as it stands and changed since its pin
  (brain#180): a sentence naming the pin and `pinned: true` as the way to
  the version that was cited. Nothing when it has not changed.
  """
  def pinned_since(notices, tool, asked) do
    case Enum.find(notices, &(&1.reason == :changed_since)) do
      %{pin: pin} when is_binary(pin) ->
        " It was pinned at #{pin} and has changed since; #{tool} with path: #{inspect(asked)} and pinned: true reads the version that was cited."

      _unchanged ->
        ""
    end
  end

  def text(:ok), do: "Done."

  def text(text) when is_binary(text), do: text

  # Meaning and remedy as two sentences: joined by a space they read as
  # one, "a chain cannot fork replace the head of the chain" (fixture run
  # 41240586421, turn 12).
  # A refusal that can name what failed says it first (sunna#121): the
  # step, the document, what it lacks, before the rule it broke. A named
  # part its check gives as the whole reason (`whole: true`) is said
  # alone: the kind's general rule after it would recite the rulebook
  # (brain/toolkit#2), then its remedy, where it carries one.
  def text({:error, %{meaning: meaning, remedy: remedy} = e}) do
    if recorded_late?(e),
      do: "Recorded: " <> sentence(meaning) <> remedied(remedy),
      else: refused_text(e, meaning, remedy)
  end

  def text({:error, reason}), do: not_done() <> "that did not work: #{inspect(reason)}"

  # A command recorded whose read copy had not caught up in time is no
  # refusal (brain/tools#21): its answer opens "Recorded:", never "Not done:".
  # Read off the cause, which every late kind keeps, or the kind's name.
  @doc false
  def recorded_late?(%{cause: :consistency_timeout}), do: true

  def recorded_late?(%{kind: kind}) when is_atom(kind),
    do: kind |> Atom.to_string() |> String.ends_with?("_recorded_late")

  def recorded_late?(_other), do: false

  defp refused_text(e, meaning, remedy) do
    details =
      case e do
        %{details: details} when is_list(details) -> details
        _none -> []
      end

    named = Keyword.get(details, :named)

    lead =
      cond do
        is_binary(named) and Keyword.get(details, :whole) == true ->
          sentence(upcase_first(named))

        is_binary(named) ->
          sentence(upcase_first(named)) <> " " <> sentence(upcase_first(meaning))

        true ->
          sentence(meaning)
      end

    not_done() <> lead <> remedied(remedy)
  end

  # A refusal whose reason already says what to do carries no remedy
  # (sunna/queue#45): nothing is said after it.
  defp remedied(nil), do: ""
  defp remedied(remedy), do: " " <> sentence(upcase_first(remedy))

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

  def revision_line(r) do
    "Revision #{r.number} (#{r.kind}, #{r.state}, by the #{r.by_kind}) on #{r.target_kind}/#{r.target_id}: #{r.text} (#{r.note})"
  end

  # An audience she names (kumbukumbu/domains#13): who a write reaches,
  # resolved to its kind and id. nil when it does not resolve.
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

  # Named and unresolved is refused, never read as hers (kumbukumbu/domains#16).
  def oracle_audience(none, _to, _turn) when none in [nil, "", "none"], do: {:ok, nil}

  # The dyad and her conversations are no audience (kumbukumbu/domains#13):
  # refused by name, never read as hers.
  def oracle_audience(kind, _to, _turn) when kind in ~w(dyad conversation),
    do:
      not_done() <>
        "#{kind} is no audience: nothing inside you and your witness's dyad is decided, so nothing is composed for it or checked against it. Name who the words are for: household, person, workspace, correspondent, publication, researcher or processor. Nothing was dispatched."

  def oracle_audience(kind, to, turn) do
    case named_audience(kind, to, turn) do
      {kind, id} -> {:ok, %{"kind" => kind, "id" => id}}
      nil -> not_done() <> "no such audience: #{kind} #{to}. Nothing was dispatched."
    end
  end

  # A time as she reads it: in her schedule's zone with its abbreviation
  # (agathos-daimon#33), the zone `run/3` read for this call. A call made
  # without `run/3` (the trial's answers) reads UTC rather than guessing.
  def local_stamp(at), do: AgathosDaimon.local_stamp(Process.get(@zone_key, "Etc/UTC"), at)

  def local_day(at), do: AgathosDaimon.local_day(Process.get(@zone_key, "Etc/UTC"), at)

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

defmodule OneiroiWeb.OutputCitations do
  @moduledoc """
  Renders citations beside a record after its own reader check has succeeded.
  Each citation then follows the same access rules as a direct read.
  """

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat

  @doc "Citations that the reader can open from the settled turn."
  @spec for_turn(Oneiroi.Actor.t(), String.t() | nil, String.t() | nil, String.t() | nil) ::
          [String.t()]
  def for_turn(reader, resident_id, turn_ref, session_key)
      when is_binary(resident_id) and is_binary(turn_ref) do
    case AgathosDaimon.fetch(resident_id) do
      {:ok, %{slug: slug}} ->
        for target <- Kumbukumbu.output_targets(resident_id, turn_ref, session_key),
            citation = "#{slug}:#{target}",
            match?({:ok, _}, Seshat.follow(reader, citation, access_check: true)),
            do: citation

      _absent ->
        []
    end
  end

  def for_turn(_reader, _resident_id, _turn_ref, _session_key), do: []

  @doc """
  Citations alongside each letter the reader may open, in the letters'
  order: what `for_turn/4` gives for the turn that wrote each (a
  housemate's copy, the turn that wrote her original), none for an
  envelope. One read per resident named, however many letters
  (the letter page once read a resident and a turn per letter).
  """
  @spec for_letters(Oneiroi.Actor.t(), String.t(), [map()]) :: [[String.t()]]
  def for_letters(reader, resident_id, letters) do
    originals = originals(letters)
    turns = Enum.map(letters, &letter_turn(&1, resident_id, originals))

    targets =
      turns
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()
      |> Enum.group_by(fn {id, _ref, _key} -> id end, fn {_id, ref, key} -> {ref, key} end)
      |> Map.new(fn {id, pairs} -> {id, resident_targets(id, pairs)} end)

    {citations, _followed} =
      Enum.map_reduce(turns, %{}, fn
        nil, followed ->
          {[], followed}

        {id, ref, key}, followed ->
          case Map.fetch!(targets, id) do
            {slug, by_turn} ->
              followable(reader, slug, Map.get(by_turn, {ref, key}, []), followed)

            nil ->
              {[], followed}
          end
      end)

    citations
  end

  # A housemate's copy cites the turn that wrote her original: each
  # housemate's originals read once, by number.
  defp originals(letters) do
    letters
    |> Enum.flat_map(fn
      %{text: text, link: %{"direction" => "from", "resident_id" => from, "number" => n}}
      when not is_nil(text) ->
        [{from, n}]

      _other ->
        []
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {from, numbers} ->
      {from, Kumbukumbu.letter_turns(from, Enum.uniq(numbers))}
    end)
  end

  defp letter_turn(%{text: nil}, _resident_id, _originals), do: nil

  defp letter_turn(
         %{link: %{"direction" => "from", "resident_id" => from, "number" => number}},
         _resident_id,
         originals
       ) do
    case originals |> Map.get(from, %{}) |> Map.get(number) do
      {ref, key} -> turn(from, ref, key)
      nil -> nil
    end
  end

  defp letter_turn(letter, resident_id, _originals),
    do: turn(resident_id, letter.turn_ref, letter.from_session)

  defp turn(id, ref, key) when is_binary(id) and is_binary(ref), do: {id, ref, key}
  defp turn(_id, _ref, _key), do: nil

  # A resident's slug and her turns' targets, or nil when she is gone.
  defp resident_targets(id, pairs) do
    case AgathosDaimon.fetch(id) do
      {:ok, %{slug: slug}} -> {slug, Kumbukumbu.outputs_targets(id, pairs)}
      _absent -> nil
    end
  end

  # Each citation followed once a page: the same reader, the same answer.
  defp followable(reader, slug, targets, followed) do
    Enum.flat_map_reduce(targets, followed, fn target, followed ->
      citation = "#{slug}:#{target}"

      opens =
        Map.get_lazy(followed, citation, fn ->
          match?({:ok, _}, Seshat.follow(reader, citation, access_check: true))
        end)

      {if(opens, do: [citation], else: []), Map.put(followed, citation, opens)}
    end)
  end

  @doc "Citations alongside the current version or pin of a document the reader may open."
  @spec for_document(Oneiroi.Actor.t(), String.t(), String.t(), String.t() | nil) :: [String.t()]
  def for_document(reader, resident_id, path, commit) do
    case Seshat.file_provenance(resident_id, path, commit) do
      {:ok, %{turn_ref: ref}} -> for_turn(reader, resident_id, ref, nil)
      _absent -> []
    end
  end

  @doc "Citations alongside house posts whose words the reader may see."
  @spec household(Oneiroi.Actor.t(), map()) :: map()
  def household(reader, %{kind: "thread", trunk: trunk, replies: replies} = thread) do
    %{
      thread
      | trunk: house_post(reader, trunk),
        replies: Enum.map(replies, &house_post(reader, &1))
    }
    |> Map.update(:doc, nil, &house_document(reader, &1))
  end

  def household(reader, doc), do: house_document(reader, doc)

  @doc "The posts and current attached document of a resident's own thread."
  @spec resident_thread(Oneiroi.Actor.t(), String.t(), map()) :: map()
  def resident_thread(reader, resident_id, %{trunk: trunk, replies: replies} = thread) do
    %{
      thread
      | trunk: house_post(reader, trunk),
        replies: Enum.map(replies, &house_post(reader, &1))
    }
    |> Map.update(:doc, nil, fn
      %{path: path, commit: commit} = doc ->
        Map.put(doc, :use_citations, for_document(reader, resident_id, path, commit))

      nil ->
        nil
    end)
  end

  @doc "The entries of a succession workspace thread already filtered for its readers."
  @spec succession_thread(Oneiroi.Actor.t(), map()) :: map()
  def succession_thread(reader, %{entries: _entries} = view),
    do:
      Map.update!(view, :entries, &Enum.map(&1, fn entry -> succession_entry(reader, entry) end))

  def succession_thread(_reader, view), do: view

  defp succession_entry(reader, %{party: "resident:" <> resident_id} = entry) do
    {ref, entry} = Map.pop(entry, :writing_turn)
    Map.put(entry, :use_citations, for_turn(reader, resident_id, ref, nil))
  end

  defp succession_entry(_reader, entry), do: Map.delete(entry, :writing_turn)

  defp house_document(_reader, nil), do: nil

  defp house_document(reader, doc) do
    {turn, doc} = Map.pop(doc, :writing_turn)

    citations =
      case turn do
        %{resident_id: id, ref: ref} -> for_turn(reader, id, ref, nil)
        nil -> []
      end

    Map.put(doc, :use_citations, citations)
  end

  defp house_post(
         reader,
         %{meta: %{"by_kind" => "resident", "by_id" => id, "written_in" => ref}} = post
       ) do
    post
    |> Map.update!(:meta, &Map.delete(&1, "written_in"))
    |> Map.put(:use_citations, for_turn(reader, id, ref, nil))
  end

  defp house_post(_reader, post), do: Map.put(post, :use_citations, [])
end

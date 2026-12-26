defmodule Oneiroi.Kumbukumbu.Edges.BookmarkCitations do
  @moduledoc "Authored bookmark occurrences and the changes that silence or restore them."

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu.Domains
  alias Oneiroi.Kumbukumbu.MemoryStore
  alias Oneiroi.Scope

  @doc "Captures authored occurrences and eligibility in the writing context."
  @spec authored(String.t(), map(), String.t() | nil) :: [map()]
  def authored(id, attrs, writer_session_key) do
    records = Config.fetch!(:kumbukumbu, :records)
    occurrences = attrs |> words() |> records.citation_occurrences()
    bind(occurrences, id, writer_session_key)
  end

  defp bind([], _id, _writer_session_key), do: []

  defp bind(raw_occurrences, id, writer_session_key) do
    {:ok, %{slug: slug}} = AgathosDaimon.fetch(id)
    current = Domains.rooms_current(id, writer_session_key)
    server = Config.fetch!(:apsu, :server_name)

    occurrences =
      Enum.with_index(raw_occurrences, 1)
      |> Enum.map(fn {occurrence, ordinal} -> describe(occurrence, ordinal, slug, server) end)

    targets = for %{"target" => number} <- occurrences, is_integer(number), do: number

    books =
      Scope.resident(id, fn ->
        targets
        |> MemoryStore.readable_citation_bookmarks(writer_session_key)
        |> Enum.map(&MemoryStore.bookmark/1)
        |> Enum.reject(&is_nil/1)
      end)

    readable =
      id
      |> Domains.rooms_attach(books)
      |> Enum.filter(&Domains.rooms_in_domain?(&1.domain_key, current))
      |> MapSet.new(& &1.number)

    Enum.map(occurrences, fn occurrence ->
      Map.update!(occurrence, "bound", &(&1 and MapSet.member?(readable, occurrence["target"])))
    end)
  end

  @doc "Resolves a control's selection by occurrence number or canonical bookmark identity."
  def selector(_id, ordinal) when is_integer(ordinal) and ordinal > 0,
    do: {:ok, %{ordinal: ordinal}}

  def selector(id, citation) when is_binary(citation) do
    records = Config.fetch!(:kumbukumbu, :records)
    server = Config.fetch!(:apsu, :server_name)

    with [%{string: ^citation} = occurrence] <- records.citation_occurrences(citation),
         {:ok, %{slug: slug}} <- AgathosDaimon.fetch(id),
         number when is_integer(number) <- bookmark_number(occurrence, slug, server) do
      {:ok, %{target: number}}
    else
      _invalid -> :unknown
    end
  end

  def selector(_id, _invalid), do: :unknown

  @doc "Restores the external occurrence shape after an event is decoded."
  @spec normalize([map()] | nil) :: [map()] | nil
  def normalize(nil), do: nil

  def normalize(occurrences) do
    Enum.map(occurrences, &Map.new(&1, fn {key, value} -> {to_string(key), value} end))
  end

  @doc "Applies the selected revocation or restoration to the occurrences that can change."
  @spec change([map()], map(), boolean(), DateTime.t(), String.t() | nil) ::
          {[map()], boolean()}
  def change(occurrences, selector, revoke?, at, note) do
    date = DateTime.to_iso8601(at)

    Enum.map_reduce(occurrences, false, fn occurrence, changed ->
      if controllable?(occurrence) and matches?(occurrence, selector) and
           occurrence["revoked"] != revoke? do
        {
          Map.merge(occurrence, %{
            "revoked" => revoke?,
            "revoked_at" => if(revoke?, do: date),
            "revocation_note" => if(revoke?, do: note)
          }),
          true
        }
      else
        {occurrence, changed}
      end
    end)
  end

  @doc "Whether the selector names a bound or score-contributing occurrence."
  @spec selectable?([map()], map()) :: boolean()
  def selectable?(occurrences, selector),
    do: Enum.any?(occurrences, &(controllable?(&1) and matches?(&1, selector)))

  defp controllable?(occurrence), do: occurrence["bound"] or scores?(occurrence)

  defp scores?(%{"target" => target}), do: is_integer(target)

  defp matches?(occurrence, %{ordinal: ordinal}), do: occurrence["ordinal"] == ordinal
  defp matches?(occurrence, %{target: target}), do: occurrence["target"] == target

  @doc "The active authored bookmark targets contributing to the existing citation score."
  @spec scored([map()]) :: [pos_integer()]
  def scored(occurrences) do
    for %{"target" => number, "revoked" => false} = occurrence <- normalize(occurrences),
        scores?(occurrence),
        do: number
  end

  defp describe(occurrence, ordinal, slug, server) do
    %{
      "ordinal" => ordinal,
      "kind" => occurrence.kind,
      "citation" => occurrence.string,
      "target" => bookmark_number(occurrence, slug, server),
      "pin" => occurrence.pin,
      "bound" => is_nil(occurrence.malformed),
      "revoked" => false
    }
  end

  defp bookmark_number(
         %{scope: slug, kind: "bookmark", ref: ref, server: named, malformed: nil},
         slug,
         server
       )
       when is_nil(named) or named == server do
    case Integer.parse(ref) do
      {n, ""} when n > 0 -> n
      _other -> nil
    end
  end

  defp bookmark_number(_occurrence, _slug, _server), do: nil

  defp words(attrs),
    do: [attrs[:line], attrs[:summary]] |> Enum.filter(&is_binary/1) |> Enum.join("\n")
end

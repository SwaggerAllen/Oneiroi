defmodule Oneiroi.Kumbukumbu.Edges.BookmarkCitations do
  @moduledoc "Authored bookmark occurrences and the changes that silence or restore them."

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu.Domains
  alias Oneiroi.Kumbukumbu.MemoryStore
  alias Oneiroi.Scope

  @doc """
  Captures authored occurrences and eligibility in the writing context
  (seshat#173): an occurrence of one of her bookmarks is bound for
  following when its writer could open the bookmark there; one of any
  other record of hers, when `opens`, given each such record's target
  (`<kind>/<id>`, at its pin where it names one), answers it among those
  she could open in that context. Every other occurrence is unbound.
  """
  @spec authored(String.t(), map(), String.t() | nil, ([String.t()] -> Enumerable.t())) ::
          [map()]
  def authored(id, attrs, writer_session_key, opens) when is_function(opens, 1) do
    records = Config.fetch!(:kumbukumbu, :records)
    occurrences = attrs |> words() |> records.citation_occurrences()
    bind(occurrences, id, writer_session_key, opens)
  end

  defp bind([], _id, _writer_session_key, _opens), do: []

  defp bind(raw_occurrences, id, writer_session_key, opens) do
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

    doors = for %{"record" => record} = o <- occurrences, is_binary(record), do: door(o)

    opened =
      if doors == [], do: MapSet.new(), else: doors |> Enum.uniq() |> opens.() |> MapSet.new()

    Enum.map(occurrences, fn occurrence ->
      Map.update!(occurrence, "bound", &(&1 and openable?(occurrence, readable, opened)))
    end)
  end

  defp openable?(%{"target" => number}, readable, _opened) when is_integer(number),
    do: MapSet.member?(readable, number)

  defp openable?(%{"record" => record} = occurrence, _readable, opened) when is_binary(record),
    do: MapSet.member?(opened, door(occurrence))

  defp openable?(_occurrence, _readable, _opened), do: false

  # What she opens for a record's occurrence: the record, at its pin
  # where the occurrence names one (seshat#173).
  defp door(%{"record" => record, "pin" => pin}) when is_binary(pin), do: record <> "@" <> pin
  defp door(%{"record" => record}), do: record

  @doc """
  Resolves a control's selection by occurrence number or canonical
  identity: a bookmark's number, or another record of hers by its
  target (`<kind>/<id>`).
  """
  def selector(_id, ordinal) when is_integer(ordinal) and ordinal > 0,
    do: {:ok, %{ordinal: ordinal}}

  def selector(id, citation) when is_binary(citation) do
    records = Config.fetch!(:kumbukumbu, :records)
    server = Config.fetch!(:apsu, :server_name)

    with [%{string: ^citation} = occurrence] <- records.citation_occurrences(citation),
         {:ok, %{slug: slug}} <- AgathosDaimon.fetch(id),
         selection when is_map(selection) <- selection(occurrence, slug, server) do
      {:ok, selection}
    else
      _invalid -> :unknown
    end
  end

  def selector(_id, _invalid), do: :unknown

  defp selection(occurrence, slug, server) do
    case {bookmark_number(occurrence, slug, server), record(occurrence, slug, server)} do
      {number, _record} when is_integer(number) -> %{target: number}
      {nil, record} when is_binary(record) -> %{record: record}
      _neither -> nil
    end
  end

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
  defp matches?(occurrence, %{record: record}), do: occurrence["record"] == record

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
      "record" => record(occurrence, slug, server),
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

  # Another record of hers, named as a target (`<kind>/<id>`, no slug,
  # pin or anchor; a document by its path without `.md`), the identity
  # an occurrence of it is bound and controlled by.
  defp record(
         %{scope: slug, kind: kind, ref: ref, server: named, malformed: nil},
         slug,
         server
       )
       when kind != "bookmark" and is_binary(kind) and is_binary(ref) and
              (is_nil(named) or named == server) do
    case ref |> String.split("#") |> hd() |> String.replace_suffix(".md", "") do
      "" -> nil
      id -> kind <> "/" <> id
    end
  end

  defp record(_occurrence, _slug, _server), do: nil

  defp words(attrs),
    do: [attrs[:line], attrs[:summary]] |> Enum.filter(&is_binary/1) |> Enum.join("\n")
end

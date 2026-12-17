defmodule Oneiroi.Kumbukumbu.BookmarkCitations do
  @moduledoc "Authored bookmark occurrences and the changes that silence or restore them."

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu.Domains
  alias Oneiroi.Kumbukumbu.Store
  alias Oneiroi.Ref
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
    current = Domains.current(id, writer_session_key)
    occurrences = Enum.map(raw_occurrences, &describe(&1, slug))
    targets = for %{"target" => number} <- occurrences, is_integer(number), do: number

    books =
      Scope.resident(id, fn ->
        targets
        |> Store.readable_citation_bookmarks(writer_session_key)
        |> Enum.map(&Store.bookmark/1)
        |> Enum.reject(&is_nil/1)
      end)

    readable =
      id
      |> Domains.attach(books)
      |> Enum.filter(&Domains.in_domain?(&1.domain_key, current))
      |> MapSet.new(& &1.number)

    Enum.map(occurrences, fn occurrence ->
      Map.update!(occurrence, "bound", &(&1 and MapSet.member?(readable, occurrence["target"])))
    end)
  end

  @doc "Restores the external occurrence shape after an event is decoded."
  @spec normalize([map()] | nil) :: [map()] | nil
  def normalize(nil), do: nil

  def normalize(occurrences) do
    Enum.map(occurrences, &Map.new(&1, fn {key, value} -> {to_string(key), value} end))
  end

  @doc "Applies the selected revocation or restoration to the occurrences that can change."
  @spec change([map()], integer() | String.t(), boolean(), DateTime.t(), String.t()) ::
          {[map()], boolean()}
  def change(occurrences, selector, revoke?, at, note) do
    date = DateTime.to_iso8601(at)

    Enum.map_reduce(occurrences, false, fn occurrence, changed ->
      if occurrence["bound"] and matches?(occurrence, selector) and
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

  @doc "Whether the selector names any bound occurrence in the source."
  @spec bound?([map()], integer() | String.t()) :: boolean()
  def bound?(occurrences, selector),
    do: Enum.any?(occurrences, &(&1["bound"] and matches?(&1, selector)))

  defp matches?(occurrence, ordinal) when is_integer(ordinal),
    do: occurrence["ordinal"] == ordinal

  defp matches?(occurrence, citation) when is_binary(citation) do
    case Ref.split(citation) do
      {:ok, slug, "bookmark/" <> number} ->
        case Integer.parse(number) do
          {n, ""} ->
            occurrence["target"] == n and
              match?({:ok, ^slug, "bookmark/" <> _}, Ref.split(occurrence["citation"]))

          _other ->
            false
        end

      _other ->
        false
    end
  end

  @doc "The active authored bookmark targets contributing to the existing citation score."
  @spec scored([map()]) :: [pos_integer()]
  def scored(occurrences) do
    for %{"target" => number, "revoked" => false} <- normalize(occurrences),
        is_integer(number),
        do: number
  end

  defp describe(occurrence, slug) do
    %{
      "ordinal" => occurrence.ordinal,
      "kind" => occurrence.kind,
      "citation" => occurrence.target,
      "target" => bookmark_number(occurrence, slug),
      "pin" => occurrence.pin,
      "bound" => is_nil(occurrence.malformed),
      "revoked" => false
    }
  end

  defp bookmark_number(%{slug: slug, kind: "bookmark", ref: ref}, slug) do
    case Integer.parse(ref) do
      {n, ""} when n > 0 -> n
      _other -> nil
    end
  end

  defp bookmark_number(_occurrence, _slug), do: nil

  defp words(attrs),
    do: [attrs[:line], attrs[:summary]] |> Enum.filter(&is_binary/1) |> Enum.join("\n")
end

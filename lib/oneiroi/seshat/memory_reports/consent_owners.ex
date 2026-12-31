defmodule Oneiroi.Seshat.MemoryReports.ConsentOwners do
  @moduledoc """
  Recount the owners of one version of a private part (seshat/memory_reports#9).
  Only the names in the filing count. No traversal is run and no result,
  retrieval effect, policy decision or disclosure judgement is consulted.
  """

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Ref
  alias Oneiroi.Seshat.Journal
  alias Oneiroi.Seshat.Library
  alias Oneiroi.Seshat.MemoryReports.MemorySubjects
  alias Oneiroi.Seshat.Provenance

  @common %{"kind" => "common_room"}

  @doc "The dyad, current owners and every piece that cannot be released."
  def resolve(%{resident_id: id} = f, addition, viewer) do
    {:ok, resident} = AgathosDaimon.fetch(id)
    ids = %{"resident" => id, "witness" => resident.account_id}

    names = %{
      "resident" => resident.name,
      "witness" => Gaia.witness_display_name(resident.account_id, %{id => resident.name})
    }

    people = %{
      ("resident:" <> id) => "resident",
      ("account:" <> resident.account_id) => "witness"
    }

    declared = AgathosDaimon.declared_domains(id)

    checks =
      f
      |> pieces(resident.slug, addition)
      |> Enum.flat_map(&check(&1, people, declared, viewer))
      |> Enum.uniq()

    owners = for {:owner, role} <- checks, do: role
    blockers = for {:blocked, line} <- checks, do: line
    owners = if checks == [], do: ~w(resident witness), else: owners
    %{ids: ids, names: names, owners: Enum.sort(owners), blockers: blockers}
  end

  defp check({name, {labels, call}}, people, declared, viewer) do
    for label <- present(labels), label != @common do
      case owner(label, people, declared) do
        {:undeclared, domain} ->
          {:blocked, "#{name} (undeclared domain #{domain}) — #{hint(viewer, remedy(call))}."}

        {:blocked, why} ->
          {:blocked, "#{name} (#{why}) — #{hint(viewer, call)}."}

        owner ->
          owner
      end
    end
  end

  # A noun's narrowing adds labels and cannot erase an undeclared one.
  defp remedy("noun_record"), do: "contract_propose"
  defp remedy(call), do: call

  defp hint(:resident, call), do: "use " <> call
  defp hint(:witness, "domain_tag"), do: "ask her to tag this turn"
  defp hint(:witness, "domain_tag on " <> source), do: "ask her to tag " <> source
  defp hint(:witness, "contract_propose"), do: "propose declaring this domain in the agreement"
  defp hint(:witness, "noun_record"), do: "ask her to narrow this noun part"
  defp hint(:witness, _), do: "choose Propose a domain in Records"

  defp present([_ | _] = labels), do: labels
  defp present(_), do: [:unclassified]

  defp owner(%{"person" => p, "domain" => d}, people, declared) when is_binary(d) do
    cond do
      is_nil(people[p]) -> {:blocked, "#{d} belongs to someone outside this dyad"}
      %{person: p, domain: d} not in declared -> {:undeclared, d}
      true -> {:owner, people[p]}
    end
  end

  defp owner(_, _, _), do: {:blocked, "unclassified"}

  defp pieces(f, slug, addition) do
    id = f.resident_id
    turn = get_in(f.effect, ["filing_turn"])
    cited = Enum.flat_map(f.looked || [], &citations/1)

    records =
      [f.subject, f.found, addition | cited]
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()
      |> Enum.map(&{&1, target(slug, &1)})

    # A splat can name a whole array of bookmarks. Read their anchor
    # domains in one batch, as a turn's ledger does.
    numbers = for {_, {:bookmark, n}} <- records, do: n
    anchors = Kumbukumbu.bookmark_labels(id, numbers)

    filing_turn(id, turn) ++
      Enum.map(records, fn
        {name, {:bookmark, n}} -> {name, {anchors[n], "domain_tag on the bookmark's anchor turn"}}
        {name, target} -> {name, labels(id, target)}
      end)
  end

  defp filing_turn(_, nil), do: []

  defp filing_turn(id, %{"session" => key, "ref" => ref, "room" => room}) do
    fallback = if room == [], do: [@common], else: room

    [
      {"filing turn transcript/#{key}##{ref}",
       {turn_labels(id, key, ref, fallback), "domain_tag"}}
    ]
  end

  defp turn_labels(id, key, ref, fallback) do
    case Kumbukumbu.turn_domain(id, key, ref) do
      {:ok, nil} -> [@common]
      {:ok, %{person: p, domain: d}} -> [%{"person" => p, "domain" => d}]
      :missing -> fallback
    end
  end

  defp citations(%{"run" => run}), do: [run["turn"] | literals(run["expression"])]
  defp citations(%{"named" => _}), do: []

  defp citations(%{"cited" => text}) do
    if MemorySubjects.traversal?(text), do: literals(text), else: [text]
  end

  # Traverse syntax alone, including arrays and parenthesized terms. A
  # historical expression that no longer parses cannot be treated as empty.
  defp literals(text) do
    case Kumbukumbu.traversal_parse(text) do
      {:ok, ast} -> Enum.flat_map([ast.start | Enum.map(ast.hops, & &1.term)], &literal/1)
      {:refused, _} -> [text]
    end
  end

  defp literal(%{kind: :array, members: members}), do: Enum.flat_map(members, &literal(&1.term))
  defp literal(%{literal: true, text: text}), do: [text]
  defp literal(%{literal: false}), do: []

  defp target(slug, citation) do
    case Ref.split(citation) do
      {:ok, ^slug, rest} -> target(rest)
      {:ok, _, _} -> nil
      :error -> target(citation)
    end
  end

  defp target("bookmark/" <> n) do
    case Integer.parse(n) do
      {number, ""} when number in 1..2_147_483_647 -> {:bookmark, number}
      _ -> nil
    end
  end

  defp target(name), do: name

  defp labels(_, nil), do: {nil, "classify"}

  defp labels(id, "transcript/" <> ref) do
    case String.split(ref, ["#", "/"], parts: 2) do
      [key, turn] -> {turn_labels(id, key, turn, nil), "domain_tag"}
      _ -> {nil, "domain_tag"}
    end
  end

  defp labels(id, "journal/" <> ref) do
    case String.split(ref, ["#", "/"], parts: 2) do
      [day, n] ->
        row = Enum.find(Journal.journals_day_labels(id, day), &(to_string(&1.number) == n))
        {row && row.labels, "record_classify journal/#{day}/#{n}"}

      _ ->
        {nil, "classify"}
    end
  end

  defp labels(id, "letter/" <> n) do
    letter =
      case Integer.parse(n) do
        {number, ""} when number in 1..2_147_483_647 -> Kumbukumbu.letter(id, number)
        _ -> nil
      end

    # The ordinary reader drops labels outside the dyad on incoming letters.
    # Consent must see those labels to block them.
    rows = Kumbukumbu.with_derived(id, "letter", List.wrap(letter), & &1.number)

    {Enum.flat_map(rows, &List.wrap(&1.labels)), "record_classify letter/#{n}"}
  end

  defp labels(id, target) do
    case String.split(target, "/", parts: 2) do
      [kind, ref] when kind in ~w(scenes scene position) ->
        key = if kind == "scene", do: "scenes", else: kind
        name = key <> "/" <> String.replace(ref, "#", "/")
        {Kumbukumbu.common_recall_metadata(id, name)[:labels], "domain_tag on the source turn"}

      [kind, _]
      when kind in ~w(noun alias observation statement candidate merge propose_merge summary mint extra place) ->
        noun(id, target)

      [kind, ref] ->
        {Provenance.current_labels(id, Ref.document_path(kind, ref)), "classify"}

      _ ->
        {Provenance.current_labels(id, target), "classify"}
    end
  end

  defp noun(id, target) do
    {docs, _} = Library.noun_book_read_named(id, :resident, :outside, [target], false)
    labels = for d <- docs, e <- d.history, e["id"] == target, label <- e["labels"], do: label
    {labels, "noun_record"}
  end
end

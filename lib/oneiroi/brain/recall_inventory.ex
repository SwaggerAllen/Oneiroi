defmodule Oneiroi.Brain.RecallInventory do
  @moduledoc """
  Resident-only cutover inspection (kumbukumbu#182). This is an inventory
  of source classes, including exclusions, never a grant for a turn or a
  witness. It is not part of context, inspector responses or telemetry.
  """

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Ethos
  alias Oneiroi.Eunomia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.CommonRecall
  alias Oneiroi.Seshat

  def resident(id) do
    sources = documents(id) ++ records(id) ++ letters(id) ++ landmarks(id)

    Map.merge(CommonRecall.inventory(id), %{
      sources: Enum.frequencies(sources),
      registered: Enum.sort(Enum.map(Seshat.kinds(id), & &1.kind)),
      projection: "common-2"
    })
  end

  defp documents(id) do
    for d <- Seshat.documents(id), do: {d.kind, document_class(d)}
  end

  defp document_class(%{kind: kind}) when kind in ~w(journal scenes), do: :rendered

  defp document_class(d) do
    cond do
      d.missing_at || d.kind == "archive" -> :historical
      d.source_repo || d.kind in ~w(mail external correspondence feeds) -> :deliberate
      is_nil(d.classified_at) -> :unclassified
      d.written_by_kind not in ~w(resident witness) -> :unverified
      d.class_domain -> :domain
      true -> :common
    end
  end

  defp records(id) do
    entries = Seshat.journal_entries_since(id, ~U[1970-01-01 00:00:00Z])
    rows = Kumbukumbu.with_derived(id, "journal", entries, &"#{&1.day}/#{&1.number}")
    scenes = Seshat.scenes(id, "1970-01-01", "9999-12-31") |> Enum.flat_map(& &1.scenes)
    labels = CommonRecall.scene_labels(id, scenes)
    positions = Eunomia.positions(id)
    anchors = CommonRecall.labels(id, Enum.map(positions, & &1.turn_ref))

    Enum.map(rows, &{"journal", class(&1.labels)}) ++
      Enum.map(scenes, &{"scenes", class(labels[{&1.from_turn, &1.to_turn}])}) ++
      Enum.map(
        positions,
        &{"position", if(&1.replaced_by, do: :historical, else: class(anchors[&1.turn_ref]))}
      )
  end

  defp letters(id) do
    for(
      l <- Kumbukumbu.letters(id),
      do: {"letter", if(l.sealed, do: :protected, else: class(Kumbukumbu.letter_labels(id, l)))}
    ) ++
      for(
        l <- AgathosDaimon.self_letters(id),
        do: {"self_letter", if(l.delivered_at, do: :delivered, else: :pending)}
      )
  end

  defp landmarks(id) do
    bookmarks = Kumbukumbu.witness_bookmarks(id)
    labels = CommonRecall.labels(id, Enum.map(bookmarks, & &1.anchor_ref))

    Enum.map(
      bookmarks,
      &{"bookmark", if(&1.private, do: :protected, else: class(labels[&1.anchor_ref]))}
    ) ++
      Enum.map(AgathosDaimon.state_lines(id), fn _ -> {"state", :carried} end) ++
      Enum.map(Ethos.habits(id), fn _ -> {"habit", :character} end) ++
      Enum.map(Ethos.seeds(id), &{"seed", &1.state}) ++
      Enum.map(Ethos.commitments(id), &{"commitment", &1.state})
  end

  defp class([_ | _] = labels) do
    cond do
      %{"kind" => "private"} in labels -> :protected
      CommonRecall.in_room?(labels, nil) -> :common
      Enum.any?(labels, &is_binary(&1["domain"])) -> :domain
      true -> :unclassified
    end
  end

  defp class(_), do: :unclassified
end

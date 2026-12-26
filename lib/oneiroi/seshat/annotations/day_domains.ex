defmodule Oneiroi.Seshat.Annotations.DayDomains do
  @moduledoc """
  Legacy day annotations follow their subjects (seshat/memory_reports#2). Read the
  journal rows and scene files in batches, including derived labels.
  The enriched effects live only for this read.
  """
  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Annotations.Effect
  alias Oneiroi.Seshat.Store.Document
  alias Oneiroi.Seshat.Store.DocumentVersion
  alias Oneiroi.Seshat.Store.JournalEntry
  alias Oneiroi.Seshat.Store.Scene

  def resolve(rows, id) do
    days =
      for f <- rows, legacy?(f), uniq: true do
        [kind, day] = f.subject |> String.split("#") |> hd() |> String.split("/")
        {kind, day}
      end

    journal = journal(id, for({"journal", day} <- days, do: day))
    scenes = scenes(id, for({"scenes", day} <- days, do: day))
    labels = Map.merge(journal, scenes)

    Enum.map(rows, fn f ->
      if legacy?(f) do
        domains = domains(Map.get(labels, f.subject, :missing))
        %{f | effect: Map.put(Effect.of(f), "domains", domains)}
      else
        f
      end
    end)
  end

  defp legacy?(f),
    do:
      f.kind == "correction" and f.record_kind in ["journal_row", "scene"] and
        Effect.of(f)["legacy"] == true

  # An orphaned annotation is never common-room.
  defp domains(:missing), do: [%{"domain" => "unresolved"}]

  defp domains(labels) do
    for %{"domain" => d, "person" => p} <- List.wrap(labels),
        is_binary(d),
        uniq: true,
        do: %{"domain" => d, "person" => p}
  end

  defp journal(_, []), do: %{}

  defp journal(id, days) do
    rows =
      Scope.resident(id, fn ->
        Repo.all(
          from(j in JournalEntry,
            where: j.resident_id == ^id and j.day in ^days,
            select: map(j, [:day, :number, :labels])
          )
        )
      end)

    Kumbukumbu.with_derived(id, "journal", rows, &"#{&1.day}/#{&1.number}")
    |> Map.new(&{"journal/#{&1.day}##{&1.number}", &1.labels})
  end

  defp scenes(_, []), do: %{}

  defp scenes(id, days) do
    paths = Enum.map(days, &"scenes/#{&1}.md")

    {subjects, files} =
      Scope.resident(id, fn ->
        subjects =
          Repo.all(
            from(s in Scene,
              where: s.resident_id == ^id and s.day in ^days and s.kind == "scene",
              select: {s.day, s.number}
            )
          )

        files =
          Repo.all(
            from(d in Document,
              left_join: v in DocumentVersion,
              on:
                v.resident_id == d.resident_id and v.path == d.path and
                  v.act in ["written", "adopted"],
              where: d.resident_id == ^id and d.path in ^paths,
              distinct: d.path,
              order_by: [desc: v.event_number],
              select: {d, v}
            )
          )

        {subjects, files}
      end)

    derived =
      Kumbukumbu.derived_labels(
        id,
        "file",
        for({d, %{act: "written"} = v} <- files, do: "#{d.path}@#{v.hash}")
      )

    labels = Map.new(files, fn {d, v} -> {d.path, file_labels(d, v, derived)} end)

    Map.new(subjects, fn {day, n} ->
      {"scenes/#{day}##{n}", Map.get(labels, "scenes/#{day}.md", :missing)}
    end)
  end

  defp file_labels(%{classified_at: %DateTime{}} = d, _, _),
    do: [%{"domain" => d.class_domain, "person" => d.class_person}]

  defp file_labels(d, %{act: "written"} = v, derived),
    do: Map.get_lazy(derived, "#{d.path}@#{v.hash}", fn -> Kumbukumbu.ledger_labels(v.ledger) end)

  defp file_labels(_, _, _), do: []
end

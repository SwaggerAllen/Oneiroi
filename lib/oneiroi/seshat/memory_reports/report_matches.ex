defmodule Oneiroi.Seshat.MemoryReports.ReportMatches do
  @moduledoc "Private retrieval inputs. Only the derived vector is cached, keyed by filing and model."

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Actor
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Annotations
  alias Oneiroi.Seshat.MemoryReports.MemorySubjects
  alias Oneiroi.Seshat.Store.Document
  alias Oneiroi.Seshat.Store.MemoryFiling

  def room(%{audience: %{kind: _}}), do: :outside
  # Her own deliberate reach (the splat tool, kumbukumbu/retrieval#14): every domain of hers.
  def room(%{recall_room: :all}), do: :all

  def room(%{resident_id: id} = turn),
    do: Annotations.effect_room(Kumbukumbu.domain_now(id, Map.get(turn, :session_key)))

  def transcripts(turn) do
    turn.resident_id
    |> visible(room(turn), ["transcript"])
    |> Enum.map(fn f ->
      "transcript/" <> ref = f.subject
      [key, turn_ref] = String.split(ref, "#", parts: 2)

      %{
        key: key,
        ref: turn_ref,
        role: f.effect["role"],
        hash: f.effect["hash"],
        # A filing written before its effect kept domains carries none.
        domains: f.effect["domains"] || [],
        new: f.new,
        line: Annotations.line(f),
        number: f.number,
        target: f.subject
      }
    end)
  end

  def bookmarks(id, current, vector, floor, mode, numbers),
    do: hd(bookmarks_many(id, current, [vector], floor, mode, numbers))

  @doc """
  `bookmarks/6` for each of a turn's paragraph vectors (nil for none),
  the filings read and their faces embedded once for them all.
  """
  def bookmarks_many(id, current, vectors, floor, mode, numbers) do
    if Enum.all?(vectors, &is_nil/1) do
      Enum.map(vectors, fn _ -> [] end)
    else
      model = Config.fetch!(:kumbukumbu, :embedding_model)
      allowed = numbers && MapSet.new(numbers, &"bookmark/#{&1}")
      rows = visible(id, Annotations.effect_room(current), ["bookmark"])

      rows =
        if allowed,
          do: Enum.filter(rows, &MapSet.member?(allowed, &1.effect["target"])),
          else: rows

      faced = faced(rows, model, Actor.new(:resident, id), :embeddings, mode)

      Enum.map(vectors, &bookmark_hits(faced, &1, floor))
    end
  end

  defp bookmark_hits(_faced, nil, _floor), do: []

  defp bookmark_hits(faced, vector, floor) do
    for {f, d} <- distances_to(faced, vector),
        1 - d >= floor,
        "bookmark/" <> n = f.effect["target"],
        do: %{number: String.to_integer(n), distance: d, filing: f.number}
  end

  def library(_, nil, _, _, _, _, hits, _), do: hits

  def library(id, turn, vector, model, actor, purpose, hits, limit) do
    docs = visible(id, room(turn), :documents)
    paths = Enum.map(docs, &path/1)

    by_path = documents(id, paths)

    extra =
      for {f, d} <- distances(docs, vector, model, actor, purpose, Map.get(turn, :mode)),
          doc = by_path[path(f)],
          own = Enum.find(hits, &(&1.path == doc.path)) || :none,
          annotation?(f) or own == :none or d < own.distance,
          do: passage(f, doc, d)

    (hits ++ extra)
    |> Enum.sort_by(& &1.distance)
    |> Enum.take(limit)
  end

  defp documents(_, []), do: %{}

  defp documents(id, paths) do
    Scope.resident(id, fn ->
      Repo.all(
        from(d in Document,
          where:
            d.resident_id == ^id and d.path in ^paths and
              is_nil(d.missing_at) and d.kind not in ["archive", "tombstone"] and d.chunks > 0
        )
      )
    end)
    |> Map.new(&{&1.path, &1})
  end

  defp annotation?(f), do: f.kind == "correction"

  defp path(%{record_kind: k, kind: "correction"} = f) when k in ["scene", "journal_row"],
    do: hd(String.split(f.subject, "#")) <> ".md"

  defp path(f), do: f.effect["path"]

  defp passage(f, doc, d) do
    doc
    |> Map.take([:path, :kind, :title, :status, :source_repo, :source_commit, :source_path])
    |> Map.merge(%{
      distance: d,
      ordinal: doc.chunks + 1,
      text: passage_words(f),
      row_target: row_target(Annotations.effect_of(f)),
      filing: unless(annotation?(f), do: f.number)
    })
  end

  defp row_target(%{"kind" => kind, "target" => target}) when kind in ~w(scene journal_row),
    do: String.replace(target, "#", "/")

  defp row_target(_), do: nil

  defp passage_words(f) do
    effect = Annotations.effect_of(f)

    if effect["kind"] in ~w(scene journal_row),
      do: "#{effect["target"]} — #{words(f)}",
      else: words(f)
  end

  def visible?(f, room) do
    effect = Annotations.effect_of(f)

    if effect["legacy"] && f.record_kind not in ["scene", "journal_row"] do
      case MemorySubjects.resolve(f.resident_id, f.subject, f.old) do
        {:ok, s} -> Annotations.effect_visible?(Annotations.effect_correction(s, []), room)
        _ -> false
      end
    else
      Annotations.effect_visible?(effect, room)
    end
  end

  defp visible(_, :outside, _), do: []

  defp visible(id, room, kinds) do
    enabled = Config.fetch!(:kumbukumbu, :report_face_similarity) != nil

    Scope.resident(id, fn ->
      query =
        from(f in MemoryFiling,
          where:
            f.resident_id == ^id and
              (f.effect["state"] == "active" or
                 (f.kind == "correction" and f.record_kind in ["journal_row", "scene"])),
          order_by: f.number
        )

      Repo.all(for_surface(query, kinds))
    end)
    |> Annotations.day_domains_resolve(id)
    |> Enum.filter(fn f ->
      (annotation?(f) or enabled) and (kinds != :documents or is_binary(path(f))) and
        Annotations.effect_visible?(Annotations.effect_of(f), room)
    end)
  end

  defp for_surface(query, :documents),
    do: from(f in query, where: is_nil(f.record_kind) or f.record_kind != "transcript")

  defp for_surface(query, kinds), do: from(f in query, where: f.effect["kind"] in ^kinds)

  defp words(%{kind: "correction"} = f), do: Annotations.rendered(f)
  defp words(f), do: f.what

  defp distances(rows, vector, model, actor, purpose, mode),
    do: distances_to(faced(rows, model, actor, purpose, mode), vector)

  # The rows with a face of `model`, the missing embedded (never in a
  # trial or a preview).
  defp faced([], _, _, _, _), do: []

  defp faced([first | _] = rows, model, actor, purpose, mode) do
    {ready, missing} =
      Enum.split_with(rows, &(&1.face_model == model and is_list(&1.face_vector)))

    embedded =
      if mode in [:trial, :preview],
        do: [],
        else: embed(first.resident_id, missing, model, actor, purpose)

    ready ++ embedded
  end

  defp distances_to(faced, vector) do
    for f <- faced,
        length(f.face_vector) == length(vector),
        do: {f, Kumbukumbu.madeleine_cosine_distance(vector, f.face_vector)}
  end

  defp cache(f, v, model) do
    Repo.update_all(
      from(r in MemoryFiling,
        where: r.resident_id == ^f.resident_id and r.number == ^f.number
      ),
      set: [face_model: model, face_vector: v]
    )

    %{f | face_vector: v}
  end

  defp embed(_, [], _, _, _), do: []

  defp embed(id, rows, model, actor, purpose) do
    case Nisaba.embed(id, model, Enum.map(rows, &words/1), actor, purpose) do
      {:ok, %{vectors: vectors}} when length(vectors) == length(rows) ->
        Scope.resident(id, fn ->
          Enum.zip_with(rows, vectors, &cache(&1, &2, model))
        end)

      _ ->
        []
    end
  end
end

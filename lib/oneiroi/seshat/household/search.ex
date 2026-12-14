defmodule Oneiroi.Seshat.Household.Search do
  @moduledoc """
  The house searched (seshat#80): threads, documents and the charter,
  each hit with the words around its first match.

  Its public functions are reached through `Oneiroi.Seshat.Household`,
  which carries their docs.
  """

  alias Oneiroi.Actor
  alias Oneiroi.Seshat.Household.Core
  alias Oneiroi.Seshat.Household.Files
  alias Oneiroi.Seshat.Household.Model
  alias Oneiroi.Seshat.Household.Reading

  @contract "CONTRACT.md"
  @sheet "SHEET.md"

  @doc false
  # `space:` names the workspace (seshat#114): the house, the default, or
  # `{:succession, id}`, whose charter is WORKSPACE.md.
  # An imported space (seshat#162) is searched over its rows
  # (`Model.search_rows/2`), a few queries however many threads; an
  # unimported one over its files, until every space is imported (seshat#163).
  def search(%Actor{} = actor, q, scope \\ "everything", opts \\ []) do
    terms = q |> to_string() |> String.downcase() |> String.split(~r/\s+/, trim: true)

    Core.reading(actor, Keyword.get(opts, :space, :house), &search_in(actor, &1, q, scope, terms))
  end

  defp search_in(actor, w, q, scope, terms) do
    with {:ok, view} <- Core.read_view(w) do
      seen? = Reading.visible_to(actor, w)

      hits =
        w
        |> searchable(view, scope)
        |> Enum.filter(&readable?(seen?, &1))
        |> Enum.map(&hit(&1, terms))
        |> Enum.reject(&is_nil/1)
        # By path first, so hits that tie are in one order however read.
        |> Enum.sort_by(& &1.path)
        |> Enum.sort_by(&{&1.score, &1.at || ""}, :desc)
        |> Enum.take(50)
        |> Enum.map(&Map.delete(&1, :score))

      {:ok, %{q: q, scope: scope, results: hits}}
    end
  end

  # Only what this member may read (seshat#64): a thread or a document by
  # who wrote it; the charter is every member's.
  defp readable?(_seen?, %{type: "charter"}), do: true
  defp readable?(seen?, item), do: seen?.(item.by_ids)

  defp searchable(w, view, scope) do
    if Files.imported?(w), do: Model.search_rows(w, scope), else: file_rows(w, view, scope)
  end

  # `Model.search_rows/2`'s rows read from the files; a thread's posters
  # a function, read only where a witness reads her own (seshat#64).
  defp file_rows(w, view, scope) do
    threads =
      if scope in ["everything", "threads"] do
        for id <- Files.house_thread_ids(view),
            {:ok, t} = Files.load_thread(view, "threads/" <> id) do
          %{
            type: "thread",
            path: "threads/" <> id,
            title: t.trunk.meta["title"],
            at: (List.last(t.replies) || t.trunk).meta["at"] || t.trunk.meta["posted_at"],
            text: Enum.map_join([t.trunk | t.replies], "\n\n", & &1.body),
            by_ids: Files.ids(t)
          }
        end
      else
        []
      end

    documents =
      if scope in ["everything", "records"] do
        for d <- Files.documents(view) do
          {_meta, body} = view |> Files.file(d.path) |> to_string() |> Files.frontmatter()

          %{
            type: "document",
            path: d.path,
            title: d.title,
            at: d.posted_at,
            text: body,
            by_ids: [d.by_id]
          }
        end
      else
        []
      end

    charter =
      if scope in ["everything", "charter"] do
        for {path, title} <- charter(w),
            text = Files.file(view, path),
            is_binary(text),
            do: %{type: "charter", path: path, title: title, at: nil, text: text, by_ids: []}
      else
        []
      end

    threads ++ documents ++ charter
  end

  defp charter(%{kind: :succession}), do: [{"WORKSPACE.md", "The succession's workspace"}]

  defp charter(_house),
    do: [{@contract, "The household contract"}, {@sheet, "The house's sign-up sheet"}]

  # Every term somewhere in its title or words; the score counts them.
  defp hit(_item, []), do: nil

  defp hit(item, terms) do
    haystack = String.downcase("#{item.title}\n#{item.text}")

    if Enum.all?(terms, &String.contains?(haystack, &1)) do
      score = Enum.sum(Enum.map(terms, &(length(String.split(haystack, &1)) - 1)))

      item
      |> Map.take([:type, :path, :title, :at])
      |> Map.put(:snippet, snippet(item.text, hd(terms)))
      |> Map.put(:score, score)
    end
  end

  # About 160 characters around the first match, on one line.
  defp snippet(text, term) do
    flat = String.replace(text, ~r/\s+/, " ")

    case :binary.match(String.downcase(flat), term) do
      {at, _} ->
        from = max(at - 60, 0)
        piece = flat |> binary_slice(from, 160) |> String.trim()
        if from > 0, do: "…" <> piece <> "…", else: piece <> "…"

      :nomatch ->
        flat |> binary_slice(0, 160) |> String.trim()
    end
  end
end

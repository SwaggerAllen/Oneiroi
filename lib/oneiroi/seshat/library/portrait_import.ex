defmodule Oneiroi.Seshat.Library.PortraitImport do
  @moduledoc "Convert the old census and claims in one repository commit, retaining the original blob references."
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Tables
  alias Oneiroi.SimaQian

  @index "portraits/INDEX.md"
  @common [%{"kind" => "common_room"}]
  @unknown [%{"kind" => "unclassified"}]

  def rows(id, row) do
    repo = {:resident, id}
    {:ok, files} = SimaQian.repo_list(repo, "portraits")

    census =
      case SimaQian.repo_read(repo, @index) do
        {:ok, text, sha} -> claims(text, @index, sha, file_labels(id, @index), ~r/\n/)
        {:error, %{kind: :sima_qian_repos_absent}} -> []
      end

    files
    |> Enum.filter(&(&1.path != @index and String.ends_with?(&1.path, ".md")))
    |> Enum.flat_map(&portrait(id, repo, &1, census, row))
  end

  defp file_labels(id, path) do
    Scope.resident(id, fn -> List.first(Tables.versions(path)) end) |> birth()
  end

  defp claims(text, path, sha, labels, separator) do
    text
    |> String.split(separator, trim: true)
    |> Enum.with_index(1)
    |> Enum.map(fn {line, i} -> {line, path <> "@" <> sha, labels, "#{path}##{i}"} end)
  end

  defp portrait(id, repo, file, census, row) do
    {:ok, text, sha} = SimaQian.repo_read(repo, file.path)
    base = Path.basename(file.path, ".md")

    name =
      case Regex.run(~r/^#\s+(.+)$/m, text) do
        [_, title] -> title
        _ -> base
      end

    source = file.path <> "@" <> sha
    noun = "noun/" <> Ecto.UUID.generate()
    birth = file_labels(id, file.path)

    fields = %{
      "text" => name,
      "kind" => "person",
      "source" => source,
      "portrait" => file.path,
      "labels" => @common
    }

    create = row.("create", noun, "portrait migration", fields) |> Map.put("id", noun)

    grow =
      row.("grow", noun, "portrait migration", %{"requires" => [noun], "labels" => @common})

    pattern =
      Regex.compile!("(?<![\\w-])(?:#{Regex.escape(base)}|#{Regex.escape(name)})(?![\\w-])", "iu")

    statuses = Enum.filter(census, fn {line, _, _, _} -> Regex.match?(pattern, line) end)
    claims = claims(text, file.path, sha, birth, ~r/\n[ \t]*\n/) ++ statuses

    observations =
      claims
      |> Enum.with_index()
      |> Enum.map(fn {{line, version, birth, fragment}, i} ->
        {refs, labels} = sources(id, line, birth)
        date = List.first(Regex.run(~r/\d{4}-\d{2}-\d{2}/, line) || []) || create["recorded"]

        row.(if(i == 0, do: "first", else: "observe"), noun, "portrait migration", %{
          "text" => line,
          "observed" => date,
          "labels" => labels,
          "source" => List.first(refs) || version,
          "sources" => refs,
          "fragment" => fragment,
          "version" => version
        })
      end)

    [create, grow | observations]
  end

  defp birth(nil), do: @unknown
  defp birth(%{act: "adopted"}), do: @common
  defp birth(v), do: Kumbukumbu.ledger_labels(v.ledger) || @unknown

  defp sources(id, "#" <> line, birth) do
    if String.contains?(line, "\n"), do: claim_sources(id, line, birth), else: {[], @common}
  end

  defp sources(id, line, birth), do: claim_sources(id, line, birth)

  defp claim_sources(id, line, birth) do
    all = turns(id, line) ++ journal(id, line)
    fallback = if all == [] or Enum.any?(all, &(elem(&1, 1) == [])), do: birth, else: []
    {for({ref, _} <- all, ref, do: ref), Enum.uniq(fallback ++ Enum.flat_map(all, &elem(&1, 1)))}
  end

  defp turns(id, line) do
    for [ref] <- Regex.scan(~r/(?<![A-Za-z0-9_-])[A-Za-z0-9_-]{16}(?![A-Za-z0-9_-])/, line) do
      case Kumbukumbu.turn_messages(id, ref) do
        [m | _] -> {"transcript/#{m.session_key}/#{ref}", Kumbukumbu.turn_label_set(id, ref)}
        [] -> {nil, []}
      end
    end
  end

  defp journal(id, line) do
    for [_, day, n] <- Regex.scan(~r/journal[ \/](\d{4}-\d{2}-\d{2})\/(\d+)/, line) do
      rows = Scope.resident(id, fn -> Tables.journal_entries(day) end)

      case Enum.find(rows, &(to_string(&1.number) == n)) do
        nil -> {nil, []}
        r -> {"journal/#{day}/#{n}", r.labels || @unknown}
      end
    end
  end
end

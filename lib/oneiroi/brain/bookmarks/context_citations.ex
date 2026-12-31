defmodule Oneiroi.Brain.Bookmarks.ContextCitations do
  @moduledoc "Sources for recorded context, drawn from the same reads as the model's words (kumbukumbu#175)."

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Config
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Ref
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian

  def for_section(%{label: label, message: %{content: text}} = section, slug) do
    cites = section.injection[:cites] || record_cites(section, slug)
    hash = "sha256:" <> Kumbukumbu.content_hash(text)

    if label in ["timeline", "index"] or cites == [] or unpinned_identity?(label, cites),
      do: [hash | cites],
      else: cites
  end

  defp record_cites(%{injection: %{source_refs: refs}}, slug),
    do: Enum.uniq(Enum.map(refs, &"#{slug}:#{&1}"))

  defp record_cites(%{label: label, pieces: pieces}, slug)
       when label in ["index", "timeline", "pins", "madeleine", "exploration", "cited_memories"] do
    for %{ref: "bookmark/" <> _ = ref} <- pieces, do: "#{slug}:#{ref}"
  end

  defp record_cites(%{label: label, injection: injection}, slug) do
    kind = %{"exploration" => "bookmark", "madeleine" => "bookmark", "promised" => "commitment"}

    for number <- injection[:refs] || [],
        is_map_key(kind, label),
        do: "#{slug}:#{kind[label]}/#{number}"
  end

  defp unpinned_identity?(label, [root | _]),
    do: label in AgathosDaimon.identity_files() and not String.contains?(root, "@")

  defp unpinned_identity?(_label, []), do: false

  def identity(_row, %{mode: mode}, _files) when mode in [:trial, :preview], do: %{}
  def identity(_row, _turn, []), do: %{}

  def identity(row, %{turn_ref: ref}, files) when is_binary(ref) do
    changed = changed_since_backup(row)
    commit = row.last_backup_commit
    backed = backed_up(row, commit, files, changed)

    Map.new(files, fn
      {"AGENTS.md", _content} ->
        {"AGENTS.md", template_cite()}

      {name, content} ->
        root = "#{row.slug}:root/#{name}"

        citation =
          if Map.get(backed, name) == content,
            do: root <> "@" <> commit,
            else: root

        {name, [citation | soul_cites(row.slug, name, content)]}
    end)
  end

  def identity(_row, _turn, _files), do: %{}

  # The files unchanged since the backup as its commit holds them, read
  # together (sima-qian#93): one tree and the blobs at once, not a tree
  # read for each file.
  defp backed_up(row, commit, files, changed) when is_binary(commit) do
    case for({name, _content} <- files, name != "AGENTS.md", name not in changed, do: name) do
      [] -> %{}
      names -> SimaQian.repo_texts_at({:resident, row.id}, commit, names)
    end
  end

  defp backed_up(_row, _commit, _files, _changed), do: %{}

  defp changed_since_backup(%{last_backup_commit: commit, last_backup_sequence: sequence, id: id})
       when is_binary(commit) and is_integer(sequence) do
    case Oneiroi.EventStore.stream_forward("resident-" <> id, sequence + 1, read_batch_size: 50) do
      {:error, _reason} ->
        MapSet.new(AgathosDaimon.identity_files())

      events ->
        for %{data: %{__struct__: type, file: file}} <- events,
            type in [
              Oneiroi.AgathosDaimon.Events.SeedFileWritten,
              Oneiroi.AgathosDaimon.Events.SoulEditApplied
            ],
            into: MapSet.new(),
            do: file
    end
  end

  defp changed_since_backup(_row), do: MapSet.new(AgathosDaimon.identity_files())

  defp soul_cites(slug, "SOUL.md", content) do
    for [_, number] <- Regex.scan(~r/^\[soul\/([1-9][0-9]*)\] /m, content),
        do: "#{slug}:soul/#{number}"
  end

  defp soul_cites(_slug, _name, _content), do: []

  defp template_cite do
    commit = System.get_env("GIT_SHA") || Config.fetch!(:gaia, :commit)
    source = Config.fetch!(:gaia, :source_url)

    with true <- is_binary(commit) and Regex.match?(~r/^([0-9a-f]{7,40})$/, commit),
         %URI{host: "github.com", path: "/" <> repo} <- URI.parse(source) do
      ["github/#{String.trim_trailing(repo, "/")}:file/priv/templates/AGENTS.md@#{commit}"]
    else
      _unknown -> []
    end
  end

  def journal(resident_id, day, text) do
    case AgathosDaimon.fetch(resident_id) do
      {:ok, %{slug: slug}} -> [journal_cite(resident_id, day, text, slug)]
      :error -> []
    end
  end

  defp journal_cite(resident_id, day, text, slug) do
    citation = "#{slug}:journal/#{day}"
    path = Ref.document_path("journal", day)

    # Pinned to the draft her words are at: a publication's front-matter
    # commit (seshat/library#20) is none, and its bytes are hers plus it.
    with {:ok, [%{commit: commit, blob: blob}]} when is_binary(blob) <-
           SimaQian.repo_history({:resident, resident_id}, path, 1),
         {:ok, bytes} <- SimaQian.repo_blob({:resident, resident_id}, blob),
         ^text <- Seshat.platform_matter_strip(bytes) do
      citation <> "@" <> (Seshat.published_draft_of(resident_id, path, commit) || commit)
    else
      _uncommitted -> citation
    end
  end
end

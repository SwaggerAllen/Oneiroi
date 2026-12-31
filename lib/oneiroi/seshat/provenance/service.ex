defmodule Oneiroi.Seshat.Provenance.Service do
  @moduledoc """
  A file's words at a commit and the turn that wrote them (seshat#100;
  kumbukumbu#83): what a delivery of the file is decided against. The
  version is found by the words' SHA-256 among the path's written
  versions, so the words delivered are the words the provenance speaks
  for; a version her turn wrote before provenance was kept, or a moved
  one, has none, and its delivery is unproven. An adopted version, which
  no turn of hers wrote, is the common room, and a journal day is its
  rows' labels as they stand (kumbukumbu#134).
  """

  @behaviour Oneiroi.Seshat.Citations.ProvenancePort

  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Journal
  alias Oneiroi.Seshat.Kinds
  alias Oneiroi.Seshat.Library
  alias Oneiroi.Seshat.Tables
  alias Oneiroi.SimaQian

  @doc "`{:ok, %{words, source, ledger, turn_ref}}` for `path` at `commit` (nil: the head), or the refusal."
  @impl Oneiroi.Seshat.Citations.ProvenancePort
  def of(resident_id, path, commit) do
    repo = {:resident, resident_id}

    with {:ok, path} <- Kinds.normalize(resident_id, to_string(path)),
         {:ok, sha} <- commit_of(repo, commit, path),
         {:ok, files} <- SimaQian.repo_snapshot_at(repo, sha),
         words when is_binary(words) <- SimaQian.repo_at(repo, files, path) || absent(path) do
      version = written(resident_id, path, Library.documents_hash(words))

      {:ok,
       %{
         words: words,
         source: "#{path}@#{String.slice(sha, 0, 12)}",
         ledger: version && version.ledger,
         turn_ref: version && version.turn_ref,
         classified: classified(resident_id, path)
       }}
    end
  end

  @doc "The turn that wrote the exact words already read from a document."
  @spec writing_turn(String.t(), String.t(), String.t()) :: String.t() | nil
  def writing_turn(resident_id, path, words) do
    hash = Library.documents_hash(words)

    versions = Scope.resident(resident_id, fn -> Tables.versions(path) end)

    case Enum.find(versions, &(&1.act == "written" and &1.hash == hash)) do
      %{turn_ref: ref} -> ref
      nil -> nil
    end
  end

  @doc "The current classification, else the birth ledger's labels (kumbukumbu#85)."
  def current_labels(id, path) do
    case Scope.resident(id, fn -> Tables.document(path) end) do
      %{classified_at: %DateTime{}, class_domain: nil} ->
        [%{"kind" => "common_room"}]

      %{classified_at: %DateTime{}} = row ->
        [%{"person" => row.class_person, "domain" => row.class_domain}]

      %{missing_at: nil} ->
        latest_labels(id, path)

      _ ->
        nil
    end
  end

  # The document's hash belongs to the search index and can be stale or
  # absent. Version rows are newest first on the stream.
  defp latest_labels(id, path) do
    case Scope.resident(id, fn -> List.first(Tables.versions(path)) end) do
      %{act: "written"} = v -> Oneiroi.Kumbukumbu.ledger_labels(derived(v, id).ledger)
      %{act: "adopted"} -> [%{"kind" => "common_room"}]
      _ -> nil
    end
  end

  @doc "The kept ledger of the version holding `content` at `path`, or nil: what reading those words adds to a turn (kumbukumbu#84)."
  def ledger_of(resident_id, path, content) when is_binary(content) do
    case written(resident_id, path, Library.documents_hash(content)) do
      %{ledger: ledger} -> ledger
      nil -> nil
    end
  end

  defp commit_of(_repo, commit, _path) when is_binary(commit), do: {:ok, commit}

  defp commit_of(repo, nil, path) do
    case SimaQian.repo_head(repo) do
      {:ok, sha} when is_binary(sha) -> {:ok, sha}
      _none -> absent(path)
    end
  end

  # Its author's classification (seshat#102), `%{person, domain}` with
  # `domain` nil for the common room, or nil when never classified.
  defp classified(resident_id, path) do
    case Scope.resident(resident_id, fn -> Tables.document(path) end) do
      %{classified_at: %DateTime{}} = d -> %{person: d.class_person, domain: d.class_domain}
      _unclassified -> nil
    end
  end

  # The written version, its ledger the derived labels' where they were
  # derived again (kumbukumbu#101): the birth a delivery decides on. Two
  # are read otherwise (kumbukumbu#134): a journal day is its rows'
  # labels as they stand, so a row reclassified reclassifies its day;
  # and words no version wrote, only adopted (a file found in her
  # repository, an import's, a source's originals), are the common room,
  # no turn of hers having written them.
  defp written(resident_id, path, hash) do
    versions = Scope.resident(resident_id, fn -> Tables.versions(path) end)

    version =
      case Enum.find(versions, &(&1.act == "written" and &1.hash == hash)) do
        nil -> adopted(versions, hash)
        written -> derived(written, resident_id)
      end

    case Journal.journals_day_of(path) do
      {:ok, day} when version != nil ->
        %{version | ledger: Journal.journals_day_ledger(resident_id, day)}

      _other ->
        version
    end
  end

  defp adopted(versions, hash) do
    case Enum.find(versions, &(&1.act == "adopted" and &1.hash == hash)) do
      nil -> nil
      version -> %{version | ledger: Library.documents_common_room_ledger()}
    end
  end

  defp derived(nil, _resident_id), do: nil

  defp derived(version, resident_id) do
    id = "#{version.path}@#{version.hash}"

    case Oneiroi.Kumbukumbu.derived_labels(resident_id, "file", [id]) do
      %{^id => labels} -> %{version | ledger: Oneiroi.Kumbukumbu.labels_ledger(labels)}
      _none -> version
    end
  end

  defp absent(path),
    do: {:error, Error.new(:seshat_no_such_document, :seshat_provenance_absent, path: path)}
end

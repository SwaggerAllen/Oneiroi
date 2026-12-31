defmodule Oneiroi.Seshat.Library.Published do
  @moduledoc """
  Publishing (seshat#85; design/workspaces.md §4, the witness's answers
  of 2026-11-17): a draft of a file made public to the household, one
  commit at a time, recorded in the repository the file is in.

  **Per commit, explicit.** What is public is a commit of a file, never
  the file: a later draft is public only when it too is published, so
  nothing drifts public by default. A draft is published only when it
  comes after the one public already; an earlier draft goes back by a
  restore, a new commit with its words (seshat#54), published in turn.
  History is only added to: Gitea refuses a force-push (sima-qian#64),
  so every citation of a published commit holds.

  **Where it is recorded.** `DocumentPublished` on the library stream of
  the repository's resident, and `PUBLISHED.md` at that repository's
  root, one draft a line, written from the stream's record of each
  publish (seshat/library#7): the record is in the source repository,
  whoever published (the witness's own files in her repository record
  there, not in an account of his). The library aggregate holds every
  publish recorded, so a line not written yet is still a publication: it
  counts in the checks, a repeat of it records nothing, and
  `Oneiroi.Seshat.Library.PublishedWorker` writes it, before the line of
  any publish recorded after it, so the public draft never moves back.
  The file is read before anything is recorded, and only the repository's
  own "absent" means nothing is published there.

  **Who publishes.** The resident her own files; a witness his own,
  in his name-folder, `human/<name>/` (seshat#81).
  """

  require Logger

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Gaia
  alias Oneiroi.Seshat.Commands
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Kinds
  alias Oneiroi.Seshat.Library.Router
  alias Oneiroi.SimaQian

  @file_name "PUBLISHED.md"
  @app Oneiroi.Commanded
  @drafts 200
  @line ~r/^- (\S.*?) @ ([0-9a-f]{7,64}) · (\S+) · (\S+) · (.*)$/

  @doc "The record's file name, at the repository's root."
  def file_name, do: @file_name

  @doc """
  Publishes `path` at `commit` (a full sha or a prefix of one) in the
  resident's repository, with `note`; answers the draft published,
  `pending: true` when its line in PUBLISHED.md is not written yet
  (seshat/library#7). PUBLISHED.md is read before anything is recorded,
  and one that can't be read stops the publish (seshat/library#6). Once
  recorded, the publish counts whatever its line does: a line not
  written is left to `Oneiroi.Seshat.Library.PublishedWorker`, which
  writes it from the event, and a repeat while it is pending records
  nothing and answers it pending again.
  """
  def publish(resident_id, path, commit, note, %Actor{} = actor) do
    case check(resident_id, path, commit, actor) do
      {:ok, %{path: path, commit: sha}} ->
        with {:ok, _} <- recorded(dispatch(resident_id, path, sha, note(note), actor)),
             do: {:ok, settled(resident_id, path, sha)}

      {:error, %{kind: :seshat_publish_already}} = already ->
        repeat(resident_id, path, commit, already)

      refused ->
        refused
    end
  end

  # The same draft again while its line is pending: nothing new is
  # recorded, and its line is tried once more.
  defp repeat(resident_id, path, commit, already) do
    with {:ok, path} <- Kinds.normalize(resident_id, to_string(path)),
         {:ok, drafts} <- drafts({:resident, resident_id}, path),
         {:ok, sha} <- draft(drafts, commit, path),
         %{commit: ^sha} <- pending(resident_id, path) do
      {:ok, settled(resident_id, path, sha)}
    else
      _not_pending -> already
    end
  end

  # The line written, or tried and the file read once more (design 2.4):
  # the answer says which; a line still not there is the job's.
  defp settled(resident_id, path, sha) do
    case catch_up(resident_id) do
      :ok ->
        %{path: path, commit: sha, pending: false}

      {:error, error} ->
        logged(
          "seshat: a publish's line in PUBLISHED.md was not written; its job writes it",
          error
        )

        if listed?(resident_id, path, sha) do
          %{path: path, commit: sha, pending: false}
        else
          _queued = queue(resident_id)
          %{path: path, commit: sha, pending: true}
        end
    end
  end

  defp listed?(resident_id, path, sha) do
    case published_file({:resident, resident_id}) do
      {:ok, current, _blob} ->
        Enum.any?(parse(current || ""), &(&1.path == path and &1.commit == sha))

      _unread ->
        false
    end
  end

  defp queue(resident_id) do
    case Jobs.enqueue(Module.concat([Oneiroi, Seshat, Library, PublishedWorker]), %{
           "resident_id" => resident_id
         }) do
      {:ok, _job} ->
        :queued

      {:error, refused} ->
        logged("seshat: PUBLISHED.md's catch-up could not be queued", refused)
        :unqueued
    end
  end

  defp logged(line, error),
    do: Logger.error(line, [component: "seshat"] ++ Oneiroi.Error.metadata(error))

  @doc """
  Writes into PUBLISHED.md every publish the library stream records and
  the file lacks (seshat/library#7), each from its event (its instant,
  actor and note), and nothing when every one is there: `:ok`, or the
  repository's error, for the job to try again. A late line goes before
  the line of any publish recorded after it, so the public draft never
  moves back.
  """
  @spec catch_up(String.t()) :: :ok | {:error, term()}
  def catch_up(resident_id) do
    repo = {:resident, resident_id}

    with {:ok, current, blob} <- published_file(repo),
         {:merged, text, last} <- merged(current, recorded_publishes(resident_id)),
         {:ok, _} <- write(repo, text, blob, last.path, last.commit, last.actor) do
      :ok
    else
      :same -> :ok
      {:error, _} = failed -> failed
    end
  end

  # The file's lines kept as they are, each publish it lacks put before
  # the first line of a publish the stream recorded after it.
  defp merged(current, publishes) do
    order =
      publishes |> Enum.with_index() |> Enum.reverse() |> Map.new(fn {p, i} -> {key(p), i} end)

    lines = String.split(current || header(), "\n")
    held = lines |> Enum.map(&line_key/1) |> Enum.reject(&is_nil/1) |> MapSet.new()

    missing =
      publishes
      |> Enum.with_index()
      |> Enum.reject(fn {p, _i} -> MapSet.member?(held, key(p)) end)
      |> Enum.uniq_by(fn {p, _i} -> key(p) end)

    case missing do
      [] ->
        :same

      _ ->
        {out, rest} = Enum.flat_map_reduce(lines, missing, &due(&1, &2, order))
        text = out |> insert_rest(Enum.map(rest, &new_line/1)) |> Enum.join("\n")
        {last, _i} = List.last(missing)
        {:merged, text, last}
    end
  end

  # A file's line, with every missing publish recorded before it ahead.
  defp due(line, waiting, order) do
    at = Map.get(order, line_key(line))
    {due, later} = Enum.split_with(waiting, fn {_p, i} -> at != nil and i < at end)
    {Enum.map(due, &new_line/1) ++ [line], later}
  end

  # The lines left go after the last line, before the file's closing newline.
  defp insert_rest(out, []), do: out

  defp insert_rest(out, rest) do
    case List.last(out) do
      "" -> Enum.drop(out, -1) ++ rest ++ [""]
      _text -> out ++ rest ++ [""]
    end
  end

  defp new_line({p, _i}), do: line(p.path, p.commit, p.at, p.actor, p.note)

  defp key(p), do: {p.path, p.commit}

  defp line_key(line) do
    case Regex.run(@line, line) do
      [_, path, commit | _] -> {path, commit}
      nil -> nil
    end
  end

  # The publishes the library aggregate holds, oldest first: the stream's
  # own, so a line not written yet is still a publication.
  defp recorded_publishes(resident_id) do
    Commanded.aggregate_state(
      @app,
      Module.concat([Oneiroi, Seshat, Library, Aggregate]),
      Router.__stream_prefix__() <> resident_id
    )
    |> Map.get(:publishes, [])
    |> Enum.reverse()
  end

  # The latest publish of `path` the stream records, or nil.
  defp recorded_latest(resident_id, path) do
    resident_id
    |> recorded_publishes()
    |> Enum.filter(&(&1.path == path))
    |> List.last()
  end

  @doc "The publish of `path` recorded latest whose line PUBLISHED.md lacks, or nil (seshat/library#7)."
  def pending(resident_id, path) do
    with %{commit: sha} = p <- recorded_latest(resident_id, path),
         false <- listed?(resident_id, path, sha) do
      p
    else
      _ -> nil
    end
  end

  @doc """
  Every check `publish/5` makes, and nothing it writes: `{:ok, %{path,
  commit}}`, the draft a publish would publish, or the refusal it would
  give. The one statement of who may publish what (seshat#85), read by
  the publish and by the household reach read (seshat/household#8).
  """
  def check(resident_id, path, commit, %Actor{} = actor) do
    repo = {:resident, resident_id}

    with {:ok, path} <- Kinds.normalize(resident_id, to_string(path)),
         :ok <- may_publish(resident_id, path, actor),
         {:ok, drafts} <- drafts(repo, path),
         {:ok, sha} <- draft(drafts, commit, path),
         # Read whole before anything is recorded (seshat/library#6): only
         # a file known absent means nothing is published.
         {:ok, current, _blob} <- published_file(repo),
         :ok <- after_public(drafts, sha, latest_listed(current, path), path),
         # A publish recorded whose line is pending counts (seshat/library#7).
         :ok <- after_public(drafts, sha, recorded_commit(resident_id, path), path) do
      {:ok, %{path: path, commit: sha}}
    end
  end

  @doc """
  Every draft published in the resident's repository, oldest first:
  `%{path, commit, at, by, note}`, read from `PUBLISHED.md`.
  """
  def all(resident_id) do
    case SimaQian.repo_text({:resident, resident_id}, @file_name) do
      nil -> []
      text -> parse(text)
    end
  end

  @doc "The commit of `path` published last, or nil."
  def latest(resident_id, path) do
    resident_id
    |> all()
    |> Enum.filter(&(&1.path == path))
    |> List.last()
    |> then(&(&1 && &1.commit))
  end

  @doc "Whether `path` at `commit` (a full sha or a prefix) is published."
  def published?(resident_id, path, commit) when is_binary(commit) do
    Enum.any?(all(resident_id), &(&1.path == path and String.starts_with?(&1.commit, commit)))
  end

  def published?(_resident_id, _path, _commit), do: false

  # ---- who ----

  defp may_publish(resident_id, path, %Actor{kind: :resident, id: resident_id}) do
    cond do
      Kinds.kind_of(resident_id, path).kind == "human" ->
        {:error,
         Error.new(:seshat_publish_not_yours, :seshat_publish_not_yours_human, path: path)}

      # A book and her reading of it stay hers (seshat#98); the folder by
      # name, as Books would say it, without a call back into the library.
      String.starts_with?(path, "books/") ->
        {:error, Error.new(:seshat_book_private, :seshat_publish_book_private, path: path)}

      true ->
        :ok
    end
  end

  defp may_publish(resident_id, path, %Actor{kind: :witness, id: id}) do
    folder = Gaia.witness_folder(id)

    if resident_id in Gaia.witnessed_residents(id) and is_binary(folder) and
         String.starts_with?(path, "human/#{folder}/"),
       do: :ok,
       else:
         {:error,
          Error.new(:seshat_publish_not_yours, :seshat_publish_not_yours_witness, path: path)}
  end

  defp may_publish(_resident_id, path, _actor),
    do:
      {:error, Error.new(:seshat_publish_not_yours, :seshat_publish_not_yours_other, path: path)}

  # ---- which draft ----

  # The commits that changed the file, newest first: its drafts.
  defp drafts(repo, path) do
    case SimaQian.repo_history(repo, path, @drafts) do
      {:ok, [_ | _] = drafts} ->
        {:ok, Enum.map(drafts, & &1.commit)}

      _none ->
        {:error, Error.new(:seshat_no_such_document, :seshat_publish_no_drafts, path: path)}
    end
  end

  defp draft(drafts, commit, path) when is_binary(commit) and byte_size(commit) >= 7 do
    case Enum.filter(drafts, &String.starts_with?(&1, String.downcase(commit))) do
      [sha] ->
        {:ok, sha}

      _none ->
        {:error,
         Error.new(:seshat_publish_no_such_draft, :seshat_publish_draft_absent,
           path: path,
           commit: commit
         )}
    end
  end

  defp draft([latest | _], nil, _path), do: {:ok, latest}

  defp draft(_drafts, commit, path),
    do:
      {:error,
       Error.new(:seshat_publish_no_such_draft, :seshat_publish_draft_short,
         path: path,
         commit: to_string(commit)
       )}

  # Only a draft after the one public (the witness: "publish this draft"
  # on a later one, "already published" on that one or an earlier).
  defp after_public(_drafts, _sha, nil, _path), do: :ok

  defp after_public(drafts, sha, public, path) do
    if index(drafts, sha) < index(drafts, public),
      do: :ok,
      else:
        {:error,
         Error.new(:seshat_publish_already, :seshat_publish_not_after,
           path: path,
           published: String.slice(public, 0, 12)
         )}
  end

  defp latest_listed(current, path),
    do:
      current
      |> to_string()
      |> parse()
      |> Enum.filter(&(&1.path == path))
      |> List.last()
      |> then(&(&1 && &1.commit))

  defp recorded_commit(resident_id, path) do
    case recorded_latest(resident_id, path) do
      %{commit: sha} -> sha
      nil -> nil
    end
  end

  # Newest first, so a smaller index is a later draft; a public commit
  # past the window counts as the oldest.
  defp index(drafts, sha), do: Enum.find_index(drafts, &(&1 == sha)) || length(drafts)

  defp note(note) do
    case note |> to_string() |> String.trim() do
      "" -> "published"
      words -> words
    end
  end

  # ---- the record ----

  defp dispatch(resident_id, path, sha, note, actor) do
    command = %Commands.PublishDocument{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      path: path,
      commit: sha,
      note: note
    }

    Router.dispatch_sited(command)
  end

  # Recorded with its read copy late is recorded (seshat/library#7): the
  # line in PUBLISHED.md, which the house reads, is written all the same.
  defp recorded({:error, %{cause: :consistency_timeout}}), do: {:ok, :late}
  defp recorded(other), do: other

  # PUBLISHED.md as it stands: its words and blob, nil for both when the
  # repository says it is absent, or the repository's error when it can't
  # be read, so nothing goes ahead on a guess that it was absent.
  defp published_file(repo) do
    case SimaQian.repo_read(repo, @file_name) do
      {:ok, text, blob} -> {:ok, text, blob}
      {:error, %{kind: :sima_qian_repos_absent}} -> {:ok, nil, nil}
      {:error, _unread} = failed -> failed
    end
  end

  defp line(path, sha, at, actor, note),
    do: "- #{path} @ #{sha} · #{instant(at)} · #{who(actor)} · #{one_line(note)}"

  defp instant(%DateTime{} = at), do: DateTime.to_iso8601(at)
  defp instant(at), do: to_string(at)

  defp write(repo, text, blob, path, sha, actor) do
    SimaQian.repo_write(
      repo,
      [{:put, @file_name, text, blob}],
      "Published: #{path} @ #{String.slice(sha, 0, 12)}",
      SimaQian.repo_author(actor)
    )
  end

  defp header,
    do: """
    # PUBLISHED

    The drafts public to the household (seshat#85), oldest first, one a line: the file, the commit, when, by whom, and why. A draft is public at its commit only; a later one is public when it too is published. Written by the platform on every publish.

    """

  defp who(%{kind: kind, id: id}), do: "#{kind}:#{id}"
  defp who(%{"kind" => kind, "id" => id}), do: "#{kind}:#{id}"

  defp one_line(text), do: text |> String.split() |> Enum.join(" ")

  defp parse(text) do
    for line <- String.split(text, "\n"),
        [_, path, commit, at, by, note] <- [Regex.run(@line, line)],
        do: %{path: path, commit: commit, at: at, by: by, note: note}
  end
end

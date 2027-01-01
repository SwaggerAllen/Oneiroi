defmodule Oneiroi.Seshat.Library.Documents do
  @moduledoc """
  The command edge for documents (spec §6.5, F25, F27): a write through
  the flow, the adoption of a file made outside it, the reads, a
  witness's publish and a piece's discussion. The file is the record,
  in the resident's repository where the backup commits it (sima-qian
  #14's classes already name every kind's folder); the event is its
  provenance; the index runs after every write and adoption so a search
  sees the file at once rather than tomorrow.

  Who writes: either party, through a document write, into a kind the
  registry marks `:resident`, and a keepsake once (seshat#29); the
  platform's kinds (mail, feeds, correspondence, the journal) are
  refused here and written by their systems. Publishing is the
  witness's (spec §10's Library screen).
  """

  require Logger

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Config
  alias Oneiroi.Gaia
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Citations
  alias Oneiroi.Seshat.Commands
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Kinds
  alias Oneiroi.Seshat.Library.Index
  alias Oneiroi.Seshat.Library.IndexWorker
  alias Oneiroi.Seshat.Library.PlatformMatter
  alias Oneiroi.Seshat.Library.Publications
  alias Oneiroi.Seshat.Library.Router
  alias Oneiroi.Seshat.Library.UserKinds
  alias Oneiroi.Seshat.Library.WorkFiles
  alias Oneiroi.Seshat.Store
  alias Oneiroi.Seshat.Tables
  alias Oneiroi.SimaQian

  # Sobelow reads a `File` call on a built path as a traversal; every
  # path here is the repository root (sima-qian's setting under a
  # resident id the platform minted) joined with a path `Kinds.normalize/1`
  # accepted: plain segments under a registered folder, no `..`, no
  # leading slash. A request value reaches the filesystem only through
  # that check.

  @doc "Writes a file through the flow (`core: true` for a kind the platform writes, `note:` for what the writer says of this version, seshat#54); returns the path, the kind, whether anything changed, and whether the index ran clean."
  def write(resident_id, path, content, %Actor{} = actor, opts \\ []) when is_binary(content) do
    with {:ok, path} <- normalize(resident_id, path),
         :ok <- not_theme(path, Keyword.get(opts, :theme, false)),
         {:ok, run?} <- work_guard(resident_id, path, content, opts),
         {:ok, kind} <-
           writable_kind(resident_id, path, Keyword.get(opts, :core, false) or run?, actor),
         :ok <- size_ok(content),
         {:ok, files} <- SimaQian.repo_snapshot(repo(resident_id)),
         {:ok, current} <- held_at(resident_id, files, path),
         # The platform's own front matter (a publication,
         # seshat/library#20) is the platform's: kept as it stands.
         content = kept_matter(current, content, opts),
         # Each citation new in the write resolves for its writer, or
         # nothing is written; a short form is stored canonical (seshat#148).
         # A copy by reference is its source's bytes untransformed
         # (seshat#177): its words are not hers to resolve.
         {:ok, %{text: content, rewrites: rewrites}} <- cited(actor, content, current, opts),
         :ok <- name_folder(kind, path, current, actor, Keyword.get(opts, :kept_draft, false)),
         :ok <- not_kept(kind, path, current, content, resident_id),
         {:ok, _events} <-
           recorded(
             Router.dispatch_sited(%Commands.WriteDocument{
               actor: actor,
               at: Clock.now(),
               id: resident_id,
               path: path,
               kind: kind.kind,
               hash: hash(content),
               bytes: byte_size(content),
               note: note(Keyword.get(opts, :note)),
               edit: Keyword.get(opts, :edit),
               # The writing turn (seshat#100): its words inherit its taint.
               session_key: provenance(opts)[:session_key],
               turn_ref: provenance(opts)[:turn_ref],
               ledger: ledger(opts, actor),
               composed_for: provenance(opts)[:composed_for],
               source: Keyword.get(opts, :source)
             })
           ) do
      # The record first, as the aggregate may refuse; then the file,
      # through the repositories' port (sima-qian#57). The answer is the
      # file's (seshat/library#6): changed, unchanged, or not known.
      with {:ok, changed} <-
             put(resident_id, path, content, current, Map.get(files, path), actor) do
        indexed = after_commit(resident_id, [{path, content}])

        {:ok,
         %{path: path, kind: kind.kind, changed: changed, indexed: indexed, rewrites: rewrites}}
      end
    end
  end

  @doc """
  Whether an edit request was applied already (seshat/library#8): the
  path's latest version, as the library aggregate holds it, came from
  the request `digest` names, and `words`, the file as read now, are
  still that version's. Decided on the aggregate, never on the read
  copy, which is what may be late.
  """
  @spec edit_applied?(String.t(), String.t(), String.t(), binary()) :: boolean()
  def edit_applied?(resident_id, path, digest, words) when is_binary(digest) do
    stream = Router.__stream_prefix__() <> resident_id

    state =
      Commanded.aggregate_state(
        Module.concat([Oneiroi, Commanded]),
        Module.concat([Oneiroi, Seshat, Library, Aggregate]),
        stream
      )

    expected = hash(words)

    match?(%{edit: ^digest, hash: ^expected}, Map.get(state.documents, path))
  end

  @doc """
  Writes several new files of a kind the platform writes as one commit
  and one index run (seshat#98: a book's manifest, chapters and history).
  Every file is checked first (its path, its kind, its size), so a book
  that cannot land writes nothing; then each is recorded, then the files
  go together.
  """
  def write_all(resident_id, entries, %Actor{} = actor, message) when is_list(entries) do
    with {:ok, checked} <- check_all(resident_id, entries, actor),
         {:ok, files} <- SimaQian.repo_snapshot(repo(resident_id)),
         # Read before anything is recorded: unreadable stops here.
         {:ok, before} <- held_all(resident_id, files, Enum.map(checked, &elem(&1, 0))),
         :ok <- record_all(resident_id, checked, actor),
         changes =
           for({path, _kind, content} <- checked, do: {:put, path, content, Map.get(files, path)}),
         sent = for({path, _kind, content} <- checked, do: {path, content}),
         {:ok, _changed} <-
           committed(resident_id, changes, message, actor, sent, before, :write) do
      indexed = after_commit(resident_id, sent)
      {:ok, %{paths: Enum.map(checked, &elem(&1, 0)), indexed: indexed}}
    end
  end

  defp check_all(resident_id, entries, actor) do
    Enum.reduce_while(entries, {:ok, []}, fn {path, content}, {:ok, acc} ->
      with {:ok, path} <- normalize(resident_id, path),
           {:ok, kind} <- writable_kind(resident_id, path, true, actor),
           :ok <- size_ok(content) do
        {:cont, {:ok, [{path, kind, content} | acc]}}
      else
        refused -> {:halt, refused}
      end
    end)
    |> case do
      {:ok, acc} -> {:ok, Enum.reverse(acc)}
      refused -> refused
    end
  end

  defp record_all(resident_id, checked, actor) do
    Enum.reduce_while(checked, :ok, fn {path, kind, content}, :ok ->
      case recorded(
             Router.dispatch_sited(%Commands.WriteDocument{
               actor: actor,
               at: Clock.now(),
               id: resident_id,
               path: path,
               kind: kind.kind,
               hash: hash(content),
               bytes: byte_size(content),
               note: nil,
               ledger: ledger([], actor)
             })
           ) do
        {:ok, _events} -> {:cont, :ok}
        refused -> {:halt, refused}
      end
    end)
  end

  @doc """
  The platform's own front-matter keys written into files as they stand
  at the head (`Oneiroi.Seshat.Library.PlatformMatter`; a publication,
  seshat/library#20): each `{path, fun}` gives the file's text to `fun`
  and writes what it answers, recorded as a write by `actor` that keeps
  the version before's turn and ledger, since the author's words are
  unchanged (kumbukumbu#84, #134). A path not in the repository, or whose
  text `fun` leaves as it is, is passed over. Every file goes in one
  commit with `extra` (a removal), and the index runs after it. Answers
  the paths written.
  """
  @spec write_matter(
          String.t(),
          [{String.t(), (String.t() -> String.t())}],
          Actor.t(),
          String.t(),
          list()
        ) ::
          {:ok, %{paths: [String.t()]}} | {:error, term()}
  def write_matter(resident_id, entries, %Actor{} = actor, message, extra \\ []) do
    with {:ok, files} <- SimaQian.repo_snapshot(repo(resident_id)),
         {:ok, planned} <- matter_planned(resident_id, files, entries),
         :ok <- matter_recorded(resident_id, planned, actor) do
      changes = for({path, _old, new, sha} <- planned, do: {:put, path, new, sha}) ++ extra
      matter_committed(resident_id, planned, extra, changes, message, actor)
    end
  end

  defp matter_committed(_resident_id, _planned, _extra, [], _message, _actor),
    do: {:ok, %{paths: []}}

  defp matter_committed(resident_id, planned, extra, changes, message, actor) do
    written = for {path, _old, new, _sha} <- planned, do: {path, new}
    removed = for {:delete, path, _base} <- extra, do: {path, nil}
    before = Map.new(planned, fn {path, old, _new, _sha} -> {path, old} end)
    before = Enum.reduce(removed, before, fn {path, _}, acc -> Map.put(acc, path, :held) end)

    with {:ok, _} <-
           committed(resident_id, changes, message, actor, written ++ removed, before, :other) do
      _indexed = if written != [], do: after_commit(resident_id, written)
      {:ok, %{paths: Enum.map(written, &elem(&1, 0))}}
    end
  end

  defp matter_planned(resident_id, files, entries) do
    Enum.reduce_while(entries, {:ok, []}, fn {path, fun}, {:ok, acc} ->
      case held_at(resident_id, files, path) do
        {:ok, nil} ->
          {:cont, {:ok, acc}}

        {:ok, old} ->
          {:cont, {:ok, planned_one(path, old, fun.(old), files) ++ acc}}

        failed ->
          {:halt, failed}
      end
    end)
    |> case do
      {:ok, acc} -> {:ok, Enum.reverse(acc)}
      failed -> failed
    end
  end

  defp planned_one(_path, old, old, _files), do: []
  defp planned_one(path, old, new, files), do: [{path, old, new, Map.get(files, path)}]

  defp matter_recorded(resident_id, planned, actor) do
    Enum.reduce_while(planned, :ok, fn {path, old, new, _sha}, :ok ->
      carried = carried(resident_id, path, old)

      case recorded(
             Router.dispatch_sited(%Commands.WriteDocument{
               actor: actor,
               at: Clock.now(),
               id: resident_id,
               path: path,
               kind: Kinds.kind_of(resident_id, path).kind,
               hash: hash(new),
               bytes: byte_size(new),
               note: nil,
               session_key: carried.session_key,
               turn_ref: carried.turn_ref,
               ledger: carried.ledger
             })
           ) do
        {:ok, _events} -> {:cont, :ok}
        refused -> {:halt, refused}
      end
    end)
  end

  # A write keeps the platform's keys the file holds and never sets its
  # own: a new file holds none, whatever its words typed (seshat/library#20);
  # a copy by reference is its source's bytes (seshat#177).
  defp kept_matter(current, content, opts) do
    cond do
      Keyword.get(opts, :source) -> content
      current == nil -> PlatformMatter.strip(content)
      true -> kept_from(current, content)
    end
  end

  defp kept_from(current, content) do
    Enum.reduce(PlatformMatter.keys(), PlatformMatter.strip(content), fn key, text ->
      kept_key(text, key, PlatformMatter.get(current, key))
    end)
  end

  # A file that came in outside a write (adopted as found) holds no
  # platform keys it did not earn there: they are dropped by a commit
  # that is no new draft (seshat/library#20), the adoption itself as it
  # was.
  defp unmatter(_resident_id, [], _actor, _why), do: :ok

  defp unmatter(resident_id, paths, actor, why) do
    case write_matter(
           resident_id,
           Enum.map(paths, &{&1, fn t -> PlatformMatter.strip(t) end}),
           actor,
           why
         ) do
      {:ok, _written} ->
        :ok

      {:error, error} ->
        Logger.warning(
          "seshat: a file's platform front matter was not dropped",
          [component: "seshat"] ++ Oneiroi.Error.metadata(error)
        )

        :ok
    end
  end

  # A move carries the publication with the lineage (seshat/library#20):
  # the file keeps the `published` key the platform wrote for the
  # document's publication now, byte for byte as it travelled; any other
  # platform key (one naming a commit not public now, a classification,
  # which no library file earns) is dropped by a commit that is no new
  # draft.
  defp moved_matter(resident_id, to, content, actor) do
    public = Publications.latest(resident_id, to)

    kept? =
      is_binary(public) and
        match?(%{"commit" => ^public}, PlatformMatter.get(content, "published"))

    clean = fn text ->
      text = PlatformMatter.delete(text, "classification")
      if kept?, do: text, else: PlatformMatter.delete(text, "published")
    end

    if clean.(content) == content do
      :ok
    else
      case write_matter(
             resident_id,
             [{to, clean}],
             actor,
             "Moved: #{to}, the platform's front matter dropped"
           ) do
        {:ok, _written} ->
          :ok

        {:error, error} ->
          Logger.warning(
            "seshat: a moved file's platform front matter was not dropped",
            [component: "seshat"] ++ Oneiroi.Error.metadata(error)
          )

          :ok
      end
    end
  end

  defp matterless(paths_contents),
    do: for({path, text} <- paths_contents, PlatformMatter.strip(text) != text, do: path)

  defp kept_key(text, _key, nil), do: text
  defp kept_key(text, key, value), do: PlatformMatter.put(text, key, value)

  # The turn and ledger of the version holding `words`, as provenance
  # reads it (kumbukumbu#101, #134): a written one's, its derived labels
  # where they were derived again; an adopted one's, the common room;
  # none known, none, as provenance has none for it either.
  defp carried(resident_id, path, words) do
    digest = hash(words)
    versions = Scope.resident(resident_id, fn -> Tables.versions(path) end)

    case Enum.find(versions, &(&1.act == "written" and &1.hash == digest)) do
      %{} = v ->
        id = "#{path}@#{digest}"

        ledger =
          case Oneiroi.Kumbukumbu.derived_labels(resident_id, "file", [id]) do
            %{^id => labels} -> Oneiroi.Kumbukumbu.labels_ledger(labels)
            _none -> v.ledger
          end

        %{session_key: v.session_key, turn_ref: v.turn_ref, ledger: ledger}

      nil ->
        if Enum.any?(versions, &(&1.act == "adopted" and &1.hash == digest)),
          do: %{session_key: nil, turn_ref: nil, ledger: common_room_ledger()},
          else: %{session_key: nil, turn_ref: nil, ledger: nil}
    end
  end

  @doc "Adopts a file found in the repository under a kind's folder, as it is; its row is brought up to date and an index run asked for."

  def adopt(resident_id, path, %Actor{} = actor) do
    with {:ok, path} <- normalize(resident_id, path),
         :ok <- not_originals(path),
         {:ok, content} <- read_file(resident_id, path),
         kind = Kinds.kind_of(resident_id, path),
         {:ok, events} <-
           recorded(
             Router.dispatch_sited(%Commands.AdoptDocument{
               actor: actor,
               at: Clock.now(),
               id: resident_id,
               path: path,
               kind: kind.kind,
               hash: hash(content),
               bytes: byte_size(content)
             })
           ) do
      indexed = after_commit(resident_id, [{path, content}])

      :ok =
        unmatter(
          resident_id,
          matterless([{path, content}]),
          actor,
          "Adopted: #{path}, the platform's front matter dropped"
        )

      {:ok, %{path: path, kind: kind.kind, adopted: events != [], indexed: indexed}}
    end
  end

  @doc """
  Adopts every unadopted file under the kinds' folders and runs the index
  once: the library half of an import (sima-qian#15). A path the
  library cannot name (a segment the registry refuses) is skipped and
  returned, so the import can say it did not transfer; the index runs
  once over everything adopted rather than once per file, because an
  import of a repository with hundreds of files is the case this exists
  for and each run reads every document row. A file of a decided kind
  (a keepsake, the wiki, the system shelf; seshat#29, #31) is never
  adopted here: it stays on offer in `unadopted/1`, to be decided into
  the library one by one.
  """
  def adopt_all(resident_id, %Actor{} = actor) do
    # Her kinds first (seshat#51): a folder's kind.json makes its files
    # adoptable on the same pass.
    _ = UserKinds.load(resident_id, actor)

    with paths when is_list(paths) <- unadopted(resident_id) do
      paths = Enum.reject(paths, &Kinds.decided?/1)

      {adopted, skipped} =
        Enum.split_with(paths, &(register(resident_id, &1, actor) == :ok))

      indexed = adopted == [] or foreground_run(resident_id, actor)
      {:ok, %{adopted: adopted, skipped: skipped, indexed: indexed}}
    end
  end

  @doc """
  Registers the files the originals import copied (seshat#28), each
  `%{path, provenance}` with the provenance `%{source, commit, path,
  blob}`, as found on disk, and runs the index once when any was new. A
  path registered already is no event, so a run at the same commit
  changes nothing. The records system copied and verified the bytes;
  this only registers what is there.
  """

  def adopt_originals(resident_id, files, %Actor{} = actor) when is_list(files) do
    with {:ok, adopted} <- register_originals(resident_id, files, actor) do
      indexed = adopted == [] or foreground_run(resident_id, actor)
      {:ok, %{adopted: adopted, indexed: indexed}}
    end
  end

  defp register_originals(resident_id, files, actor) do
    Enum.reduce_while(files, {:ok, []}, fn %{path: path, provenance: provenance}, {:ok, acc} ->
      with {:ok, path} <- normalize(resident_id, path),
           true <- Kinds.originals?(path) || refused_original(path),
           {:ok, content} <- read_file(resident_id, path),
           {:ok, events} <-
             recorded(
               Router.dispatch_sited(%Commands.AdoptDocument{
                 actor: actor,
                 at: Clock.now(),
                 id: resident_id,
                 path: path,
                 kind: Kinds.kind_of(resident_id, path).kind,
                 hash: hash(content),
                 bytes: byte_size(content),
                 provenance: provenance
               })
             ) do
        {:cont, {:ok, if(events == [], do: acc, else: acc ++ [path])}}
      else
        {:error, _} = refused -> {:halt, refused}
      end
    end)
  end

  defp refused_original(path),
    do: {:error, Error.new(:seshat_path_invalid, :seshat_documents_original_outside, path: path)}

  # A kind that takes originals is registered only with its provenance,
  # through `adopt_originals/3`: an ordinary adoption would register the
  # file as found, with nothing saying which source and commit it is.
  defp not_originals(path) do
    if Kinds.originals?(path),
      do:
        {:error,
         Error.new(:seshat_originals_only, :seshat_documents_adopt_originals_only, path: path)},
      else: :ok
  end

  defp register(resident_id, path, actor) do
    with {:ok, path} <- normalize(resident_id, path),
         {:ok, content} <- read_file(resident_id, path),
         {:ok, _events} <-
           recorded(
             Router.dispatch_sited(%Commands.AdoptDocument{
               actor: actor,
               at: Clock.now(),
               id: resident_id,
               path: path,
               kind: Kinds.kind_of(resident_id, path).kind,
               hash: hash(content),
               bytes: byte_size(content)
             })
           ) do
      unmatter(
        resident_id,
        matterless([{path, content}]),
        actor,
        "Adopted: #{path}, the platform's front matter dropped"
      )
    else
      _refused -> :error
    end
  end

  @doc "Files under a kind's folder, and keepsakes at the root, that no document registers, sorted; what the Library screen offers to adopt."

  def unadopted(resident_id) do
    with {:ok, files} <- SimaQian.repo_snapshot(repo(resident_id)) do
      registered = resident_id |> list() |> MapSet.new(& &1.path)
      tombstones = resident_id |> Citations.path_history_tombstones() |> MapSet.new()

      resident_id
      |> Kinds.all()
      |> Enum.reject(&(&1.adoption == :originals or is_nil(&1.folder)))
      |> Enum.flat_map(fn kind -> SimaQian.repo_under(files, kind.folder) end)
      |> Enum.concat(keepsakes_at(files))
      # Registered, or an archive's tombstone file, which is no document
      # to adopt (seshat#45 as amended by #144).
      |> Enum.reject(&(MapSet.member?(registered, &1) or MapSet.member?(tombstones, &1)))
      |> Enum.sort()
    end
  end

  # The keepsakes' files at the root, registered or not (seshat#29).
  defp keepsakes_at(files) do
    files
    |> Map.keys()
    |> Enum.filter(&(not String.contains?(&1, "/") and Kinds.keepsake_name?(&1)))
    |> Enum.sort()
  end

  @doc "The registered documents, by kind then path."
  def list(resident_id), do: Scope.resident(resident_id, fn -> Tables.documents() end)

  @doc """
  One document: its row and its content as on disk. The one read of a
  document's text, the witness's (`GET .../library/documents/*path`)
  and the resident's (`library_read`) alike. A path the registry lacks
  is `seshat_not_adopted` when the file is there under a kind's folder
  and `seshat_no_such_document` when it is not; a registered document
  whose file is gone is `seshat_document_missing`, never "no such
  document", because the registry holding it is the fact that matters.
  """

  def fetch(resident_id, path) do
    with {:ok, path} <- normalize(resident_id, path),
         current = SimaQian.repo_text(repo(resident_id), path),
         {:ok, row} <- registered(resident_id, path, current),
         {:ok, content} <- present(row, current) do
      {:ok, %{document: row, content: content, discussions: discussions(resident_id, path)}}
    end
  end

  @doc """
  Her document's words at a commit of her repository (seshat/library#3):
  as `fetch/2` reads it, the words those the file had at `commit`, with
  `commit` the full sha answered and `head` the commit that last changed
  the path. A commit her repository does not hold, or one at which the
  path did not exist, is refused by name, never answered at her latest.
  Who may read is the caller's, unchanged.
  """
  def fetch_at(resident_id, path, commit) when is_binary(commit) do
    with {:ok, path} <- normalize(resident_id, path),
         {:ok, row} <- registered(resident_id, path, SimaQian.repo_text(repo(resident_id), path)),
         {:ok, full} <- known_commit(resident_id, path, commit),
         {:ok, content} <- words_at(resident_id, path, full) do
      {:ok,
       %{
         document: row,
         content: content,
         discussions: discussions(resident_id, path),
         commit: full,
         head: last_changed(resident_id, path)
       }}
    end
  end

  @doc "The commit that last changed `path` in her repository, or nil."
  def last_changed(resident_id, path) do
    case SimaQian.repo_log(repo(resident_id), path, 1) do
      {:ok, [%{sha: sha} | _]} -> sha
      _none -> nil
    end
  end

  defp known_commit(resident_id, path, commit) do
    case SimaQian.repo_resolve(repo(resident_id), String.trim(commit)) do
      {:ok, full} ->
        {:ok, full}

      {:error, _absent_or_ambiguous} ->
        {:error,
         Error.new(:seshat_commit_unknown, :seshat_documents_read_at_unknown,
           path: path,
           commit: commit
         )}
    end
  end

  defp words_at(resident_id, path, full) do
    case SimaQian.repo_text_at(repo(resident_id), full, path) do
      text when is_binary(text) ->
        {:ok, text}

      nil ->
        {:error,
         Error.new(:seshat_path_absent_at_commit, :seshat_documents_read_at_absent,
           path: path,
           commit: full
         )}
    end
  end

  # The files one `SimaQian.repo_blobs/2` call reads, as the index reads them.
  @words_batch 250

  @doc """
  The words of `paths` at the head `files` names (`path => blob sha`),
  read together through the blob cache a batch at a time (sima-qian#90),
  `path => words`: what `fetch/2` answers as content for each, without
  its row, its discussions or a repository read a file. A path the tree
  lacks, or a blob that could not be read, is left out.
  """
  @spec words(String.t(), map(), [String.t()]) :: %{String.t() => String.t()}
  def words(resident_id, files, paths) do
    located = for p <- Enum.uniq(paths), sha = Map.get(files, p), do: {p, sha}

    located
    |> Enum.chunk_every(@words_batch)
    |> Enum.flat_map(fn batch ->
      read = SimaQian.repo_blobs(repo(resident_id), Enum.map(batch, &elem(&1, 1)))
      for {p, sha} <- batch, bytes = Map.get(read, sha), is_binary(bytes), do: {p, bytes}
    end)
    |> Map.new()
  end

  @doc """
  One document by the name a search hit, a footnote or a citation gives
  it, read as `fetch/2` reads it: a path (`correspondence/<a>/<b>.md`),
  a path with a passage anchor (`writing/<slug>.md#3`, which the
  registry's segments cannot contain, so the anchor is never part of a
  path), or a citation of the resident's own slug
  (`<slug>:writing/<slug>`, resolved to its file as citations resolve).
  A citation of another resident's slug is refused by name. A pinned
  citation of her own document is the explicit read at the pin
  (seshat#146, amending #27): the lineage's bytes at that commit, from
  the path it had then, its row the lineage's now, and `pinned` the
  commit; a pin that binds nothing is refused in seshat#152's words.
  """
  def read(resident_id, name) when is_binary(name) do
    name = String.trim(name)

    case pinned_citation(resident_id, name) do
      {:ok, occ} -> read_pinned(resident_id, occ)
      :none -> with {:ok, path} <- path_named(resident_id, name), do: fetch(resident_id, path)
    end
  end

  def read(resident_id, _name), do: fetch(resident_id, nil)

  defp pinned_citation(resident_id, name) do
    with [%{target: ^name, pin: pin, form: :resident} = occ] when is_binary(pin) <-
           Citations.extract(name),
         {:ok, %{slug: own}} <- AgathosDaimon.fetch(resident_id),
         true <- occ.slug == own and is_nil(occ[:server]),
         true <- Citations.occurrences_document?(occ) and occ.kind not in ["web", "doc"] do
      {:ok, occ}
    else
      _not_pinned -> :none
    end
  end

  defp read_pinned(resident_id, occ) do
    {:ok, r} = AgathosDaimon.fetch(resident_id)

    case Citations.resolution_follow(%{id: resident_id, slug: r.slug}, occ, pinned: true) do
      {:ok, %{content: content, opens: opens}} when is_binary(content) ->
        row =
          Scope.resident(resident_id, fn -> Tables.document(opens.path) end) ||
            %Store.Document{path: opens.path, kind: opens.kind}

        {:ok, %{document: row, content: content, discussions: [], pinned: occ.pin}}

      {:ok, _no_bytes} ->
        {:error,
         Error.new(:seshat_pin_unread, :seshat_documents_read_pinned_empty,
           path: occ.target,
           why: Citations.reasons_words(:no_such_revision, path: occ.ref, pin: occ.pin)
         )}

      {:unresolved, %{words: words}} ->
        {:error,
         Error.new(:seshat_pin_unread, :seshat_documents_read_pinned,
           path: occ.target,
           why: words
         )}
    end
  end

  defp path_named(resident_id, name) do
    case Citations.extract(name) do
      [%{target: ^name, slug: slug, kind: kind} = c] ->
        ref = Oneiroi.Ref.anchored(c)

        {:ok, %{slug: own}} = AgathosDaimon.fetch(resident_id)

        cond do
          slug != own -> :other
          kind in ["web", "doc"] -> external_path(resident_id, kind, ref)
          true -> {:ok, Citations.document_path(kind, ref)}
        end
        |> case do
          :other ->
            {:error,
             Error.new(:seshat_other_resident, :seshat_documents_read_other_resident,
               target: name
             )}

          found ->
            found
        end

      _not_a_citation ->
        {:ok, name |> String.split("#", parts: 2) |> hd()}
    end
  end

  # An external source's citation reads its latest copy (seshat#46).
  defp external_path(resident_id, kind, ref) do
    key = ref |> String.split("#") |> hd()

    case Scope.resident(resident_id, fn -> Tables.external_by_key(key) end) do
      %{kind: ^kind, path: path} when is_binary(path) -> {:ok, path}
      _none -> {:error, Error.new(:seshat_external_not_fetched, :seshat_documents_read_external)}
    end
  end

  @doc "A witness publishes a piece at a URL: the event first, then the file's status set to published with it, which the index reads."
  def publish(resident_id, path, url, %Actor{kind: :witness} = actor),
    do: record_published(resident_id, path, url, actor)

  def publish(_resident_id, _path, _url, %Actor{}),
    do: {:error, Error.new(:seshat_not_the_witness, :seshat_documents_publish_witness_only)}

  @doc """
  Records a piece published at a URL by whoever brings the URL back: the
  witness by hand, or the reader for a piece the witness approved and
  published from its Substack draft (seshat#42, `PieceReviews`).
  """
  def record_published(resident_id, path, url, %Actor{} = actor) do
    with {:ok, path} <- normalize(resident_id, path),
         {:ok, _} <-
           recorded(
             Router.dispatch_sited(%Commands.PublishPiece{
               actor: actor,
               at: Clock.now(),
               id: resident_id,
               path: path,
               url: url
             })
           ),
         {:ok, %{content: content}} <- fetch(resident_id, path),
         {:ok, _} <-
           write(
             resident_id,
             path,
             Citations.with_frontmatter(content, %{"status" => "published", "published" => url}),
             actor
           ) do
      :ok
    end
  end

  @doc "The keepsakes, by name: each row with its note, the resident's why, when she has given one (seshat#32)."
  def keepsakes(resident_id),
    do: resident_id |> list() |> Enum.filter(&(&1.kind == "keepsake")) |> Enum.sort_by(& &1.path)

  @doc """
  Archives a document (seshat#45): its words, whole, to `archive/<path>`
  under frontmatter saying who archived it, when and why; a tombstone at
  the old path naming where it went and why, so a citation of it still
  resolves; both out of the index. Nothing is deleted. Either party.
  """

  def archive(resident_id, path, why, %Actor{} = actor) do
    to = "archive/" <> to_string(path)
    when_ = Clock.now() |> DateTime.to_date() |> Date.to_iso8601()
    who = Atom.to_string(actor.kind)

    with {:ok, path} <- normalize(resident_id, path),
         {:ok, content, sha} <- read_with_sha(resident_id, path),
         # What the archive's path holds, read before anything is recorded:
         # unreadable stops here, and nothing changed (seshat/library#6).
         {:ok, at_to} <- held(resident_id, to) do
      archived =
        "---\narchived_from: #{path}\narchived_by: #{who}\narchived_at: #{when_}\nwhy: #{inspect(to_string(why))}\n---\n" <>
          content

      tombstone =
        "# Archived\n\nThis document was archived on #{when_} by the #{who}: its words, whole, are at #{to}. Why: #{why}\n"

      command = %Commands.ArchiveDocument{
        actor: actor,
        at: Clock.now(),
        id: resident_id,
        path: path,
        to: to,
        why: why,
        archived_hash: hash(archived),
        archived_bytes: byte_size(archived),
        tombstone_hash: hash(tombstone),
        tombstone_bytes: byte_size(tombstone)
      }

      with {:ok, _} <- recorded(Router.dispatch_sited(command)),
           {:ok, _changed} <-
             committed(
               resident_id,
               [{:put, to, archived, :any}, {:put, path, tombstone, sha}],
               "Archive: #{path}",
               actor,
               [{to, archived}, {path, tombstone}],
               %{to => at_to, path => content},
               :other
             ) do
        _asked = request_index(resident_id, [], true)
        {:ok, %{from: path, to: to}}
      end
    end
  end

  @doc "Makes a root file a keepsake (seshat#44): a deliberate act, by either party; from then it is never written again."
  def register_keepsake(resident_id, path, %Actor{} = actor) do
    with {:ok, path} <- normalize(resident_id, path),
         :ok <- not_theme(path, false),
         {:ok, _} <-
           Router.dispatch_sited(%Commands.RegisterKeepsake{
             actor: actor,
             at: Clock.now(),
             id: resident_id,
             path: path
           }) do
      :ok
    end
  end

  @doc "Records why a keepsake mattered, in the resident's words (seshat#32)."
  def note_keepsake(resident_id, path, note, %Actor{} = actor) do
    with {:ok, path} <- normalize(resident_id, path),
         {:ok, _} <-
           Router.dispatch_sited(%Commands.NoteKeepsake{
             actor: actor,
             at: Clock.now(),
             id: resident_id,
             path: path,
             note: note
           }) do
      :ok
    end
  end

  @doc "Links a session to a piece as its discussion."
  def discuss(resident_id, path, session_key, %Actor{} = actor) when is_binary(session_key) do
    with {:ok, path} <- normalize(resident_id, path),
         {:ok, _} <-
           Router.dispatch_sited(%Commands.OpenDiscussion{
             actor: actor,
             at: Clock.now(),
             id: resident_id,
             path: path,
             session_key: session_key
           }) do
      :ok
    end
  end

  def discussions(resident_id, path),
    do: Scope.resident(resident_id, fn -> Tables.discussions(path) end)

  @doc """
  Its author classifies a document (seshat#102, kumbukumbu#85): whose
  life and which domain, or the common room (`domain` nil), with her
  note. What a delivery of its words is gated by from then on, until
  she classifies it again.
  """
  def classify(resident_id, path, person, domain, note, %Actor{} = actor) do
    with {:ok, path} <- normalize(resident_id, path),
         :ok <- declared(resident_id, person, domain),
         {:ok, _events} <-
           Router.dispatch_sited(%Commands.ClassifyDocument{
             actor: actor,
             at: Clock.now(),
             id: resident_id,
             note: note(note) || "classified",
             path: path,
             person: domain && person,
             domain: domain
           }) do
      {:ok, %{path: path, person: domain && person, domain: domain}}
    end
  end

  @doc """
  The witness proposes a classification (seshat#103; his ruling,
  2026-11-21: "I need to be able to propose classification on her
  files"): `person` and `domain` as `classify/6` takes them, a declared
  domain or nil for the common room. It classifies nothing until she
  accepts.
  """
  def propose_classification(resident_id, path, person, domain, note, %Actor{} = actor) do
    with {:ok, path} <- normalize(resident_id, path),
         :ok <- declared(resident_id, person, domain),
         {:ok, _events} <-
           Router.dispatch_sited(%Commands.ProposeClassification{
             actor: actor,
             at: Clock.now(),
             id: resident_id,
             note: note(note) || "proposed",
             path: path,
             person: domain && person,
             domain: domain
           }) do
      {:ok, %{path: path, person: domain && person, domain: domain}}
    end
  end

  @doc "Her answer to his proposal (seshat#103): accepted, `DocumentClassified` is hers."
  def answer_classification(resident_id, path, accept, note, %Actor{} = actor) do
    with {:ok, path} <- normalize(resident_id, path),
         waiting = Enum.find(classification_proposals(resident_id), &(&1.path == path)),
         {:ok, _events} <-
           Router.dispatch_sited(%Commands.AnswerClassification{
             actor: actor,
             at: Clock.now(),
             id: resident_id,
             note: note(note) || if(accept, do: "accepted", else: "declined"),
             path: path,
             accept: accept == true
           }),
         do:
           {:ok,
            %{path: path, accepted: accept == true, domain: waiting && waiting.proposed_domain}}
  end

  @doc "The documents with a proposal waiting (seshat#103), oldest first."
  def classification_proposals(resident_id),
    do: Scope.resident(resident_id, fn -> Tables.classification_proposals() end)

  # Only a declared domain classifies a document (agathos-daimon#57).
  defp declared(resident_id, person, domain) do
    if Oneiroi.AgathosDaimon.domain_declared?(resident_id, person, domain),
      do: :ok,
      else:
        {:error,
         Error.new(:seshat_domain_undeclared, :seshat_classify_document_undeclared,
           domain: domain
         )}
  end

  @doc """
  Moves a document from one path to another (seshat#39): from one kind to
  another when the folders differ, its bytes unchanged. The mover may
  write both kinds (`write/4`'s rule, so a system's own kinds and the
  originals never move, and the witness's own folder is his); the old
  path is a registered document whose file is what was registered; the
  new path holds nothing, registered or on disk. Into a keepsake, the
  new name is a keepsake's (a text file at the root). The file is renamed
  in the repository, the index re-keyed without an embedding, and a
  citation of the old path follows to the new one.
  """
  def move(resident_id, from, to, %Actor{} = actor, opts \\ []) do
    core = Keyword.get(opts, :core, false)

    with {:ok, from} <- normalize(resident_id, from),
         {:ok, to} <- normalize(resident_id, to),
         :ok <- not_theme(from, false),
         :ok <- not_theme(to, false),
         {:ok, from_kind} <- movable(resident_id, from, actor, core),
         {:ok, to_kind} <- movable(resident_id, to, actor, core),
         :ok <- target_free(to, held(resident_id, to)),
         {:ok, content, sha} <- source(resident_id, from),
         {:ok, _events} <-
           recorded(
             Router.dispatch_sited(%Commands.MoveDocument{
               actor: actor,
               at: Clock.now(),
               id: resident_id,
               from: from,
               to: to,
               from_kind: from_kind.kind,
               to_kind: to_kind.kind,
               hash: hash(content)
             })
           ),
         {:ok, _changed} <-
           committed(
             resident_id,
             [{:create, to, content}, {:delete, from, sha}],
             "Move: #{from} to #{to}",
             actor,
             [{to, content}, {from, nil}],
             %{to => nil, from => content},
             :other
           ) do
      # The citations moved with the file: memory hears them under the
      # new path and drops the old (kumbukumbu#53), in the run the move
      # asks for (seshat/library#5).
      _asked = request_index(resident_id, [], true)
      :ok = moved_matter(resident_id, to, content, actor)
      {:ok, %{from: from, to: to, kind: to_kind.kind}}
    end
  end

  # A kind the mover could write a file into, by `write/4`'s rule.
  # `core`, as for write/5: the platform's own kinds (an external copy,
  # seshat#74) are moved by the platform's hand alone.
  defp movable(resident_id, path, actor, core) do
    case Kinds.kind_of(resident_id, path) do
      nil ->
        {:error, Error.new(:seshat_path_invalid, :seshat_documents_move_no_kind, path: path)}

      _kind ->
        case writable_kind(resident_id, path, core, actor) do
          {:ok, kind} ->
            {:ok, kind}

          {:error, e} ->
            {:error,
             Error.new(:seshat_not_movable, :seshat_documents_move_kind,
               path: path,
               reason: e.meaning
             )}
        end
    end
  end

  # Unreadable is not free: the move stops before anything is recorded.
  defp target_free(_to, {:ok, nil}), do: :ok

  defp target_free(to, {:ok, _words}),
    do: {:error, Error.new(:seshat_move_target_taken, :seshat_documents_move_taken, path: to)}

  defp target_free(_to, {:error, _unread} = failed), do: failed

  defp source(resident_id, from) do
    case SimaQian.repo_read(repo(resident_id), from) do
      {:ok, content, sha} ->
        {:ok, content, sha}

      {:error, %{kind: :sima_qian_repos_absent}} ->
        {:error, Error.new(:seshat_no_such_document, :seshat_documents_move_absent, path: from)}

      {:error, _unread} = failed ->
        failed
    end
  end

  @doc """
  Removes a document of a removable kind (seshat#33): the act is an
  event with its actor, the file leaves the repository, and the index
  forgets its chunks. A scratch document is either party's to remove; a
  human one only the witness's, as only the witness writes it.
  """

  def remove(resident_id, path, %Actor{} = actor) do
    with {:ok, path} <- normalize(resident_id, path),
         kind when not is_nil(kind) <- Kinds.kind_of(resident_id, path),
         :ok <- removable(kind, actor),
         command = %Commands.RemoveDocument{
           actor: actor,
           at: Clock.now(),
           id: resident_id,
           path: path,
           kind: kind.kind
         },
         # Asked before the file goes (seshat/library#6): a removal the
         # library would refuse leaves the file where it is.
         :ok <- Router.refusal(command),
         {:ok, _} <- unwrite(resident_id, path, actor),
         {:ok, _events} <- recorded(Router.dispatch_sited(command)) do
      # The index forgets its chunks, and a removed document's citations
      # are taken back (kumbukumbu#53), in the run it asks for.
      _asked = request_index(resident_id, [], true)
      :ok
    else
      nil ->
        {:error, Error.new(:seshat_path_invalid, :seshat_documents_remove_no_kind, path: path)}

      other ->
        other
    end
  end

  defp removable(kind, %Actor{kind: by}) do
    cond do
      not Kinds.removable?(kind) ->
        {:error, Error.new(:seshat_not_removable, :seshat_documents_remove_kind, kind: kind.kind)}

      kind.access == :witness and by != :witness ->
        {:error,
         Error.new(:seshat_kind_not_writable, :seshat_documents_remove_witness_only,
           kind: kind.kind
         )}

      # A plugin's files go when both parties agree, by the platform's
      # hand (seshat#47), never by either party's document tool.
      kind.access == :core and by not in [:job, :platform] ->
        {:error, Error.new(:seshat_not_removable, :seshat_documents_remove_core, kind: kind.kind)}

      true ->
        :ok
    end
  end

  # ---- helpers ----

  # Name-folders (seshat#81): a witness's new document in human/ goes in
  # the folder named for them, human/<name>/, made by its first file. A
  # file already written keeps its place, since a moved file breaks the
  # citations of it.
  # A draft of his the platform keeps (seshat#55) goes where the lease
  # put it, in his folder once he has one.
  defp name_folder(_kind, _path, _current, _actor, true), do: :ok

  defp name_folder(%{kind: "human"}, path, nil, %Actor{kind: :witness, id: id}, false) do
    case Gaia.witness_folder(id) do
      nil ->
        {:error, Error.new(:seshat_witness_unnamed, :seshat_documents_witness_unnamed)}

      folder ->
        if String.starts_with?(path, "human/#{folder}/"),
          do: :ok,
          else:
            {:error,
             Error.new(:seshat_not_your_folder, :seshat_documents_not_your_folder,
               path: path,
               folder: "human/#{folder}/"
             )}
    end
  end

  defp name_folder(_kind, _path, _current, _actor, _kept), do: :ok

  defp provenance(opts), do: Keyword.get(opts, :provenance) || %{}

  defp cited(actor, content, current, opts) do
    if Keyword.get(opts, :source),
      do: {:ok, %{text: content, rewrites: []}},
      else: Citations.at_write_check(actor, content, previous: current)
  end

  # Nothing writes unclassified (kumbukumbu#134): a version no turn of
  # hers wrote (the witness's, the platform's) is the common room, hers
  # or his to classify after (seshat#102, #103). A file rendered from
  # rows (`rows: true`) is its rows' to label, and a resident's write
  # with no ledger keeps none, as before labels were kept.
  defp ledger(opts, %Actor{kind: kind}) do
    case provenance(opts)[:ledger] do
      nil when kind != :resident ->
        if Keyword.get(opts, :rows, false), do: nil, else: common_room_ledger()

      ledger ->
        ledger
    end
  end

  @doc "The common room as a kept ledger (kumbukumbu#134): a version no turn of hers wrote."
  def common_room_ledger, do: Oneiroi.Kumbukumbu.labels_ledger([%{"kind" => "common_room"}])

  @doc "The SHA-256 of a file's bytes, hex, lower case: what decides a re-embed."
  @spec hash(binary()) :: String.t()
  def hash(content), do: :crypto.hash(:sha256, content) |> Base.encode16(case: :lower)

  defp normalize(resident_id, path), do: Kinds.normalize(resident_id, path)

  # A version's note (seshat#54): words, trimmed, or nothing.
  defp note(note) when is_binary(note) do
    case String.trim(note) do
      "" -> nil
      words -> words
    end
  end

  defp note(_none), do: nil

  # THEME.md is written only through the theme (seshat#56), whose checks
  # run first: the witness's set, or her proposal once he accepts it.
  defp not_theme("THEME.md", false),
    do: {:error, Error.new(:seshat_theme_file, :seshat_documents_theme_file)}

  defp not_theme(_path, _through_theme), do: :ok

  # The `work` kind's rule (seshat/kinds#2, sunna/queue#39): written by the
  # platform and by a live run of the plugin whose root it is; a state
  # write from a run stays inside its root. `{:ok, true}` lets a run's
  # write into the platform-written kind.
  defp work_guard(resident_id, path, content, opts) do
    core = Keyword.get(opts, :core, false)
    base = Keyword.get(opts, :base)
    # Only a write the rule can refuse asks which run holds its
    # conversation: one into the kind, or one naming a base.
    asks? = not core and (String.starts_with?(path, WorkFiles.folder()) or is_binary(base))

    run =
      Keyword.get_lazy(opts, :plugin_run, fn ->
        case provenance(opts)[:session_key] do
          key when is_binary(key) and asks? ->
            Oneiroi.Sunna.step_run_for_session(resident_id, key)

          _none ->
            nil
        end
      end)

    case WorkFiles.guard(resident_id, path, content, %{run: run, base: base, core: core}) do
      :ok -> {:ok, false}
      {:ok, :run} -> {:ok, true}
      refused -> refused
    end
  end

  defp writable_kind(resident_id, path, core?, %Actor{kind: by}) do
    kind = Kinds.kind_of(resident_id, path)
    with :ok <- witness_only(kind, by, core?), do: kind_writable(kind, path, core?)
  end

  # The witness's own (seshat#33): the resident reads them, never writes them.
  defp witness_only(%{access: :witness} = kind, by, false) when by != :witness,
    do:
      {:error,
       Error.new(:seshat_kind_not_writable, :seshat_documents_kind_witness_only, kind: kind.kind)}

  defp witness_only(_kind, _by, _core?), do: :ok

  defp kind_writable(kind, path, core?) do
    cond do
      # Read-only: the originals import's copy is the record, and a write
      # from either party, or the platform's own core write, would make
      # the file something other than the source's bytes at its commit.
      kind.access == :imported ->
        {:error,
         Error.new(:seshat_kind_not_writable, :seshat_documents_kind_read_only, kind: kind.kind)}

      kind.access not in [:resident, :keepsake, :witness] and not core? ->
        {:error,
         Error.new(:seshat_kind_not_writable, :seshat_documents_kind_not_writable,
           kind: kind.kind
         )}

      not Kinds.text?(path) ->
        {:error, Error.new(:seshat_path_invalid, :seshat_documents_path_not_text, path: path)}

      true ->
        {:ok, kind}
    end
  end

  # A keepsake is written once (seshat#29): a file already at its name,
  # registered or found there, is kept as it is unless the write is the
  # same bytes, which changes nothing. The aggregate refuses a changed
  # hash for a registered one too; this also covers a gift put at the
  # root by hand and not yet adopted, which a write would otherwise
  # replace with nothing recorded of what it was.
  defp not_kept(%{access: :keepsake}, path, current, content, _resident_id) do
    case current do
      nil ->
        :ok

      ^content ->
        :ok

      _other ->
        {:error, Error.new(:seshat_keepsake_kept, :seshat_documents_keepsake_kept, path: path)}
    end
  end

  # A root file put there by hand and not yet adopted (seshat#44) is not
  # written over: it is adopted first, so nothing it was is lost
  # unrecorded. Once registered, it is free to write until registered as
  # a keepsake. An archive's tombstone file is no such file: its words
  # are a note, and a write replaces it (seshat#45 as amended by #144).
  defp not_kept(%{kind: "root"}, path, current, content, resident_id) do
    case current do
      nil ->
        :ok

      ^content ->
        :ok

      _other ->
        if Enum.any?(list(resident_id), &(&1.path == path)) or
             Citations.path_history_archived(resident_id, path) != nil,
           do: :ok,
           else:
             {:error,
              Error.new(:seshat_not_adopted, :seshat_documents_root_unadopted, path: path)}
    end
  end

  defp not_kept(_kind, _path, _current, _content, _resident_id), do: :ok

  defp size_ok(content) do
    bound = Config.fetch!(:seshat, :document_bytes)

    if byte_size(content) <= bound,
      do: :ok,
      else:
        {:error,
         Error.new(:seshat_too_large, :seshat_documents_too_large,
           bytes: byte_size(content),
           bound: bound
         )}
  end

  # The registry is read under the resident's scope alone: another
  # resident's row for the same path is not this resident's document.
  defp registered(resident_id, path, current) do
    case Scope.resident(resident_id, fn -> Tables.document(path) end) do
      nil ->
        cond do
          # The tombstone an archive left is no document (seshat#45 as
          # amended by #144): the read says where the words went.
          archive = Citations.path_history_archived(resident_id, path) ->
            {:error,
             Error.new(:seshat_document_archived, :seshat_documents_archived,
               path: path,
               to: archive.other_path,
               why: archive.why
             )}

          is_binary(current) ->
            {:error, Error.new(:seshat_not_adopted, :seshat_documents_not_adopted, path: path)}

          true ->
            {:error,
             Error.new(:seshat_no_such_document, :seshat_documents_not_registered, path: path)}
        end

      row ->
        {:ok, row}
    end
  end

  # A registered document's file read as it is on disk; gone is the
  # registry outliving the file (the index marks it `missing_at`), said
  # as that, with the instant the index first found it gone when it has.
  defp present(row, nil),
    do:
      {:error,
       Error.new(:seshat_document_missing, :seshat_documents_file_missing,
         path: row.path,
         missing_at: row.missing_at
       )}

  defp present(_row, content), do: {:ok, content}

  defp read_file(resident_id, path) do
    case SimaQian.repo_read(repo(resident_id), path) do
      {:ok, content, _sha} -> {:ok, content}
      {:error, %{kind: :sima_qian_repos_absent}} -> no_file(path)
      {:error, _unavailable} = failed -> failed
    end
  end

  defp read_with_sha(resident_id, path) do
    case SimaQian.repo_read(repo(resident_id), path) do
      {:ok, _content, _sha} = found -> found
      {:error, %{kind: :sima_qian_repos_absent}} -> no_file(path)
      {:error, _unavailable} = failed -> failed
    end
  end

  defp no_file(path),
    do: {:error, Error.new(:seshat_no_such_file, :seshat_documents_read_file, path: path)}

  # A resident's repository (sima-qian#57).
  defp repo(resident_id), do: {:resident, resident_id}

  # The file, through the repositories' port: unchanged bytes are no
  # commit (`{:ok, false}`); changed ones are put where the file was as
  # read, `{:ok, true}` once the file holds them (seshat/library#6).
  defp put(_resident_id, _path, content, content, _sha, _actor), do: {:ok, false}

  defp put(resident_id, path, content, current, sha, actor),
    do:
      committed(
        resident_id,
        [{:put, path, content, sha}],
        "Write: #{path}",
        actor,
        [{path, content}],
        %{path => current},
        :write
      )

  # The file out of the repository, when it is there. Only the
  # repository's "absent" is absent: a file that can't be read stops the
  # removal before its dispatch, and nothing changed (seshat/library#6).
  defp unwrite(resident_id, path, actor) do
    case SimaQian.repo_read(repo(resident_id), path) do
      {:ok, content, _sha} ->
        committed(
          resident_id,
          [{:delete, path, :any}],
          "Remove: #{path}",
          actor,
          [{path, nil}],
          %{path => content},
          :other
        )

      {:error, %{kind: :sima_qian_repos_absent}} ->
        {:ok, false}

      {:error, _unread} = failed ->
        failed
    end
  end

  # What a path holds before a call, for the answer's judgement
  # (seshat/library#6): `{:ok, words}`, `{:ok, nil}` when the repository
  # says it is absent, or its error when it can't be read, so no call goes
  # ahead on a guess that it was absent.
  defp held(resident_id, path) do
    case SimaQian.repo_read(repo(resident_id), path) do
      {:ok, words, _sha} -> {:ok, words}
      {:error, %{kind: :sima_qian_repos_absent}} -> {:ok, nil}
      {:error, _unread} = failed -> failed
    end
  end

  # The same, from a snapshot of the head: absent from it is absent; a
  # blob it names that can't be read is the repository's error.
  defp held_at(resident_id, files, path) do
    case Map.get(files, path) do
      nil -> {:ok, nil}
      sha -> SimaQian.repo_blob(repo(resident_id), sha)
    end
  end

  defp held_all(resident_id, files, paths) do
    Enum.reduce_while(paths, {:ok, %{}}, fn path, {:ok, acc} ->
      case held_at(resident_id, files, path) do
        {:ok, words} -> {:cont, {:ok, Map.put(acc, path, words)}}
        failed -> {:halt, failed}
      end
    end)
  end

  # ---- what the file says (seshat/library#6) ----

  # A command recorded whose read copy had not caught up in time is
  # recorded (seshat/library#7): the write goes on and puts its file.
  # Matched on the cause, which the routers' late kind keeps.
  defp recorded({:error, %{cause: :consistency_timeout}}), do: {:ok, :late}
  defp recorded(other), do: other

  # The repository's write, judged by the files: `sent` what each path
  # was to hold (nil, gone) and `before` what it held before the call.
  # `{:ok, true}` once every file holds what was sent; the repository's
  # error as it is when the write is known to have ended before any
  # commit, or when it answered and every file is as before; otherwise
  # the files are read once more, and the answer is that the write may
  # still land, or that it is not known whether anything changed.
  # `retry` says what a repeat is: `:write` (a write or an edit, safe
  # to send again) or `:other`.
  defp committed(resident_id, changes, message, actor, sent, before, retry) do
    case write_or_raised(resident_id, changes, message, actor) do
      {:ok, _} -> {:ok, true}
      {:error, error} -> judged(resident_id, error, sent, before, retry)
    end
  end

  defp write_or_raised(resident_id, changes, message, actor) do
    SimaQian.repo_write(repo(resident_id), changes, message, SimaQian.repo_author(actor))
  rescue
    exception ->
      failure =
        Error.caught(:seshat_after_commit_raised, :seshat_documents_write_raised, exception)

      logged("seshat: the repository's write raised", failure, exception, __STACKTRACE__)
      {:error, failure}
  end

  # Only these mean nothing was sent, or nothing of it landed: a
  # condition refused, a write held past its wait, the branch moved on
  # every try, the repository being moved, archived, or not set up.
  @before_commit [
    :sima_qian_repos_conflict,
    :sima_qian_repos_busy,
    :sima_qian_repos_head_moved,
    :sima_qian_repos_moving,
    :sima_qian_repos_archived,
    :sima_qian_gitea_off
  ]

  # The repository answered, with a status nobody expected.
  @answered [:sima_qian_gitea_failed]

  defp judged(_resident_id, %{kind: kind} = error, _sent, _before, _retry)
       when kind in @before_commit,
       do: {:error, error}

  defp judged(resident_id, error, sent, before, retry) do
    now = for {path, _} <- sent, into: %{}, do: {path, now(resident_id, path)}
    paths = Enum.map(sent, &elem(&1, 0))

    cond do
      Enum.all?(sent, fn {path, words} -> now[path] == {:ok, words} end) ->
        {:ok, true}

      Enum.all?(paths, &(now[&1] == {:ok, before[&1]})) and answered?(error) ->
        {:error, error}

      Enum.all?(paths, &(now[&1] == {:ok, before[&1]})) ->
        {:error,
         Error.new(:seshat_write_may_land, :seshat_documents_write_may_land,
           paths: paths,
           retry: retry
         )}

      true ->
        {:error, Error.new(:seshat_write_unknown, :seshat_documents_write_unknown, paths: paths)}
    end
  end

  defp answered?(%{kind: kind}), do: kind in @answered
  defp answered?(_other), do: false

  # A file read once more: `{:ok, words}`, `{:ok, nil}` when it is not
  # there, `:unread` when it cannot be read.
  defp now(resident_id, path) do
    case SimaQian.repo_read(repo(resident_id), path) do
      {:ok, words, _sha} -> {:ok, words}
      {:error, %{kind: :sima_qian_repos_absent}} -> {:ok, nil}
      _unread -> :unread
    end
  rescue
    exception ->
      failure =
        Error.caught(:seshat_after_commit_raised, :seshat_documents_reread_raised, exception)

      logged("seshat: a written file could not be read again", failure, exception, __STACKTRACE__)
      :unread
  end

  # ---- after the commit (seshat/library#5) ----

  # Nothing here turns the answer into a failure: each written file's
  # own row is brought up to date (title, status, hash, citations), and
  # one index run is asked for. A failure in either is logged by its
  # class and stack, and the write still answers that it landed; whether
  # the run was asked for is the answer's `indexed`.
  defp after_commit(resident_id, written) do
    absent =
      for {path, content} <- written,
          own_row(resident_id, path, content) == :absent,
          do: path

    request_index(resident_id, absent, false)
  end

  defp own_row(resident_id, path, content) do
    Index.written_row(resident_id, path, content)
  rescue
    exception ->
      failure =
        Error.caught(:seshat_after_commit_raised, :seshat_documents_own_row_raised, exception)

      logged(
        "seshat: a written file's row was not brought up to date",
        failure,
        exception,
        __STACKTRACE__
      )

      :failed
  end

  defp request_index(resident_id, awaits, cite?) do
    case IndexWorker.request(resident_id, awaits, cite?) do
      {:ok, _job} ->
        true

      {:error, reason} ->
        Logger.warning(
          "seshat: an index run was not asked for; the nightly run picks the files up",
          [component: "seshat"] ++ Oneiroi.Error.metadata(reason)
        )

        false
    end
  rescue
    exception ->
      failure =
        Error.caught(
          :seshat_after_commit_raised,
          :seshat_documents_index_request_raised,
          exception
        )

      logged("seshat: an index run was not asked for", failure, exception, __STACKTRACE__)
      false
  end

  # A run in the foreground (an import, the originals import): it
  # reports the run's result, under the same one-run-a-resident rule;
  # a raise in it is logged and reported as not indexed, never as the
  # import's failure.
  defp foreground_run(resident_id, actor) do
    match?({:ok, _}, Index.run(resident_id, actor))
  rescue
    exception ->
      failure =
        Error.caught(
          :seshat_after_commit_raised,
          :seshat_documents_foreground_run_raised,
          exception
        )

      logged("seshat: an index run raised", failure, exception, __STACKTRACE__)
      false
  end

  # The exception's class and its stack, never its message, which can
  # hold the words written (seshat/library#5, brain#85).
  defp logged(line, failure, exception, stack) do
    Logger.error(
      line,
      [
        component: "seshat",
        error_class: inspect(exception.__struct__),
        error_stack: Exception.format_stacktrace(stack)
      ] ++ Oneiroi.Error.metadata(failure)
    )
  end
end

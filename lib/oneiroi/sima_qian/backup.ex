defmodule Oneiroi.SimaQian.Backup do
  @moduledoc """
  The nightly unit (spec §6.10): export, root, commit by class with the
  trailers, push, and record both facts on the resident's stream.

  The export is built in a directory of the run's own and committed
  through the repositories' port (sima-qian#57), class by class as
  David's backup does (the soul alone, machine state together), each
  class only what changed; what a run's export no longer writes is
  removed. Only the days with something new are staged, a day at a
  time and each recorded as it lands, each change carries the blob it
  replaces, and a class goes in commits capped by size (sima-qian#102). The library's files are not the backup's: each was committed
  when it was written.

  Honcho's memory of the resident was written under `honcho/` before
  the commit (sima-qian#42) until Honcho was retired (sima-qian#79,
  2026-11-18): nothing writes there now, and what the last run wrote
  stays where it is, in the repository and its history, the backup
  neither rewriting nor removing it.
  """

  require Logger

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.AgathosDaimon.Commands
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Vault
  alias Oneiroi.Config
  alias Oneiroi.Config.Secret
  alias Oneiroi.Scope
  alias Oneiroi.SimaQian.Error
  alias Oneiroi.SimaQian.Export
  alias Oneiroi.SimaQian.Git
  alias Oneiroi.SimaQian.Household
  alias Oneiroi.SimaQian.Leaves
  alias Oneiroi.SimaQian.Remote
  alias Oneiroi.SimaQian.Repos

  @classes [
    # The soul alone (David's rule), and the identity files with it: they
    # are one self, given and proposed together (spec §6.2).
    # `honcho/` stays in it, as last written, since Honcho's retirement
    # (sima-qian#79): a resident's tree is kept, never swept.
    {"soul", ["SOUL.md", "IDENTITY.md", "GOALS.md", "LINKS.md", "honcho/"]},
    # The state store (agathos-daimon#32): the resident's present, which
    # can change every turn. A class of its own, so a changed line never
    # makes a soul commit.
    {"state", ["STATE.md"]},
    # `posts/` is a library folder (Seshat's kinds) and was in no class, so
    # the first resident to publish one would have failed every backup on
    # the stray check.
    # PUBLISHED.md, the old record of what is public, until its migration
    # takes it out of every repository (seshat/library#23).
    {"writing", ["writing/", "research/", "posts/", "system/", "PUBLISHED.md"]},
    # `memory/` holds the originals of the resident's daily memory, a copy
    # of the source at a pinned commit that nothing writes again (seshat
    # #28): machine state by #7's rule, beside the export it sits with
    # (the soul class is the identity files alone, and writing is what
    # the dyad writes through the flow).
    {"machine",
     [
       "records/",
       "memory/",
       "feeds/",
       "mail/",
       "correspondence/",
       "design/",
       "wiki/",
       "journal/",
       "oracle/",
       # Her routes' definitions (xenia#19): rows serialized, as records.
       "routes/"
     ]},
    # The household's repository as it travels with her records
    # (sima-qian#53): a copy, titled by the membership, rewritten whole
    # each run; a class of its own, so a sibling's post never rides in a
    # commit of hers.
    {"household", ["household/"]}
  ]

  # Only a remote's shape is kept (sima-qian#65): an email address in
  # the field is refused here, whoever sets it.
  def set_remote(resident_id, url, token, %Actor{} = actor) when is_binary(url) do
    url = String.trim(url)
    ciphertext = (Secret.reveal(token) || "") |> Vault.encrypt() |> Base.encode64()

    command = %Commands.SetRecordsRemote{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      url: url,
      token_ciphertext: ciphertext
    }

    with :ok <- Remote.shape(url),
         {:ok, _} <- AgathosDaimon.dispatch_sited(command),
         do: :ok
  end

  @doc """
  The witness's set (sima-qian#65): the shape, then its host asked; a
  token its host says cannot push is refused before anything is kept;
  a public repository is kept, its answer recorded and returned for the
  warning. `{:ok, %{visibility, push}}` or the refusal.
  """
  def set_remote_checked(resident_id, url, token, %Actor{} = actor) when is_binary(url) do
    url = String.trim(url)

    with :ok <- Remote.shape(url),
         %{push: push} = check when push != "no" <- Remote.check(url, token),
         :ok <- set_remote(resident_id, url, token, actor),
         :ok <- if(Remote.local?(url), do: :ok, else: record_check(resident_id, check, actor)) do
      {:ok, check}
    else
      %{push: "no"} ->
        {:error, Error.new(:sima_qian_remote_unpushable, :sima_qian_backup_remote_unpushable)}

      other ->
        other
    end
  end

  @doc """
  A remote's shape and its host's answer, recorded nowhere (janus#5):
  a succession's backup is the succession's to record. An unpushable
  remote is refused as `set_remote_checked/4` refuses it.
  """
  def check_remote(url, token) when is_binary(url) do
    url = String.trim(url)

    with :ok <- Remote.shape(url) do
      case Remote.check(url, token) do
        %{push: "no"} ->
          {:error,
           Error.new(:sima_qian_remote_unpushable, :sima_qian_succession_remote_unpushable)}

        check ->
          {:ok, check}
      end
    end
  end

  def check_remote(_url, _token), do: Remote.shape(nil)

  @doc "Asks the remote's host again and records what changed (sima-qian#65); never stops a backup."
  def recheck_remote(resident_id, %Actor{} = actor) do
    case Scope.resident(resident_id, fn -> AgathosDaimon.resident_row(resident_id) end) do
      # A local path is the platform's own: no host to ask, nothing to record.
      %{remote_url: url} = row when is_binary(url) ->
        unless Remote.local?(url) do
          check = Remote.check(url, plain_token(row.remote_token))
          _ = record_check(resident_id, check, actor)
          check
        end

      _none ->
        nil
    end
  end

  defp record_check(resident_id, check, actor) do
    command = %Commands.RecordRemoteCheck{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      visibility: check.visibility,
      push: check.push
    }

    with {:ok, _} <- AgathosDaimon.dispatch_sited(command), do: :ok
  end

  defp plain_token(nil), do: nil

  defp plain_token(token) do
    case Vault.decrypt(token) do
      {:ok, p} when p != "" -> p
      _none -> nil
    end
  end

  # The staging directory is this run's own under the temp dir.
  #
  # A run behind by several days writes them one at a time, oldest first
  # (sima-qian#102): each day staged alone, committed, pushed and its
  # watermark recorded before the next is staged, so a run's disk and its
  # commits are a day's, never the backlog's, and a run stopped part-way
  # keeps the days it finished. The run's own files (the identity files,
  # the state, the root-level copies, the household's copy) ride with the
  # first day, and the removal of what the run no longer writes with the
  # last; a run with one day or none is one step, as before.
  # sobelow_skip ["Traversal.FileModule"]
  def run(resident_id, %Actor{} = actor) do
    row = Scope.resident(resident_id, fn -> AgathosDaimon.resident_row(resident_id) end)
    repo = {:resident, resident_id}
    staging = staging_dir(resident_id)

    # Its host asked again (sima-qian#65): a repository made public since
    # is warned of; the backup runs whatever the answer.
    _ = recheck_remote(resident_id, actor)
    Logger.info("backup: resident #{resident_id} started")

    try do
      with :ok <- fresh_if_foreign(resident_id, dir(resident_id), row),
           {:ok, head} <- Repos.snapshot(repo),
           # Only the days with something new (sima-qian#82): the
           # repository's paths tell the export which days it already has.
           {:ok, export} <-
             Export.prepare(resident_id,
               present: MapSet.new(Map.keys(head)),
               context_blobs: head
             ),
           run = %{id: resident_id, repo: repo, row: row, staging: staging, actor: actor},
           {:ok, done} <- steps(run, export, head),
           # The letters the export carried for the first time get their
           # receipt (agathos-daimon#28), once every day has landed: the
           # words left the house.
           :ok <- Oneiroi.AgathosDaimon.letters_exported(resident_id, Export.cut(export), actor) do
        :telemetry.execute([:oneiroi, :sima_qian, :backup], %{through: done.through}, %{
          resident_id: resident_id
        })

        Logger.info(
          "backup: resident #{resident_id} landed through #{done.through} in #{length(done.commits)} commits"
        )

        {:ok, %{through: done.through, root: done.root, commits: done.commits}}
      end
    after
      File.rm_rf(staging)
    end
  end

  # The run's steps, a day each, oldest first (sima-qian#102), every one
  # landed and recorded before the next is staged; the first failure
  # stops the run with the days before it recorded.
  defp steps(run, export, head) do
    days = Export.days(export)
    plan = if days == [], do: [nil], else: days
    last = length(plan)

    acc = %{head: head, done: [], written: MapSet.new(), travelled?: false, commits: []}

    plan
    |> Enum.with_index(1)
    |> Enum.reduce_while({:ok, acc}, fn {day, i}, {:ok, acc} ->
      case step(run, export, day, {i == 1, i == last}, acc) do
        {:ok, acc} -> {:cont, {:ok, acc}}
        failed -> {:halt, failed}
      end
    end)
  end

  # One day staged alone, committed, pushed and recorded: the watermark
  # its export reaches once the days before it and this one have landed.
  # sobelow_skip ["Traversal.FileModule"]
  defp step(run, export, day, {first?, last?}, acc) do
    staging = run.staging
    File.rm_rf!(staging)
    File.mkdir_p!(staging)
    done = if day, do: acc.done ++ [day], else: acc.done
    mark = Export.mark(export, done)

    with {:ok, files} <- Export.write_step(export, staging, day, first?: first?, last?: last?),
         {:ok, _} <- record_export(run.id, mark.through, files, run.actor),
         :ok <- if(first?, do: Household.travel(run.id, staging), else: :ok),
         travelled? = acc.travelled? or File.dir?(Path.join(staging, "household")),
         staged = staged(staging),
         written = MapSet.union(acc.written, MapSet.new(Map.keys(staged))),
         removals = if(last?, do: {written, Export.kept(export), owned(travelled?)}),
         {changes, over} = capped(changes(acc.head, staged, removals)),
         {:ok, root} <- root(run.id, acc.head, changes),
         {:ok, commits} <- commit_changes(run.id, run.repo, changes, mark.through, root),
         :ok <- push(run.repo, run.row),
         :ok <- whole(run.id, over, acc.commits ++ commits),
         {:ok, _} <- record_backup(run.id, mark, root, commits, run.actor) do
      if day,
        do:
          Logger.info(
            "backup: resident #{run.id} landed #{day} in #{length(commits)} commits, through line #{mark.lines}"
          )

      {:ok,
       %{
         acc
         | head: landed(acc.head, changes),
           done: done,
           written: written,
           travelled?: travelled?,
           commits: acc.commits ++ commits
       }
       |> Map.merge(%{through: mark.through, root: root})}
    end
  end

  # The repository's paths once a step's changes landed, without asking it
  # again: each put's staged blob, each removal gone.
  defp landed(head, changes) do
    Enum.reduce(changes, head, fn
      {:put, path, {:staged, _full, _size, sha}, _base}, head -> Map.put(head, path, sha)
      {:delete, path, _base}, head -> Map.delete(head, path)
    end)
  end

  # The export is built in a directory of its own for the run alone
  # (sima-qian#57): the repository is Gitea's, and this node keeps
  # nothing of it between runs.
  #
  # A run killed mid-way (for memory, or by a deploy) never reaches its
  # `after`, so its directory stays in the temp dir; each run of the
  # resident's removes those first (sima-qian#100). Killed runs had piled
  # up there until the instance was evicted for its temporary storage
  # past 2GB (2026-12-26). A resident's runs never overlap: the night runs
  # them one after another, and a retry is queued only once hers failed.
  # sobelow_skip ["Traversal.FileModule"]
  defp staging_dir(resident_id) do
    tmp = System.tmp_dir!()

    for stale <- Path.wildcard(Path.join(tmp, "oneiroi-export-#{resident_id}-*")) do
      Logger.info("backup: resident #{resident_id} removed a stopped run's staging directory")
      File.rm_rf(stale)
    end

    dir = Path.join(tmp, "oneiroi-export-#{resident_id}-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    dir
  end

  # What a run's export rewrites whole, so a file it no longer writes is
  # removed: the records, the identity files and the state. Nothing under
  # `honcho/` since Honcho's retirement (sima-qian#79): it stays as it was.
  # The per-record files (sima-qian#78) are under `records/` but no run
  # writes them: they are rendered on each record's write, so a run
  # leaves them be.
  # The household's copy is owned when it travelled this run.
  defp owned(travelled?) do
    owned = [
      ~r{\Arecords/(?!(transcripts|bookmarks|house-letters|self-letters)/)},
      ~r{\A(SOUL|IDENTITY|USER|GOALS|LINKS|STATE)\.md\z}
    ]

    if travelled?, do: [~r{\Ahousehold/} | owned], else: owned
  end

  def attest(resident_id, %Actor{} = actor) do
    row = Scope.resident(resident_id, fn -> AgathosDaimon.resident_row(resident_id) end)

    with false <- is_nil(row) or is_nil(row.last_backup_root),
         {:ok, actual} <- records_root(resident_id) do
      compare(resident_id, row, actual, actor)
    else
      true -> {:ok, :none}
      other -> other
    end
  end

  defp compare(_resident_id, %{last_backup_root: root}, root, _actor), do: {:ok, :held}

  defp compare(resident_id, row, actual, actor) do
    command = %Commands.RecordMismatch{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      expected_root: row.last_backup_root,
      actual_root: actual,
      commit: row.last_backup_commit
    }

    with {:ok, _} <- AgathosDaimon.dispatch_sited(command), do: {:ok, :mismatch}
  end

  # The Merkle root over the repository's `records/` as it stands
  # (sima-qian#57), through the kept leaves (sima-qian#82): a file whose
  # blob is the one its leaf was taken from is not read again, and a file
  # changed by any hand has a new blob and is. The per-record files are
  # written between runs and never part of what a run attests (#78).
  defp records_root(resident_id) do
    with {:ok, files} <- Repos.snapshot({:resident, resident_id}),
         {:ok, root, _read} <- Leaves.root(resident_id, files),
         do: {:ok, root}
  end

  @doc """
  Makes `dir` hold only what the platform holds, under a history of its
  own: the source repository's `.git` goes, each name the import left
  behind goes, and so does anything else outside the backup's classes
  (a translated source such as a seedbed, now events). The source
  repository still holds all of it.

  Before this, an import kept the clone whole: Lily's records repository
  carried her original history and every file the import had named as
  not transferred, and her first backup (2026-11-01) was refused by
  GitHub for pushing her CI workflow, `.github/workflows/...`, a file
  the import had listed as left behind. The author chose a fresh history
  over keeping hers: the backup holds what the platform says it holds,
  and the provenance is the import's event (source, attestation, root).
  """
  @spec start_fresh(Path.t(), [String.t()]) :: :ok | {:error, Error.t()}
  # Every path is under the records root, made from names the import's
  # own accounting produced; `Path.safe_relative/1` refuses one that
  # would climb out.
  # sobelow_skip ["Traversal.FileModule"]
  def start_fresh(dir, left_behind) do
    File.rm_rf!(Path.join(dir, ".git"))

    for name <- left_behind, {:ok, safe} <- [Path.safe_relative(name)] do
      File.rm_rf!(Path.join(dir, safe))
    end

    held = held(dir)

    for path <- files(dir), not Enum.any?(held, &String.starts_with?(path, &1)) do
      File.rm!(Path.join(dir, path))
    end

    Git.ensure_repo(dir)
  end

  # Once, for a resident imported before `start_fresh/2` ran at import:
  # never backed up, and a history that did not begin as ours. The root
  # commit decides, not the head: Lily's first backup committed on top of
  # her own history and failed at the push, so her head carries our
  # trailer and her root does not. A history that began as ours is never
  # touched, and nothing is reset after the first backup lands.
  defp fresh_if_foreign(resident_id, dir, %{last_backup_commit: nil, import_source: source} = row)
       when is_binary(source) do
    # Its own `.git` first: git walks up from a directory without one, and
    # a records root inside another repository would read that one's head.
    if File.dir?(Path.join(dir, ".git")) and Git.head?(dir) and not ours?(Git.root_trailers(dir)) do
      Logger.info("records history started fresh for imported resident #{resident_id}")
      left = Enum.uniq(Map.keys(row.import_reasons || %{}) ++ (row.import_not_transferred || []))
      start_fresh(dir, left)
    else
      :ok
    end
  end

  defp fresh_if_foreign(_resident_id, _dir, _row), do: :ok

  # A history that began as ours: a backup's first commit, or the
  # import's own (sima-qian#57), never the source's.
  defp ours?(trailers),
    do: Map.has_key?(trailers, "Oneiroi-Sequence") or Map.has_key?(trailers, "Oneiroi-Import")

  # Every file under `dir`, hidden ones included, but its `.git`.
  # sobelow_skip ["Traversal.FileModule"]
  defp files(dir) do
    dir
    |> Path.join("**")
    |> Path.wildcard(match_dot: true)
    |> Enum.filter(&File.regular?/1)
    |> Enum.map(&Path.relative_to(&1, dir))
    |> Enum.reject(&(&1 == ".git" or String.starts_with?(&1, ".git/")))
  end

  @doc "Every resident with a remote, for the nightly jobs; platform scope by name."
  def residents_with_remote, do: Scope.platform(fn -> AgathosDaimon.rows_with_remote() end)

  @doc "The resident's working repository."
  def dir(resident_id), do: Path.join(Config.fetch!(:sima_qian, :root), resident_id)

  @doc "Removes the working repository of a resident deleted before their first turn (agathos-daimon#49)."
  def discard(resident_id) do
    {:ok, id} = Ecto.UUID.cast(resident_id)
    File.rm_rf!(dir(id))
    :ok
  end

  @doc "The working repository, made one if it is not yet: the library writes its files there between backups."
  def repository_dir(resident_id) do
    dir = dir(resident_id)
    with :ok <- Git.ensure_repo(dir), do: {:ok, dir}
  end

  defp record_export(resident_id, through, files, actor) do
    AgathosDaimon.dispatch_sited(%Commands.RecordExport{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      through: through,
      files: files
    })
  end

  # The classes as they stand in `dir`: the table's, with the keepsakes
  # at the root (seshat#29) as a class of their own after the soul,
  # since they are named file by file rather than by a folder. Kept
  # apart from the soul, which is the identity files alone (#7), and
  # from writing, which is what the dyad writes through the flow.
  #
  # Then the library's (sima-qian#48): every folder the library keeps
  # that no class above names, her own kinds' among them (seshat#51).
  # The table had been written out by hand, so scratch/, human/,
  # plugins/, external/ and archive/ were strays, and so would every
  # kind of hers be: read from the registry, a kind added is committed.
  defp classes(dir) do
    [soul | rest] = @classes
    named = Enum.flat_map(@classes, &elem(&1, 1))
    library = Enum.reject(library().kept(Path.basename(dir)), &(&1 in named))
    [soul, {"keepsake", keepsakes(dir)} | rest] ++ [{"library", library}]
  end

  defp held(dir), do: dir |> classes() |> Enum.flat_map(&elem(&1, 1))

  # Exact names, not prefixes: the stray check and `start_fresh/2` read a
  # class's paths as prefixes, and a name is its own prefix.
  # sobelow_skip ["Traversal.FileModule"]
  defp keepsakes(dir) do
    case File.ls(dir) do
      {:ok, names} ->
        names
        |> Enum.filter(&(library().decided?(&1) and File.regular?(Path.join(dir, &1))))
        |> Enum.sort()

      {:error, _absent} ->
        []
    end
  end

  defp library, do: Config.fetch!(:sima_qian, :library)

  # The staged export as changes to the repository (sima-qian#57, #82):
  # a file whose blob is the repository's already is no change, and each
  # put carries the blob it replaces, read off the snapshot, so the write
  # never asks the repository for it (nil where the path is new). On the
  # run's last step (sima-qian#102) an owned file no step of the run wrote
  # is removed, unless the export kept it as it stands (a day it did not
  # write); an earlier step removes nothing. A put names its staged file,
  # not its bytes (sima-qian#94): they are read when its commit is sent.
  defp changes(head, staged, removals) do
    puts =
      Enum.flat_map(staged, fn {path, {:staged, _full, _size, sha} = file} ->
        base = Map.get(head, path)
        if base == sha, do: [], else: [{:put, path, file, base}]
      end)

    puts ++ removals(head, removals)
  end

  defp removals(_head, nil), do: []

  defp removals(head, {written, kept, owned}) do
    kept = MapSet.new(kept)

    for path <- Map.keys(head),
        not MapSet.member?(written, path),
        not MapSet.member?(kept, path),
        Enum.any?(owned, &Regex.match?(&1, path)),
        do: {:delete, path, Map.fetch!(head, path)}
  end

  # The Merkle root over `records/` as the repository will hold it once
  # the changes land (spec §6.10, #6), through the kept leaves
  # (`Leaves`, sima-qian#82): the staged bytes for what changes, the kept
  # leaf for a file whose blob is the one it was taken from, and a read
  # by blob only for a file whose blob moved otherwise. The per-record
  # files are never in it (#78).
  defp root(resident_id, head, changes) do
    gone = for {:delete, path, _base} <- changes, into: MapSet.new(), do: path
    put = for {:put, path, bytes, _base} <- changes, into: %{}, do: {path, bytes}

    files =
      head
      |> Map.drop(MapSet.to_list(gone))
      |> Map.merge(Map.new(put, fn {path, {:staged, _full, _size, sha}} -> {path, sha} end))

    with {:ok, root, _read} <- Leaves.root(resident_id, files, put), do: {:ok, root}
  end

  # Committed class by class with the run's trailers (#7), and a class's
  # changes in as many commits as their size needs (sima-qian#82): each
  # commit at most `SIMA_QIAN_COMMIT_BYTES` of content and
  # `SIMA_QIAN_COMMIT_FILES` files, a file larger than that alone. A
  # failure leaves the commits before it landed; the next run's snapshot
  # holds them, so it sends only what is left.
  defp commit_changes(resident_id, repo, changes, through, root) do
    changes
    |> Enum.group_by(&class_of(elem(&1, 1)))
    |> Enum.sort_by(fn {class, _} -> Enum.find_index(class_order(), &(&1 == class)) end)
    |> Enum.flat_map(fn {class, class_changes} ->
      parts = chunks(class_changes)
      n = length(parts)

      parts
      |> Enum.with_index(1)
      |> Enum.map(fn {part, i} ->
        {{class, i, n}, message(class, {i, n}, through, root), part}
      end)
    end)
    |> Enum.reduce_while({:ok, []}, &commit_part(resident_id, repo, &1, &2))
  end

  # A file past `SIMA_QIAN_COMMIT_FILE_BYTES` is never sent (sima-qian#100):
  # the repository's server holds a change-files call whole, and its own
  # memory is the bound. The rest of the run's changes go on; the file
  # keeps the repository's copy, and the root is taken over that copy, so
  # it is still the repository's root.
  defp capped(changes) do
    max = Config.fetch!(:sima_qian, :commit_file_bytes)

    Enum.split_with(changes, fn
      {:put, _path, {:staged, _full, size, _sha}, _base} -> size <= max
      _other -> true
    end)
  end

  # A run that left a file out lands the rest and fails by name, its
  # watermark unrecorded (sima-qian#100), so the next run writes the same
  # days again and nothing is taken for backed up that is not.
  defp whole(_resident_id, [], _commits), do: :ok

  defp whole(resident_id, over, commits) do
    files = for {:put, path, {:staged, _full, size, _sha}, _base} <- over, do: {path, size}

    for {path, size} <- files do
      Logger.warning(
        "backup: resident #{resident_id} left #{path} out: #{size} bytes, past SIMA_QIAN_COMMIT_FILE_BYTES"
      )
    end

    {:error,
     Error.new(:sima_qian_backup_file_too_large, :sima_qian_backup_file_capped,
       files: files,
       bound: Config.fetch!(:sima_qian, :commit_file_bytes),
       landed: length(commits)
     )}
  end

  defp message(class, {i, n}, through, root) do
    part = if n > 1, do: " (part #{i} of #{n})", else: ""

    "Records: #{class} through sequence #{through}#{part}\n\nOneiroi-Sequence: #{through}\nOneiroi-Root: #{root}\n"
  end

  # One line a part as it lands (sima-qian#100), so a run's progress is
  # in the log however it ends.
  defp commit_part(resident_id, repo, {{class, i, n}, message, changes}, {:ok, acc}) do
    case Repos.write(repo, Enum.map(changes, &loaded/1), message, Repos.platform()) do
      {:ok, :nothing} ->
        {:cont, {:ok, acc}}

      {:ok, sha} ->
        Logger.info(
          "backup: resident #{resident_id} committed #{class} part #{i} of #{n}: #{length(changes)} files, #{Enum.sum(Enum.map(changes, &weight/1))} bytes"
        )

        {:cont, {:ok, acc ++ [{class, sha}]}}

      {:error, _} = failed ->
        {:halt, failed}
    end
  end

  @doc """
  A class's changes split into commits (sima-qian#82): in order, each
  part at most `bytes` of content and `files` changes, a change larger
  than `bytes` a part of its own. A removal carries no content.
  """
  @spec chunks([Repos.change()], pos_integer(), pos_integer()) :: [[Repos.change()]]
  def chunks(
        changes,
        bytes \\ Config.fetch!(:sima_qian, :commit_bytes),
        files \\ Config.fetch!(:sima_qian, :commit_files)
      ) do
    changes
    |> Enum.reduce({[], [], 0}, fn change, {parts, part, size} ->
      weight = weight(change)

      if part != [] and (size + weight > bytes or length(part) >= files),
        do: {[Enum.reverse(part) | parts], [change], weight},
        else: {parts, [change | part], size + weight}
    end)
    |> then(fn
      {parts, [], _size} -> parts
      {parts, part, _size} -> [Enum.reverse(part) | parts]
    end)
    |> Enum.reverse()
  end

  defp weight({:put, _path, {:staged, _full, size, _sha}, _base}), do: size
  defp weight({:put, _path, content, _base}), do: IO.iodata_length(content)
  defp weight({:create, _path, content}), do: IO.iodata_length(content)
  defp weight({:delete, _path, _base}), do: 0

  defp class_order, do: Enum.map(@classes, &elem(&1, 0)) ++ ["other"]

  defp class_of(path) do
    Enum.find_value(@classes, "other", fn {class, prefixes} ->
      if Enum.any?(prefixes, &String.starts_with?(path, &1)), do: class
    end)
  end

  # A part's staged files named for the port to read as it sends them
  # (sima-qian#94, #100): on Gitea a file is read and encoded in pieces
  # as the call goes out, never held whole, nor its base64.
  defp loaded({:put, path, {:staged, full, _size, _sha}, base}),
    do: {:put, path, {:file, full}, base}

  defp loaded(change), do: change

  # Every file the run staged, by its path, size and blob, hashed as it
  # is read and never held whole (sima-qian#94): the bytes are read again
  # when their commit is sent.
  # sobelow_skip ["Traversal.FileModule"]
  defp staged(staging) do
    for path <- files(staging), into: %{} do
      full = Path.join(staging, path)
      %{size: size} = File.stat!(full)
      {path, {:staged, full, size, blob_sha(full, size)}}
    end
  end

  # Git's blob sha of a file (`Repos.Local.sha/1`), read in pieces.
  # sobelow_skip ["Traversal.FileModule"]
  defp blob_sha(full, size) do
    full
    |> File.stream!(65_536)
    |> Enum.reduce(
      :crypto.hash_update(:crypto.hash_init(:sha), ["blob ", Integer.to_string(size), <<0>>]),
      &:crypto.hash_update(&2, &1)
    )
    |> :crypto.hash_final()
    |> Base.encode16(case: :lower)
  end

  defp push(_repo, %{remote_url: nil}), do: :ok
  defp push(_repo, nil), do: :ok

  # Her own remote (sima-qian#16): on Gitea, its push mirror, which Gitea
  # keeps in step on every commit (made or corrected here, idempotent); on
  # the disk, a push from the repository.
  defp push(repo, %{remote_url: url, remote_token: token}) do
    plain =
      case token && Vault.decrypt(token) do
        {:ok, p} when p != "" -> p
        _none -> nil
      end

    if Config.fetch!(:sima_qian, :repos_client) == Repos.Gitea do
      Repos.Gitea.mirror(repo, url, plain)
    else
      remote =
        case {plain, url} do
          {nil, _} -> url
          {p, "https://github.com/" <> _} -> Git.github_url(url, p)
          _ -> url
        end

      Git.push(Repos.Local.dir(repo), remote)
    end
  end

  defp record_backup(_resident_id, _mark, _root, [], _actor), do: {:ok, []}

  # A step's last commit is its own, and the watermark its export reached
  # rides with it (sima-qian#82, #102): recorded only once every commit of
  # the step landed, so a step that failed part-way is never a watermark,
  # and a run stopped part-way keeps the steps before it.
  defp record_backup(resident_id, mark, root, commits, actor) do
    {_class, sha} = List.last(commits)

    AgathosDaimon.dispatch_sited(%Commands.RecordBackup{
      actor: actor,
      at: Clock.now(),
      id: resident_id,
      sequence: mark.through,
      root: root,
      commit: sha,
      lines: mark.lines,
      digest: mark.digest
    })
  end
end

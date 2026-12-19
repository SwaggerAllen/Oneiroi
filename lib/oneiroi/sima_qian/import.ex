defmodule Oneiroi.SimaQian.Import do
  @moduledoc """
  The intake from a repository (spec §6.2's fourth path, §9): what the
  rebuild does and then the rest of the repository. A repository with
  `records/events/` replays as the rebuild does; one without is a
  resident created here under the name and slug the witness gives.
  Either way the clone becomes the resident's working repository, so
  its history carries on; the identity files at its root are seeded
  (`uploaded`), or proposed where the records say first contact has
  passed and the file differs; every file under a kind's folder is
  adopted through the library port and indexed once; and what at the
  root is none of those is listed by name as not transferred. The
  import's second half is `ImportCompleted` on the resident's stream,
  and the brain tells the resident where it woke on its first turn
  (brain#26).

  Two things a request value never does here: name a path (the URL
  must carry one of the configured schemes, so a witness cannot clone
  a directory on this host, another resident's working repository
  among them), or enter the log (the source is recorded with its
  userinfo stripped, because a GitHub URL carries the token there and
  the `Imported` event is exported).
  """

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Config
  alias Oneiroi.Config.Secret
  alias Oneiroi.SimaQian.Backup
  alias Oneiroi.SimaQian.David
  alias Oneiroi.SimaQian.Error
  alias Oneiroi.SimaQian.Git
  alias Oneiroi.SimaQian.Gitea
  alias Oneiroi.SimaQian.Rebuild
  alias Oneiroi.SimaQian.Repos

  @doc "Imports the repository at `url` as a new resident under `witness_account_id`."
  # The clone is this function's own under the temp dir; the working
  # directory it becomes is the records root under an id minted here.
  # sobelow_skip ["Traversal.FileModule"]
  #
  # `remote` is a `Secret` when it carries a token (the controller wraps
  # it), and a plain URL when it does not; it is unwrapped here only to
  # read its scheme and the userinfo-free form the log records, and goes
  # to git still wrapped.
  def run(remote, attrs, witness_account_id, %Actor{} = actor) when is_map(attrs) do
    clone = Path.join(System.tmp_dir!(), "oneiroi-import-#{System.unique_integer([:positive])}")
    url = if is_binary(remote), do: remote, else: Secret.unwrap(remote)
    source = record_url(url)

    try do
      # Assembled on the disk, then committed and sent to Gitea whole
      # (sima-qian#57): the import reads and writes the repository it is
      # making, which is not on the platform's server until it is done.
      with {:ok, done} <-
             Repos.locally(fn ->
               assemble(remote, clone, url, source, attrs, witness_account_id, actor)
             end),
           {:ok, identity} <- identity(done.id, done.carried) do
        {:ok, done |> Map.delete(:carried) |> Map.put(:renamed, identity[:renamed])}
      end
    after
      File.rm_rf(clone)
    end
  end

  defp assemble(remote, clone, url, source, attrs, witness_account_id, actor) do
    with :ok <- scheme_ok(url),
         :ok <- Git.clone(remote, clone),
         {attestation, root, sequence} <- Rebuild.attestation(clone),
         :ok <- Rebuild.refuse_if_imported(source, root),
         {:ok, lines} <- Rebuild.read_lines(clone),
         {:ok, carried} <- carried(clone),
         :ok <- lineages_free(carried),
         {:ok, id, how} <- resident(clone, lines, attrs, witness_account_id, actor),
         {:ok, _} <- Rebuild.import_event(id, source, attestation, root, sequence, actor),
         :ok <- custody(how, id, witness_account_id, actor),
         :ok <- place(clone, id),
         {:ok, seeds} <- seeds(id, clone, actor),
         {:ok, translated} <- translate(how, id, witness_account_id, actor),
         {:ok, adopted} <- library().adopt_all(id, actor),
         ledger = account(clone, translated, seeds, registered(how, id, adopted)),
         :ok <- verify(clone, Backup.dir(id), ledger.library),
         :ok <- Backup.start_fresh(Backup.dir(id), Enum.map(ledger.left_behind, &elem(&1, 0))),
         :ok <- commit_and_send(id, source),
         :ok <-
           AgathosDaimon.complete_import(
             id,
             seeds.seeded,
             length(adopted.adopted),
             ledger.left_behind,
             translated && Map.take(translated, [:source, :counts]),
             actor
           ) do
      :telemetry.execute(
        [:oneiroi, :sima_qian, :import],
        %{events: length(lines), adopted: length(adopted.adopted)},
        %{resident_id: id}
      )

      {:ok,
       %{
         id: id,
         attestation: attestation,
         root: root,
         events: length(lines),
         seeded: seeds.seeded,
         proposed: seeds.proposed,
         adopted: length(adopted.adopted),
         indexed: adopted.indexed,
         translated: translated && Map.take(translated, [:source, :counts]),
         not_transferred: Enum.map(ledger.left_behind, &elem(&1, 0)),
         reasons: Map.new(ledger.left_behind),
         unaccounted: ledger.unaccounted,
         carried: carried
       }}
    end
  end

  # Replay already registered these paths. They will never appear among
  # newly adopted files. Include them in verification before cleanup.
  defp registered(:created, _, adopted), do: adopted

  defp registered(:replayed, id, adopted) do
    paths = for doc <- library().documents(id), is_nil(doc.missing_at), do: doc.path
    folders = for folder <- library().kept(id), do: String.trim_trailing(folder, "/")
    custom = folders -- library().folders()
    descriptors = Enum.map(custom, &(&1 <> "/kind.json"))

    Map.merge(adopted, %{
      adopted: Enum.uniq(paths ++ descriptors ++ adopted.adopted),
      folders: folders
    })
  end

  # Her citations' identity as her export carried it (sima-qian#88), or
  # none: a repository from before it, or from elsewhere.
  # sobelow_skip ["Traversal.FileModule"]
  defp carried(clone) do
    path = Path.join([clone, "records", "citations.json"])

    with true <- File.regular?(path),
         {:ok, %{} = identity} <- Jason.decode(File.read!(path)) do
      {:ok, identity}
    else
      _none -> {:ok, nil}
    end
  end

  # A carried lineage id another scope here already holds refuses the
  # import, never merged (sima-qian#88).
  defp lineages_free(nil), do: :ok

  defp lineages_free(carried) do
    ids = for row <- carried["path_history"] || [], do: row["lineage"]

    case library().lineages_taken(ids) do
      [] ->
        :ok

      taken ->
        {:error,
         Error.new(:sima_qian_lineage_collision, :sima_qian_import_lineage_collision,
           lineages: taken
         )}
    end
  end

  # After the import's own commit (so its history begins as ours,
  # sima-qian#39): her bindings from her carried history, then her
  # own-scope citations rewritten when her name changed (sima-qian#88).
  defp identity(_id, nil), do: {:ok, %{renamed: nil}}
  defp identity(id, carried), do: library().citation_identity_imported(id, carried)

  # The repository assembled: every file it holds as one commit, the
  # first of a history of its own, then (on Gitea) sent whole and the
  # working directory let go (sima-qian#57).
  defp commit_and_send(id, source) do
    dir = Backup.dir(id)

    with {:ok, _} <- Git.commit(dir, ["."], "Import: #{source}\n\nOneiroi-Import: #{source}\n") do
      if Config.fetch!(:sima_qian, :repos_client) == Repos.Gitea,
        do: send_whole(id, dir),
        else: :ok
    end
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp send_whole(id, dir) do
    with {:ok, _} <- Gitea.sync_resident(id) do
      File.rm_rf!(dir)
      :ok
    end
  end

  @doc "The URL as the log records it: userinfo stripped, because a GitHub URL carries the token there."
  @spec record_url(String.t()) :: String.t()
  def record_url(url), do: Git.public_url(url)

  @doc "Whether a URL carries one of the configured schemes (sima-qian#16): the import's check, and the originals import's."
  @spec scheme_ok(String.t()) :: :ok | {:error, Error.t()}
  def scheme_ok(url) do
    schemes = Config.fetch!(:sima_qian, :import_schemes)

    case URI.parse(url) do
      %URI{scheme: scheme} when is_binary(scheme) ->
        if scheme in schemes,
          do: :ok,
          else:
            {:error,
             Error.new(:sima_qian_scheme_refused, :sima_qian_import_scheme,
               scheme: scheme,
               schemes: schemes
             )}

      _bare ->
        {:error,
         Error.new(:sima_qian_scheme_refused, :sima_qian_import_no_scheme,
           scheme: nil,
           schemes: schemes
         )}
    end
  end

  # A repository with records replays them under a new id, and its name
  # and slug are the records'; one without is created here and needs
  # both from the witness.
  defp resident(_clone, [], attrs, witness_account_id, actor) do
    name = Map.get(attrs, :name) || Map.get(attrs, "name")
    slug = Map.get(attrs, :slug) || Map.get(attrs, "slug")

    if is_binary(name) and is_binary(slug) do
      with {:ok, id} <- AgathosDaimon.create(name, slug, witness_account_id, actor),
           do: {:ok, id, :created}
    else
      {:error, Error.new(:sima_qian_name_required, :sima_qian_import_name_required)}
    end
  end

  defp resident(clone, lines, _attrs, _witness_account_id, _actor) do
    id = Ecto.UUID.generate()

    with :ok <- Rebuild.append_from(clone, id, lines),
         do: {:ok, id, :replayed}
  end

  # A resident created here is the witness's already; a replayed one is
  # placed with the importing witness as the rebuild places it.
  defp custody(:created, _id, _witness_account_id, _actor), do: :ok

  defp custody(:replayed, id, witness_account_id, actor),
    do: with({:ok, _} <- Rebuild.custody(id, witness_account_id, actor), do: :ok)

  # The clone is copied whole so the seeds, the translation and the
  # library read it in place; once the accounting knows what was left
  # behind, `Backup.start_fresh/2` takes the source's `.git` and every
  # left-behind file out (sima-qian#39).
  # sobelow_skip ["Traversal.FileModule"]
  defp place(clone, id) do
    dest = Backup.dir(id)
    File.mkdir_p!(Path.dirname(dest))

    # The clone is copied whole, `.git` with it, and made the platform's
    # own by `Backup.start_fresh/2` once the accounting knows what was
    # left behind.
    case File.cp_r(clone, dest) do
      {:ok, _copied} ->
        :ok

      {:error, reason, path} ->
        {:error,
         Error.caught(:sima_qian_copy_failed, :sima_qian_import_place, reason,
           path: Path.relative_to(path, clone)
         )}
    end
  end

  # The identity files at the root, seeded as uploaded; where the
  # records say first contact has passed and the file differs from
  # them, a witness's write is a proposal (spec §6.2), and the import
  # files one rather than overwriting or dropping it. A file the
  # aggregate refuses for its content is kept, by name, for the
  # not-transferred list.
  # sobelow_skip ["Traversal.FileModule"]
  defp seeds(id, clone, actor) do
    AgathosDaimon.identity_files()
    |> Enum.filter(&File.regular?(Path.join(clone, &1)))
    |> Enum.reduce_while({:ok, %{seeded: [], proposed: [], kept: []}}, fn name, {:ok, acc} ->
      case seed(id, name, File.read!(Path.join(clone, name)), actor) do
        {:ok, key} -> {:cont, {:ok, Map.update!(acc, key, &(&1 ++ [name]))}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp seed(id, name, content, actor) do
    case AgathosDaimon.write_file(id, name, content, %{origin: "uploaded"}, actor) do
      :ok ->
        {:ok, :seeded}

      {:error, %{kind: :agathos_daimon_propose_instead}} ->
        note = "found at the repository's root on import, differing from the records"

        with {:ok, _ref} <- AgathosDaimon.propose_edit(id, name, content, note, actor),
             do: {:ok, :proposed}

      {:error, %{kind: :agathos_daimon_content_invalid}} ->
        {:ok, :kept}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # Another platform's records, made into this one's (sima-qian#19):
  # David's, the one platform whose export this reads, in a repository
  # created here rather than replayed. Read from the working repository
  # the clone became, before the library adopts, so the journal days the
  # notes become are written before the adoption looks for files.
  defp translate(:created, id, witness_account_id, actor) do
    dir = Backup.dir(id)

    if David.present?(dir),
      do: David.translate(id, dir, witness_account_id, actor),
      else: {:ok, nil}
  end

  defp translate(:replayed, _id, _witness_account_id, _actor), do: {:ok, nil}

  # Every file in the clone lands in one place (sima-qian#22): held
  # (seeded, proposed, adopted, translated, or an Oneiroi export's own
  # records), or left behind with its reason, a root entry outside the
  # library's folders named once for everything in it. Told only names,
  # the rehearsal of 2026-10-31 left two of Lily's wiki files behind
  # without a word for either: one the library refused for a name over
  # its bound, one under a hidden folder that adoption never listed, so
  # it was neither adopted nor refused and appeared nowhere. A file under
  # a library folder that adoption neither took nor refused, and that no
  # rule here explains, is unaccounted: named as left behind, and the
  # dry run fails on it.
  @doc false
  # Public for its test, which hands it an adoption that missed a file.
  # sobelow_skip ["Traversal.FileModule"]
  def account(clone, translated, seeds, adopted) do
    context = %{
      export?: File.dir?(Path.join([clone, "records", "events"])),
      translated?: translated != nil,
      unread: MapSet.new((translated && translated.unread) || []),
      read: (translated && Map.get(translated, :read)) || [],
      kept: MapSet.new(seeds.kept),
      adopted: MapSet.new(adopted.adopted),
      skipped: MapSet.new(adopted.skipped),
      folders: Map.get(adopted, :folders, library().folders()),
      identity: AgathosDaimon.identity_files(),
      decided?: fn path -> library().decided?(path) end
    }

    {left, unaccounted, held} =
      clone
      |> files()
      |> Enum.reduce({%{}, [], []}, fn path, {left, unaccounted, held} ->
        case place_of(path, context) do
          :held -> {left, unaccounted, [path | held]}
          {:left, name, reason} -> {Map.put_new(left, name, reason), unaccounted, held}
          {:unaccounted, reason} -> {Map.put_new(left, path, reason), [path | unaccounted], held}
        end
      end)

    %{
      left_behind: Enum.sort(left),
      unaccounted: Enum.sort(unaccounted),
      library: held |> Enum.filter(&library?(&1, context)) |> Enum.sort()
    }
  end

  # The placed file hashes to its blob at the commit; a file the commit
  # does not hold, or one that cannot be read, is not the same.
  defp same?(path, dest, blobs) do
    case {Map.fetch(blobs, path), Git.blob_sha(dest, Path.join(dest, path))} do
      {{:ok, sha}, {:ok, sha}} -> true
      _different -> false
    end
  end

  # A file the library holds or offers: one it adopted, or one of a kind
  # decided in one by one (seshat#29, #31). What `verify/3` reads.
  defp library?(path, c), do: MapSet.member?(c.adopted, path) or c.decided?.(path)

  @doc """
  Holds every file the library took or offers to the source's bytes
  (sima-qian#45): each one in the placed repository against its blob in
  the clone's commit, hashed as git hashes a blob with no filter. One
  that differs fails the import, naming it, before the history is made
  the platform's. The lesson of 2026-11-01: the rehearsals compared
  counts, the counts matched, and the counts said nothing about bytes.
  """
  # Public for its test, which hands it a copy that drifted.
  # sobelow_skip ["Traversal.FileModule"]
  def verify(clone, dest, paths) do
    with {:ok, tree} <- Git.tree(clone, "HEAD") do
      blobs = Map.new(tree, &{&1.path, &1.blob})

      drifted = Enum.reject(paths, &same?(&1, dest, blobs))

      if drifted == [],
        do: :ok,
        else:
          {:error,
           Error.new(:sima_qian_import_mismatch, :sima_qian_import_verify, paths: drifted)}
    end
  end

  # Every file under the clone, hidden ones included, but its `.git`.
  # sobelow_skip ["Traversal.FileModule"]
  defp files(clone) do
    clone
    |> Path.join("**")
    |> Path.wildcard(match_dot: true)
    |> Enum.filter(&File.regular?/1)
    |> Enum.map(&Path.relative_to(&1, clone))
    |> Enum.reject(&(&1 == ".git" or String.starts_with?(&1, ".git/")))
  end

  defp place_of(path, c) do
    case String.split(path, "/", parts: 2) do
      [root] -> root_file(root, c)
      [root, _rest] -> nested(root, path, c)
    end
  end

  defp root_file(name, c) do
    cond do
      name in c.identity and MapSet.member?(c.kept, name) ->
        {:left, name, "refused as an identity file for its content"}

      name in c.identity ->
        :held

      # The state store (agathos-daimon#32) is rendered from the
      # export's own events; the rebuild writes it again.
      name == "STATE.md" and c.export? ->
        :held

      # A root file another platform's translation read: the seedbed.
      name in c.read ->
        :held

      # A keepsake (seshat#29) stays where it was placed, beside the
      # soul file, and is offered among the unadopted rather than adopted:
      # each one is decided into the library, never swept in. Pocket
      # Andrew was filed at Lily's root and could only cross under wiki/
      # before this.
      c.decided?.(name) ->
        :held

      true ->
        {:left, name, "a file at the root that is not an identity file"}
    end
  end

  # An Oneiroi export's own records and the Honcho files the export
  # rewrites are held; a repository from elsewhere keeps its own
  # `records/` and `honcho/`, named like any root entry. Lily's held
  # David's bookmarks, positions and transcripts under `records/`, and
  # the first reading of this rule left them out without a word; they
  # are translated now (sima-qian#19), and what in them nothing reads
  # is named file by file.
  defp nested("records", path, c) do
    cond do
      c.export? ->
        :held

      c.translated? and MapSet.member?(c.unread, path) ->
        {:left, path, "a record nothing here reads"}

      c.translated? ->
        :held

      true ->
        {:left, "records", "outside the folders the library holds"}
    end
  end

  defp nested("honcho", _path, %{export?: true}), do: :held

  defp nested(root, path, c) do
    cond do
      # The library's own words for the folder: "outside the folders the
      # library holds" for a folder it has no kind for, and for a kind
      # it takes only as originals (memory), that the originals import
      # brings it (seshat#28), so the resident is not told the library
      # cannot hold what it can.
      MapSet.member?(c.adopted, path) ->
        :held

      root not in c.folders ->
        {:left, root, library().refusal(path)}

      # A decided kind's file (the wiki, the system shelf; seshat#31)
      # stays where it was and is offered, never swept in.
      c.decided?.(path) ->
        :held

      reason = library().refusal(path) ->
        {:left, path, reason}

      MapSet.member?(c.skipped, path) ->
        {:left, path, "refused when the library adopted it"}

      true ->
        {:unaccounted, "missed by the library's adoption, a fault here rather than in the file"}
    end
  end

  defp library, do: Config.fetch!(:sima_qian, :library)
end

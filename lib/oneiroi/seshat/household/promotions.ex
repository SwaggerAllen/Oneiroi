defmodule Oneiroi.Seshat.Household.Promotions do
  @moduledoc """
  Promotion to the house (seshat#99; Lily's letter #1481, the house
  thread of 2026-11-20 and the witness's go): a resident's own file,
  published at a named commit and mirrored into the house as a read-only
  copy, `shared/<her slug>/<her path>` (the witness's call).

  **Snapshots, never live.** Promoting publishes the commit in her own
  repository (seshat/library#20, so the publication recorded there is
  the authorizing record) and copies its words, and only its words: no
  history, no front matter of hers or the platform's, no later draft. A later draft stays hers until she
  promotes it again, which refreshes the same copy.

  **The copy.** Its front matter carries the provenance (`source:
  <slug>:<path>@<commit>`, `promoted_at`), the audience the act resolved
  (`audience: household:<id>`) and the publication terms set at the act
  (`terms`: `workspace_only`, the default, or `may_reshare`; the
  witness's ruling, 2026-11-20). It is `mode: mirror`: no edit in the
  house changes it; feedback goes in its one document post, opened at the
  first promotion and told of every later one by a "Draft changed" line
  (seshat#83). The house keeps it if she leaves.

  **Unpromoting.** Marks the copy `unpromoted_at`: no longer current and
  never refreshed again until she promotes anew; the shared words and
  their provenance stay, as a shared snapshot is irrevocable within its
  audience.
  """

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Seshat.Annotations
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Household.Documents
  alias Oneiroi.Seshat.Household.Posts
  alias Oneiroi.Seshat.Library
  alias Oneiroi.Seshat.Words
  alias Oneiroi.Seshat.Workspace
  alias Oneiroi.SimaQian

  @terms ~w(workspace_only may_reshare)

  @doc false
  # `space:` names the workspace (seshat#114): the house, the default, or
  # `{:succession, id}`, its copy's audience the workspace's.
  def promote(actor, from, attrs, opts \\ [])

  def promote(%Actor{kind: :resident, id: id} = actor, from, attrs, opts) when is_map(attrs) do
    terms = attrs["terms"] || "workspace_only"

    with {:ok, w} <- Workspace.participate(actor, Keyword.get(opts, :space, :house)),
         :ok <- Workspace.may_post(actor, w),
         :ok <- terms_ok(terms),
         {:ok, %{slug: slug}} <- AgathosDaimon.fetch(id) |> found(),
         {:ok, path, sha} <- published(id, from, attrs["commit"], attrs["note"], actor),
         {:ok, title, words} <- words_at(id, path, sha),
         copy = "shared/#{slug}/#{path}",
         {:ok, _view} <- Workspace.provision_for_write(w) do
      snapshot = %{
        copy: copy,
        title: title,
        words: words,
        source: "#{slug}:#{path}@#{Words.short_sha(sha)}",
        # Who it was promoted to, as the workspace names its audience.
        audience: "#{w.audience.kind}:#{w.audience.id}",
        terms: terms
      }

      Workspace.under_lock(w, &mirrored(actor, w, &1, snapshot))
      |> thread(actor, w, copy, {title, attrs["task"]})
    end
  end

  def promote(%Actor{}, _from, _attrs, _opts),
    do: {:error, Error.new(:seshat_household_invalid, :seshat_household_promote_witness)}

  @doc false
  # A record of hers promoted into a succession's workspace as her act
  # (janus#103, seshat#117): the file at `path` in her repository as its
  # head stands, copied whole to `shared/<her slug>/<path>` with its
  # provenance, and its citation pinned at the workspace's commit,
  # `succession/<name>:doc/shared/<her slug>/<path>@<commit>`. No
  # publication and no document post: a promotion into C0 is what the
  # copy is for, and its talk is C0's own thread.
  # `words`, when given, is the file as it stands where it is kept (an
  # identity file is AgathosDaimon's, written to her repository at the
  # backup), its source then named without a commit.
  def promote_record(actor, space, path, words \\ nil)

  def promote_record(
        %Actor{kind: :resident, id: id} = actor,
        {:succession, _} = space,
        path,
        words
      )
      when is_binary(path) do
    with {:ok, w} <- Workspace.participate(actor, space),
         {:ok, %{slug: slug}} <- AgathosDaimon.fetch(id) |> found(),
         {:ok, text, at} <- source_text(id, path, words),
         copy = "shared/#{slug}/#{path}",
         {meta, body} = Words.front_matter(text),
         {:ok, _view} <- Workspace.provision_for_write(w) do
      snapshot = %{
        copy: copy,
        title: meta["title"] || Path.basename(path, ".md"),
        words: Annotations.strip(id, path, body),
        source: "#{slug}:#{path}#{at}",
        audience: "#{w.audience.kind}:#{w.audience.id}",
        terms: "workspace_only"
      }

      Workspace.under_lock(w, &mirrored_pinned(actor, w, &1, snapshot, meta))
    end
  end

  def promote_record(%Actor{}, _space, _path, _words),
    do: {:error, Error.new(:seshat_household_invalid, :seshat_household_promote_record_witness)}

  defp mirrored(actor, w, view, snapshot) do
    with {:ok, p, _commit} <- mirror(actor, w, view, snapshot), do: {:ok, p}
  end

  defp mirrored_pinned(actor, w, view, snapshot, meta) do
    with {:ok, _p, commit} <- mirror(actor, w, view, snapshot),
         {:ok, head} <- head_after(view, commit),
         do: {:ok, pinned(w, snapshot, meta, head)}
  end

  # The copy's citation, pinned at the workspace's commit that holds it:
  # the one the mirror made, or, when the copy stood unchanged, the head
  # the view read it at, from the read seam (the rows once the space is
  # imported, seshat#162), under the same lock.
  defp pinned(w, snapshot, meta, head),
    do: %{
      path: snapshot.copy,
      source: snapshot.source,
      meta: meta,
      citation: "#{w.cite_prefix}doc/#{snapshot.copy}@#{Words.short_sha(head)}"
    }

  defp head_after(view, :nothing), do: Workspace.head(view)
  defp head_after(_view, sha), do: {:ok, sha}

  defp source_text(_id, _path, words) when is_binary(words), do: {:ok, words, ""}

  defp source_text(id, path, nil) do
    repo = {:resident, id}

    with {:ok, sha} <- SimaQian.repo_head(repo),
         {:ok, files} <- SimaQian.repo_snapshot(repo),
         text when is_binary(text) <- SimaQian.repo_at(repo, files, path) || absent(path),
         do: {:ok, text, "@" <> Words.short_sha(sha)}
  end

  @doc false
  # C0 as her freeze rendered it (janus#103): `shared/<her slug>/records/c0.md`
  # in the succession's workspace, its digest beside it, written as her
  # act. Under her shared folder, where the workspace's reads find it: the
  # house's paths host no `records/` at a workspace's root.
  def write_c0(%Actor{kind: :resident, id: id} = actor, {:succession, _} = space, bundle, digest) do
    with {:ok, w} <- Workspace.participate(actor, space),
         {:ok, %{slug: slug}} <- AgathosDaimon.fetch(id) |> found(),
         {:ok, _view} <- Workspace.provision_for_write(w) do
      c0 = "shared/#{slug}/records/c0.md"
      Workspace.under_lock(w, &frozen_c0(&1, actor, w, c0, bundle, digest))
    end
  end

  defp frozen_c0(view, actor, w, c0, bundle, digest) do
    meta = [
      {"title", "C0, as frozen"},
      {"digest", digest},
      {"frozen_at", Words.iso(Clock.now())}
    ]

    change =
      {:put, c0, Words.render(meta, bundle), Map.get(Workspace.file_shas(view), c0)}

    with {:ok, _} <-
           Workspace.commit(
             view,
             [change],
             "C0 frozen (#{digest})",
             Workspace.commit_author(w, actor)
           ),
         do: {:ok, %{path: c0}}
  end

  defp absent(path),
    do:
      {:error,
       Error.new(:seshat_household_no_such_document, :seshat_household_promote_record_absent,
         path: path
       )}

  @doc false
  def unpromote(%Actor{kind: :resident, id: id} = actor, name) do
    with {:ok, w} <- Workspace.participate(actor),
         {:ok, %{slug: slug}} <- AgathosDaimon.fetch(id) |> found(),
         copy = copy_path(slug, name),
         {:ok, _view} <- Workspace.provision_for_write(w) do
      Workspace.under_lock(w, fn view -> mark_unpromoted(actor, w, view, copy) end)
    end
  end

  def unpromote(%Actor{}, _name),
    do: {:error, Error.new(:seshat_household_invalid, :seshat_household_unpromote_witness)}

  @doc false
  # Her house copy of `path`, made by a promotion (seshat#99), as its
  # path in the house: `[copy]`, or none. What an unpublish names as
  # staying (seshat/library#21).
  def copies_of(%Actor{kind: :resident, id: id} = actor, path) do
    with {:ok, w} <- Workspace.participate(actor, :house),
         {:ok, %{slug: slug}} <- AgathosDaimon.fetch(id) |> found(),
         {:ok, view} <- Workspace.read_view(w),
         copy = "shared/#{slug}/#{path}",
         text when is_binary(text) <- Workspace.file(view, copy) do
      [copy]
    else
      _none -> []
    end
  end

  def copies_of(_actor, _path), do: []

  # Her own path or the copy's: either names the one copy.
  defp copy_path(slug, name) do
    name = String.trim(to_string(name))
    if String.starts_with?(name, "shared/#{slug}/"), do: name, else: "shared/#{slug}/#{name}"
  end

  defp found({:ok, row}), do: {:ok, row}

  defp found(_none),
    do: {:error, Error.new(:seshat_household_invalid, :seshat_household_promote_resident)}

  defp terms_ok(terms) when terms in @terms, do: :ok

  defp terms_ok(_terms),
    do: {:error, Error.new(:seshat_household_invalid, :seshat_household_promote_terms)}

  # The commit published: the one named, or her latest draft; one she
  # published already is promoted as it stands.
  defp published(resident_id, from, commit, note, actor) do
    case Library.published_publish(
           resident_id,
           from,
           commit,
           note || "Promoted to the house.",
           actor
         ) do
      {:ok, %{path: path, commit: sha}} ->
        {:ok, path, sha}

      {:error, %{kind: :seshat_publish_already}} = already ->
        case Library.published_latest(resident_id, from) do
          nil -> already
          sha -> {:ok, from, sha}
        end

      refused ->
        refused
    end
  end

  # The words at that commit, her front matter left behind.
  defp words_at(resident_id, path, sha) do
    repo = {:resident, resident_id}

    with {:ok, files} <- SimaQian.repo_snapshot_at(repo, sha),
         text when is_binary(text) <- SimaQian.repo_at(repo, files, path) do
      {meta, body} = Words.front_matter(text)

      {:ok, meta["title"] || Path.basename(path, ".md"),
       Annotations.strip(resident_id, path, body)}
    else
      _absent ->
        {:error,
         Error.new(:seshat_household_no_such_document, :seshat_household_promote_absent,
           path: path
         )}
    end
  end

  defp mirror(actor, w, view, s) do
    by = Workspace.commit_author(w, actor)
    now = Words.iso(Clock.now())
    current = Workspace.file(view, s.copy)

    meta =
      case current do
        nil ->
          Documents.thread_meta(s.title, by, actor) ++ [{"owner_id", actor.id}]

        text ->
          {old, _body} = Words.front_matter(text)
          old |> Map.drop(["unpromoted_at"]) |> Map.to_list()
      end

    meta =
      meta
      |> Map.new()
      |> Map.merge(%{
        "title" => s.title,
        "mode" => "mirror",
        "source" => s.source,
        "audience" => s.audience,
        "terms" => s.terms,
        "promoted_at" => now
      })

    before = current && Workspace.draft_commit(view, s.copy)

    change =
      {:put, s.copy, Words.render(Enum.sort(meta), s.words),
       Map.get(Workspace.file_shas(view), s.copy)}

    with {:ok, commit} <-
           Workspace.commit(view, [change], "Promote: #{s.copy} (#{s.source})", by) do
      if before && commit != :nothing,
        do: Documents.draft_changed(w, s.copy, before, commit)

      {:ok, %{path: s.copy, source: s.source, terms: s.terms, new: is_nil(current)}, commit}
    end
  end

  # The copy's one document post, opened at its first promotion; a later
  # promotion is told by the draft-changed line instead. Promoted for a
  # task (`task` given) it is that task's work document thread
  # (seshat#129); else the house's.
  defp thread({:ok, %{new: true} = p}, actor, w, copy, {title, task}) do
    attrs =
      %{"doc" => copy, "title" => "On #{title}"}
      |> then(&if(task, do: Map.put(&1, "task", task), else: &1))

    case Posts.post(actor, attrs, space: Workspace.space(w)) do
      {:ok, %{path: thread}} -> {:ok, Map.put(p, :thread, thread)}
      _refused -> {:ok, Map.put(p, :thread, nil)}
    end
  end

  defp thread(result, _actor, _w, _copy, _title), do: result

  defp mark_unpromoted(actor, w, view, copy) do
    with text when is_binary(text) <- Workspace.file(view, copy) || not_promoted(copy) do
      {meta, body} = Words.front_matter(text)
      meta = Map.put(meta, "unpromoted_at", Words.iso(Clock.now()))
      by = Workspace.commit_author(w, actor)

      change =
        {:put, copy, Words.render(Enum.sort(meta), body),
         Map.get(Workspace.file_shas(view), copy)}

      with {:ok, _} <- Workspace.commit(view, [change], "Unpromote: #{copy}", by),
           do: {:ok, %{path: copy}}
    end
  end

  defp not_promoted(copy),
    do:
      {:error,
       Error.new(:seshat_household_no_such_document, :seshat_household_unpromote_absent,
         path: copy
       )}
end

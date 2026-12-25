defmodule Oneiroi.Seshat.Household.Edits do
  @moduledoc """
  The source-and-revision link (seshat#84): where a household document
  came from, its sharing mode and owner, and an edit to it.

  Its public functions are reached through `Oneiroi.Seshat.Household`,
  which carries their docs.
  """

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Household.Documents
  alias Oneiroi.Seshat.Kinds
  alias Oneiroi.Seshat.Turns
  alias Oneiroi.Seshat.Workspace

  # The front matter in the order a person reads it: who and when first.
  @meta_order ~w(title by by_kind by_id posted_at owner_id mode source edited_by edited_by_id edited_at)

  @doc "Only the resident's current mirrors in the receiving household."
  def recall_mirrors(%Actor{kind: :resident} = actor, house) do
    result =
      Workspace.core_reading(actor, fn w ->
        with true <- w.id == house, {:ok, view} <- Workspace.files_read_view(w) do
          mirrors(view)
        end
      end)

    if is_list(result), do: result, else: []
  end

  defp mirrors(view) do
    for %{mode: "mirror", unpromoted_at: nil, kind: "shared"} = doc <-
          Workspace.files_documents(view),
        is_binary(doc.source),
        do: {doc.path, doc.source}
  end

  @doc false
  def shared_from(%Actor{kind: :resident, id: id} = actor, path) do
    with {:ok, w} <- Workspace.core_participate(actor),
         {:ok, r} <- AgathosDaimon.fetch(id),
         {:ok, view} <- Workspace.files_view(w) do
      prefix = "#{r.slug}:#{path}@"

      for d <- Workspace.files_documents(view),
          source = d.source,
          is_binary(source) and String.starts_with?(source, prefix),
          do: %{
            path: d.path,
            at: String.replace_prefix(source, prefix, ""),
            discussed: Workspace.files_discussed(view, d.path)
          }
    else
      _none -> []
    end
  end

  def shared_from(_actor, _path), do: []

  @doc false
  def sharing_of(meta) when is_map(meta) do
    case meta do
      %{"mode" => "open"} -> %{mode: "open", owner_id: meta["owner_id"]}
      %{"mode" => "mirror"} -> %{mode: "mirror", owner_id: meta["owner_id"]}
      _owned -> %{mode: "owner", owner_id: meta["owner_id"] || meta["by_id"]}
    end
  end

  @doc false
  # `cite:` checks the edit's citations against the version before
  # (seshat#148, #149), given by the library's front so the household
  # never calls back into what reads it; with none, the words pass.
  def edit(%Actor{} = actor, name, attrs, opts \\ []) when is_map(attrs) do
    cite = Keyword.get(opts, :cite, &uncited/3)
    attrs = Map.new(attrs, fn {k, v} -> {to_string(k), v} end)

    with {:ok, w} <- Workspace.core_participate(actor),
         :ok <- Workspace.core_may_post(actor, w),
         {:ok, path} <- Workspace.files_household_path(name),
         false <- Kinds.container?(Kinds.kind_of(path)),
         :ok <- not_rendered(path),
         {:ok, _view} <- Workspace.core_provision_for_write(w) do
      Workspace.files_locked(w, fn view ->
        write_edit(actor, w, view, path, {attrs, cite}, Keyword.get(opts, :turn_ref))
      end)
    else
      true -> {:error, Error.new(:seshat_household_invalid, :seshat_household_edit_thread)}
      other -> other
    end
  end

  # A task's index document is the queue's rendering (seshat#104): edited
  # through the queue, never here.
  defp not_rendered(path) do
    if Kinds.kind_of(path).access == :core,
      do: {:error, Error.new(:seshat_household_invalid, :seshat_household_edit_rendered)},
      else: :ok
  end

  defp uncited(_actor, words, _opts), do: {:ok, %{text: words, rewrites: []}}

  # A new source replaces the old one whole: a document copied from a
  # record keeps no commit, and one copied from a file no digest
  # (seshat#178).
  defp copied_from(meta, []), do: meta

  defp copied_from(meta, source),
    do: meta |> Map.drop(~w(source source_render source_digest)) |> Map.merge(Map.new(source))

  defp write_edit(actor, w, view, path, {attrs, cite}, ref) do
    with text when is_binary(text) <- Workspace.files_file(view, path) || Documents.absent(path),
         {meta, body} = Workspace.files_frontmatter(text),
         before = Workspace.files_doc_commit(view, path),
         share = sharing_of(meta),
         :ok <- may_edit(actor, share, path),
         {:ok, mode} <- new_mode(actor, share, attrs["mode"]),
         {:ok, given, source} <- Documents.words_from(actor, attrs),
         words = given || body,
         # A citation new in the edit resolves for its writer; the ones
         # the version before holds are carried (seshat#148, #149). A copy
         # by reference is its source's words untransformed (seshat#177).
         cite = if(source == [], do: cite, else: &uncited/3),
         {:ok, %{text: words, rewrites: rewrites}} <- cite.(actor, words, previous: body),
         :ok <- Workspace.files_worded(words, false),
         :ok <-
           Turns.gate_document_gate(actor, w, view, path, %{
             kind: "edit",
             words: %{content: words},
             base: Map.get(Workspace.files_files(view), path),
             ref: ref
           }),
         by = Workspace.core_author(w, actor),
         meta =
           meta
           |> Map.merge(%{
             "mode" => mode,
             "edited_by" => by.name,
             "edited_by_id" => actor.id,
             "edited_at" => Workspace.files_iso(Clock.now())
           })
           |> copied_from(source)
           |> Map.delete("written_in")
           |> Map.merge(Map.new(Workspace.files_optional("written_in", ref)))
           |> Map.put_new("owner_id", share.owner_id),
         {:ok, commit} <-
           Workspace.files_commit(
             view,
             [
               {:put, path, Workspace.files_render(ordered(meta), words),
                Map.get(Workspace.files_files(view), path)}
             ],
             "Edit: #{path}",
             by
           ) do
      if commit != :nothing and given != nil,
        do: Documents.draft_changed(w, path, before, commit)

      {:ok,
       %{
         path: path,
         mode: mode,
         owner_id: meta["owner_id"],
         commit: commit,
         rewrites: rewrites
       }}
    end
  end

  # A promoted copy changes only by promotion (seshat#99).
  defp may_edit(_actor, %{mode: "mirror"}, path),
    do: {:error, Error.new(:seshat_household_mirror, :seshat_household_edit_mirror, path: path)}

  defp may_edit(_actor, %{mode: "open"}, _path), do: :ok

  defp may_edit(%Actor{id: id}, %{owner_id: id}, _path), do: :ok

  defp may_edit(_actor, _share, path),
    do:
      {:error,
       Error.new(:seshat_household_not_owner, :seshat_household_edit_not_owner, path: path)}

  defp new_mode(_actor, share, nil), do: {:ok, share.mode}

  defp new_mode(_actor, %{mode: m}, m), do: {:ok, m}

  defp new_mode(%Actor{id: id}, %{owner_id: id}, mode) when mode in ["owner", "open"],
    do: {:ok, mode}

  defp new_mode(_actor, %{owner_id: nil}, _mode),
    do: {:error, Error.new(:seshat_household_not_owner, :seshat_household_mode_no_owner)}

  defp new_mode(_actor, _share, mode) when mode in ["owner", "open"],
    do: {:error, Error.new(:seshat_household_not_owner, :seshat_household_mode_not_owner)}

  defp new_mode(_actor, _share, _mode),
    do: {:error, Error.new(:seshat_household_invalid, :seshat_household_edit_mode_unknown)}

  defp ordered(meta) do
    known = for k <- @meta_order, Map.has_key?(meta, k), do: {k, meta[k]}
    known ++ Enum.sort(for {k, v} <- meta, k not in @meta_order, do: {k, v})
  end
end

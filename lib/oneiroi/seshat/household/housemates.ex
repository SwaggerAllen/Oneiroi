defmodule Oneiroi.Seshat.Household.Housemates do
  @moduledoc """
  A housemate's published drafts (seshat/library#20): one read by its
  `<slug>:<path>` citation, and which housemates have published a path,
  both from the publications' rows. The words read are the author's: the
  platform's front matter (the publication itself) is left out. A path
  she has unpublished reads as unpublished (seshat/library#21).

  Its public functions are reached through `Oneiroi.Seshat.Household`,
  which carries their docs.
  """

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Ref
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Library
  alias Oneiroi.Seshat.Words
  alias Oneiroi.Seshat.Workspace
  alias Oneiroi.SimaQian

  @doc false
  def read_published(%Actor{} = actor, cite) do
    with {:ok, w} <- Workspace.participate(actor),
         {:ok, slug, path, commit} <- housemate_cite(cite),
         {:ok, owner} <- housemate(w.members, slug, cite),
         {:ok, %{commit: sha} = p} <- public_at(owner.id, path, commit, cite),
         {:ok, files} <- SimaQian.repo_snapshot_at({:resident, owner.id}, sha),
         text when is_binary(text) <-
           SimaQian.repo_at({:resident, owner.id}, files, p.path) || unpublished(cite) do
      # Read where the commit holds it, named where the document is now:
      # a path it moved from is the move's pointer (seshat#145).
      now = p.now || p.path

      {:ok,
       %{
         path: now,
         kind: "published",
         owner: owner.name,
         commit: sha,
         latest: Library.published_latest(owner.id, path),
         title: Path.basename(now, ".md"),
         content: Library.platform_matter_strip(text),
         cited_as: Ref.housemate(slug, now, Words.short_sha(sha)),
         followed_from: if(now != path, do: path),
         since: nil
       }}
    end
  end

  @doc false
  def published_by_housemates(%Actor{kind: :resident, id: me} = actor, path) do
    case Workspace.participate(actor) do
      {:ok, w} ->
        for %{kind: "resident", id: id} <- w.members,
            id != me,
            Library.published_latest(id, path) != nil,
            {:ok, r} <- [AgathosDaimon.fetch(id)],
            do: "#{r.slug}:#{path}"

      _none ->
        []
    end
  end

  def published_by_housemates(_actor, _path), do: []

  @doc false
  def housemate(%Actor{} = actor, slug) when is_binary(slug) do
    with {:ok, w} <- Workspace.participate(actor),
         {:ok, found} <- housemate(w.members, slug, slug),
         true <- actor.kind != :resident or found.id != actor.id do
      {:ok, Map.put(found, :slug, slug)}
    else
      _none -> :none
    end
  end

  @doc false
  def housemate_cite?(cite), do: match?({:ok, _, _, _}, housemate_cite(cite))

  defp housemate_cite(cite), do: Ref.parse_housemate(cite)

  defp housemate(members, slug, cite) do
    found =
      Enum.find_value(members, fn
        %{kind: "resident", id: id, name: name} ->
          case AgathosDaimon.fetch(id) do
            {:ok, %{slug: ^slug}} -> %{id: id, name: name}
            _other -> nil
          end

        _witness ->
          nil
      end)

    if found, do: {:ok, found}, else: unpublished(cite)
  end

  # The document the path names, followed by its lineage (seshat#145):
  # its latest public commit, or the one pinned when that is public.
  defp public_at(owner_id, path, nil, cite) do
    case Library.published_latest_row(owner_id, path) do
      nil -> unpublished(cite)
      p -> {:ok, p}
    end
  end

  defp public_at(owner_id, path, commit, cite) do
    case Enum.find(Library.published_of(owner_id, path), &String.starts_with?(&1.commit, commit)) do
      nil -> unpublished(cite)
      p -> {:ok, p}
    end
  end

  defp unpublished(cite),
    do:
      {:error,
       Error.new(:seshat_household_unpublished, :seshat_household_cite_unpublished, path: cite)}
end

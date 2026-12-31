defmodule Oneiroi.Seshat.Citations.CitationIdentity do
  @moduledoc """
  Her citations' identity carried with her (sima-qian#88): what her
  export writes beside her lines (`export/1`), so her own citations
  resolve offline (`Oneiroi.SimaQian.Offline`), and what an import does
  with it (`taken/1`, `imported/3`).

  What travels is hers alone: her name (slug and server), her document
  kinds, her path history with its lineage ids (seshat#144), her
  occurrences' bindings, her files' and her records' (#145, #149), and
  every rewrite map of hers (#150). No other scope's lineages, bindings
  or moves. Every list in a fixed order and no instant of the export's
  own, so an unchanged library writes the same bytes.

  On import, the lineage ids her events carry are kept by the replay; a
  carried id another scope already holds refuses the import, never
  merged (`taken/1`). Her bindings are made from the carried history
  (the identity rebuild over her replayed stream) before any rewrite;
  then, when her name changed (another slug, or another server), her
  own-scope citations are rewritten to her new name in one commit by the
  import with its map (`CitationMigration.import_rename/3`), with no
  alias kept.
  """
  import Ecto.Query, only: [from: 2]
  import Oneiroi.Scope, only: [tenant: 0]

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Config
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Citations.CitationMigration
  alias Oneiroi.Seshat.Citations.IdentityRebuild
  alias Oneiroi.Seshat.Citations.RewriteMaps
  alias Oneiroi.Seshat.Kinds
  alias Oneiroi.Seshat.Store
  alias Oneiroi.Seshat.Tables

  @doc "Her identity as her export carries it: a map with string keys, each list in a fixed order."
  @spec export(String.t()) :: map()
  def export(resident_id) do
    {:ok, r} = AgathosDaimon.fetch(resident_id)

    {history, references, records} =
      Scope.resident(resident_id, fn ->
        {Repo.all(from(h in Store.PathHistory, where: ^tenant(), order_by: [h.position, h.path])),
         Tables.all_references(), Tables.all_record_references()}
      end)

    %{
      "slug" => r.slug,
      "server" => Config.fetch!(:apsu, :server_name),
      "kinds" => Enum.map(Kinds.all(), & &1.kind),
      "path_history" =>
        Enum.map(history, fn h ->
          %{
            "position" => h.position,
            "path" => h.path,
            "lineage" => h.lineage,
            "event" => h.event,
            "other_path" => h.other_path,
            "hash" => h.hash,
            "why" => h.why
          }
        end),
      "bindings" =>
        Enum.map(references, fn x ->
          %{
            "file" => x.from_path,
            "ordinal" => x.ordinal,
            "target" => x.target,
            "binding" => x.binding,
            "moment" => x.moment
          }
        end),
      "record_bindings" =>
        Enum.map(records, fn x ->
          %{
            "record" => "#{x.record_kind}/#{x.record_id}",
            "ordinal" => x.ordinal,
            "target" => x.target,
            "binding" => x.binding,
            "moment" => x.moment
          }
        end),
      "rewrite_maps" =>
        Enum.map(RewriteMaps.all({:resident, resident_id}), fn m ->
          %{
            "file" => m.file,
            "line" => m.line,
            "old" => m.old,
            "new" => m.new,
            "commit" => m.commit,
            "act" => m.act
          }
        end)
    }
  end

  @doc "Of the lineage ids an import carries, those any scope here already holds: the import is refused on any (sima-qian#88)."
  @spec taken([String.t()]) :: [String.t()]
  def taken([]), do: []

  def taken(ids) when is_list(ids) do
    ids = ids |> Enum.filter(&is_binary/1) |> Enum.uniq()

    Scope.platform(fn ->
      Repo.all(
        # oneiroi:allow tenant_predicate: identities are unique store-wide, so every resident's are read
        from(h in "seshat_path_history",
          where: type(h.lineage, :string) in ^ids,
          distinct: true,
          select: type(h.lineage, :string)
        )
      )
    end)
  end

  @doc """
  After an import's replay and adoption (sima-qian#88): her bindings made
  from her carried history, then, when her name changed from the one
  `carried` names (another slug, or another server), her own-scope
  citations rewritten to her new name in one commit, its map's act
  `import`. `{:ok, %{renamed: from, to, commit}}` or `{:ok, %{renamed:
  nil}}`.
  """
  @spec imported(String.t(), map(), keyword()) :: {:ok, map()} | {:error, term()}
  def imported(resident_id, carried, _opts \\ []) when is_map(carried) do
    {:ok, r} = AgathosDaimon.fetch(resident_id)
    old = {carried["slug"], carried["server"]}
    new = {r.slug, Config.fetch!(:apsu, :server_name)}

    with {:ok, _figures} <- IdentityRebuild.run_resident(resident_id),
         do: renamed(resident_id, old, new)
  end

  defp renamed(_resident_id, {slug, _} = same, same) when is_binary(slug),
    do: {:ok, %{renamed: nil}}

  defp renamed(_resident_id, {nil, _}, _new), do: {:ok, %{renamed: nil}}

  defp renamed(resident_id, old, new) do
    with {:ok, done} <- CitationMigration.import_rename({:resident, resident_id}, old, new),
         do: {:ok, %{renamed: %{from: old, to: new, commit: done.commit, report: done.report}}}
  end
end

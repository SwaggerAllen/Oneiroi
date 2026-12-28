defmodule Oneiroi.Seshat.Library.Projectors.NounHistory do
  @moduledoc """
  Folds her noun history's entries (seshat/library#2) into `Store.NounEvent`
  rows at their positions, and `Store.NounHead` once the entries reach
  the history's `total`. An entry written again at its position replaces
  its row; a history shorter than the rows (one rewritten in her
  repository and imported again) drops the rows past it.
  """
  # New to the log (conventions §16, apsu#39): eventual, from :current.
  # A book written before it comes in as its one-time import's events
  # (`NounHistoryImportWorker`), never by replaying the log. A save
  # waits on it by name (apsu#41).
  use Oneiroi.Projection,
    name: "seshat_noun_history",
    consistency: :eventual,
    start_from: :current,
    notices: false

  import Ecto.Query, only: [from: 2]

  alias Ecto.Multi
  alias Oneiroi.Config
  alias Oneiroi.Seshat.Citations
  alias Oneiroi.Seshat.Events
  alias Oneiroi.Seshat.Store.NounEvent
  alias Oneiroi.Seshat.Store.NounHead

  fold(%Events.NounHistoryWritten{} = e, _metadata, fn multi ->
    # The entries go as their JSON text, which the store's serializer
    # keeps as written (its maps would come back keyed by atoms).
    entries =
      (e.rows || "[]")
      |> Jason.decode!()
      |> Enum.with_index(e.from)
      |> Enum.map(fn {row, i} -> entry(e.id, i, row) end)

    reached = e.from + length(entries)

    multi
    |> Multi.insert_all(:rows, NounEvent, entries,
      on_conflict: {:replace_all_except, [:resident_id, :position]},
      conflict_target: [:resident_id, :position]
    )
    |> Multi.delete_all(
      :past,
      from(n in NounEvent, where: n.resident_id == ^e.id and n.position >= ^e.total)
    )
    |> then(fn multi ->
      if reached >= e.total,
        do:
          Multi.insert(
            multi,
            :head,
            %NounHead{
              resident_id: e.id,
              blob_sha: e.blob_sha,
              total: e.total,
              cites_folded: true
            },
            on_conflict: {:replace, [:blob_sha, :total, :cites_folded]},
            conflict_target: [:resident_id]
          ),
        else: multi
    end)
  end)

  @doc false
  def entry(id, position, row) do
    %{
      resident_id: id,
      position: position,
      event_id: text(row["id"]),
      op: text(row["op"]),
      noun: text(row["noun"]),
      other: text(row["other"]),
      part: text(row["part"]),
      source: text(row["source"]),
      requires: texts(row["requires"]),
      links: texts(row["links"]),
      supersedes: text(row["supersedes"]),
      disagrees: text(row["disagrees"]),
      portrait: text(row["portrait"]),
      labels: Enum.filter(List.wrap(row["labels"]), &is_map/1),
      cites: cites(row["text"]),
      row: row
    }
  end

  # Every record of this server the entry's words cite, as
  # `<slug>:<kind>/<ref>`, once each.
  defp cites(text) when is_binary(text) do
    server = Config.fetch!(:apsu, :server_name)

    for occ <- Citations.spans(text),
        is_nil(occ[:malformed]),
        occ[:server] in [nil, server],
        is_binary(occ[:scope]),
        uniq: true,
        do: "#{occ.scope}:#{occ.kind}/#{occ.ref}"
  end

  defp cites(_other), do: []

  defp text(v) when is_binary(v), do: v
  defp text(_other), do: nil

  defp texts(list) when is_list(list), do: Enum.filter(list, &is_binary/1)
  defp texts(_other), do: []
end

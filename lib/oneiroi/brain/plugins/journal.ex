defmodule Oneiroi.Brain.Plugins.Journal do
  @moduledoc """
  Today's journal (spec §6.5, F29). A first-party plugin (brain#68): code that entered by review,
  under the same manifest as every plugin.
  """
  @behaviour Oneiroi.Brain.Plugins.Plugin

  import Oneiroi.Brain.Plugins.Plugin, only: [section: 4]

  alias Oneiroi.Brain.Bookmarks.ContextCitations
  alias Oneiroi.Brain.Plugins.Pieces

  @impl Oneiroi.Brain.Plugins.Plugin
  def manifest,
    do: %{
      key: "journal",
      name: "Today's journal",
      about: "today's journal rows: the plan, notes, todos and wrap so far",
      place: :turn,
      reads: ~w(journal)
    }

  @impl Oneiroi.Brain.Plugins.Plugin
  def sections(turn, _ctx) do
    # The database's reads share one transaction and set the scope once
    # (apsu#69); the citation's pin reads the repository over HTTP, so it
    # is read after that transaction ends, never with a connection held.
    {text, rows, pieces} =
      Oneiroi.Scope.batch(fn ->
        {text, rows} = Oneiroi.Seshat.journal_text_pieces(turn.resident_id)
        {text, rows, Pieces.rows(turn.resident_id, rows)}
      end)

    # Each row its own piece, by its own labels (kumbukumbu#111; Lily's
    # letter #1532 for why a row keeps them at all).
    "journal"
    |> section(
      text,
      "today's journal rows (spec §6.5, F29): the plan, notes, todos and wrap so far, rendered on this read",
      %{cites: cites(turn, rows, text), source_refs: Enum.map(rows, & &1.ref)}
    )
    |> Pieces.put(pieces)
  end

  defp cites(%{mode: mode}, _rows, _text) when mode in [:preview, :trial], do: []
  defp cites(_turn, [], _text), do: []

  defp cites(turn, [%{ref: "journal/" <> day_and_row} | _], text) do
    [day, _row] = String.split(day_and_row, "/", parts: 2)
    ContextCitations.journal(turn.resident_id, day, text)
  end

  @doc """
  The labels of journal rows shown (kumbukumbu#84): every one each row's
  writing turn held; a row that kept none (written before) is
  unclassified; no rows is the common room's.
  """
  def row_labels([]), do: [%{"kind" => "common_room"}]

  def row_labels(rows),
    do:
      rows
      |> Enum.flat_map(&(Map.get(&1, :labels) || [%{"kind" => "unclassified"}]))
      |> Enum.uniq()
end

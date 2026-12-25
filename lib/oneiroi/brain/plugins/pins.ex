defmodule Oneiroi.Brain.Plugins.Pins do
  @moduledoc """
  The pins (kumbukumbu#45, brain#48), in the stable prefix. A first-party plugin (brain#68): code that entered by review,
  under the same manifest as every plugin.
  """
  @behaviour Oneiroi.Brain.Plugins.Plugin

  import Oneiroi.Brain.Plugins.Plugin, only: [section: 4]

  alias Oneiroi.AgathosDaimon.Local
  alias Oneiroi.Brain.Plugins.Pieces
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Retrieval.Index

  @impl Oneiroi.Brain.Plugins.Plugin
  def manifest,
    do: %{
      key: "pins",
      name: "Pins",
      about: "the moments you pinned, kept in front of you always and never ranked",
      place: :prefix,
      reads: ~w(bookmarks)
    }

  @impl Oneiroi.Brain.Plugins.Plugin
  def sections(turn, _ctx), do: pins_section(turn)

  # The pins (kumbukumbu#45, brain#48): decisions, so in the stable
  # prefix with the identity files and cached with them, and never in the
  # ranked index. They change rarely; an adapter's session sees a new one
  # at its next prefix.
  defp pins_section(turn) do
    case Kumbukumbu.pins(
           turn.resident_id,
           Map.get(turn, :session_key),
           Map.get(turn, :bookmark_rows)
         ) do
      [] ->
        []

      pins ->
        zone = Local.zone(turn.resident_id)
        lines = for p <- pins, do: {p.number, Index.line(p, zone)}

        text =
          "# Pinned\n\nThe moments you pinned: decisions, kept in front of you always and never ranked. bookmark (action: open, number) reads any.\n\n" <>
            Enum.map_join(lines, "\n", &elem(&1, 1))

        # Each pin its own piece, by its bookmark's domain (kumbukumbu#111).
        "pins"
        |> section(
          text,
          "the pins (kumbukumbu#45): #{length(pins)} decisions in the stable prefix, never ranked",
          %{refs: Enum.map(pins, & &1.number)}
        )
        |> Pieces.put(Pieces.bookmarks(turn.resident_id, lines))
    end
  end
end

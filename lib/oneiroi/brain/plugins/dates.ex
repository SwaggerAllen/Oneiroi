defmodule Oneiroi.Brain.Plugins.Dates do
  @moduledoc """
  The important dates (spec §6.7, F56). A first-party plugin (brain#68): code that entered by review,
  under the same manifest as every plugin.
  """
  @behaviour Oneiroi.Brain.Plugins.Plugin

  import Oneiroi.Brain.Plugins.Plugin, only: [section: 4]

  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat

  @impl Oneiroi.Brain.Plugins.Plugin
  def manifest,
    do: %{
      key: "dates",
      name: "Important dates",
      about:
        "the important dates, each countdown derived on the read, and her events that come round today or soon",
      place: :turn,
      reads: ~w(dates nouns)
    }

  @impl Oneiroi.Brain.Plugins.Plugin
  def sections(turn, _ctx) do
    # Both reads share one transaction and set the scope once (apsu#69).
    {text, dates} =
      Oneiroi.Scope.batch(fn ->
        {Oneiroi.Sunna.dates_text(turn.resident_id), Oneiroi.Sunna.today(turn.resident_id).dates}
      end)

    section(
      "dates",
      text,
      "the important dates with each countdown derived on this read (spec §6.7, F56): a figure never written down",
      %{source_refs: Enum.map(dates, &"date/#{&1.number}")}
    ) ++ events(turn)
  end

  # Her events that come round (kumbukumbu/memory#20): today's and the
  # one-offs starting soon, derived on this read and recorded nowhere.
  # Her own context reads them whole; only a composition made for a named
  # audience on purpose reads them as that audience reaches them.
  defp events(turn) do
    # Her own context reads with her room, so an effect filed there holds
    # its occurrence out (seshat/memory_reports#5).
    {reader, room} =
      case Map.get(turn, :composed_for) do
        %{kind: _} = audience -> {audience, :outside}
        _ -> {:resident, room(turn)}
      end

    lines = Seshat.event_notice(turn.resident_id, reader, room)

    section(
      "events",
      if(lines == [],
        do: "",
        else: "## Events coming round\n" <> Enum.map_join(lines, "\n", &("- " <> &1))
      ),
      "her events that come round today or within the notice window (kumbukumbu/memory#20), derived on this read",
      %{source_refs: []}
    )
  end

  defp room(turn) do
    case Kumbukumbu.domain_now(turn.resident_id, Map.get(turn, :session_key)) do
      %{domain: domain, person: person} -> [%{"domain" => domain, "person" => person}]
      _ -> []
    end
  end
end

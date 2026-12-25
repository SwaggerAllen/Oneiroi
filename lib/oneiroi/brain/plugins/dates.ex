defmodule Oneiroi.Brain.Plugins.Dates do
  @moduledoc """
  The important dates (spec §6.7, F56). A first-party plugin (brain#68): code that entered by review,
  under the same manifest as every plugin.
  """
  @behaviour Oneiroi.Brain.Plugins.Plugin

  import Oneiroi.Brain.Plugins.Plugin, only: [section: 4]

  @impl Oneiroi.Brain.Plugins.Plugin
  def manifest,
    do: %{
      key: "dates",
      name: "Important dates",
      about: "the important dates, each countdown derived on the read",
      place: :turn,
      reads: ~w(dates)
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
    )
  end
end

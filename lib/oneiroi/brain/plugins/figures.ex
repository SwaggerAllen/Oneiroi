defmodule Oneiroi.Brain.Plugins.Figures do
  @moduledoc """
  The counters (spec §6.13, F57). A first-party plugin (brain#68): code that entered by review,
  under the same manifest as every plugin.
  """
  @behaviour Oneiroi.Brain.Plugins.Plugin

  import Oneiroi.Brain.Plugins.Plugin, only: [section: 4]

  @impl Oneiroi.Brain.Plugins.Plugin
  def manifest,
    do: %{
      key: "figures",
      name: "Figures",
      about: "the counters as the fold of their increments",
      place: :turn,
      reads: ~w(figures)
    }

  @impl Oneiroi.Brain.Plugins.Plugin
  def sections(turn, _ctx) do
    # Both reads share one transaction and set the scope once (apsu#69).
    {text, figures} =
      Oneiroi.Scope.batch(fn ->
        {Oneiroi.HuginnMuninn.figures_text(turn.resident_id),
         Oneiroi.HuginnMuninn.figures(turn.resident_id)}
      end)

    section(
      "figures",
      text,
      "the counters as the fold of their increments, derived on this read (spec §6.13, F57): never written down",
      %{source_refs: Enum.map(figures, &figure_ref/1)}
    )
  end

  defp figure_ref(%{kind: "countdown", key: key}), do: key
  defp figure_ref(%{key: key}), do: "figure/" <> key
end

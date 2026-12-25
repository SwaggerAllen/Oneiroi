defmodule Oneiroi.Brain.Toolkit.ReachContext do
  @moduledoc "Build-time evidence for classifying the memory reaches of one turn."

  alias Oneiroi.Brain.Toolkit.ReachCapture
  alias Oneiroi.Brain.Toolkit.Uses
  alias Oneiroi.Kumbukumbu

  def build(resident_id, slug, injections, index) do
    uses = Uses.from_injections(injections)
    carried = carried(injections, slug)
    explicit = Enum.flat_map(injections, &(&1[:reach_refs] || []))

    seeds = targets(uses, "seed", ["index"])
    returned = targets(uses, "returned", ["index", "explored", "citation"])

    %{
      slug: slug,
      coverage: ReachCapture.coverage(),
      reaches: [],
      filing_numbers: [],
      complete: not Enum.any?(injections, &(&1[:reach_missing] == true)),
      carried: Enum.uniq(carried ++ explicit),
      doors: Enum.map(Map.get(index, :doors, []), &"bookmark/#{&1}"),
      considered: targets(uses, "considered", ["index"]),
      returned: returned,
      seeds: seeds,
      served_kinds: ["bookmark"],
      graph: Kumbukumbu.reach_graph(resident_id, slug, seeds ++ returned)
    }
  end

  @doc "Explicitly incomplete evidence when a runtime has no recorded build."
  def incomplete(slug),
    do: %{
      slug: slug,
      complete: false,
      carried: [],
      doors: [],
      considered: [],
      returned: [],
      seeds: [],
      served_kinds: ["bookmark"],
      graph: nil,
      coverage: ReachCapture.coverage(),
      reaches: [],
      filing_numbers: []
    }

  defp carried(injections, slug) do
    for injection <- injections,
        is_binary(injection[:text]),
        injection.label != "near-miss",
        cite <- injection[:cites] || [],
        record = ReachCapture.citation(cite, slug),
        uniq: true,
        do: record.target
  end

  defp targets(uses, stage, vias) do
    for use <- uses, use.stage == stage and use.via in vias, uniq: true, do: use.target
  end
end

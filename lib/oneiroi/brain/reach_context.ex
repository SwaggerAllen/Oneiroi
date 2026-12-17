defmodule Oneiroi.Brain.ReachContext do
  @moduledoc "Build-time evidence for classifying the memory reaches of one turn."

  alias Oneiroi.Brain.ReachCapture
  alias Oneiroi.Brain.Uses
  alias Oneiroi.Kumbukumbu

  def build(resident_id, slug, injections, index) do
    uses = Uses.from_injections(injections)
    carried = carried(injections, slug)

    seeds = targets(uses, "seed", ["index"])
    returned = targets(uses, "returned", ["index", "explored"])

    %{
      slug: slug,
      complete: true,
      carried: carried,
      doors: Enum.map(Map.get(index, :doors, []), &"bookmark/#{&1}"),
      considered: targets(uses, "considered", ["index"]),
      returned: returned,
      seeds: seeds,
      served_kinds: ["bookmark"],
      graph: Kumbukumbu.reach_graph(resident_id, slug, seeds ++ returned)
    }
  end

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

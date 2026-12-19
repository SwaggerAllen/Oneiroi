defmodule Oneiroi.Brain.Tools.ReadAccess do
  @moduledoc """
  Deliberate reads can cross rooms but never seals or audience limits
  (janus#151). Only the resident in her own dyad can intentionally open
  an unclassified file. Search never grants that exception.
  """
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.CommonRecall

  def allowed?(turn, target, deliberate \\ false) do
    case CommonRecall.metadata(turn.resident_id, target) do
      %{labels: []} when deliberate -> dyad?(turn)
      %{labels: labels} -> labels?(turn, labels)
      _ -> deliberate and dyad?(turn)
    end
  end

  defp dyad?(turn), do: is_nil(Map.get(turn, :audience)) or turn.audience.kind == "dyad"

  def labels?(turn, [_ | _] = labels) do
    Enum.all?(labels, &known?/1) and
      (dyad?(turn) or
         Kumbukumbu.ledger_withheld(
           turn.resident_id,
           Kumbukumbu.labels_ledger(labels),
           turn.audience
         ) == [])
  end

  def labels?(_, _), do: false
  defp known?(%{"kind" => "common_room"}), do: true
  defp known?(%{"person" => p, "domain" => d}), do: is_binary(p) and is_binary(d)
  defp known?(_), do: false

  def messages?(turn, messages) do
    not Enum.any?(messages, & &1.sealed) and
      labels?(turn, Enum.uniq(Enum.map(messages, &label/1)))
  end

  defp label(%{domain: nil}), do: %{"kind" => "common_room"}
  defp label(m), do: %{"person" => m.domain_person, "domain" => m.domain}
end

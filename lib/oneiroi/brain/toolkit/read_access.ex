defmodule Oneiroi.Brain.Toolkit.ReadAccess do
  @moduledoc """
  Deliberate reads can cross rooms but never seals or audience limits
  (janus#151). In her own dyad her deliberate reads are whole, as they
  were before whole-record recall: an unclassified record of hers is
  still hers to search, list and open (janus#152 fails closed only for
  ambient and processor use). Past the dyad every record needs known
  labels the audience may hear.
  """
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.Retrieval.CommonRecall

  def allowed?(turn, target, _deliberate \\ false) do
    dyad?(turn) or
      case CommonRecall.metadata(turn.resident_id, target) do
        %{sealed: true} -> false
        %{labels: labels} -> labels?(turn, labels)
        _ -> false
      end
  end

  @doc "Her own turn in her dyad, where her deliberate reads are whole."
  def dyad?(turn), do: is_nil(Map.get(turn, :audience)) or turn.audience.kind == "dyad"

  def labels?(turn, labels) do
    dyad?(turn) or known_and_heard?(turn, labels)
  end

  defp known_and_heard?(turn, [_ | _] = labels) do
    Enum.all?(labels, &known?/1) and
      Kumbukumbu.ledger_withheld(
        turn.resident_id,
        Kumbukumbu.labels_ledger(labels),
        turn.audience
      ) == []
  end

  defp known_and_heard?(_, _), do: false

  defp known?(%{"kind" => "common_room"}), do: true
  defp known?(%{"person" => p, "domain" => d}), do: is_binary(p) and is_binary(d)
  defp known?(_), do: false

  @doc """
  Labelled rows (`%{citation:, labels:}`) a deliberate read may deliver:
  every one in her dyad, else those the audience decision admits.
  """
  def admit(turn, rows) do
    if dyad?(turn) do
      rows
    else
      id = turn.resident_id
      room = Kumbukumbu.domain_now(id, turn.session_key)
      audience = turn.audience || Kumbukumbu.audience("dyad", id)
      CommonRecall.admit(id, rows, room, audience)
    end
  end

  def messages?(turn, messages) do
    not Enum.any?(messages, & &1.sealed) and
      labels?(turn, Enum.uniq(Enum.map(messages, &label/1)))
  end

  defp label(%{domain: nil}), do: %{"kind" => "common_room"}
  defp label(m), do: %{"person" => m.domain_person, "domain" => m.domain}
end

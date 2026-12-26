defmodule Oneiroi.Brain.Toolkit.ReadAccess do
  @moduledoc """
  Her deliberate reads of her own records are whole in every turn,
  whatever its audience (kumbukumbu/audience#3, janus/preparation#4): no
  domain, label or classification state refuses or filters them, and
  they cross rooms. What stays is access, never policy: past her dyad a
  sealed record and a solo-private one (brain#222) stay unread, as
  before. What she reads still joins the turn's ledger, so a write
  carrying it is decided where it leaves.
  """
  alias Oneiroi.Kumbukumbu

  def allowed?(turn, target, _deliberate \\ false) do
    dyad?(turn) or
      case Kumbukumbu.common_recall_metadata(turn.resident_id, target) do
        %{sealed: true} -> false
        %{labels: labels} -> labels?(turn, labels)
        _ -> true
      end
  end

  @doc "Her own turn in her dyad, where seals and solo privacy are hers too."
  def dyad?(turn), do: is_nil(Map.get(turn, :audience)) or turn.audience.kind == "dyad"

  @doc "Whether records with these labels open in this turn: any but a solo-private one past her dyad."
  def labels?(turn, labels), do: dyad?(turn) or not private?(labels)

  defp private?(labels) when is_list(labels),
    do: Enum.any?(labels, &match?(%{"kind" => "private"}, &1))

  defp private?(_labels), do: false

  @doc """
  Labelled rows (`%{citation:, labels:}`) a deliberate read may deliver:
  every one in her dyad, else every one but a solo-private one.
  """
  def admit(turn, rows) do
    if dyad?(turn), do: rows, else: Enum.filter(rows, &labels?(turn, &1.labels))
  end

  @doc "Whether a transcript's messages open in this turn: none sealed."
  def messages?(_turn, messages), do: not Enum.any?(messages, & &1.sealed)
end

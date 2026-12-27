defmodule Oneiroi.Seshat.Library.NounHistoryLedger do
  @moduledoc """
  Her noun history's stream (seshat/library#2), on `noun-history-<resident_id>`:
  each save's entries and the one-time import's, as the repository took
  them. The repository's compare-and-swap on the history's blob decided
  the save before it came here, so nothing is refused.
  """

  alias Oneiroi.Seshat.Commands
  alias Oneiroi.Seshat.Events

  defstruct []

  def execute(%__MODULE__{}, %Commands.RecordNounHistory{} = c),
    do: %Events.NounHistoryWritten{
      actor: c.actor,
      at: c.at,
      id: c.id,
      from: c.from,
      rows: c.rows,
      total: c.total,
      blob_sha: c.blob_sha
    }

  def apply(%__MODULE__{} = s, %Events.NounHistoryWritten{}), do: s
end

defmodule Oneiroi.SimaQian.RecordFilesWorker do
  @moduledoc """
  Renders one record's file(s) into her repository (sima-qian#78,
  `Oneiroi.SimaQian.RecordFiles`): unique on the record while it
  waits, so a burst of writes is one rendering; a duplicate run commits
  nothing, the bytes being the same.
  """
  use Oneiroi.Worker,
    queue: :sima_qian_records,
    unique: [
      period: :infinity,
      keys: [:resident_id, :record, :key, :turn, :number],
      states: [:available, :scheduled, :retryable]
    ]

  alias Oneiroi.SimaQian.RecordFiles

  def run(%{"resident_id" => id, "record" => record} = args),
    do: RecordFiles.write(id, record, args)
end

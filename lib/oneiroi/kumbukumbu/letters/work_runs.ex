defmodule Oneiroi.Kumbukumbu.Letters.WorkRuns do
  @moduledoc """
  The work runs port (kumbukumbu#136, #138): a resident's live work runs,
  so a letter addressed by a run's title goes to the live run's key, and
  one to a run that has ended goes to her chat. A port for the records
  port's reason (`Oneiroi.Kumbukumbu.Memory.Records`): the work line reads
  memory, so a call back would be the cycle Boundary and the cycles gate
  refuse. The implementation is named in `KUMBUKUMBU_WORK_RUNS` and read
  at the call.
  """

  @doc "Her live runs, each with at least its conversation `key` and `run_id`."
  @callback work_runs(resident_id :: String.t()) :: [map()]
end

defmodule Oneiroi.Sunna.FreeTime do
  @moduledoc """
  Her free time and thinking rounds (systems/sunna/free_time.md): slots, runs, planning turns and their budget lines.
  """
  use Boundary,
    deps: [
      Oneiroi.Sunna,
      Oneiroi.Kumbukumbu,
      Oneiroi.Nisaba
    ],
    exports: [FreeTimes, Runs]
end

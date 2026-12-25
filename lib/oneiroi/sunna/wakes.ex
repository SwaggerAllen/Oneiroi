defmodule Oneiroi.Sunna.Wakes do
  @moduledoc """
  Where a wake goes (systems/sunna/wakes.md): letters, platform answers, sheet turns and task posts waking her chat or free time, and the letter wake's batching. The wake log every wake is manifested in (sunna#71) is the parent's, `Oneiroi.Sunna.WakeLog`.
  """
  use Boundary,
    deps: [
      Oneiroi.Sunna,
      Oneiroi.AgathosDaimon,
      Oneiroi.Kumbukumbu,
      Oneiroi.Nisaba,
      Oneiroi.Sunna.FreeTime,
      Oneiroi.Sunna.Work
    ],
    exports: [Routes, TaskWakes]
end

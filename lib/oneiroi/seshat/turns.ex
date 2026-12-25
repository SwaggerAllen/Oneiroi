defmodule Oneiroi.Seshat.Turns do
  @moduledoc """
  When members act in a house: the gate and the post quota, round-robin
  rounds, mentions' wakes and who is working now (`systems/seshat/turns.md`).
  A nested boundary of Seshat's (plan 3.7), below the household's: the
  shelf's writes pass the gate here, and what reads the shelf to run a
  turn (the sheet, its workers and check-ins) sits in the parent. This
  module only declares it.
  """

  use Boundary,
    deps: [
      Oneiroi.AgathosDaimon,
      Oneiroi.Gaia,
      Oneiroi.Kumbukumbu,
      Oneiroi.Seshat,
      Oneiroi.Seshat.Kinds,
      Oneiroi.Seshat.Workspace,
      Oneiroi.Sunna
    ],
    exports: [
      # oneiroi:allow unwrapped_export behaviour Janus implements, named by config (SESHAT_SUCCESSION_PORT), never called through
      SuccessionPort
    ]

  use Oneiroi.Subsystem, system: :seshat, slug: :turns
end

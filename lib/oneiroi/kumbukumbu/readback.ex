defmodule Oneiroi.Kumbukumbu.Readback do
  @moduledoc """
  A run read by someone other than its caller, and what a run reads by
  hand (kumbukumbu/traversal#3, kumbukumbu#155): the witness's readback under his read
  rights, a delivery past the dyad through the audience decision's hard
  mode, each record as a labelled input, and a `( )` term's documents as
  her direct read gives them. Kept apart from `Oneiroi.Kumbukumbu.Traversal`,
  which default context calls from the index, so the index never reaches
  the reads it is itself read by.
  """
  use Boundary,
    deps: [
      Oneiroi.Kumbukumbu.Domains,
      Oneiroi.Kumbukumbu.Conversations,
      Oneiroi.Kumbukumbu.Memory,
      Oneiroi.Kumbukumbu.ConversationStore,
      Oneiroi.Kumbukumbu.MemoryStore,
      Oneiroi.Kumbukumbu.Traversal,
      Oneiroi.Kumbukumbu.Error
    ]

  use Oneiroi.Subsystem, system: :kumbukumbu, slug: :readback

  alias Oneiroi.Kumbukumbu.Readback.Service

  defexport(audience_view(arg1, arg2, arg3),
    test: true,
    do: Service.audience_view(arg1, arg2, arg3)
  )

  defexport(document(arg1, arg2, arg3), do: Service.document(arg1, arg2, arg3))
  defexport(inputs(arg1, arg2, arg3), do: Service.inputs(arg1, arg2, arg3))
  defexport(project(arg1, arg2, arg3), test: true, do: Service.project(arg1, arg2, arg3))
  defexport(witness_runs(arg1, arg2, arg3), do: Service.witness_runs(arg1, arg2, arg3))
  defexport(witness_view(arg1, arg2), test: true, do: Service.witness_view(arg1, arg2))
end

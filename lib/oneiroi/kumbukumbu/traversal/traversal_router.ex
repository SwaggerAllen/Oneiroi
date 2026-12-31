defmodule Oneiroi.Kumbukumbu.Traversal.TraversalRouter do
  @moduledoc "The traversal runs' router: `traversal-<resident_id>` (kumbukumbu#155)."
  use Oneiroi.Router,
    aggregate: "Oneiroi.Kumbukumbu.TraversalLog",
    prefix: "traversal-",
    commands: "Oneiroi.Kumbukumbu.Conversation.Commands",
    dispatching: ~w(RecordTraversal SetSplatDefault),
    # A continuation reads the run it picks up, and readback the turn's
    # runs, as soon as the call has answered: the dispatch waits on the
    # eventual projection by name (apsu#41).
    awaiting: [
      {"RecordTraversal", ["kumbukumbu_traversal"]},
      {"SetSplatDefault", ["kumbukumbu_traversal"]}
    ]

  alias Oneiroi.Kumbukumbu.Error

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  defp failed(reason, command),
    do:
      Error.caught(:kumbukumbu_dispatch_failed, :kumbukumbu_traversal_router_dispatch, reason,
        command: command.__struct__
      )

  # Recorded, with the read copy behind it (`Oneiroi.Router`, conventions §8).
  defp late(command),
    do:
      Error.caught(
        :kumbukumbu_recorded_late,
        :kumbukumbu_traversal_router_late,
        :consistency_timeout,
        command: command.__struct__
      )
end

defmodule Oneiroi.Seshat.Library.Router do
  @moduledoc "The library router: `library-<resident_id>`."
  use Oneiroi.Router,
    aggregate: "Oneiroi.Seshat.Library.Aggregate",
    prefix: "library-",
    commands: "Oneiroi.Seshat.Commands",
    dispatching:
      ~w(WriteDocument PublishDocument RegisterKeepsake ArchiveDocument MoveDocument ClassifyDocument ProposeClassification AnswerClassification RemoveDocument AdoptDocument PublishPiece OpenDiscussion NoteKeepsake DispatchOracle AskResearch AnswerResearch FailResearch CommissionExternal AskExternalFetch RecordExternalFetch FailExternalFetch AnswerOracle FailOracle AskDigest AnswerDigest FailDigest ImportBook ReadBookUnit UnreadBookUnit)

  alias Oneiroi.Seshat.Error

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  defp failed(reason, command),
    do:
      Error.caught(:seshat_dispatch_failed, :seshat_router_dispatch, reason,
        command: command.__struct__
      )

  # Recorded, with the read copy behind it (`Oneiroi.Router`, conventions §8).
  defp late(command),
    do:
      Error.caught(:seshat_recorded_late, :seshat_router_late, :consistency_timeout,
        command: command.__struct__
      )
end

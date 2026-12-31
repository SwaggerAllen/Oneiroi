defmodule Oneiroi.Kumbukumbu.MemoryStream.Router do
  @moduledoc "The memory aggregate's router: `memory-<resident_id>`, strong consistency and the actor middleware from `Oneiroi.Router`."
  use Oneiroi.Router,
    aggregate: "Oneiroi.Kumbukumbu.MemoryStream",
    prefix: "memory-",
    commands: "Oneiroi.Kumbukumbu.MemoryStream.Commands",
    dispatching:
      ~w(AddBookmark ChangeBookmarkCitation ExtendBookmark PinBookmark WeighBookmark RecordCitations UnpinBookmark ProposeBookmark DeclineBookmarkProposal ProposeTag ApproveTag RejectTag CreateTag RetireTag ApplyTag RemoveTagging Revise AcceptRevision DeclineRevision SendHouseLetter ReadHouseLetters DeriveLabels ClearUndeclaredDomains RecategorizeDomain ClassifyRecord ProposeRecordClassification AnswerRecordClassification RouteLetters IssueWake AnswerWake TakeCoderSlot CompleteCoderSweep SupersedeCoderWakes MoveCoderLetters)

  alias Oneiroi.Kumbukumbu.Error

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  defp failed({:refused, problems} = refusal, _command),
    do:
      Error.caught(:kumbukumbu_command_refused, :kumbukumbu_memory_router_refused, refusal,
        problems: problems
      )

  defp failed(reason, command),
    do:
      Error.caught(:kumbukumbu_dispatch_failed, :kumbukumbu_memory_router_dispatch, reason,
        command: command.__struct__
      )

  # Recorded, with the read copy behind it (`Oneiroi.Router`, conventions §8).
  defp late(command),
    do:
      Error.caught(
        :kumbukumbu_recorded_late,
        :kumbukumbu_memory_router_late,
        :consistency_timeout,
        command: command.__struct__
      )
end

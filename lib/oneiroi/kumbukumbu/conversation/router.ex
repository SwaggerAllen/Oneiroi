defmodule Oneiroi.Kumbukumbu.Conversation.Router do
  @moduledoc "The conversation aggregate's router; strong consistency and the actor middleware come with `Oneiroi.Router`."
  use Oneiroi.Router,
    aggregate: "Oneiroi.Kumbukumbu.Conversation",
    prefix: "conversation-",
    commands: "Oneiroi.Kumbukumbu.Conversation.Commands",
    dispatching:
      ~w(OpenSession StartTurn OpenTurnSurface CaptureTurn RecordContext RecordDisclosureVerdict RecordToolCalls RecordRetrieval ClaimTurn CompactSession FailCapture ResolveCaptureFailure ShareSession MakeSessionPrivate TagDomain ThreadMessage CloseTurn EndSession ResumeSession StartDelegation EndDelegation RecordAttempts RecordPermission)

  alias Oneiroi.Kumbukumbu.Error

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  defp failed({:refused, problems} = refusal, _command),
    do:
      Error.caught(:kumbukumbu_command_refused, :kumbukumbu_router_refused, refusal,
        problems: problems
      )

  defp failed(reason, command),
    do:
      Error.caught(:kumbukumbu_dispatch_failed, :kumbukumbu_router_dispatch, reason,
        command: command.__struct__
      )

  # Recorded, with the read copy behind it (`Oneiroi.Router`, conventions §8).
  defp late(command),
    do:
      Error.caught(:kumbukumbu_recorded_late, :kumbukumbu_router_late, :consistency_timeout,
        command: command.__struct__
      )
end

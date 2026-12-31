defmodule Oneiroi.Gaia.FeedbackRouter do
  @moduledoc "The platform reports aggregate's router (gaia#20): `feedback-feedback`, one stream, numbered."
  # Names rather than aliases: see `Oneiroi.Router`.
  use Oneiroi.Router,
    aggregate: "Oneiroi.Gaia.Feedback",
    prefix: "feedback-",
    commands: "Oneiroi.Gaia.Commands",
    dispatching: ~w(FileFeedback FileMemoryReport MoveFeedback ConvertFeedback)

  alias Oneiroi.Gaia.Error

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  defp failed(reason, command),
    do:
      Error.caught(:gaia_dispatch_failed, :gaia_feedback_router_dispatch, reason,
        command: command.__struct__
      )

  # Recorded, with the read copy behind it (`Oneiroi.Router`, conventions §8).
  defp late(command),
    do:
      Error.caught(:gaia_recorded_late, :gaia_feedback_router_late, :consistency_timeout,
        command: command.__struct__
      )
end

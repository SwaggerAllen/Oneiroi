defmodule Oneiroi.Sunna.Commands.QueueRouter do
  @moduledoc "The house queue's household aggregate's router (sunna#80, #124): `queue-<household_id>`."
  # Names rather than aliases: see `Oneiroi.Router`.
  use Oneiroi.Router,
    aggregate: "Oneiroi.Sunna.Queue.Household",
    prefix: "queue-",
    commands: "Oneiroi.Sunna.Commands.Queue",
    dispatching:
      ~w(ChangeTaskProject CompleteTaskProjectMove OpenProject CloseProject DefineTemplate OpenTask PauseQueue SetHouseholdRuns EnablePlugin DisablePlugin MigrateBatches ChangeBoard MakeBatch SortBatch ArrangeBacklog ResumeQueue RestreamQueue PlaceTask)

  require Logger

  alias Oneiroi.Sunna.Error

  # The command edge's refusal (`Oneiroi.Commanded.Middleware.Actor`): a
  # decision without its note, an actor or an instant missing, a name too
  # long. Named as a refusal of the command's own fields, never the
  # store's fault: a review decided without its note read "not recorded,
  # try again", and the reviewer retried a call that could never succeed
  # (task #54, platform reports #58 and #59).
  defp failed({:refused, problems} = refusal, command) when is_list(problems),
    do:
      Error.caught(:sunna_queue_command_refused, :sunna_queue_router_refused, refusal,
        command: command.__struct__,
        problems: problems,
        named: Enum.map_join(problems, "; ", &problem_words/1)
      )

  # What the command bus answers besides events or a sited refusal,
  # built once for every caller (`Oneiroi.Router`, "The sited dispatch").
  # Logged with its cause's class (task #54, report #62: an approval
  # with its note and pin came back "not recorded" twice, and nothing
  # anywhere said why), so a repeat names what failed.
  defp failed(reason, command) do
    error =
      Error.caught(:sunna_queue_dispatch_failed, :sunna_queue_router_dispatch, reason,
        command: command.__struct__
      )

    Logger.error(
      "sunna: the queue's command failed on the command bus and may have been recorded " <>
        "(#{inspect(command.__struct__)})",
      [component: "sunna"] ++ Oneiroi.Error.metadata(error)
    )

    error
  end

  # Recorded, with the read copy behind it (`Oneiroi.Router`, conventions §8).
  defp late(command),
    do:
      Error.caught(:sunna_recorded_late, :sunna_queue_router_late, :consistency_timeout,
        command: command.__struct__
      )

  defp problem_words(:note_required), do: "this decision carries your note, and none was given"
  defp problem_words(:actor_required), do: "the command named no one acting"
  defp problem_words(:at_required), do: "the command carried no instant"
  defp problem_words(other), do: "the command was refused: #{other}"
end

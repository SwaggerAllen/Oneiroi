defmodule Oneiroi.Sunna.Events.Queue do
  @moduledoc """
  The house queue's events (sunna#80): the household's on
  `queue-<household_id>`, a task's on `task-<household_id>-<number>`
  (sunna#124; before the split, every one on the household's). Nested
  shapes (layers, activities) are maps with atom keys as written; the
  log's decoder hands them back with atom keys too, and the aggregate and
  the projector read either (`Oneiroi.Sunna.Queue.get/2`).
  """

  defmodule ProjectOpened do
    use Oneiroi.Event, version: 1, fields: [:id, :slug, :name, :owner]
  end

  defmodule ProjectClosed do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :slug]
  end

  defmodule TemplateDefined do
    # A template's whole definition; a later one of the same name replaces it.
    use Oneiroi.Event, version: 1, fields: [:id, :name, :title, :layers]
  end

  # A task's number given by the household (sunna#124), with the project
  # and slug it keeps unique there; the task's own stream opens it.
  defmodule TaskNumbered do
    use Oneiroi.Event, version: 1, fields: [:id, :number, :project, :slug]
  end

  defmodule TaskOpened do
    # `layers` are arrays of activity maps, each with its id; the
    # activities before `start_layer` are imported done, carrying no
    # approval (Scarlett's third guard).
    use Oneiroi.Event,
      version: 1,
      fields: [
        :id,
        :number,
        :project,
        :slug,
        :title,
        :outcome,
        :owner,
        :index,
        :template,
        :layers,
        :start_layer,
        :links
      ]
  end

  defmodule ActivityTaken do
    use Oneiroi.Event, version: 1, fields: [:id, :task, :act, :assignee]
  end

  defmodule ActivityDone do
    use Oneiroi.Event, version: 1, fields: [:id, :task, :act, :pin, :result, :note]
  end

  defmodule ActivitySkipped do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :task, :act]
  end

  defmodule ActivityBlocked do
    use Oneiroi.Event, version: 1, fields: [:id, :task, :act, :reason, :waits_on]
  end

  defmodule ActivityReopened do
    # Back to pending from blocked or failed: by a person's move, or
    # (`released`) because the task it waited on is complete.
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :task, :act, :released]
  end

  defmodule ActivityHandedOff do
    # A resident's Claude Code activity handed to it (sunna#117): by her,
    # with what she wrote it, or by a witness; her Claude Code works it
    # from here.
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :task, :act]
  end

  defmodule MergeAwaited do
    # A pull request's review approved with no merge step after it
    # (sunna#118): the review stays open, approved at `pin`, until the
    # pull request merges.
    use Oneiroi.Event, version: 1, fields: [:id, :task, :act, :pin]
  end

  defmodule MergeSettled do
    # The pull request merged at the head its review approved (sunna#118):
    # the review is done.
    use Oneiroi.Event, version: 1, fields: [:id, :task, :act, :sha]
  end

  defmodule ActivityFailed do
    use Oneiroi.Event, version: 1, fields: [:id, :task, :act, :what]
  end

  defmodule ActivityAssigned do
    use Oneiroi.Event, version: 1, fields: [:id, :task, :act, :assignee, :note]
  end

  defmodule ReviewDecided do
    # `returned`: the activities a refusal sent back to pending, the
    # return target first; `skipped`: the gated activities an approval
    # that withholds skips.
    use Oneiroi.Event,
      version: 1,
      decision: true,
      fields: [:id, :task, :act, :outcome, :pin, :return_to, :withhold, :returned, :skipped]
  end

  defmodule ApprovalLapsed do
    # The artifact moved past the approved pin before its gated activity
    # ran (Scarlett's first guard, §5): the review opens again on the new
    # head, its approval kept in history.
    use Oneiroi.Event, version: 1, fields: [:id, :task, :act, :gated, :approved_pin, :head]
  end

  defmodule SlotFilled do
    # `acts`: the activities whose artifact was `slot:<slot>`.
    use Oneiroi.Event, version: 1, fields: [:id, :task, :slot, :artifact, :acts]
  end

  defmodule DocumentAttached do
    # A document attached to a task (sunna#91): its citation and its role,
    # a slot name or `source`.
    use Oneiroi.Event, version: 1, fields: [:id, :task, :citation, :role]
  end

  defmodule DocumentDetached do
    use Oneiroi.Event, version: 1, fields: [:id, :task, :citation]
  end

  defmodule LayersEdited do
    # The task's layers after the edit, each activity whole with its id
    # (new ones numbered on from the task's last); `removed`, the pending
    # activities taken out.
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :task, :layers, :removed]
  end

  defmodule TaskCompleted do
    use Oneiroi.Event, version: 1, fields: [:id, :task]
  end

  defmodule TaskDropped do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :task]
  end

  # A task made by mistake, put out of sight (sunna#120): off the
  # backlog, what finished and the task lists; read still by its number.
  defmodule TaskArchived do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :task]
  end

  defmodule CutOver do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :commit]
  end

  defmodule CutBack do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id]
  end

  # The house queue's one switch (sunna#94): it runs unless paused, for
  # every resident at once.
  defmodule QueuePaused do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id]
  end

  defmodule QueueResumed do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id]
  end

  # The backlog (sunna#103): a numbered batch made, with an optional name.
  defmodule BatchMade do
    use Oneiroi.Event, version: 1, fields: [:id, :number, :name]
  end

  # The backlog as a witness arranged it (sunna#103): its entries in
  # priority order, each a batch (`batch`, its `tasks` in order) or a task
  # in no batch (`task`), and whether it is `open`.
  defmodule BacklogArranged do
    use Oneiroi.Event, version: 1, fields: [:id, :entries]
  end
end

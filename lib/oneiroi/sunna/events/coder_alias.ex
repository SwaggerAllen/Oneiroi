defmodule Oneiroi.Sunna.Events.CoderAlias do
  @moduledoc """
  The coder's old spelling (sunna#217): `claude-code:<id>` named a
  resident's coding agent before the role stopped naming a runtime, and
  every stored queue event reads it as `coder:<id>`, so history replays
  with its meaning unchanged. An upcaster, not a version: the shape is the
  same and only a value changes.

  `upcast/1` walks an event's values (nested layers, activities, roles and
  the like) and rewrites each string that is exactly the old spelling
  with a UUID; nothing else is touched.
  """

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Config
  alias Oneiroi.Sunna.Error

  @old ~r/\Aclaude-code:([0-9a-fA-F-]{36})\z/

  @doc "The value with every old coder spelling rewritten; a struct keeps its type."
  @spec upcast(term()) :: term()
  def upcast(%{__struct__: module} = struct) when module not in [DateTime, NaiveDateTime, Date] do
    struct
    |> Map.from_struct()
    |> upcast()
    |> then(&struct(module, &1))
  end

  def upcast(%{__struct__: _} = other), do: other
  def upcast(map) when is_map(map), do: Map.new(map, fn {k, v} -> {k, upcast(v)} end)
  def upcast(list) when is_list(list), do: Enum.map(list, &upcast/1)

  def upcast(string) when is_binary(string) do
    case Regex.run(@old, string) do
      [_, id] -> "coder:" <> id
      nil -> string
    end
  end

  def upcast(other), do: other

  @doc """
  A write's fields at the edge (the queue's routes and tools): in the
  window, `{:ok, upcast, deprecated?}`; after its last day, a write
  naming the old spelling is refused, naming the new one.
  """
  @spec at_edge(term()) :: {:ok, term(), boolean()} | {:error, term()}
  def at_edge(fields) do
    upcast = upcast(fields)

    cond do
      upcast == fields ->
        {:ok, fields, false}

      Date.compare(
        DateTime.to_date(Clock.now()),
        Config.fetch!(:sunna, :claude_code_alias_until)
      ) != :gt ->
        {:ok, upcast, true}

      true ->
        {:error,
         Error.new(
           :sunna_claude_code_alias_retired,
           :sunna_coder_alias_retired,
           until: Date.to_iso8601(Config.fetch!(:sunna, :claude_code_alias_until))
         )}
    end
  end

  @doc "The line a write in the window is answered with beside its result."
  @spec deprecation_line() :: String.t()
  def deprecation_line,
    do:
      "claude-code:<id> is read as coder:<id> until #{Date.to_iso8601(Config.fetch!(:sunna, :claude_code_alias_until))}; name her coder coder:<id> (sunna#217)"

  @doc "The queue's events, every one of which may carry a coder in its values."
  @spec events() :: [module()]
  def events do
    alias Oneiroi.Sunna.Events.Queue, as: E

    [
      E.ProjectOpened,
      E.ProjectClosed,
      E.TemplateDefined,
      E.TaskNumbered,
      E.TaskOpened,
      E.ActivityTaken,
      E.ActivityDone,
      E.ActivitySkipped,
      E.ActivityBlocked,
      E.ActivityReopened,
      E.ActivityHandedOff,
      E.MergeAwaited,
      E.MergeSettled,
      E.ReviewWaived,
      E.WaiverStood,
      E.WaiverWithdrawn,
      E.MergedByPlatform,
      E.AutoMergeHeld,
      E.QuestionAdded,
      E.QuestionAsked,
      E.QuestionAnswered,
      E.QuestionWithdrawn,
      E.QuestionRouted,
      E.ReleaseAwaited,
      E.ReleaseSettled,
      E.TaskNoted,
      E.ActivityFailed,
      E.ActivityAssigned,
      E.ReviewDecided,
      E.ApprovalLapsed,
      E.SlotFilled,
      E.PrAttached,
      E.DocumentAttached,
      E.DocumentDetached,
      E.LayersEdited,
      E.ActivityLayerMoved,
      E.ActivitiesReturned,
      E.ArtifactRepointed,
      E.WitnessNoticed,
      E.PrReturned,
      E.MergePassHeld,
      E.ChecksRerun,
      E.ApprovalsLapsed,
      E.StepCancelled,
      E.TaskReset,
      E.TaskCompleted,
      E.TaskDropped,
      E.TaskArchived,
      E.TaskWaitSet,
      E.TaskWaitCleared,
      E.CutOver,
      E.CutBack,
      E.QueuePaused,
      E.QueueResumed,
      E.HouseholdRunsSet,
      E.BatchMade,
      E.BacklogArranged,
      E.BatchSorted,
      E.ActivityListening,
      E.ListenEnded,
      E.StepBound,
      E.BindingSettled,
      E.BindingEnded,
      E.BindingResumed,
      E.BindingMoved,
      E.LimitBlockRefused,
      E.QueueRestreamed
    ]
  end
end

for module <- Oneiroi.Sunna.Events.CoderAlias.events() do
  defimpl Commanded.Event.Upcaster, for: module do
    def upcast(event, _metadata), do: Oneiroi.Sunna.Events.CoderAlias.upcast(event)
  end
end

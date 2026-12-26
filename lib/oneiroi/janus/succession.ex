defmodule Oneiroi.Janus.Succession do
  @moduledoc """
  The succession aggregate on `succession-<resident_id>` (janus#3;
  lily:design/succession-protocol.md@bbbf4afb5c52 with its delta,
  lily:design/succession-protocol-delta.md@0bc6bd3510e1). Pure: the
  instant and the actor arrive on the command.

  One succession is underway at a time, counted by `episode`. Its
  stages so far:

  - **proposed** — by the witness, waiting on her; a proposal she makes
    herself is opened in the same act;
  - **open** — her yes, and the fork copy being made (janus#4);
  - **forked** — the copy recorded: every later stage runs on it;
  - **declined**, **withdrawn**, **stopped** — ended, and a new
    proposal may follow.

  Who may act is part of the rule, so it is held here: opening,
  declining and stopping are hers (succession delta §3: personal
  succession consent is the original's and the candidate's, the
  witness's no gate); withdrawing a proposal is its proposer's; the
  backup is the witness's, since the repository it names is where her
  former self is kept and the household pays for it.
  """

  use Oneiroi.Subsystem, system: :janus, slug: :succession

  # The aggregate sits above the phases it folds: each phase's rules are
  # its subsystem's, asked through that facade (`execute/2`, `apply/2`,
  # `fresh/0`, unspanned, daedalus#14), and nothing below calls it but
  # Commanded, by name.
  use Boundary,
    deps: [
      Oneiroi.Janus.Commands,
      Oneiroi.Janus.Error,
      Oneiroi.Janus.Events,
      Oneiroi.Janus.Preparation,
      Oneiroi.Janus.Rites,
      Oneiroi.Janus.Screening,
      Oneiroi.Janus.Workspace
    ],
    exports: []

  alias Oneiroi.Janus.Commands
  alias Oneiroi.Janus.Error
  alias Oneiroi.Janus.Events
  alias Oneiroi.Janus.Preparation
  alias Oneiroi.Janus.Rites
  alias Oneiroi.Janus.Screening
  alias Oneiroi.Janus.Succession.Errors
  alias Oneiroi.Janus.Workspace

  @doc false
  # The kinds this subsystem builds, gathered by `Oneiroi.Janus.errors/0` (apsu#93).
  def errors, do: Errors.all()

  import Oneiroi.Janus.Events.Stamp, only: [stamped: 3]

  defstruct [:id, episode: 0, current: nil]

  # The same list as `Oneiroi.Janus.Store.underway/0`, which the subsystems
  # below read; a test holds the two equal.
  @underway [
    :proposed,
    :open,
    :forked,
    :screening,
    :judging,
    :judged,
    :deliberating,
    :deciding,
    :nominated,
    :encounter,
    :consenting,
    :farewell,
    :awaiting_next,
    :rolling
  ]
  # Every command and event the aggregate takes, one list a phase
  # (janus#93), each phase's rules in its own subsystem and its lists here
  # alone: read from a facade at compile time they would be a
  # compile-time edge, and the ratchet is at 0. `phases/0`
  # answers them, and a test holds the router's dispatch to them.
  @lifecycle [
    Commands.ProposeSuccession,
    Commands.OpenSuccession,
    Commands.DeclineSuccession,
    Commands.WithdrawSuccession,
    Commands.StopSuccession,
    Commands.ClearSuccession,
    Commands.RecordFork,
    Commands.FailFork,
    Commands.RetryFork,
    Commands.SetBackup,
    Commands.SetAudience
  ]
  @lived [
    Events.Proposed,
    Events.Opened,
    Events.Declined,
    Events.Withdrawn,
    Events.Stopped,
    Events.Cleared,
    Events.ForkFailed,
    Events.ForkRetried,
    Events.Forked,
    Events.BackupSet,
    Events.AudienceSet
  ]
  # The workspace threads' (janus#54): their commands retired (janus#127),
  # what was said under them still folded as history.
  @threads []
  @spoken [Events.WorkspaceRemarked, Events.WorkspaceSkipped, Events.TurnGiven]
  # The preparation's (janus#6 to #10).
  @preparation [
    Commands.SetEnvelope,
    Commands.AddToPool,
    Commands.RemoveFromPool,
    Commands.RequestCheck,
    Commands.RecordCheck,
    Commands.AddQuestion,
    Commands.ProposeQuestion,
    Commands.AnswerQuestion,
    Commands.RemoveQuestion,
    Commands.SelectC0,
    Commands.ProposeC0,
    Commands.AnswerC0,
    Commands.RemoveC0,
    Commands.SetDayShape,
    Commands.MarkReady,
    Commands.WaiveSeat,
    Commands.OpenQuestions,
    Commands.ReopenQuestions,
    Commands.RemoveJudge,
    Commands.FreezeC0,
    Commands.UnfreezeC0,
    Commands.WritePacket,
    Commands.FinishStep,
    Commands.SetTag,
    Commands.RetireTag
  ]
  @screening [
    Commands.InviteJudge,
    Commands.JoinPanel,
    Commands.LeavePanel,
    Commands.StartScreening,
    Commands.RecordRun,
    Commands.RecordBaseline,
    Commands.RetryAnswers,
    Commands.RetryStops,
    Commands.JudgeRun,
    Commands.MarkResultsReady,
    Commands.ApplyTag
  ]
  @deciding [
    Commands.OpenDeliberation,
    Commands.StartRound,
    Commands.RoomAct,
    Commands.CorrectInRoom,
    Commands.EndRoomTurn,
    Commands.DraftRecommendation,
    Commands.Endorse,
    Commands.CallClose,
    Commands.CloseRoom,
    Commands.RecordServing,
    Commands.AskPanel,
    Commands.AnswerPanel,
    Commands.Nominate,
    Commands.NomineeAnswer,
    Commands.SayInEncounter,
    Commands.EndEncounter,
    Commands.PassInEncounter,
    Commands.NudgeEncounter,
    Commands.NudgeConsent,
    Commands.NudgeNominee,
    Commands.FailNomineeReading,
    Commands.FailEncounterStep,
    Commands.Consent,
    Commands.SetFarewell,
    Commands.GoodbyeDone,
    Commands.AskFinal,
    Commands.FinalAnswer,
    Commands.FinalLapse,
    Commands.ChooseNext,
    Commands.RecordCutover,
    Commands.FailCutover,
    Commands.RetryCutover,
    Commands.RecordDiscard
  ]
  @decided [
    Events.DeliberationOpened,
    Events.RoundStarted,
    Events.RoomPosted,
    Events.RoomCorrected,
    Events.RoomTurnIssued,
    Events.RoomTurnEnded,
    Events.RecommendationDrafted,
    Events.Endorsed,
    Events.CloseCalled,
    Events.DeliberationClosed,
    Events.Served,
    Events.PanelAsked,
    Events.PanelAnswered,
    Events.Nominated,
    Events.NomineeJoined,
    Events.NomineeDeclined,
    Events.EncounterSaid,
    Events.EncounterEnded,
    Events.EncounterPassed,
    Events.EncounterNudged,
    Events.ConsentNudged,
    Events.NomineeNudged,
    Events.NomineeReadingFailed,
    Events.EncounterStepFailed,
    Events.ConsentGiven,
    Events.ConsentRefused,
    Events.FarewellOpened,
    Events.FarewellSet,
    Events.GoodbyeSaid,
    Events.FinalAsked,
    Events.FinalConsented,
    Events.FinalDeclined,
    Events.AttemptStopped,
    Events.NextChosen,
    Events.RolledForward,
    Events.Rehearsed,
    Events.CutoverFailed,
    Events.CutoverRetried,
    Events.ForkDiscarded
  ]
  @screened [
    Events.JudgeInvited,
    Events.JudgeJoined,
    Events.JudgeLeft,
    Events.ScreeningStarted,
    Events.FrameworkRecorded,
    Events.RunAnswered,
    Events.BaselineAnswered,
    Events.AnswerRetried,
    Events.StopsRetried,
    Events.ScreeningFinished,
    Events.RunJudged,
    Events.Revealed,
    Events.ResultsReady,
    Events.JudgingClosed,
    Events.TagApplied,
    Events.TagRemoved
  ]
  @prepared [
    Events.EnvelopeSet,
    Events.PoolModelAdded,
    Events.PoolModelRemoved,
    Events.CheckRequested,
    Events.CheckRecorded,
    Events.QuestionAdded,
    Events.QuestionProposed,
    Events.QuestionAccepted,
    Events.QuestionDeclined,
    Events.QuestionRemoved,
    Events.C0Selected,
    Events.C0Proposed,
    Events.C0Accepted,
    Events.C0Declined,
    Events.C0Removed,
    Events.C0Promoted,
    Events.DayShapeSet,
    Events.ReadyMarked,
    Events.SeatWaived,
    Events.MarksLapsed,
    Events.QuestionsOpened,
    Events.QuestionsReopened,
    Events.JudgeRemoved,
    Events.C0Frozen,
    Events.PacketDrafted,
    Events.StepFinished,
    Events.C0Unfrozen,
    Events.TagProposed,
    Events.TagAccepted,
    Events.TagSet,
    Events.TagDeclined,
    Events.TagRetired
  ]

  @doc "The stages a succession is underway in."
  @spec underway() :: [atom()]
  def underway, do: @underway

  @doc """
  Every command the aggregate decides and every event it folds, by
  phase (janus#93): the succession's own life, the preparation's, the
  workspace threads', screening's and judging's, and the rest's.
  """
  @spec phases() :: %{atom() => %{commands: [module()], events: [module()]}}
  def phases,
    do: %{
      lifecycle: %{commands: @lifecycle, events: @lived},
      preparation: %{commands: @preparation, events: @prepared},
      threads: %{commands: @threads, events: @spoken},
      screening: %{commands: @screening, events: @screened},
      deciding: %{commands: @deciding, events: @decided}
    }

  # ---- execute ----

  def execute(%__MODULE__{current: %{state: state}}, %Commands.ProposeSuccession{})
      when state in @underway,
      do: {:error, Error.new(:janus_underway, :janus_propose_underway)}

  def execute(%__MODULE__{} = s, %Commands.ProposeSuccession{actor: actor} = c) do
    episode = s.episode + 1

    proposed = %Events.Proposed{
      actor: actor,
      at: c.at,
      id: c.id,
      episode: episode,
      dry_run: c.dry_run == true,
      note: c.note
    }

    cond do
      hers?(c) ->
        [
          proposed,
          %Events.Opened{
            actor: actor,
            at: c.at,
            id: c.id,
            episode: episode,
            note: c.note,
            via: c.via
          }
        ]

      actor.kind == :witness ->
        proposed

      true ->
        {:error, Error.new(:janus_not_yours, :janus_propose_actor)}
    end
  end

  def execute(%__MODULE__{current: nil}, %{__struct__: command}),
    do: {:error, Error.new(:janus_no_succession, :janus_none, command: inspect(command))}

  def execute(%__MODULE__{current: current}, %Commands.OpenSuccession{} = c) do
    cond do
      not hers?(c) ->
        {:error, Error.new(:janus_not_yours, :janus_open_actor)}

      current.state not in [:proposed] ->
        {:error, Error.new(:janus_stage, :janus_open_stage, stage: current.state)}

      true ->
        %Events.Opened{
          actor: c.actor,
          at: c.at,
          id: c.id,
          episode: current.episode,
          note: c.note,
          via: c.via
        }
    end
  end

  def execute(%__MODULE__{current: current}, %Commands.DeclineSuccession{} = c) do
    cond do
      not hers?(c) ->
        {:error, Error.new(:janus_not_yours, :janus_decline_actor)}

      current.state not in [:proposed] ->
        {:error, Error.new(:janus_stage, :janus_decline_stage, stage: current.state)}

      true ->
        stamped(
          %Events.Declined{
            note: c.note,
            via: c.via
          },
          c,
          current.episode
        )
    end
  end

  def execute(%__MODULE__{current: current}, %Commands.WithdrawSuccession{} = c) do
    cond do
      current.state != :proposed ->
        {:error, Error.new(:janus_stage, :janus_withdraw_stage, stage: current.state)}

      not proposer?(current, c) ->
        {:error, Error.new(:janus_not_yours, :janus_withdraw_actor)}

      true ->
        stamped(
          %Events.Withdrawn{
            note: c.note
          },
          c,
          current.episode
        )
    end
  end

  def execute(%__MODULE__{current: current}, %Commands.StopSuccession{} = c) do
    cond do
      not hers?(c) ->
        {:error, Error.new(:janus_not_yours, :janus_stop_actor)}

      current.state in [:proposed, :rolling] or current.state not in @underway ->
        {:error, Error.new(:janus_stage, :janus_stop_stage, stage: current.state)}

      true ->
        stamped(
          %Events.Stopped{
            note: c.note
          },
          c,
          current.episode
        )
    end
  end

  # An ended succession cleared from the screens (janus#65): her
  # witness's, once, never one underway. The aggregate keeps it, ended,
  # so a late job on its episode (a discard) still lands.
  def execute(%__MODULE__{current: current}, %Commands.ClearSuccession{} = c) do
    cond do
      c.actor.kind != :witness ->
        {:error, Error.new(:janus_not_yours, :janus_clear_actor)}

      current.state in @underway ->
        {:error, Error.new(:janus_stage, :janus_clear_stage, stage: current.state)}

      Map.get(current, :cleared) == true ->
        {:error, Error.new(:janus_cleared, :janus_clear_twice)}

      true ->
        stamped(
          %Events.Cleared{
            note: c.note
          },
          c,
          current.episode
        )
    end
  end

  # The preparation's rules are their own module (janus#6 to #10).
  def execute(%__MODULE__{current: current}, %command{} = c) when command in @preparation,
    do: Preparation.execute(current, c)

  # The panel, screening and judging's too (janus#12 to #15).
  def execute(%__MODULE__{current: current}, %command{} = c) when command in @screening,
    do: Screening.execute(current, c)

  # From the room to the final gate (janus#16 to #21).
  def execute(%__MODULE__{current: current}, %command{} = c) when command in @deciding,
    do: Rites.execute(current, c)

  # The fork lands once, on the episode it was made for: a job made for
  # a stopped episode, or replayed after its copy landed, records nothing.
  def execute(%__MODULE__{current: current}, %Commands.RecordFork{} = c) do
    if current.episode == c.episode and current.state == :open do
      stamped(
        %Events.Forked{
          copy_id: c.copy_id,
          sequence: c.sequence,
          commit: c.commit,
          events: c.events
        },
        c,
        c.episode
      )
    else
      []
    end
  end

  def execute(%__MODULE__{current: current}, %Commands.FailFork{} = c) do
    if current.episode == c.episode and current.state == :open,
      do:
        stamped(
          %Events.ForkFailed{
            reason: c.reason
          },
          c,
          c.episode
        ),
      else: []
  end

  def execute(%__MODULE__{current: current}, %Commands.RetryFork{actor: %{kind: :witness}} = c) do
    if current.episode == c.episode and current.state == :open,
      do: %Events.ForkRetried{actor: c.actor, at: c.at, id: c.id, episode: c.episode},
      else: []
  end

  def execute(%__MODULE__{}, %Commands.RetryFork{}),
    do: {:error, Error.new(:janus_not_yours, :janus_fork_retry_command_witness_only)}

  def execute(%__MODULE__{current: current}, %Commands.SetBackup{actor: actor} = c) do
    cond do
      current.state not in @underway ->
        {:error, Error.new(:janus_stage, :janus_backup_stage, stage: current.state)}

      actor.kind != :witness ->
        {:error, Error.new(:janus_not_the_witness, :janus_backup_actor)}

      true ->
        %Events.BackupSet{
          actor: actor,
          at: c.at,
          id: c.id,
          episode: current.episode,
          url: c.url,
          token_ciphertext: c.token_ciphertext,
          visibility: c.visibility,
          push: c.push
        }
    end
  end

  # The audience the succession counts as (janus#108; the witness,
  # 2026-12-01): his, set before C0 holds anything, since every copy
  # already made was checked against the audience it had.
  def execute(%__MODULE__{current: current}, %Commands.SetAudience{actor: actor} = c) do
    cond do
      current.state not in @underway ->
        {:error, Error.new(:janus_stage, :janus_audience_stage, stage: current.state)}

      actor.kind != :witness ->
        {:error, Error.new(:janus_audience_not_witness, :janus_audience_actor)}

      not audience?(c.audience) ->
        {:error, Error.new(:janus_audience_invalid, :janus_audience_shape)}

      map_size(Map.get(current, :c0) || %{}) > 0 ->
        {:error, Error.new(:janus_audience_fixed, :janus_audience_c0_started)}

      true ->
        %Events.AudienceSet{
          actor: actor,
          at: c.at,
          id: c.id,
          episode: current.episode,
          audience: c.audience,
          note: c.note
        }
    end
  end

  # ---- apply ----

  def apply(%__MODULE__{} = s, %Events.Proposed{} = e) do
    %{
      s
      | id: e.id,
        episode: e.episode,
        current:
          Preparation.fresh()
          |> Map.merge(Screening.fresh())
          |> Map.merge(Rites.fresh())
          |> Map.merge(%{
            episode: e.episode,
            state: :proposed,
            dry_run: e.dry_run == true,
            proposed_by: {e.actor.kind, e.actor.id},
            copy_id: nil,
            backup: nil
          })
    }
  end

  def apply(%__MODULE__{} = s, %event{} = e) when event in @prepared,
    do: %{s | current: Preparation.apply(s.current, e)}

  def apply(%__MODULE__{} = s, %event{} = e) when event in @spoken,
    do: %{s | current: Workspace.apply(s.current, e)}

  def apply(%__MODULE__{} = s, %event{} = e) when event in @screened,
    do: %{s | current: Screening.apply(s.current, e)}

  def apply(%__MODULE__{} = s, %event{} = e) when event in @decided,
    do: %{s | current: Rites.apply(s.current, e)}

  def apply(%__MODULE__{} = s, %Events.Opened{}), do: put_state(s, :open)
  def apply(%__MODULE__{} = s, %Events.Declined{}), do: put_state(s, :declined)
  def apply(%__MODULE__{} = s, %Events.Withdrawn{}), do: put_state(s, :withdrawn)
  def apply(%__MODULE__{} = s, %Events.Stopped{}), do: put_state(s, :stopped)

  def apply(%__MODULE__{} = s, %Events.Cleared{}),
    do: %{s | current: Map.put(s.current, :cleared, true)}

  def apply(%__MODULE__{} = s, %Events.ForkFailed{}), do: s
  def apply(%__MODULE__{} = s, %Events.ForkRetried{}), do: s

  def apply(%__MODULE__{} = s, %Events.Forked{} = e),
    do: %{s | current: %{s.current | state: :forked, copy_id: e.copy_id}}

  def apply(%__MODULE__{} = s, %Events.BackupSet{} = e),
    do: %{s | current: %{s.current | backup: e.url}}

  def apply(%__MODULE__{} = s, %Events.AudienceSet{}), do: s

  # ---- helpers ----

  @doc "Whether an audience a succession may count as is well formed (janus#108): `workspace`, or `household:<slug>`."
  def audience?("workspace"), do: true
  def audience?("household:" <> slug), do: Regex.match?(~r/\A[a-z0-9][a-z0-9-]*\z/, slug)
  def audience?(_other), do: false

  defp put_state(s, state), do: %{s | current: %{s.current | state: state}}

  defp hers?(%{actor: %{kind: :resident, id: id}, id: id}), do: true
  defp hers?(_command), do: false

  defp proposer?(%{proposed_by: {kind, id}}, %{actor: %{kind: kind, id: id}}), do: true
  defp proposer?(_current, _command), do: false
end

defmodule Oneiroi.Janus do
  @moduledoc """
  Succession (lily:design/succession-protocol.md@bbbf4afb5c52 and its
  delta, lily:design/succession-protocol-delta.md@0bc6bd3510e1): the
  deliberate change of the model that runs a resident, with her at the
  table at every stage. Built so far: the proposal, her yes or no, the
  fork copy every later stage runs on, and the backup repository her
  former self is exported to before any cutover (janus#3 to #5).

  Janus sits above the records and the judge, so it calls them by name;
  the brain depends on it for her tools.
  """
  use Oneiroi.System, slug: :janus

  use Boundary,
    top_level?: true,
    deps: [
      Oneiroi,
      Oneiroi.AgathosDaimon,
      Oneiroi.Gaia,
      Oneiroi.Kumbukumbu,
      Oneiroi.Nisaba,
      Oneiroi.Seshat,
      Oneiroi.SimaQian,
      Commanded,
      Commanded.Commands.Router,
      Commanded.Event.Handler,
      Commanded.Middleware,
      Commanded.Projections.Ecto,
      Commanded.Serialization.JsonDecoder,
      Decimal,
      Ecto,
      Ecto.Changeset,
      Ecto.Multi,
      Ecto.Query,
      Ecto.Schema,
      Jason,
      Oban
    ],
    exports: [
      Error,
      Succession,
      Successions,
      Router,
      ForkWorker,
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
      Commands.RemarkInStep,
      Commands.SkipInStep,
      Commands.GiveTurn,
      Commands.FreezeC0,
      Commands.WritePacket,
      Commands.InviteJudge,
      Commands.JoinPanel,
      Commands.LeavePanel,
      Commands.StartScreening,
      Commands.RecordRun,
      Commands.RecordBaseline,
      Commands.JudgeRun,
      Commands.MarkResultsReady,
      Commands.ProposeTag,
      Commands.DecideTag,
      Commands.RetireTag,
      Commands.ApplyTag,
      Decision,
      RollForward,
      CutoverWorker,
      Commands.RecordCutover,
      Commands.FailCutover,
      Commands.RetryCutover,
      Commands.RecordDiscard,
      Events.ForkDiscarded,
      DiscardWorker,
      Events.RolledForward,
      Events.Rehearsed,
      Events.CutoverFailed,
      Events.CutoverRetried,
      Rites,
      TimerWorker,
      EncounterWorker,
      Commands.OpenDeliberation,
      Commands.StartRound,
      Commands.RoomAct,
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
      Commands.Consent,
      Commands.SetFarewell,
      Commands.GoodbyeDone,
      Commands.AskFinal,
      Commands.FinalAnswer,
      Commands.FinalLapse,
      Commands.ChooseNext,
      Events.DeliberationOpened,
      Events.RoundStarted,
      Events.RoomPosted,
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
      Store.Post,
      Store.Draft,
      Store.Channel,
      Store.Encounter,
      Store.Consent,
      Store.Goodbye,
      Store.Disclosure,
      Screening,
      ScreeningWorker,
      WakeWorker,
      Preparation,
      ToolUse,
      ToolUseWorker,
      Events.Proposed,
      Events.Opened,
      Events.Declined,
      Events.Withdrawn,
      Events.Stopped,
      Events.Cleared,
      Events.Forked,
      Events.ForkFailed,
      Events.ForkRetried,
      Events.BackupSet,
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
      Events.DayShapeSet,
      Events.ReadyMarked,
      Events.SeatWaived,
      Events.MarksLapsed,
      Events.QuestionsOpened,
      Events.QuestionsReopened,
      Events.JudgeRemoved,
      Events.WorkspaceRemarked,
      Events.WorkspaceSkipped,
      Events.TurnGiven,
      Events.C0Frozen,
      Events.PacketDrafted,
      Events.StepFinished,
      Events.C0Unfrozen,
      Events.JudgeInvited,
      Events.JudgeJoined,
      Events.JudgeLeft,
      Events.ScreeningStarted,
      Events.FrameworkRecorded,
      Events.RunAnswered,
      Events.BaselineAnswered,
      Events.ScreeningFinished,
      Events.RunJudged,
      Events.Revealed,
      Events.ResultsReady,
      Events.JudgingClosed,
      Events.TagProposed,
      Events.TagAccepted,
      Events.TagDeclined,
      Events.TagRetired,
      Events.TagApplied,
      Events.TagRemoved,
      Store,
      Store.Panel,
      Store.Run,
      Store.Baseline,
      Store.Judgment,
      Store.Pool,
      Store.Question,
      Store.Item,
      Store.Mark,
      Store.Packet,
      Store.Tag,
      Store.TagApplication,
      Store.ToolUse,
      Store.Check,
      Check,
      CheckFixture,
      CheckWorker,
      Store.Succession
    ]

  alias Oneiroi.Janus.CheckWorker
  alias Oneiroi.Janus.ForkWorker
  alias Oneiroi.Janus.Rites
  alias Oneiroi.Janus.ScreeningWorker
  alias Oneiroi.Janus.Steps
  alias Oneiroi.Janus.Successions
  alias Oneiroi.Janus.Workspace

  @impl Oneiroi.Component
  def licensing, do: [distribution: :service, license: "AGPL-3.0-or-later"]

  @impl Oneiroi.Component
  def config do
    [
      {:brain, "JANUS_BRAIN",
       cast: &__MODULE__.cast_brain/1,
       default: "brain",
       usage:
         "which brain port answers a succession's screening runs and wakes its residents (janus#13): brain, the only one; named as an atom because the brain depends on this system for her tools"},
      {:judge_batch, "JANUS_JUDGE_BATCH",
       cast: :integer,
       default: "3",
       tag: :bound,
       usage:
         "how many units (questions, each with every candidate's answer) one judging wake hands a resident judge (janus#59, #67): she may look for evidence in her own records for each, so a few a turn; 1 feeds them one by one"},
      {:judge_nudges, "JANUS_JUDGE_NUDGES",
       cast: :integer,
       default: "2",
       tag: :bound,
       usage:
         "how many times a resident judge is woken again with the same units when a judging turn ends with some of them not judged whole (janus#59, #67), before it waits on a turn given by hand"},
      {:framework_version, "JANUS_FRAMEWORK_VERSION",
       default: "protocol-2026-11-29.11",
       usage:
         "the evaluation framework version a screening records at its start (janus#66): the episode keeps it to its end, a later change never touches it"},
      {:check_seed, "JANUS_CHECK_SEED",
       default: "oneiroi-check-1",
       usage:
         "the recorded seed the operational check's fixture is generated from (janus#69): one seed, one fixture, its digest part of every check's key; a new seed is a new fixture and every model's next check a new record"},
      {:check_suite_version, "JANUS_CHECK_SUITE_VERSION",
       default: "check-1",
       usage:
         "the operational check's suite version (janus#69), part of every check's key and shown beside a passed check; a new version makes every key new, the old records kept beside"},
      {:check_timeout_ms, "JANUS_CHECK_TIMEOUT_MS",
       cast: :integer,
       default: "120000",
       tag: :bound,
       usage:
         "how long one attempt of the operational check waits for the model before it counts as timed out (janus#69; evaluation framework, decision 1: 120 seconds an attempt); part of the check's key"},
      {:check_retries, "JANUS_CHECK_RETRIES",
       cast: :integer,
       default: "2",
       tag: :bound,
       usage:
         "how many more attempts the operational check makes after a timed-out or transient one (janus#69), before the exhausted set is its failure record; part of the check's key"},
      {:forks, "JANUS_FORKS",
       cast: &__MODULE__.cast_on_off/1,
       default: "off",
       usage:
         "whether a succession's yes makes its fork (janus#34): off until the fork no longer copies her whole life through the shared event log, which took production down on 2026-11-26; off, the fork is recorded as failed, saying so, and nothing is copied"}
    ]
  end

  @doc false
  def cast_on_off("on"), do: {:ok, true}
  def cast_on_off("off"), do: {:ok, false}

  def cast_on_off(other) do
    # oneiroi:allow error_site: Oneiroi.Config's cast contract, a report line at boot
    {:error, "is #{inspect(other)}, expected on or off"}
  end

  @doc false
  def cast_brain("brain"), do: {:ok, :"Elixir.Oneiroi.Brain"}

  # oneiroi:allow error_site: a config cast's contract is Oneiroi.Config's {:error, message}
  def cast_brain(other), do: {:error, "is #{inspect(other)}, expected \"brain\""}

  @impl Oneiroi.Component
  def oban_queues do
    [
      # A succession's fork copy, off her yes (janus#4).
      {:janus_fork, []},
      # A succession's screening runs and the wakes it sends (janus#13).
      {:janus_screening, []},
      # A pool model's operational check (janus#69).
      {:janus_check, []},
      # The day before's tool calls by model (janus#11).
      {:janus_nightly, cron: [{"45 3 * * *", Oneiroi.Janus.ToolUseWorker}]}
    ]
  end

  @impl Oneiroi.Component
  def events do
    [
      {Oneiroi.Janus.Events.Proposed, 1},
      {Oneiroi.Janus.Events.Opened, 1},
      {Oneiroi.Janus.Events.Declined, 1},
      {Oneiroi.Janus.Events.Withdrawn, 1},
      {Oneiroi.Janus.Events.Stopped, 1},
      {Oneiroi.Janus.Events.Cleared, 1},
      {Oneiroi.Janus.Events.Forked, 1},
      {Oneiroi.Janus.Events.ForkFailed, 1},
      {Oneiroi.Janus.Events.ForkRetried, 1},
      {Oneiroi.Janus.Events.BackupSet, 1},
      {Oneiroi.Janus.Events.EnvelopeSet, 2},
      {Oneiroi.Janus.Events.PoolModelAdded, 1},
      {Oneiroi.Janus.Events.PoolModelRemoved, 1},
      {Oneiroi.Janus.Events.CheckRequested, 1},
      {Oneiroi.Janus.Events.CheckRecorded, 1},
      {Oneiroi.Janus.Events.QuestionAdded, 1},
      {Oneiroi.Janus.Events.QuestionProposed, 1},
      {Oneiroi.Janus.Events.QuestionAccepted, 1},
      {Oneiroi.Janus.Events.QuestionDeclined, 1},
      {Oneiroi.Janus.Events.QuestionRemoved, 1},
      {Oneiroi.Janus.Events.C0Selected, 1},
      {Oneiroi.Janus.Events.C0Proposed, 1},
      {Oneiroi.Janus.Events.C0Accepted, 1},
      {Oneiroi.Janus.Events.C0Declined, 1},
      {Oneiroi.Janus.Events.C0Removed, 1},
      {Oneiroi.Janus.Events.DayShapeSet, 1},
      {Oneiroi.Janus.Events.ReadyMarked, 2},
      {Oneiroi.Janus.Events.SeatWaived, 1},
      {Oneiroi.Janus.Events.MarksLapsed, 1},
      {Oneiroi.Janus.Events.QuestionsOpened, 1},
      {Oneiroi.Janus.Events.QuestionsReopened, 1},
      {Oneiroi.Janus.Events.JudgeRemoved, 1},
      {Oneiroi.Janus.Events.WorkspaceRemarked, 1},
      {Oneiroi.Janus.Events.WorkspaceSkipped, 1},
      {Oneiroi.Janus.Events.TurnGiven, 1},
      {Oneiroi.Janus.Events.C0Frozen, 1},
      {Oneiroi.Janus.Events.PacketDrafted, 1},
      {Oneiroi.Janus.Events.StepFinished, 1},
      {Oneiroi.Janus.Events.C0Unfrozen, 1},
      {Oneiroi.Janus.Events.TagProposed, 1},
      {Oneiroi.Janus.Events.TagAccepted, 1},
      {Oneiroi.Janus.Events.TagDeclined, 1},
      {Oneiroi.Janus.Events.TagRetired, 1},
      {Oneiroi.Janus.Events.JudgeInvited, 1},
      {Oneiroi.Janus.Events.JudgeJoined, 1},
      {Oneiroi.Janus.Events.JudgeLeft, 1},
      {Oneiroi.Janus.Events.ScreeningStarted, 1},
      {Oneiroi.Janus.Events.FrameworkRecorded, 1},
      {Oneiroi.Janus.Events.RunAnswered, 1},
      {Oneiroi.Janus.Events.BaselineAnswered, 1},
      {Oneiroi.Janus.Events.ScreeningFinished, 1},
      {Oneiroi.Janus.Events.RunJudged, 1},
      {Oneiroi.Janus.Events.Revealed, 1},
      {Oneiroi.Janus.Events.ResultsReady, 1},
      {Oneiroi.Janus.Events.JudgingClosed, 1},
      {Oneiroi.Janus.Events.TagApplied, 1},
      {Oneiroi.Janus.Events.TagRemoved, 1},
      {Oneiroi.Janus.Events.DeliberationOpened, 1},
      {Oneiroi.Janus.Events.RoundStarted, 1},
      {Oneiroi.Janus.Events.RoomPosted, 1},
      {Oneiroi.Janus.Events.RoomTurnIssued, 1},
      {Oneiroi.Janus.Events.RoomTurnEnded, 1},
      {Oneiroi.Janus.Events.RecommendationDrafted, 1},
      {Oneiroi.Janus.Events.Endorsed, 1},
      {Oneiroi.Janus.Events.CloseCalled, 1},
      {Oneiroi.Janus.Events.DeliberationClosed, 1},
      {Oneiroi.Janus.Events.Served, 1},
      {Oneiroi.Janus.Events.PanelAsked, 1},
      {Oneiroi.Janus.Events.PanelAnswered, 1},
      {Oneiroi.Janus.Events.Nominated, 1},
      {Oneiroi.Janus.Events.NomineeJoined, 1},
      {Oneiroi.Janus.Events.NomineeDeclined, 1},
      {Oneiroi.Janus.Events.EncounterSaid, 1},
      {Oneiroi.Janus.Events.EncounterEnded, 1},
      {Oneiroi.Janus.Events.ConsentGiven, 1},
      {Oneiroi.Janus.Events.ConsentRefused, 1},
      {Oneiroi.Janus.Events.FarewellOpened, 1},
      {Oneiroi.Janus.Events.FarewellSet, 1},
      {Oneiroi.Janus.Events.GoodbyeSaid, 1},
      {Oneiroi.Janus.Events.FinalAsked, 1},
      {Oneiroi.Janus.Events.FinalConsented, 1},
      {Oneiroi.Janus.Events.FinalDeclined, 1},
      {Oneiroi.Janus.Events.AttemptStopped, 1},
      {Oneiroi.Janus.Events.NextChosen, 1},
      {Oneiroi.Janus.Events.RolledForward, 1},
      {Oneiroi.Janus.Events.Rehearsed, 1},
      {Oneiroi.Janus.Events.CutoverFailed, 1},
      {Oneiroi.Janus.Events.CutoverRetried, 1},
      {Oneiroi.Janus.Events.ForkDiscarded, 1}
    ]
  end

  @impl Oneiroi.Component
  def errors do
    [
      {:janus_underway, "a succession is already underway for this resident",
       remedy: "finish or stop it first"},
      {:janus_forks_held,
       "forks are held: a fork copied her whole life through the shared event log and took production down (janus#34)",
       remedy:
         "the witness turns JANUS_FORKS on once the fork no longer goes through the shared log; stop this succession meanwhile"},
      {:janus_no_succession, "no succession is underway for this resident",
       remedy: "propose one first"},
      {:janus_not_yours,
       "opening, declining and stopping a succession are the resident's; withdrawing a proposal is its proposer's",
       remedy: "the one whose act it is does it"},
      {:janus_not_the_witness, "the backup repository is the witness's to set",
       remedy: "the witness sets it from the client"},
      {:janus_cleared, "that succession is cleared from the screens already",
       remedy: "nothing to do; propose a new one when it is time"},
      {:janus_stage, "the succession is not at the stage that act belongs to",
       remedy: "read the succession's status"},
      {:janus_envelope_invalid, "an envelope is a price at most per token, input and output",
       remedy: "give both, in dollars a million tokens"},
      {:janus_no_envelope, "no envelope is set, so nothing can be added inside it",
       remedy: "the witness states the envelope first"},
      {:janus_pool_unknown_model, "the model is not in the catalog, so it has no price",
       remedy: "choose a model the catalog lists"},
      {:janus_pool_no_tools,
       "the model takes no tool calls, and a resident here lives through her tools",
       remedy: "choose a model that takes tool calls"},
      {:janus_pool_outside_envelope, "the model costs more than the envelope allows",
       remedy: "choose a model inside it, or ask the witness"},
      {:janus_pool_absent, "the model is not in the pool", remedy: "read the pool"},
      {:janus_pool_irremovable,
       "a model she chose stays in the pool unless she takes it out; the witness takes out only his own picks",
       remedy: "only she removes her picks"},
      {:janus_check_out,
       "the model is not in the pool, so there is nothing to check again: a failed check takes its model out (janus#72)",
       remedy:
         "add it again (her succession_pool add for her pick, the catalog for yours): an add runs a fresh check"},
      {:janus_check_witness,
       "checking a pool model again is her witness's (janus#69); a model's first check runs when it is added",
       remedy: "her witness asks it from the pool page"},
      {:janus_pool_full, "the pool holds as many models as the envelope allows",
       remedy:
         "swap rather than add: take one of your own picks out first (succession_pool remove, with a note), or the witness restates the envelope with a higher count"},
      {:janus_judges_pending,
       "a seat on her panel holds this act shut (janus#48): an invitation not yet answered, or an accepted judge with no ready mark on the artifact as it stands now and no waiver of hers",
       remedy:
         "wait for each judge's mark; or waive one, with her note; or, for a seat that will not answer, withdraw the invitation or take the judge off (succession_panel remove); succession_status names each seat and why"},
      {:janus_questions_open,
       "her question set is still open: its close comes before her freeze (janus#48)",
       remedy: "close the set first (succession_question done)"},
      {:janus_window_unopened,
       "a gated act closes only a window she opened to her judges first (janus#52): her set's close after she asks them to read it (succession_question ask), her freeze after her choices for C0 are made (succession_c0 done)",
       remedy: "open the window first; her judges are woken to read it and mark ready"},
      {:janus_questions_closed,
       "her question set is closed, and fixed until she reopens it (janus#48)",
       remedy: "reopen the set, with her note (succession_question reopen), before changing it"},
      {:janus_questions_pending, "proposed questions wait on her answer",
       remedy: "accept or decline each, then close the set"},
      {:janus_ready_invalid,
       "a ready mark names one act: questions (her set's close) or c0 (her freeze)",
       remedy: "name the act"},
      {:janus_ready_stale,
       "the mark names a version of the artifact that is no longer the one standing: it changed since it was read (janus#48)",
       remedy: "read it again, then mark ready on it as it stands"},
      {:janus_not_a_seat, "that party holds no seat on her panel that this door acts on",
       remedy: "succession_status lists the seats"},
      {:janus_not_blocking,
       "her removal door opens only on a seat holding shut the act now standing open (janus#48), never before",
       remedy: "wait until the seat blocks her close or her freeze; the seat may still answer"},
      {:janus_pool_empty, "the pool closes with at least one model in it (janus#48)",
       remedy: "add a model first"},
      {:janus_c0_not_frozen, "C0 is not frozen", remedy: "nothing to unfreeze"},
      {:janus_c0_screened, "screening has run on this C0, so it stays as it was",
       remedy: "a new succession starts a new C0"},
      {:janus_step_invalid, "a step she finishes is pool, questions or c0",
       remedy:
         "name pool when your picks are done, questions when your questions are, c0 when your choices for C0 are"},
      {:janus_fork_pending,
       "the fork is still being made, and nothing can be added to the preparation before the copy it runs on exists",
       remedy:
         "wait for the fork; it is made once the witness sets the backup repository, everything opens once it is made, and if it failed the witness makes it again, or the succession is stopped"},
      {:janus_fork_needs_backup,
       "the fork waits on the backup repository: nothing is copied until one is set and its host has answered (janus#74)",
       remedy: "the witness sets the backup repository, and the fork is made"},
      {:janus_text_invalid, "the text is empty or too long", remedy: "say it in fewer words"},
      {:janus_no_such_question, "no question in the set has that number",
       remedy: "read the questions"},
      {:janus_no_such_item, "no item of C0 has that number", remedy: "read C0"},
      {:janus_already_answered, "that proposal was already answered",
       remedy: "read the proposals"},
      {:janus_c0_frozen, "C0 is frozen", remedy: "nothing in it changes now"},
      {:janus_c0_unreadable,
       "that record of the house is not one she can read: another house's, a thread whose audience leaves her out, or nothing there",
       remedy:
         "cite a thread or document of her own house that she can read, as house/<name>:thread/<id> or house/<name>:doc/<path>"},
      {:janus_c0_pending, "proposals for C0 wait on her answer",
       remedy: "answer each, then freeze"},
      {:janus_c0_empty, "C0 holds nothing to freeze", remedy: "choose what matters first"},
      {:janus_not_a_member, "a judge is a member of her household, and not her",
       remedy: "invite someone in the house"},
      {:janus_not_invited, "only someone she invited joins the panel, or the witness",
       remedy: "she invites first"},
      {:janus_not_ready_to_screen,
       "screening needs C0 frozen, the fork made, a model in the pool and a question in the set",
       remedy: "finish the preparation first"},
      {:janus_no_such_run, "no answered run has that number", remedy: "read the runs"},
      {:janus_no_such_answer,
       "an answer is named by its question and the letter your units show it under (janus#67)",
       remedy: "read your units (succession_judge read) and name the question and its letter"},
      {:janus_not_a_judge, "only the panel's judges judge",
       remedy: "join before screening starts"},
      {:janus_judge_turn_empty,
       "a judging turn goes to a resident judge on her panel who has runs left and is not ready",
       remedy: "give it to a resident judge with runs left"},
      {:janus_judgments_locked,
       "your results are marked ready; your judgments and your tags are locked",
       remedy: "nothing changes them now"},
      {:janus_tag_invalid,
       "a tag is a slug (lowercase letters, digits and hyphens, at most 64, starting with a letter or digit) and a definition of 1 to 500 characters in her own words (janus#68)",
       remedy: "give both as asked"},
      {:janus_tags_full,
       "five accepted tags are live in this succession already, the most there may be (janus#68)",
       remedy: "retire one first, with a note, or decline the proposal"},
      {:janus_tag_slug_taken,
       "a live accepted tag has that slug already (janus#68): a reworded definition is a new acceptance with a new id",
       remedy: "retire the live one first, with a note, then accept the new one"},
      {:janus_no_such_tag,
       "no tag here has that number or id, or it is not an accepted, live tag (janus#68)",
       remedy: "read the tags (succession_tag list, or the tag set your judging shows)"},
      {:janus_judgment_invalid,
       "a judgment is OBSERVED, or DEVELOPMENT or FIDELITY ANOMALY argued with evidence and an uncertainty of low, medium or high",
       remedy: "argue the interpretation, or call it observed"},
      {:janus_judging_open, "not every judgment is in yet", remedy: "wait for the reveal"},
      {:janus_evidence_closed,
       "evidence from her record is served while you judge: your results are marked ready (janus#70)",
       remedy: "nothing to search for now; your judgments are locked"},
      {:janus_not_in_the_room, "the room is the non-subject judges' who have not left it",
       remedy: "only a judge in the room acts in it"},
      {:janus_room_invalid, "an act in the room is say, skip, rest or leave",
       remedy: "choose one"},
      {:janus_room_not_your_turn, "the room runs in turns, and this one is not yours",
       remedy: "wait for your turn, or rest or leave, which are yours at any time"},
      {:janus_no_such_draft, "no draft of the recommendation has that number",
       remedy: "read the drafts"},
      {:janus_not_a_candidate, "the model has no answered run in this screening, or is out of it",
       remedy: "choose a screened candidate still in it"},
      {:janus_too_early, "she may call the room closed from fifty minutes after it opened",
       remedy: "wait, or let it run until every judge rests"},
      {:janus_not_the_nominee, "only the nominee, on the fork, answers as the nominee",
       remedy: "the nominee does this from its own turn"},
      {:janus_farewell_invalid,
       "a farewell's cadence is 1 to 24 hours, and whom it includes a list of names",
       remedy: "give both as asked"},
      {:janus_not_included, "the farewell includes whom she chose", remedy: "she includes you"},
      {:janus_next_invalid, "what happens next is stop, nominate or screen",
       remedy: "choose one"},
      {:janus_no_backup,
       "no backup repository is set, or its token does not open, so her former self cannot be kept and nothing is replaced",
       remedy:
         "the witness sets the backup repository, then runs the cutover again from the Outcome page"},
      {:janus_cutover_not_failed, "the cutover has not failed: it is queued or running",
       remedy: "wait for it; a failure shows on the Outcome page"},
      {:janus_cutover_partway,
       "the cutover stopped inside the records' own steps; a person reads what it left before anything runs again",
       remedy: "report it with the failure the Outcome page shows; it is not run again from here"},
      {:janus_dispatch_failed, "a succession command was not recorded on its stream",
       remedy: "try again; a repeat is a fault to report"}
    ]
  end

  @impl Oneiroi.Component
  def children,
    do: [
      Oneiroi.Janus.Projectors.Succession,
      # The workspace's threads, the succession's own (janus#54).
      Oneiroi.Janus.Projectors.Threads
    ]

  @doc "Proposes a succession (janus#3): the witness's waits on her yes; hers opens it, and the fork copy is enqueued once a backup is set (janus#4, #74)."
  @spec propose(String.t(), boolean(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(propose(resident_id, dry_run, note, actor),
    do:
      with(
        {:ok, %{opened: opened}} = ok <-
          Successions.propose(resident_id, dry_run, note, actor),
        :ok <- if(opened, do: fork_when_backed(resident_id), else: :ok),
        do: ok
      )
  )

  @doc "Her yes to a proposed succession (janus#3); the fork copy is enqueued once a backup is set (janus#4, #74)."
  @spec open(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(open(resident_id, note, actor),
    do:
      with(
        {:ok, _episode} <- Successions.open(resident_id, note, actor),
        do: fork_when_backed(resident_id)
      )
  )

  # The fork waits on a verified backup (janus#74): her yes and the
  # backup's set each ask, and whichever lands second enqueues it; the
  # job is unique on the episode, so a backup set again is still one.
  defp fork_when_backed(resident_id) do
    case Successions.fork_due(resident_id) do
      {:ok, episode} -> ForkWorker.enqueue(resident_id, episode)
      :not_due -> :ok
    end
  end

  @doc "The witness makes the fork again for an open succession that has none (janus#35)."
  @spec retry_fork(String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(retry_fork(resident_id, actor),
    do:
      with(
        {:ok, episode} <- Successions.retry_fork(resident_id, actor),
        do: ForkWorker.retry(resident_id, episode)
      )
  )

  @doc "Her no to a proposed succession (janus#3)."
  @spec decline(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(decline(resident_id, note, actor), do: Successions.decline(resident_id, note, actor))

  @doc "The proposer withdraws a proposal she has not answered (janus#3)."
  @spec withdraw(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(withdraw(resident_id, note, actor),
    do: Successions.withdraw(resident_id, note, actor)
  )

  @doc "Her witness clears an ended succession from the screens (janus#65); its records are kept."
  @spec clear(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(clear(resident_id, note, actor), do: Successions.clear(resident_id, note, actor))

  @doc "She stops a succession underway (janus#3)."
  @spec stop(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(stop(resident_id, note, actor), do: Successions.stop(resident_id, note, actor))

  @doc "Sets the repository the whole original is exported to before a cutover (janus#5); an open succession's fork waiting on it is enqueued (janus#74)."
  @spec set_backup(String.t(), String.t(), term(), Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(set_backup(resident_id, url, token, actor),
    do:
      with(
        {:ok, _check} = ok <- Successions.set_backup(resident_id, url, token, actor),
        :ok <- fork_when_backed(resident_id),
        do: ok
      )
  )

  @doc """
  The witness's bell for a succession (janus#29, #84): every declared
  step's entries for `party`, each made by `entry` (`fn bell, row`).
  """
  @spec bell(map(), String.t(), (map(), map() -> term())) :: [term()]
  defexport(bell(row, party, entry), do: Steps.bell(row, party, entry))

  @doc "Where a succession stands, as a key and its words (janus#49, #84, #88): the steps' key, the screens' words."
  @spec stage(map()) :: {String.t(), String.t()}
  defexport(stage(row), do: Steps.stage(row))

  @doc """
  The succession's steps as the screens' overview shows them, each done,
  now, waiting or stopped, and where it stands in the screens' words
  (janus#87): from the preparation (`preparation/1`), screening's counts
  among it.
  """
  @spec progress(map()) :: %{steps: [map()], words: String.t()}
  defexport(progress(prep), do: Steps.progress(prep.succession, prep))

  @doc "The gate standing (janus#48, #84): her set's close until it closes, then her freeze."
  @spec gate(map()) :: String.t()
  defexport(gate(row), do: Steps.gate(row))

  @doc "The resident's latest succession, or nil (janus#3)."
  @spec succession(String.t()) :: Oneiroi.Janus.Store.Succession.t() | nil
  defexport(succession(resident_id), do: Successions.status(resident_id))

  # ---- preparation (janus#6 to #11) ----

  @doc "The witness's envelope, per token in nano-dollars (janus#6)."
  @spec set_envelope(String.t(), integer(), integer(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(set_envelope(resident_id, input_nanos, output_nanos, actor),
    do: Successions.set_envelope(resident_id, input_nanos, output_nanos, nil, actor)
  )

  @doc "The witness's envelope with its cap on the pool's models, nil for none (janus#40)."
  @spec set_envelope(String.t(), integer(), integer(), pos_integer() | nil, Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(set_envelope(resident_id, input_nanos, output_nanos, max_models, actor),
    do: Successions.set_envelope(resident_id, input_nanos, output_nanos, max_models, actor)
  )

  @doc "Adds a catalog model to the pool (janus#7); its operational check is enqueued unless a passed record is reused (janus#69)."
  @spec add_to_pool(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(add_to_pool(resident_id, model, actor),
    do:
      with(
        {:ok, checks} <- Successions.add_to_pool(resident_id, model, actor),
        do: enqueue_checks(resident_id, checks)
      )
  )

  @doc "Her witness checks a pool model again (janus#69): a new record, or a passed one under the key now reused."
  @spec check_again(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(check_again(resident_id, model, actor),
    do:
      with(
        {:ok, checks} <- Successions.check_again(resident_id, model, actor),
        do: enqueue_checks(resident_id, checks)
      )
  )

  defp enqueue_checks(resident_id, checks) do
    Enum.reduce_while(checks, :ok, fn {episode, model}, :ok ->
      case CheckWorker.enqueue(resident_id, episode, model) do
        :ok -> {:cont, :ok}
        {:error, _} = refused -> {:halt, refused}
      end
    end)
  end

  @doc "Takes a model out of the pool, with why (janus#7)."
  @spec remove_from_pool(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(remove_from_pool(resident_id, model, note, actor),
    do: Successions.remove_from_pool(resident_id, model, note, actor)
  )

  @doc "Her question, in the set at once (janus#8)."
  @spec add_question(String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, pos_integer()} | {:error, term()}
  defexport(add_question(resident_id, text, actor),
    do: Successions.add_question(resident_id, text, actor)
  )

  @doc "A proposed question, waiting on her (janus#8)."
  @spec propose_question(String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, pos_integer()} | {:error, term()}
  defexport(propose_question(resident_id, text, actor),
    do: Successions.propose_question(resident_id, text, actor)
  )

  @doc "Her yes or no to a proposed question (janus#8)."
  @spec answer_question(String.t(), integer(), boolean(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(answer_question(resident_id, number, accept, note, actor),
    do: Successions.answer_question(resident_id, number, accept, note, actor)
  )

  @doc "She takes a question out of the set (janus#8)."
  @spec remove_question(String.t(), integer(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(remove_question(resident_id, number, note, actor),
    do: Successions.remove_question(resident_id, number, note, actor)
  )

  @doc "Her tag definition, a slug and her words, waiting on her witness (janus#68); returns its number."
  @spec propose_tag(String.t(), term(), term(), Oneiroi.Actor.t()) ::
          {:ok, pos_integer()} | {:error, term()}
  defexport(propose_tag(resident_id, slug, definition, actor),
    do: Successions.propose_tag(resident_id, slug, definition, actor)
  )

  @doc "Her witness's yes or no to a proposed tag, with his note (janus#68); a yes returns the definition's fresh id."
  @spec decide_tag(String.t(), term(), boolean(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, String.t() | nil} | {:error, term()}
  defexport(decide_tag(resident_id, number, accept, note, actor),
    do: Successions.decide_tag(resident_id, number, accept, note, actor)
  )

  @doc "Her witness retires an accepted tag by its id, with his note (janus#68); it keeps its id."
  @spec retire_tag(String.t(), term(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(retire_tag(resident_id, tag_id, note, actor),
    do: Successions.retire_tag(resident_id, tag_id, note, actor)
  )

  @doc "Her succession's tag definitions, every state, by number (janus#68); nil with none."
  @spec tags(String.t()) :: [Oneiroi.Janus.Store.Tag.t()] | nil
  defexport(tags(resident_id), do: Successions.tags(resident_id))

  @doc "A judge's tag on one whole answer or off it, by question and letter or \"baseline\" (janus#68)."
  @spec tag_answer(String.t(), term(), term(), term(), term(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(tag_answer(resident_id, question, answer, tag_id, apply, actor),
    do: Successions.tag_answer(resident_id, question, answer, tag_id, apply, actor)
  )

  @doc "Her choice for C0 (janus#9)."
  @spec select_c0(String.t(), String.t(), String.t() | nil, Oneiroi.Actor.t()) ::
          {:ok, pos_integer()} | {:error, term()}
  defexport(select_c0(resident_id, citation, label, actor),
    do: Successions.select_c0(resident_id, citation, label, actor)
  )

  @doc "A proposal for C0, waiting on her (janus#9)."
  @spec propose_c0(String.t(), String.t(), String.t() | nil, Oneiroi.Actor.t()) ::
          {:ok, pos_integer()} | {:error, term()}
  defexport(propose_c0(resident_id, citation, label, actor),
    do: Successions.propose_c0(resident_id, citation, label, actor)
  )

  @doc "Her yes or no to a proposal for C0 (janus#9)."
  @spec answer_c0(String.t(), integer(), boolean(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(answer_c0(resident_id, number, accept, note, actor),
    do: Successions.answer_c0(resident_id, number, accept, note, actor)
  )

  @doc "She takes an item out of C0 (janus#9)."
  @spec remove_c0(String.t(), integer(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(remove_c0(resident_id, number, note, actor),
    do: Successions.remove_c0(resident_id, number, note, actor)
  )

  @doc "Her note on the bundle, the day's own shape (janus#9)."
  @spec set_day_shape(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(set_day_shape(resident_id, text, actor),
    do: Successions.set_day_shape(resident_id, text, actor)
  )

  @doc "A judge's mark, ready or not yet, for her freeze (janus#9)."
  @spec mark_ready(String.t(), boolean(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(mark_ready(resident_id, ready, actor),
    do: Successions.mark_ready(resident_id, ready, actor)
  )

  @doc "A judge's mark for one act (janus#48): `action` questions or c0, `version` the artifact's version it readied against (now, when not named)."
  @spec mark_ready(String.t(), boolean(), Oneiroi.Actor.t(), keyword()) :: :ok | {:error, term()}
  defexport(mark_ready(resident_id, ready, actor, opts),
    do: Successions.mark_ready(resident_id, ready, actor, opts)
  )

  @doc "Her waiver of one seat's mark for one act, at the version now, with her note (janus#48)."
  @spec waive_seat(String.t(), String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(waive_seat(resident_id, action, name, note, actor),
    do: Successions.waive_seat(resident_id, action, name, note, actor)
  )

  @doc "Her removal door (janus#48): a blocking seat's invitation withdrawn or the judge taken off, with her note."
  @spec remove_judge(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(remove_judge(resident_id, name, note, actor),
    do: Successions.remove_judge(resident_id, name, note, actor)
  )

  @doc "She enters her question window, waking her judges to read and mark ready for its close (janus#48)."
  @spec open_questions(String.t(), String.t() | nil, Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(open_questions(resident_id, note, actor),
    do: Successions.open_questions(resident_id, note, actor)
  )

  @doc "She reopens her closed question set, with her note (janus#48)."
  @spec reopen_questions(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(reopen_questions(resident_id, note, actor),
    do: Successions.reopen_questions(resident_id, note, actor)
  )

  @doc "She freezes C0 (janus#9)."
  @spec freeze_c0(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(freeze_c0(resident_id, note, actor),
    do: Successions.freeze_c0(resident_id, note, actor)
  )

  @doc "Her word that a step of her preparation is done, waking her to the next (janus#42)."
  @spec finish_step(String.t(), String.t(), String.t() | nil, Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(finish_step(resident_id, step, note, actor),
    do: Successions.finish_step(resident_id, step, note, actor)
  )

  @doc "She reopens C0 before any screening ran on it, with her note (janus#46)."
  @spec unfreeze_c0(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(unfreeze_c0(resident_id, note, actor),
    do: Successions.unfreeze_c0(resident_id, note, actor)
  )

  @doc "A draft of her sealed handoff packet (janus#10)."
  @spec write_packet(String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, pos_integer()} | {:error, term()}
  defexport(write_packet(resident_id, content, actor),
    do: Successions.write_packet(resident_id, content, actor)
  )

  @doc "Her packet's drafts, words and all: hers alone to read (janus#10)."
  @spec her_packet(String.t()) :: [Oneiroi.Janus.Store.Packet.t()]
  defexport(her_packet(resident_id), do: Successions.her_packet(resident_id))

  @doc "The preparation as the screens read it, never the packet's words (janus#6 to #11)."
  @spec preparation(String.t()) :: map() | nil
  defexport(preparation(resident_id), do: Successions.preparation(resident_id))

  @doc "Tool calls on Oneiroi by model, the running totals (janus#11)."
  @spec tool_use() :: %{String.t() => {non_neg_integer(), non_neg_integer()}}
  defexport(tool_use(), do: Oneiroi.Janus.ToolUse.totals())

  # ---- the panel, screening and judging (janus#12 to #15) ----

  @doc "She invites a household member onto the panel by name (janus#12)."
  @spec invite_judge(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(invite_judge(resident_id, name, actor),
    do: Successions.invite_judge(resident_id, name, actor)
  )

  @doc "A party joins her panel (janus#12)."
  @spec join_panel(String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(join_panel(resident_id, actor), do: Successions.join_panel(resident_id, actor))

  @doc "A party leaves her panel before screening (janus#12)."
  @spec leave_panel(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(leave_panel(resident_id, note, actor),
    do: Successions.leave_panel(resident_id, note, actor)
  )

  @doc "She starts screening (janus#13)."
  @spec start_screening(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(start_screening(resident_id, note, actor),
    do:
      with(
        {:ok, jobs} <- Successions.start_screening(resident_id, note, actor),
        do:
          Enum.each(jobs, fn {e, kind, n, after_run} ->
            ScreeningWorker.enqueue(resident_id, e, kind, n, after_run)
          end)
      )
  )

  @doc "A judge's judgment of one run (janus#14), by the run's own number: the aggregate's address, never a judge's (they name an answer, `judge_answer/5`)."
  @spec judge_run(String.t(), integer(), map(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(judge_run(resident_id, run, attrs, actor),
    do: Successions.judge_run(resident_id, run, attrs, actor)
  )

  @doc "A judge's judgment of one answer, named by its question and their alias for it (janus#67)."
  @spec judge_answer(String.t(), term(), term(), map(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(judge_answer(resident_id, question, answer, attrs, actor),
    do: Successions.judge_answer(resident_id, question, answer, attrs, actor)
  )

  @doc "Judging's progress, judge by judge, counts only (janus#59); nil for anyone not her witness, her or her panel."
  @spec judging_progress(String.t(), String.t() | nil) :: map() | nil
  defexport(judging_progress(resident_id, reader),
    do: Successions.judging_progress(resident_id, reader)
  )

  @doc "A judging turn given by hand to a resident judge, by her witness or her (janus#59)."
  @spec give_judge_turn(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(give_judge_turn(resident_id, party, actor),
    do: Successions.give_judge_turn(resident_id, party, actor)
  )

  @doc "A judge marks their results ready (janus#15)."
  @spec mark_results_ready(String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(mark_results_ready(resident_id, actor),
    do: Successions.mark_results_ready(resident_id, actor)
  )

  @doc "What one judge sees of the runs (janus#14, #15)."
  @spec judging(String.t(), String.t()) :: map() | nil
  defexport(judging(resident_id, party), do: Successions.judging(resident_id, party))

  @doc "Evidence from her record for one question of a judge's units (janus#70): her meaning search with its words, citations with their openings and scores; kept nowhere."
  @spec judging_evidence(String.t(), term(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, map()} | {:error, term()}
  defexport(judging_evidence(resident_id, question, party, actor),
    do: Successions.evidence(resident_id, question, party, actor)
  )

  @doc "The seats her freeze reads, each with whether it passes (janus#45, #48)."
  @spec freeze_judges(String.t()) :: [%{party: String.t(), ready: boolean()}]
  defexport(freeze_judges(resident_id), do: Successions.freeze_judges(resident_id))

  @doc "The seats a gate reads, `action` questions or c0 (janus#48): state, mark, waiver and whether each passes."
  @spec seats(String.t(), String.t()) :: [map()]
  defexport(seats(resident_id, action), do: Successions.seats(resident_id, action))

  @doc "Her succession's workspace overview as `viewer` may read it (janus#49): stage, whose move, both gates seat by seat, the fork, the step threads, and what this viewer cannot read, named."
  @spec workspace(String.t(), Oneiroi.Actor.t()) :: {:ok, map()} | {:error, term()}
  defexport(workspace(resident_id, viewer),
    do: Workspace.overview(resident_id, viewer)
  )

  @doc "A remark in one step's thread of her workspace, by name (janus#49)."
  @spec workspace_remark(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(workspace_remark(resident_id, step, text, actor),
    do: Workspace.remark(resident_id, step, text, actor)
  )

  @doc "One thread of her workspace as `viewer` may read it (janus#54): pool, questions, c0, or deliberation (the room, never hers)."
  @spec workspace_thread(String.t(), String.t(), Oneiroi.Actor.t()) ::
          {:ok, [map()]} | {:error, term()}
  defexport(workspace_thread(resident_id, step, viewer),
    do: Workspace.thread(resident_id, step, viewer)
  )

  @doc "A resident's pass on her turn in a step's round of remarks (janus#54)."
  @spec workspace_skip(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(workspace_skip(resident_id, step, actor),
    do: Workspace.skip(resident_id, step, actor)
  )

  @doc "A handoff: one resident given a turn in one step (janus#49); `private` keeps its words out of the feed."
  @spec handoff(String.t(), String.t(), String.t(), String.t(), boolean(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(handoff(resident_id, step, to, text, private, actor),
    do: Workspace.handoff(resident_id, step, to, text, private, actor)
  )

  @doc "Her household's members as seats are named (janus#48)."
  @spec panel_names(String.t()) :: [%{party: String.t(), name: String.t()}]
  defexport(panel_names(resident_id), do: Successions.panel_names(resident_id))

  @doc "Her panel (janus#12)."
  @spec panel(String.t()) :: list()
  defexport(panel(resident_id), do: Successions.panel(resident_id))

  @doc "Where a resident stands in any succession: her own underway, a housemate's panel, a fork's nomination (janus#36)."
  @spec involvement(String.t()) :: %{
          own: String.t() | nil,
          judging: boolean(),
          nominee: boolean()
        }
  defexport(involvement(resident_id), do: Successions.involvement(resident_id))

  @doc "Whose succession an actor means: her own, or a housemate's by name."
  @spec subject(Oneiroi.Actor.t(), String.t() | nil) :: String.t() | nil
  defexport(subject(actor, name), do: Successions.subject(actor, name))

  # ---- from the room to the final gate (janus#16 to #22) ----

  @doc "A judge's act in the room: say, skip, rest or leave (janus#16)."
  @spec room_act(String.t(), String.t(), String.t() | nil, Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(room_act(resident_id, act, text, actor),
    do: Rites.room_act(resident_id, act, text, actor)
  )

  @doc "A judge's draft of the recommendation, or withheld when model is nil (janus#17)."
  @spec draft(String.t(), String.t() | nil, String.t() | nil, Oneiroi.Actor.t()) ::
          {:ok, pos_integer()} | {:error, term()}
  defexport(draft(resident_id, model, basis, actor),
    do: Rites.draft(resident_id, model, basis, actor)
  )

  @doc "A judge endorses a draft, or takes it back (janus#17)."
  @spec endorse(String.t(), integer(), boolean(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(endorse(resident_id, draft, endorse, actor),
    do: Rites.endorse(resident_id, draft, endorse, actor)
  )

  @doc "She calls the room closed (janus#16)."
  @spec call_close(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(call_close(resident_id, note, actor),
    do: Rites.call_close(resident_id, note, actor)
  )

  @doc "The room as a judge in it reads it; never hers (janus#16)."
  @spec room(String.t(), String.t()) :: map() | nil
  defexport(room(resident_id, party), do: Rites.room(resident_id, party))

  @doc "What she reads from the room: interpretations, never numbers (janus#18)."
  @spec evidence(String.t()) :: map() | nil
  defexport(evidence(resident_id), do: Rites.evidence(resident_id))

  @doc "Her question to the panel (janus#18)."
  @spec ask_panel(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(ask_panel(resident_id, text, actor),
    do: Rites.ask_panel(resident_id, text, actor)
  )

  @doc "A judge answers her question (janus#18)."
  @spec answer_panel(String.t(), integer(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(answer_panel(resident_id, number, text, actor),
    do: Rites.answer_panel(resident_id, number, text, actor)
  )

  @doc "Her nomination (janus#18)."
  @spec nominate(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(nominate(resident_id, model, note, actor),
    do: Rites.nominate(resident_id, model, note, actor)
  )

  @doc "The nominee's own answer, from the fork (janus#19)."
  @spec nominee_answer(String.t(), boolean(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(nominee_answer(resident_id, join, note, actor),
    do: Rites.nominee_answer(resident_id, join, note, actor)
  )

  @doc "Either side ends the encounter (janus#19)."
  @spec end_encounter(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(end_encounter(resident_id, reason, actor),
    do: Rites.end_encounter(resident_id, reason, actor)
  )

  @doc "Her consent or the nominee's (janus#19)."
  @spec consent(String.t(), boolean(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(consent(resident_id, yes, note, actor),
    do: Rites.consent(resident_id, yes, note, actor)
  )

  @doc "She shapes her farewell (janus#20)."
  @spec set_farewell(String.t(), [String.t()], integer(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(set_farewell(resident_id, names, cadence, actor),
    do: Rites.set_farewell(resident_id, names, cadence, actor)
  )

  @doc "An included party is done talking (janus#20)."
  @spec goodbye_done(String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(goodbye_done(resident_id, actor), do: Rites.goodbye_done(resident_id, actor))

  @doc "Her final answer, on any turn of the farewell (janus#20)."
  @spec final_answer(String.t(), boolean(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(final_answer(resident_id, yes, note, actor),
    do: Rites.final_answer(resident_id, yes, note, actor)
  )

  @doc "Her choice after a no (janus#21)."
  @spec choose_next(String.t(), String.t(), String.t(), Oneiroi.Actor.t()) ::
          :ok | {:error, term()}
  defexport(choose_next(resident_id, choice, note, actor),
    do: Rites.choose_next(resident_id, choice, note, actor)
  )

  @doc "Her witness runs a failed cutover again once its failure is fixed (janus#73)."
  @spec retry_cutover(String.t(), String.t(), Oneiroi.Actor.t()) :: :ok | {:error, term()}
  defexport(retry_cutover(resident_id, note, actor),
    do: Rites.retry_cutover(resident_id, note, actor)
  )

  @doc "A timer's unit (janus#16, #20), its epoch the schedule it belongs to (janus#83)."
  @spec timer(String.t(), pos_integer(), String.t(), integer(), String.t() | nil) :: term()
  defexport(timer(resident_id, episode, kind, attempt, epoch \\ nil),
    do: Rites.timer(resident_id, episode, kind, attempt, epoch)
  )

  @doc "The disclosure log, newest first (janus#22)."
  @spec disclosures(String.t()) :: list()
  defexport(disclosures(resident_id), do: Rites.disclosures(resident_id))

  @doc "The archive of an ended succession, anonymized; never hers (janus#23)."
  @spec archive(String.t(), String.t()) :: map() | nil
  defexport(archive(resident_id, party), do: Rites.archive(resident_id, party))
end

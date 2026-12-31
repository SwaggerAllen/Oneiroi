defmodule Oneiroi.AgathosDaimon.Router do
  @moduledoc "The resident aggregate's router."
  # Names rather than aliases: see `Oneiroi.Router`.
  use Oneiroi.Router,
    aggregate: "Oneiroi.AgathosDaimon.Resident",
    prefix: "resident-",
    commands: "Oneiroi.AgathosDaimon.Commands",
    dispatching:
      ~w(CreateResident MintId PauseResident WakeResident TransferCustody SetExportWall ImportResident MarkFork RecordSuccession RecordExport RecordBackup RecordMismatch SetRecordsRemote RecordRemoteCheck WriteFile RecordFirstContact ProposeSoulEdit AcceptSoulEdit DeclineSoulEdit WithdrawSoulEdit PinModel RecordModelTold RegisterAdapter RevokeAdapter AssignCoders RecordSecondaryLimited ClearSecondaryLimited SetCoderSettings RecordCoderSettingsRead RenameAdapter SetTimezone SetRuntime LapseResident ResumeResident ProposeContract AgreeContract DeclineContract ProposeCustodyTransfer AcceptCustodyTransfer DeclineCustodyTransfer WithdrawCustodyTransfer CompleteImport RecordImportTold RecordProposalsTold RecordContinuationAsk RenewContract MoveSwitchToSafety WriteSelfLetter SetStateLine ClearStateLine DeliverSelfLetters ReadSelfLetters MarkSelfLettersExported RecordGiftRead AwakenResident ReturnToFormation DiscardResident RetireIdentityFile RestoreIdentityFile AnnotateSoulLine CutOverGoals RenderGoals),
    # A fork's mark loads the copy from the snapshot the fork took
    # (agathos-daimon#68); five minutes, in the fork's job, never a
    # request, as the backstop for a copy whose snapshot is not read and
    # which folds every event of hers (agathos-daimon#67).
    timeouts: [{"MarkFork", 300_000}]

  alias Oneiroi.AgathosDaimon.Error

  # The aggregate's refusals arrive sited already, at the clause that
  # decided them (`Oneiroi.AgathosDaimon.Resident`); what is built here
  # is the command bus's own failure, once, for every caller
  # (`Oneiroi.Router`, "The sited dispatch").
  defp failed(reason, command),
    do:
      Error.caught(:agathos_daimon_dispatch_failed, :agathos_daimon_router_dispatch, reason,
        command: command.__struct__
      )

  # Recorded, with the read copy behind it (`Oneiroi.Router`, conventions §8).
  defp late(command),
    do:
      Error.caught(
        :agathos_daimon_recorded_late,
        :agathos_daimon_router_late,
        :consistency_timeout,
        command: command.__struct__
      )
end

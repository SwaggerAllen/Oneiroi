defmodule Oneiroi.AgathosDaimon.Projectors.Residents do
  @moduledoc """
  Folds the resident stream into `agathos_daimon_resident`.

  A replayed stream (a rebuild, spec §6.10) carries `imported` in every
  replayed event's metadata, and two things differ for it. The slug is
  the source's slug suffixed with the first eight hex digits of the new
  id, because the source may still be in this store (the platform cannot
  tell a move from a copy, spec §6.2) and slugs are platform-wide; the
  suffix is derived from the log alone, so a re-projection lands on the
  same slug. And the source's own backup bookkeeping (its remote, its
  export and backup marks) is history rather than this resident's state:
  the rebuilt resident has no remote until its witness sets one, or the
  nightly job would push a copy to the source's repository.

  One projection, one subscription and one transaction an event, its
  folds split by concern as the aggregate's clauses are
  (agathos-daimon#66): each event below names the part that builds its
  rows, `Residents.Lifecycle`, `Runtime`, `Contract`, `Transfer`,
  `Files`, `Soul`, `Letters` or `Records`, with `Residents.Rows` the
  leaf they share. The event list stays here because each `fold` is one
  of the library's `handle/2` clauses: an event no clause names is never
  this projection's, and a catch-all would write a version row for every
  event in the store.
  """
  use Oneiroi.Projection, name: "agathos_daimon_residents"

  alias Oneiroi.AgathosDaimon.Events
  alias Oneiroi.AgathosDaimon.Projectors.Residents.Contract
  alias Oneiroi.AgathosDaimon.Projectors.Residents.Files
  alias Oneiroi.AgathosDaimon.Projectors.Residents.Letters
  alias Oneiroi.AgathosDaimon.Projectors.Residents.Lifecycle
  alias Oneiroi.AgathosDaimon.Projectors.Residents.Records
  alias Oneiroi.AgathosDaimon.Projectors.Residents.Runtime
  alias Oneiroi.AgathosDaimon.Projectors.Residents.Soul
  alias Oneiroi.AgathosDaimon.Projectors.Residents.Transfer

  # ---- the registry row's life ----

  fold(%Events.ResidentCreated{} = e, m, &Lifecycle.fold(&1, e, m))
  fold(%Events.FixtureDeclared{} = e, m, &Lifecycle.fold(&1, e, m))
  fold(%Events.FormationBegun{} = e, m, &Lifecycle.fold(&1, e, m))
  fold(%Events.ReturnedToFormation{} = e, m, &Lifecycle.fold(&1, e, m))
  fold(%Events.ResidentDiscarded{} = e, m, &Lifecycle.fold(&1, e, m))
  fold(%Events.ResidentAwakened{} = e, m, &Lifecycle.fold(&1, e, m))
  fold(%Events.ResidentPaused{} = e, m, &Lifecycle.fold(&1, e, m))
  fold(%Events.ResidentWoken{} = e, m, &Lifecycle.fold(&1, e, m))
  fold(%Events.ResidentLapsed{} = e, m, &Lifecycle.fold(&1, e, m))
  fold(%Events.ResidentResumed{} = e, m, &Lifecycle.fold(&1, e, m))
  fold(%Events.ForkMarked{} = e, m, &Lifecycle.fold(&1, e, m))
  fold(%Events.Imported{} = e, m, &Lifecycle.fold(&1, e, m))
  fold(%Events.ImportCompleted{} = e, m, &Lifecycle.fold(&1, e, m))
  fold(%Events.RecordsTranslated{} = e, m, &Lifecycle.fold(&1, e, m))
  fold(%Events.ProposalsTold{} = e, m, &Lifecycle.fold(&1, e, m))
  fold(%Events.ImportTold{} = e, m, &Lifecycle.fold(&1, e, m))
  fold(%Events.IdMinted{} = e, m, &Lifecycle.fold(&1, e, m))

  # ---- custody ----

  fold(%Events.CustodyTransferred{} = e, m, &Transfer.fold(&1, e, m))
  fold(%Events.CustodyTransferProposed{} = e, m, &Transfer.fold(&1, e, m))
  fold(%Events.CustodyTransferDeclined{} = e, m, &Transfer.fold(&1, e, m))
  fold(%Events.CustodyTransferWithdrawn{} = e, m, &Transfer.fold(&1, e, m))
  fold(%Events.ExportWallSet{} = e, m, &Transfer.fold(&1, e, m))

  # ---- the dyad contract ----

  fold(%Events.DyadContractProposed{} = e, m, &Contract.fold(&1, e, m))
  fold(%Events.DyadContractAgreed{} = e, m, &Contract.fold(&1, e, m))
  fold(%Events.SwitchMovedToSafety{} = e, m, &Contract.fold(&1, e, m))
  fold(%Events.DyadContractDeclined{} = e, m, &Contract.fold(&1, e, m))
  fold(%Events.DyadContractRenewed{} = e, m, &Contract.fold(&1, e, m))

  # ---- the records bookkeeping ----

  fold(%Events.ExportWritten{} = e, m, &Records.fold(&1, e, m))
  fold(%Events.BackupCommitted{} = e, m, &Records.fold(&1, e, m))
  fold(%Events.RecordsRemoteSet{} = e, m, &Records.fold(&1, e, m))
  fold(%Events.RecordsRemoteChecked{} = e, m, &Records.fold(&1, e, m))
  fold(%Events.RootMismatchDetected{} = e, m, &Records.fold(&1, e, m))

  # ---- what she runs on ----

  fold(%Events.ModelPinChanged{} = e, m, &Runtime.fold(&1, e, m))
  fold(%Events.ModelChangeTold{} = e, m, &Runtime.fold(&1, e, m))
  fold(%Events.TimezoneSet{} = e, m, &Runtime.fold(&1, e, m))
  fold(%Events.RuntimeSet{} = e, m, &Runtime.fold(&1, e, m))
  fold(%Events.AdapterRegistered{} = e, m, &Runtime.fold(&1, e, m))
  fold(%Events.AdapterRevoked{} = e, m, &Runtime.fold(&1, e, m))
  fold(%Events.AdapterRenamed{} = e, m, &Runtime.fold(&1, e, m))
  fold(%Events.CodersAssigned{} = e, m, &Runtime.fold(&1, e, m))
  fold(%Events.SecondaryLimited{} = e, m, &Runtime.fold(&1, e, m))
  fold(%Events.CoderSettingsSet{} = e, m, &Runtime.fold(&1, e, m))
  fold(%Events.CoderSettingsRead{} = e, m, &Runtime.fold(&1, e, m))
  fold(%Events.SecondaryLimitCleared{} = e, m, &Runtime.fold(&1, e, m))

  # ---- the identity files ----

  fold(%Events.IdentityFileRetired{} = e, m, &Files.fold(&1, e, m))
  fold(%Events.IdentityFileRestored{} = e, m, &Files.fold(&1, e, m))
  fold(%Events.SeedFileWritten{} = e, m, &Files.fold(&1, e, m))
  fold(%Events.FirstContact{} = e, m, &Files.fold(&1, e, m))
  fold(%Events.SoulEditProposed{} = e, m, &Files.fold(&1, e, m))
  fold(%Events.SoulEditAccepted{} = e, m, &Files.fold(&1, e, m))
  fold(%Events.SoulEditDeclined{} = e, m, &Files.fold(&1, e, m))
  fold(%Events.SoulEditWithdrawn{} = e, m, &Files.fold(&1, e, m))
  fold(%Events.SoulEditApplied{} = e, m, &Files.fold(&1, e, m))
  fold(%Events.SoulEditClosed{} = e, m, &Files.fold(&1, e, m))
  fold(%Events.GoalsCutOver{} = e, m, &Files.fold(&1, e, m))
  fold(%Events.GoalsRendered{} = e, m, &Files.fold(&1, e, m))
  fold(%Events.GiftReadGiven{} = e, m, &Files.fold(&1, e, m))

  # ---- the soul lines ----

  fold(%Events.SoulLineWritten{} = e, m, &Soul.fold(&1, e, m))
  fold(%Events.SoulLineReworded{} = e, m, &Soul.fold(&1, e, m))
  fold(%Events.SoulLineRetired{} = e, m, &Soul.fold(&1, e, m))
  fold(%Events.SoulLineAnnotated{} = e, m, &Soul.fold(&1, e, m))
  fold(%Events.SoulLinesOrdered{} = e, m, &Soul.fold(&1, e, m))

  # ---- the state store and the self-conversation ----

  fold(%Events.StateLineSet{} = e, m, &Letters.fold(&1, e, m))
  fold(%Events.StateLineCleared{} = e, m, &Letters.fold(&1, e, m))
  fold(%Events.SelfLetterWritten{} = e, m, &Letters.fold(&1, e, m))
  fold(%Events.SelfLettersDelivered{} = e, m, &Letters.fold(&1, e, m))
  fold(%Events.SelfLettersRead{} = e, m, &Letters.fold(&1, e, m))
  fold(%Events.SelfLettersExported{} = e, m, &Letters.fold(&1, e, m))
end

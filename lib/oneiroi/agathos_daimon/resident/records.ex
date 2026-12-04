defmodule Oneiroi.AgathosDaimon.Resident.Records do
  @moduledoc """
  The records bookkeeping on her stream, a part of the resident aggregate
  (`Oneiroi.AgathosDaimon.Resident`, agathos-daimon#65): the export's and
  the backup's marks, a root that did not match (sima-qian#10), and the
  backup remote and what its host last said of it (sima-qian#65).

  Writes `exported_through`, `last_backup`, `remote` and `remote_check`.
  """

  alias Oneiroi.AgathosDaimon.Commands
  alias Oneiroi.AgathosDaimon.Events

  @doc "The commands this part decides."
  @spec handles() :: [module()]
  def handles,
    do: [
      Commands.RecordExport,
      Commands.RecordBackup,
      Commands.RecordMismatch,
      Commands.RecordRemoteCheck,
      Commands.SetRecordsRemote
    ]

  @doc "The events this part folds."
  @spec folds() :: [module()]
  def folds,
    do: [
      Events.ExportWritten,
      Events.BackupCommitted,
      Events.RootMismatchDetected,
      Events.RecordsRemoteSet,
      Events.RecordsRemoteChecked
    ]

  # ---- execute ----

  def execute(%{}, %Commands.RecordExport{} = c),
    do: %Events.ExportWritten{
      actor: c.actor,
      at: c.at,
      id: c.id,
      through: c.through,
      files: c.files
    }

  def execute(%{}, %Commands.RecordBackup{} = c),
    do: %Events.BackupCommitted{
      actor: c.actor,
      at: c.at,
      id: c.id,
      sequence: c.sequence,
      root: c.root,
      commit: c.commit,
      lines: c.lines,
      digest: c.digest
    }

  def execute(%{}, %Commands.RecordMismatch{} = c),
    do: %Events.RootMismatchDetected{
      actor: c.actor,
      at: c.at,
      id: c.id,
      expected_root: c.expected_root,
      actual_root: c.actual_root,
      commit: c.commit
    }

  # Recorded only when it changed (sima-qian#65): a nightly check that
  # finds the same answer is no event.
  def execute(%{remote_check: same}, %Commands.RecordRemoteCheck{} = c)
      when same == {c.visibility, c.push},
      do: []

  def execute(%{}, %Commands.RecordRemoteCheck{} = c),
    do: %Events.RecordsRemoteChecked{
      actor: c.actor,
      at: c.at,
      id: c.id,
      visibility: c.visibility,
      push: c.push
    }

  def execute(%{}, %Commands.SetRecordsRemote{} = c),
    do: %Events.RecordsRemoteSet{
      actor: c.actor,
      at: c.at,
      id: c.id,
      url: c.url,
      token_ciphertext: c.token_ciphertext
    }

  # ---- apply ----

  def apply(%{} = r, %Events.ExportWritten{} = e),
    do: %{r | exported_through: e.through}

  def apply(%{} = r, %Events.BackupCommitted{} = e),
    do: %{r | last_backup: %{sequence: e.sequence, root: e.root, commit: e.commit}}

  def apply(%{} = r, %Events.RootMismatchDetected{}), do: r

  def apply(%{} = r, %Events.RecordsRemoteSet{} = e),
    do: %{r | remote: e.url, remote_check: nil}

  def apply(%{} = r, %Events.RecordsRemoteChecked{} = e),
    do: %{r | remote_check: {e.visibility, e.push}}
end

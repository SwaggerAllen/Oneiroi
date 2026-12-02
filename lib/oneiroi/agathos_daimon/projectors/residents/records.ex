defmodule Oneiroi.AgathosDaimon.Projectors.Residents.Records do
  @moduledoc """
  The records bookkeeping on the registry row, a part of the residents
  projection (`Oneiroi.AgathosDaimon.Projectors.Residents`,
  agathos-daimon#66): the export's and the backup's marks, the backup
  remote and what its host last said (sima-qian#65), and a root that did
  not match (sima-qian#10).

  A replay's own bookkeeping is history rather than the rebuilt
  resident's state: its export and backup marks and its remote are not
  folded, or the nightly job would push a copy to the source's
  repository.
  """

  alias Ecto.Multi
  alias Oneiroi.AgathosDaimon.Events
  alias Oneiroi.AgathosDaimon.Projectors.Residents.Rows

  @doc "The event's rows, added to the projection's multi."
  @spec fold(Multi.t(), struct(), map()) :: Multi.t()
  def fold(multi, event, metadata)

  def fold(multi, %Events.ExportWritten{} = e, metadata) do
    if Rows.imported?(metadata),
      do: multi,
      else: Rows.set(multi, e.id, exported_through: e.through)
  end

  def fold(multi, %Events.BackupCommitted{} = e, metadata) do
    if Rows.imported?(metadata),
      do: multi,
      else:
        Rows.set(multi, e.id,
          last_backup_sequence: e.sequence,
          last_backup_root: e.root,
          last_backup_commit: e.commit,
          last_backup_at: e.at,
          root_mismatched_at: nil
        )
  end

  def fold(multi, %Events.RecordsRemoteSet{} = e, metadata) do
    if Rows.imported?(metadata),
      do: multi,
      else:
        Rows.set(multi, e.id,
          remote_url: e.url,
          remote_token: Base.decode64!(e.token_ciphertext),
          remote_visibility: nil,
          remote_push: nil,
          remote_checked_at: nil
        )
  end

  def fold(multi, %Events.RecordsRemoteChecked{} = e, _metadata) do
    Rows.set(multi, e.id,
      remote_visibility: e.visibility,
      remote_push: e.push,
      remote_checked_at: e.at
    )
  end

  # The attestation's last word on the row (sima-qian#10): set on a
  # mismatch, cleared by the next backup, read by the built-in audit.
  def fold(multi, %Events.RootMismatchDetected{} = e, _metadata),
    do: Rows.set(multi, e.id, root_mismatched_at: e.at)
end

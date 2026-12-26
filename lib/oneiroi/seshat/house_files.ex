defmodule Oneiroi.Seshat.HouseFiles do
  @moduledoc """
  A house's or a succession workspace's files as events (seshat#162,
  #163), on the space's own stream, `house-files-<space_kind>-<space_id>`:
  each commit the house's code lands is one `HouseFileWritten` a file it
  writes, one `HouseFileRemoved` a file it deletes, then its
  `HouseCommitRecorded`; the space's one-time import is one
  `HouseFileWritten` a file at the head, then its `HouseImported`.

  The aggregate numbers the space's commits densely from 1 (`seq`), the
  same on every event of one commit. It takes a commit's sha once, so a
  re-dispatch of a commit already recorded records nothing twice, and a
  space's import once, ever; each refusal names its check. A removed
  space (sima-qian#77 as seshat#162 amends it) records nothing more.

  The import's sha may be a commit already recorded (a write landing
  just before the import, its head): the import is still taken, and its
  close removes what it did not write (seshat#163).

  The head never moves back (seshat#162). The aggregate holds the
  space's head (the last commit it moved the head to, or the import's
  sha) and rules on each commit: `head: true` when its `parent` is that
  head, or the space has no head yet; else `head: false`, a late record
  (a re-dispatch after a later commit was recorded, or a job queued
  without its parent), whose files are still recorded and whose head is
  left where it is.
  """

  alias Oneiroi.Seshat.Commands
  alias Oneiroi.Seshat.Error
  alias Oneiroi.Seshat.Events

  defstruct id: nil, seq: 0, shas: MapSet.new(), head: nil, imported: false, removed: false

  def execute(%__MODULE__{removed: true}, %Commands.RemoveHouseSpace{}), do: []

  def execute(%__MODULE__{removed: true}, _command),
    do: {:error, Error.new(:seshat_house_files_removed, :seshat_house_files_space_removed)}

  def execute(%__MODULE__{} = s, %Commands.RecordHouseCommit{} = c) do
    if MapSet.member?(s.shas, c.sha) do
      {:error,
       Error.new(:seshat_house_commit_recorded, :seshat_house_files_repeated_sha, sha: c.sha)}
    else
      seq = s.seq + 1
      files = Enum.map(c.changes, &file_event(&1, c, seq))

      files ++
        [
          %Events.HouseCommitRecorded{
            actor: c.actor,
            at: c.at,
            id: c.id,
            space_kind: c.space_kind,
            space_id: c.space_id,
            seq: seq,
            sha: c.sha,
            paths: c.paths,
            message: c.message,
            parent: c.parent,
            head: s.head == nil or c.parent == s.head
          }
        ]
    end
  end

  def execute(%__MODULE__{imported: true}, %Commands.ImportHouse{}),
    do: {:error, Error.new(:seshat_house_imported, :seshat_house_files_second_import)}

  def execute(%__MODULE__{} = s, %Commands.ImportHouse{} = c) do
    seq = s.seq + 1
    files = Enum.map(c.files, &file_event(Map.put(&1, "op", "write"), c, seq))

    files ++
      [
        %Events.HouseImported{
          actor: c.actor,
          at: c.at,
          id: c.id,
          space_kind: c.space_kind,
          space_id: c.space_id,
          seq: seq,
          sha: c.sha,
          files: length(files)
        }
      ]
  end

  def execute(%__MODULE__{}, %Commands.RefoldHouseUnits{} = c),
    do: %Events.HouseUnitsRefolded{
      actor: c.actor,
      at: c.at,
      id: c.id,
      space_kind: c.space_kind,
      space_id: c.space_id
    }

  def execute(%__MODULE__{}, %Commands.RemoveHouseSpace{} = c),
    do: %Events.HouseSpaceRemoved{
      actor: c.actor,
      at: c.at,
      id: c.id,
      space_kind: c.space_kind,
      space_id: c.space_id
    }

  defp file_event(%{"op" => "write"} = f, c, seq),
    do: %Events.HouseFileWritten{
      actor: c.actor,
      at: c.at,
      id: c.id,
      space_kind: c.space_kind,
      space_id: c.space_id,
      seq: seq,
      sha: c.sha,
      path: f["path"],
      blob_sha: f["blob_sha"],
      text: f["text"],
      # A commit's file was last changed by that commit; the import names
      # each shelf document's own last commit (seshat#83's draft).
      last_commit: f["last_commit"] || c.sha
    }

  defp file_event(%{"op" => "remove"} = f, c, seq),
    do: %Events.HouseFileRemoved{
      actor: c.actor,
      at: c.at,
      id: c.id,
      space_kind: c.space_kind,
      space_id: c.space_id,
      seq: seq,
      sha: c.sha,
      path: f["path"]
    }

  def apply(%__MODULE__{} = s, %Events.HouseFileWritten{} = e), do: %{s | id: e.id}
  def apply(%__MODULE__{} = s, %Events.HouseFileRemoved{} = e), do: %{s | id: e.id}

  def apply(%__MODULE__{} = s, %Events.HouseCommitRecorded{} = e),
    do: %{
      s
      | id: e.id,
        seq: e.seq,
        shas: MapSet.put(s.shas, e.sha),
        head: if(e.head == true, do: e.sha, else: s.head)
    }

  # An empty repository's import names no head.
  def apply(%__MODULE__{} = s, %Events.HouseImported{} = e),
    do: %{
      s
      | id: e.id,
        seq: e.seq,
        shas: MapSet.put(s.shas, e.sha),
        head: e.sha || s.head,
        imported: true
    }

  def apply(%__MODULE__{} = s, %Events.HouseUnitsRefolded{} = e), do: %{s | id: e.id}

  def apply(%__MODULE__{} = s, %Events.HouseSpaceRemoved{} = e),
    do: %{s | id: e.id, removed: true}
end

# The aggregate's snapshot (seshat#162), through Commanded's JSON
# serializer, which decodes every key it meets as an atom: the shas go as
# a list, never a map keyed by them.
defimpl Jason.Encoder, for: Oneiroi.Seshat.HouseFiles do
  def encode(s, opts) do
    Jason.Encode.map(
      %{
        id: s.id,
        seq: s.seq,
        shas: s.shas |> MapSet.to_list() |> Enum.sort(),
        head: s.head,
        imported: s.imported,
        removed: s.removed
      },
      opts
    )
  end
end

defimpl Commanded.Serialization.JsonDecoder, for: Oneiroi.Seshat.HouseFiles do
  # Arrives as `struct(HouseFiles, decoded)`: the shas still the list the
  # encoder wrote.
  def decode(s), do: %{s | shas: MapSet.new(s.shas || []), seq: s.seq || 0}
end

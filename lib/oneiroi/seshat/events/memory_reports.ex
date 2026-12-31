# The memory door's events (seshat#134 to #141), under the library's
# `Events` namespace so the events census sees them; the file is theirs
# alone. One stream a resident, `memory-reports-<resident_id>`.

defmodule Oneiroi.Seshat.Events.MemoryFiled do
  @moduledoc """
  One filing through the memory door (seshat#134): a correction or a
  not-found, numbered on the resident's stream, its private part and the
  platform report it was sent as.

  A correction (#135 to #139): `subject` (the record as the library names
  it), `record_kind`, `how` it landed (`in_place`, `annotation` or
  `revision`), `base` (the version it read) and `version` (the one it made,
  for an in-place correction), the exact `old` words and the `new`, its
  `reason` and `other`, and `notice_to`, the other party its one notice is
  for (`witness` or `resident`). An accepted proposal carries its
  `proposal` number and its `proposer`.

  A not-found (#140): `what` she looked for, `looked` (each place a
  `%{"cited" => citation}`, a splat's run as `%{"cited" => the line it
  reads as, "run" => %{"turn", "number", "expression"}}`
  (seshat/memory_reports#3), or a `%{"named" => her words}`), and `found`,
  where it turned up; no notice.

  Both: `account`, the filer's short account, and `report`, the platform
  report exactly as it was sent (gaia#67, #68). `key` is the filing's
  fingerprint: the same filing again records nothing (#139).
  """
  use Oneiroi.Event,
    version: 2,
    added: [:effect],
    fields: [
      :id,
      :number,
      :effect,
      :key,
      :kind,
      :subject,
      :record_kind,
      :how,
      :base,
      :version,
      :old,
      :new,
      :reason,
      :other,
      :account,
      :what,
      :looked,
      :found,
      :report,
      :notice_to,
      :proposal,
      :proposer
    ]
end

defmodule Oneiroi.Seshat.Events.MemoryCorrectionProposed do
  @moduledoc """
  The witness's correction of a document or record of hers (seshat#137):
  a proposal, numbered on her stream, naming its base and words, its
  reason and his account for the platform report. It lands only on her
  acceptance (a `MemoryFiled` naming it); declined, nothing lands.
  """
  use Oneiroi.Event,
    version: 1,
    fields: [
      :id,
      :number,
      :subject,
      :record_kind,
      :how,
      :base,
      :old,
      :new,
      :reason,
      :other,
      :account
    ]
end

defmodule Oneiroi.Seshat.Events.MemoryProposalDeclined do
  @moduledoc "Her decline of his correction (seshat#137), with her note: nothing lands, nothing is sent and no notice is made."
  use Oneiroi.Event, version: 1, fields: [:id, :number], decision: true
end

defmodule Oneiroi.Seshat.Events.MemoryNoticeOpened do
  @moduledoc """
  A notice opened by its recipient (seshat#139): `notice` is
  `filing:<n>` or `write:<n>`. Nothing else marks one read: not its
  delivery, a push, a bell, a digest, a restart, a retry or its sender.
  """
  use Oneiroi.Event, version: 1, fields: [:id, :notice, :by]
end

defmodule Oneiroi.Seshat.Events.WitnessWriteNoticed do
  @moduledoc """
  A write of the witness's to a document of hers (seshat#137): a write
  and not a correction, told to her by a durable notice, numbered on her
  stream, keyed by the path and the hash it wrote so one write is one
  notice.
  """
  use Oneiroi.Event, version: 1, fields: [:id, :number, :path, :hash]
end

defmodule Oneiroi.Seshat.Events.MemoryEffectMoved do
  @moduledoc "One landed move, including a found addition, on the original filing (seshat#186)."
  use Oneiroi.Event, version: 1, fields: [:id, :number, :move, :request, :effect]
end

defmodule Oneiroi.Seshat.Events.MemoryConsentChanged do
  @moduledoc "A filing's consent, withdrawal, ask or no (seshat/memory_reports#8 to #10). Only a grant holds the previewed words."
  use Oneiroi.Event,
    version: 2,
    added: [:showing_before],
    decision: true,
    fields: [
      :id,
      :number,
      :decision,
      :owner,
      :revision,
      :body,
      :request,
      :showing_before,
      :showing
    ]
end

defmodule Oneiroi.Seshat.Commands do
  @moduledoc "The library aggregate's commands; `id` is the resident's id."

  defmodule WriteDocument do
    # `note` (seshat#54): what the writer said of this version, or nil;
    # the provenance (seshat#100): the writing turn and its ledger, or nil.
    use Oneiroi.Command,
      fields: [
        :id,
        :path,
        :kind,
        :hash,
        :bytes,
        :note,
        :session_key,
        :turn_ref,
        :ledger,
        :composed_for,
        :source,
        :edit
      ]
  end

  defmodule ClassifyDocument do
    use Oneiroi.Command, decision: true, fields: [:id, :path, :person, :domain]
  end

  defmodule ProposeClassification do
    # The witness's proposal of a classification (seshat#103): hers to answer.
    use Oneiroi.Command, decision: true, fields: [:id, :path, :person, :domain]
  end

  defmodule AnswerClassification do
    # Her answer to his proposal (seshat#103): `accept` true classifies it.
    use Oneiroi.Command, decision: true, fields: [:id, :path, :accept]
  end

  defmodule MoveDocument do
    # Seshat #39: a document taken from one path, and so one kind, to
    # another, its bytes unchanged (`hash` is what they hash to).
    use Oneiroi.Command, fields: [:id, :from, :to, :from_kind, :to_kind, :hash]
  end

  defmodule RemoveDocument do
    # Seshat #33: a removable kind's document taken out of the library.
    use Oneiroi.Command, fields: [:id, :path, :kind]
  end

  defmodule AdoptDocument do
    # `provenance` is the originals import's (seshat#28), nil otherwise.
    use Oneiroi.Command, fields: [:id, :path, :kind, :hash, :bytes, :provenance]
  end

  defmodule PublishDocument do
    # `commit_path`: where `commit` holds the document, when a move has
    # taken it to `path` since (seshat/library#20); nil, `path`.
    use Oneiroi.Command, fields: [:id, :path, :commit, :commit_path, :note]
  end

  defmodule UnpublishDocument do
    # `lineage`: the document's, when `path` holds it no longer (a path
    # it moved from or was removed from, seshat/library#21).
    use Oneiroi.Command, fields: [:id, :path, :lineage, :note]
  end

  defmodule PublishPiece do
    use Oneiroi.Command, fields: [:id, :path, :url]
  end

  defmodule ArchiveDocument do
    use Oneiroi.Command,
      fields: [
        :id,
        :path,
        :to,
        :why,
        :archived_hash,
        :archived_bytes,
        :tombstone_hash,
        :tombstone_bytes
      ]
  end

  defmodule RegisterKeepsake do
    use Oneiroi.Command, fields: [:id, :path]
  end

  defmodule NoteKeepsake do
    use Oneiroi.Command, fields: [:id, :path, :note]
  end

  defmodule OpenDiscussion do
    use Oneiroi.Command, fields: [:id, :path, :session_key]
  end

  # The oracle (brain#49, seshat#34): questions dispatched together,
  # each numbered from the library's oracle sequence; `questions` are
  # `%{question, sources}`, `session_key` the conversation that asked.
  defmodule DispatchOracle do
    use Oneiroi.Command, fields: [:id, :questions, :session_key]
  end

  defmodule AnswerOracle do
    use Oneiroi.Command, fields: [:id, :number, :path, :confidence, :read, :used]
  end

  defmodule FailOracle do
    use Oneiroi.Command, fields: [:id, :number, :reason]
  end

  # Research (seshat#38): a question for the reader's research pass,
  # with the pages to start from; numbered from the library's research
  # sequence; `session_key` is the conversation told when it lands.
  defmodule AskResearch do
    use Oneiroi.Command, fields: [:id, :question, :urls, :session_key, :ledger]
  end

  defmodule AnswerResearch do
    use Oneiroi.Command, fields: [:id, :number, :path, :sources]
  end

  defmodule FailResearch do
    use Oneiroi.Command, fields: [:id, :number, :reason]
  end

  # External sources (seshat#46): a web page or a repository's document,
  # commissioned by either party, fetched by the reader on demand.
  defmodule CommissionExternal do
    use Oneiroi.Command, fields: [:id, :kind, :key, :url, :ref, :session_key]
  end

  defmodule AskExternalFetch do
    use Oneiroi.Command, fields: [:id, :number, :session_key]
  end

  defmodule RecordExternalFetch do
    use Oneiroi.Command, fields: [:id, :number, :path, :title, :content_hash, :commit, :bytes]
  end

  defmodule FailExternalFetch do
    use Oneiroi.Command, fields: [:id, :number, :reason]
  end

  # A book imported (seshat#98): its slug, facts and chapters' units.
  defmodule ImportBook do
    use Oneiroi.Command,
      fields: [:id, :slug, :title, :author, :identifier, :rights, :caveat, :units, :titles]
  end

  # A chapter read with book_read, or peeked at by its path (seshat#98).
  defmodule ReadBookUnit do
    use Oneiroi.Command, fields: [:id, :slug, :unit, :mode, :advance, :via]
  end

  # A chapter she read marked unread again (seshat#127).
  defmodule UnreadBookUnit do
    use Oneiroi.Command, fields: [:id, :slug, :unit, :via]
  end

  defmodule AskDigest do
    # Seshat #40: a digest of the reader's streams since `since`.
    use Oneiroi.Command, fields: [:id, :session_key, :since]
  end

  defmodule AnswerDigest do
    use Oneiroi.Command, fields: [:id, :number, :path, :items]
  end

  defmodule FailDigest do
    use Oneiroi.Command, fields: [:id, :number, :reason]
  end

  # A writing piece's review (seshat#42), on `pieces-<resident_id>`.
  defmodule ReviewPiece do
    use Oneiroi.Command, fields: [:id, :path, :decision, :note, :hash]
  end

  defmodule FailPieceDraft do
    use Oneiroi.Command, fields: [:id, :path, :decided_at, :reason]
  end

  defmodule DraftPiece do
    use Oneiroi.Command, fields: [:id, :path, :draft_url]
  end

  # A resident's own kinds and the system kinds' gates (seshat#51), on
  # `kinds-<resident_id>`.
  defmodule DefineKind do
    use Oneiroi.Command, fields: [:id, :kind, :descriptor, :note]
  end

  defmodule ProposeKindGate do
    use Oneiroi.Command, fields: [:id, :kind, :approvable, :note]
  end

  defmodule AnswerKindGate do
    use Oneiroi.Command, fields: [:id, :number, :agree, :note]
  end

  defmodule ProposeTheme do
    # seshat#56: her three seeds, checked before they get here.
    use Oneiroi.Command, fields: [:id, :ground, :resident, :witness], decision: true
  end

  defmodule AnswerTheme do
    # seshat#56: the witness accepts or declines her proposal, with a note.
    use Oneiroi.Command, fields: [:id, :number, :agree], decision: true
  end

  # A house thread's reacts (seshat#160), on `household-reacts-<household_id>`;
  # `id` is the household.
  defmodule ReactInHouse do
    use Oneiroi.Command,
      fields: [:id, :thread, :thread_title, :post, :post_by_id, :glyph, :by_name]
  end

  defmodule TellHouseReacts do
    use Oneiroi.Command, fields: [:id, :author_id, :through, :session_key]
  end

  # A house's or a succession workspace's files (seshat#162, #163), on
  # `house-files-<space_kind>-<space_id>`; `id` is `<space_kind>-<space_id>`.

  defmodule RecordHouseCommit do
    # A commit that landed, recorded: `changes` one map a file, string
    # keyed as a job's args are, `%{"op" => "write", "path", "text",
    # "blob_sha"}` or `%{"op" => "remove", "path"}`; `paths` every path
    # the commit changed; `parent` the head it was written on, as the
    # space's rows had it (nil: none, or a re-record job queued before it
    # was carried).
    use Oneiroi.Command,
      fields: [:id, :space_kind, :space_id, :sha, :message, :changes, :paths, :parent]
  end

  defmodule ImportHouse do
    # A space's one-time import (seshat#163): `files` every file at the
    # head `sha`, each `%{"path", "text", "blob_sha"}`.
    use Oneiroi.Command, fields: [:id, :space_kind, :space_id, :sha, :files]
  end

  defmodule RecordNounHistory do
    # Her noun history's entries from `from`, as `NounHistoryWritten` (seshat/library#2).
    use Oneiroi.Command, fields: [:id, :from, :rows, :total, :blob_sha]
  end

  defmodule RefoldHouseUnits do
    # A space's units folded again from its rows (seshat/household#5).
    use Oneiroi.Command, fields: [:id, :space_kind, :space_id]
  end

  defmodule RemoveHouseSpace do
    # A removed succession workspace's rows dropped (sima-qian#77 as
    # seshat#162 amends it); its repository is kept.
    use Oneiroi.Command, fields: [:id, :space_kind, :space_id]
  end
end

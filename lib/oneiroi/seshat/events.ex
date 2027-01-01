defmodule Oneiroi.Seshat.Events do
  @moduledoc """
  The library stream's events (spec §3.1, §6.5):
  `library-<resident_id>`, one per resident. The file is the record and
  lives in the repository; the event is its provenance: that it was
  written through the flow or adopted from outside it, its hash and its
  size, by whom, never its content.

  The household's own streams are below it: the reacts ledger
  (seshat#160) and the house's files (seshat#162), whose events carry
  the files' text, a file an event.
  """

  defmodule DocumentWritten do
    # Version 2 adds `note` (seshat#54): what the writer said of this
    # version, a restore's "restored from" among them, shown in the
    # document's versions; nil on every version 1 write, which the
    # identity upcaster leaves as the struct's default. Version 3 adds
    # the writing turn's provenance (seshat#100, kumbukumbu#83):
    # `session_key`, `turn_ref` and `ledger`, the turn's inputs by id,
    # ref, turn and labels, never their words; nil on every earlier
    # write and on a write no turn made, which leaves its words unproven;
    # `composed_for`, the audience a composition was made for (an
    # oracle's answer, kumbukumbu/domains#16), or nil. Version 4 adds the
    # document's lineage (seshat#144) and `registers`, true when this
    # write gave the path a new lineage; nil on every earlier write,
    # whose lineage `Oneiroi.Seshat.Citations.Lineages` mints from the stream.
    # Version 5 adds `source` (seshat#177, #178): what a copy by
    # reference was copied from, `%{citation, commit}` for a document or
    # code, `%{citation, render, digest}` for a record, never its words;
    # nil on every earlier write and on every write that copied nothing.
    # Version 6 adds `edit` (seshat/library#8): the digest of the edit
    # request this version came from, so an exact repeat of it is known
    # in the aggregate; nil on every earlier write and on a whole write.
    use Oneiroi.Event,
      version: 6,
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
        :lineage,
        :registers,
        :source,
        :edit
      ],
      added: [
        :note,
        :session_key,
        :turn_ref,
        :ledger,
        :composed_for,
        :lineage,
        :registers,
        :source,
        :edit
      ]
  end

  defmodule DocumentAdopted do
    # A file made outside the flow (F27), registered as it was found.
    # Version 2 adds `provenance`, where an original came from (seshat
    # #28): `%{source, commit, path, blob}`, the source repository's URL
    # without userinfo, the pinned commit, the path there and the git
    # blob sha the copy was verified against; nil for every other
    # adoption, which is what a version 1 event upcasts to. Version 3
    # adds the lineage it registers (seshat#144), nil before.
    use Oneiroi.Event,
      version: 3,
      fields: [:id, :path, :kind, :hash, :bytes, :provenance, :lineage],
      added: [:provenance, :lineage]
  end

  defmodule DocumentRemoved do
    # A document of a removable kind (scratch, human) taken out of the
    # library (seshat#33), by whom: the file leaves the repository and
    # the event is what stays of it, never its content. Version 2 adds
    # the lineage it ends (seshat#144), nil before.
    use Oneiroi.Event, version: 2, fields: [:id, :path, :kind, :lineage], added: [:lineage]
  end

  defmodule DocumentMoved do
    # A document moved from one path, and so one kind, to another
    # (seshat#39), by whom, its bytes unchanged: the move is the record
    # of where it was, and a citation of the old path follows it.
    # Version 2 adds the lineage moved (seshat#144), nil before.
    use Oneiroi.Event,
      version: 2,
      fields: [:id, :from, :to, :from_kind, :to_kind, :hash, :lineage],
      added: [:lineage]
  end

  defmodule DocumentPublished do
    # A draft made public to the household (seshat/library#20): the file at one
    # commit, recorded on the library stream of the repository's resident,
    # by whoever published it, with why. Per commit, never per file: a later draft
    # is public only when it too is published. Version 2 adds the
    # lineage published (seshat#144), nil before: a move carries the
    # publication with it (seshat/library#20).
    use Oneiroi.Event,
      version: 2,
      fields: [:id, :path, :commit, :lineage],
      added: [:lineage],
      decision: true
  end

  defmodule DocumentUnpublished do
    # A published file taken back from the household (seshat/library#21):
    # every commit of the document published until now stops being readable by
    # her housemates; `commit` is the one that was public last. A later
    # publish makes a draft public again. House copies a promotion made
    # are a separate act and stay. `lineage` is the document's
    # (seshat#144): the withdrawal follows it across moves, `path` where
    # it stood when taken back.
    use Oneiroi.Event, version: 1, fields: [:id, :path, :commit, :lineage], decision: true
  end

  defmodule PiecePublished do
    use Oneiroi.Event, version: 1, fields: [:id, :path, :url]
  end

  defmodule DocumentClassified do
    # Its author's classification of a document (seshat#102, kumbukumbu
    # #85): whose life (`person`) and which domain, or the common room
    # (`domain` nil); a decision with her note. The latest wins; the
    # stream keeps every one.
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :path, :person, :domain]
  end

  defmodule ClassificationProposed do
    # The witness's proposal of a document's classification (seshat#103;
    # the witness's ruling, 2026-11-21): whose life and which domain, or
    # the common room (`domain` nil), with his note. It classifies
    # nothing; a later proposal for the same path replaces it.
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :path, :person, :domain]
  end

  defmodule ClassificationAnswered do
    # Her answer to his proposal (seshat#103), with her note: accepted, a
    # `DocumentClassified` of hers follows in the same commit.
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :path, :accepted]
  end

  defmodule DocumentArchived do
    # A document archived (seshat#45): its words moved whole to `to`
    # under frontmatter (who, when, why), and a tombstone left at the old
    # path naming where it went and why. Version 2 adds the lineage
    # archived (seshat#144), nil before; the tombstone is no lineage.
    use Oneiroi.Event,
      version: 2,
      fields: [
        :id,
        :path,
        :to,
        :why,
        :archived_hash,
        :archived_bytes,
        :tombstone_hash,
        :tombstone_bytes,
        :lineage
      ],
      added: [:lineage]
  end

  defmodule KeepsakeRegistered do
    # A root file made a keepsake (seshat#44): a deliberate act, by
    # either party; from then it is never written again.
    use Oneiroi.Event, version: 1, fields: [:id, :path]
  end

  defmodule KeepsakeNoted do
    # Why a keepsake mattered, in the resident's words (seshat#32): what
    # a pin carries for a bookmark, beside a gift that is never edited.
    # The latest stands; the earlier ones stay on the stream.
    use Oneiroi.Event, version: 1, fields: [:id, :path, :note]
  end

  defmodule DiscussionOpened do
    # A session linked to a piece (`writing_discuss`, spec §8).
    use Oneiroi.Event, version: 1, fields: [:id, :path, :session_key]
  end

  defmodule OracleDispatched do
    # One question put to the oracle (brain#49, seshat#34): named at
    # dispatch, never "find something interesting", with the sources it
    # is to read beside her whole memory, and the conversation that
    # asked, which is told when it lands. The actor says who asked.
    use Oneiroi.Event, version: 1, fields: [:id, :number, :question, :sources, :session_key]
  end

  defmodule OracleAnswered do
    # The answer, written at `path` under oracle/, with the confidence
    # it stated; `model` is the instance that read, from the actor.
    # `read`: every source it read (named and opened by its tools);
    # `used`: what its answer says it drew on; both in citation form.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :number, :path, :confidence, :read, :used, :model]
  end

  defmodule OracleFailed do
    use Oneiroi.Event, version: 1, fields: [:id, :number, :reason]
  end

  defmodule ResearchAsked do
    # A question for the reader's research pass (seshat#38): named,
    # with the pages to start from, by whoever the actor is, and the
    # conversation told when it lands. Version 2 adds `ledger`
    # (kumbukumbu#84): the asking turn's inputs by id, ref, turn and
    # labels, never words, which its answers inherit; nil on version 1,
    # whose answers are unclassified.
    use Oneiroi.Event,
      version: 2,
      fields: [:id, :number, :question, :urls, :session_key, :ledger],
      added: [:ledger]
  end

  defmodule ResearchAnswered do
    # The notes written under `path` (research/<number>-<slug>/), and the
    # pages they came from.
    use Oneiroi.Event, version: 1, fields: [:id, :number, :path, :sources]
  end

  defmodule ResearchFailed do
    use Oneiroi.Event, version: 1, fields: [:id, :number, :reason]
  end

  defmodule ExternalCommissioned do
    # A source outside the house, commissioned for citing (seshat#46):
    # `kind` web or doc, `key` what a citation names it by (a web page's
    # URL digest; a document's provider/owner/repo/path), `url` where it
    # is fetched from, `ref` a document's branch or HEAD.
    use Oneiroi.Event, version: 1, fields: [:id, :number, :kind, :key, :url, :ref, :session_key]
  end

  defmodule ExternalFetchAsked do
    # A fresh copy asked of the reader, and the conversation told when it lands.
    use Oneiroi.Event, version: 1, fields: [:id, :number, :session_key]
  end

  defmodule ExternalFetched do
    # The copy the reader brought, written at `path`: its title, the
    # digest of its words, a document's commit, its size.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :number, :path, :title, :content_hash, :commit, :bytes]
  end

  defmodule ExternalFetchFailed do
    use Oneiroi.Event, version: 1, fields: [:id, :number, :reason]
  end

  defmodule BookImported do
    # A book the witness brought (seshat#98): where it is (books/<slug>/),
    # its facts and rights note, and its chapters' units in reading order
    # with their titles beside them.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :slug, :title, :author, :identifier, :rights, :caveat, :units, :titles]
  end

  defmodule BookUnitRead do
    # A chapter of a book reached (seshat#98): `mode` is `read` (book_read,
    # which marks it read) or `exposure` (a peek by its path, which marks
    # nothing); `advanced` when her place in the book moved to it; `via`
    # the tool.
    use Oneiroi.Event, version: 1, fields: [:id, :slug, :unit, :mode, :advanced, :via]
  end

  defmodule BookUnitUnread do
    # A chapter she had read marked unread again (seshat#127): her act,
    # beside the read it takes back, which stays in the history. It moves
    # her place never; `via` the tool.
    use Oneiroi.Event, version: 1, fields: [:id, :slug, :unit, :via]
  end

  defmodule DigestAsked do
    # A digest asked of the reader (seshat#40): what reached the
    # resident's streams (her mail's newsletters and posts) since `since`,
    # by whoever the actor is, and the conversation told when it lands.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :number, :session_key, :since],
      instants: [:since]
  end

  defmodule DigestAnswered do
    # The digest written at `path` (feeds/digests/<number>-<day>.md), and
    # how many items it covered.
    use Oneiroi.Event, version: 1, fields: [:id, :number, :path, :items]
  end

  defmodule DigestFailed do
    use Oneiroi.Event, version: 1, fields: [:id, :number, :reason]
  end

  defmodule PieceReviewed do
    # The witness's answer to a piece she marked for review (seshat#42):
    # approve or decline, with a note, of the version with this hash.
    use Oneiroi.Event, version: 1, fields: [:id, :path, :decision, :hash], decision: true
  end

  defmodule PieceDraftFailed do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :path, :decided_at, :reason],
      instants: [:decided_at]
  end

  defmodule PieceDrafted do
    # The reader made a Substack draft of an approved piece (seshat#42);
    # the witness presses Publish there himself.
    use Oneiroi.Event, version: 1, fields: [:id, :path, :draft_url]
  end

  defmodule KindDefined do
    # A kind of the resident's own (seshat#51), either party's: its
    # descriptor, checked against the safe subset, the file in its folder
    # written beside it.
    use Oneiroi.Event, version: 1, fields: [:id, :kind, :descriptor, :note]
  end

  defmodule KindChanged do
    # A user kind's descriptor rewritten whole (seshat#51), either party's.
    use Oneiroi.Event, version: 1, fields: [:id, :kind, :descriptor, :note]
  end

  defmodule KindGateProposed do
    # A system kind's gate proposed off, away from safety (seshat#51): the
    # other party answers. Numbered by the stream.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :number, :kind, :approvable],
      decision: true
  end

  defmodule KindGateAnswered do
    # The other party's answer to a gate proposal (seshat#51), with a note.
    use Oneiroi.Event, version: 1, fields: [:id, :number, :agree], decision: true
  end

  defmodule KindGateMoved do
    # A system kind's gate as it now stands for the resident (seshat#51):
    # back on by either party alone, off only by an agreed proposal
    # (`number`).
    use Oneiroi.Event, version: 1, fields: [:id, :kind, :approvable, :number]
  end

  defmodule ThemeProposed do
    # Her proposal of the three seeds (seshat#56), filed only once they
    # passed the readability checks; numbered by the theme stream. The
    # witness accepts or declines it.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :number, :ground, :resident, :witness],
      decision: true
  end

  defmodule ThemeAnswered do
    # The witness's answer to her theme proposal (seshat#56), with a
    # note; accepted, THEME.md is written with the proposal's seeds.
    use Oneiroi.Event, version: 1, fields: [:id, :number, :agree], decision: true
  end

  defmodule HouseReacted do
    # A member's react on a house thread's post (seshat#160), on the
    # household's own ledger, `household-reacts-<household_id>`, outside
    # every resident's stream. `post` is "trunk" or a reply's number as
    # text; `post_by_id` the post's author, whose told-line it rides
    # (brain#189); `glyph` its NFC form, passed by kumbukumbu#167;
    # `thread_title` the trunk's title, fixed at its posting, for that
    # line. Numbered dense and increasing by the ledger.
    use Oneiroi.Event,
      version: 1,
      fields: [
        :id,
        :number,
        :thread,
        :thread_title,
        :post,
        :post_by_id,
        :glyph,
        :by_id,
        :by_kind,
        :by_name
      ]
  end

  defmodule HouseReactsTold do
    # The house's reacts on an author's posts through `through` were told
    # her on a turn of `session_key` (brain#189): the household's marker
    # for that author, which only rises.
    use Oneiroi.Event, version: 1, fields: [:id, :author_id, :through, :session_key]
  end

  # ---- the house's files (seshat#162, #163) ----
  #
  # A house's or a succession workspace's files, on the space's own
  # stream, `house-files-<space_kind>-<space_id>`: `id` is
  # `<space_kind>-<space_id>`, `space_kind` `household` or `workspace`.
  # A commit is one event per file it writes or removes, then its
  # `HouseCommitRecorded`; an import is one `HouseFileWritten` per file
  # at the head, then its `HouseImported`. One file an event, its text
  # under `SESHAT_HOUSE_FILE_BYTES`, so no event is a change set's or a
  # tree's size: every subscription decodes every event (the 2026-12-12
  # OOM). `seq` is the commit's or the import's number in the space,
  # dense from 1, the same on each of its events. Projected into the
  # read model's rows by `Projectors.HouseModel`.

  defmodule HouseFileWritten do
    # A file a commit put or created, or the import found at the head:
    # its whole text as the repository holds it, front matter included,
    # its blob sha, and the commit that last changed it (a commit's own
    # sha; at the import, a shelf document's last commit as git has it).
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :space_kind, :space_id, :seq, :sha, :path, :blob_sha, :text, :last_commit]
  end

  defmodule HouseFileRemoved do
    # A file a commit deleted.
    use Oneiroi.Event, version: 1, fields: [:id, :space_kind, :space_id, :seq, :sha, :path]
  end

  defmodule HouseCommitRecorded do
    # A commit's close, after its files' events: the paths it changed and
    # its message, and `parent`, the head it was written on. `head` is the
    # aggregate's ruling: `true` moves the space's head to it, `false`
    # (a late record, its parent no longer the head) leaves the head
    # where it is, so the head never moves back.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :space_kind, :space_id, :seq, :sha, :paths, :message, :parent, :head]
  end

  defmodule HouseImported do
    # An import's close (seshat#163), after one `HouseFileWritten` per file
    # at the head `sha`: `files` counts them. The space's head moves to
    # it and the space is imported; a row of a lower `seq` the import did
    # not write is removed. Once per space.
    use Oneiroi.Event, version: 1, fields: [:id, :space_kind, :space_id, :seq, :sha, :files]
  end

  defmodule NounHistoryWritten do
    # Her noun history's entries from position `from` (seshat/library#2), as
    # JSON text, as `nouns/history.json` holds them once `blob_sha` is its blob:
    # `total` entries in all. A save's are the entries it appended; the
    # one-time import's are the whole history in chunks, every chunk of
    # it naming the same `total` and blob. `id` is hers.
    use Oneiroi.Event, version: 1, fields: [:id, :from, :rows, :total, :blob_sha]
  end

  defmodule HouseUnitsRefolded do
    # A space's units folded again from its read model's rows
    # (seshat/household#5): once for every space modelled before the
    # units were, and again after the model or the chunk bound their
    # passages are keyed by changes.
    use Oneiroi.Event, version: 1, fields: [:id, :space_kind, :space_id]
  end

  defmodule HouseSpaceRemoved do
    # A removed succession workspace (sima-qian#77): its rows go, and its
    # repository is kept.
    use Oneiroi.Event, version: 1, fields: [:id, :space_kind, :space_id]
  end
end

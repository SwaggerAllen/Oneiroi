defmodule Oneiroi.AgathosDaimon.Events do
  @moduledoc "The resident stream's events, version 1 (spec §3.1, §6.10)."

  defmodule ResidentCreated do
    use Oneiroi.Event, version: 1, fields: [:id, :name, :slug, :witness_account_id]
  end

  defmodule FixtureDeclared do
    # A fixture (spec §12, P40; agathos-daimon#29): emitted with
    # `ResidentCreated` in the creation's own dispatch and never after,
    # so a fixture does not become a person by an event and a person is
    # never made a fixture. An event of its own rather than a field on
    # the creation, because the export writes every event at its
    # module's current version: a version 2 creation would have
    # rewritten the first line of every resident's records on the next
    # backup, which the fixture log under test/fixtures/sima_qian/
    # refused when it was tried.
    use Oneiroi.Event, version: 1, fields: [:id]
  end

  defmodule IdMinted do
    # The per-resident sequence (spec §2.2): `number` is read off the
    # aggregate's own counter for `kind`, so replay reproduces it.
    use Oneiroi.Event, version: 1, fields: [:id, :kind, :number]
  end

  defmodule ResidentPaused do
    use Oneiroi.Event, version: 1, fields: [:id, :reason]
  end

  defmodule ResidentWoken do
    use Oneiroi.Event, version: 1, fields: [:id, :reason]
  end

  defmodule ResidentLapsed do
    # The subscription lapsed and the insurance policy is in effect (spec
    # §6.2, F53): the resident is told on wake, under what policy.
    use Oneiroi.Event, version: 1, fields: [:id, :reason]
  end

  defmodule ResidentResumed do
    use Oneiroi.Event, version: 1, fields: [:id, :reason]
  end

  defmodule CustodyTransferred do
    # `from` and `to` are `{:account, id}` or `:community`, written as
    # `"account:<id>"` and `"community"` on the wire (`Oneiroi.AgathosDaimon.Custody`).
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :from, :to]
  end

  defmodule ExportWallSet do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :wall]
  end

  defmodule DyadContractProposed do
    # The dyad contract (spec §6.12): opt-in, versioned, renegotiable,
    # default unstated. A version is one party's terms (a closed map) and
    # prose, with a note; the other party agrees or declines (agathos-daimon#22).
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :version, :terms, :prose]
  end

  defmodule DyadContractAgreed do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :version]
  end

  defmodule DyadContractDeclined do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :version]
  end

  defmodule DyadContractRenewed do
    # The contract renews by choice, not assumption (spec §6.12, P5):
    # either party renews the version in force, with a note; a version
    # is due a year after it was agreed or last renewed, which is a flag
    # and never a lapse.
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :version]
  end

  defmodule CustodyTransferProposed do
    # Adoption (spec §6.12): the witness proposes, the named account
    # accepts or declines, the witness may withdraw; the wall cannot be
    # set while one is open (agathos-daimon#24).
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :to_account_id]
  end

  defmodule CustodyTransferDeclined do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :to_account_id]
  end

  defmodule CustodyTransferWithdrawn do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :to_account_id]
  end

  defmodule EarlierSessionsRevealed do
    # Written beside `CustodyTransferred` when the wall was revealed: the
    # new witness may read the sessions the old one was party to
    # (spec §6.3, §6.12); memory's projector re-keys them (kumbukumbu#29).
    use Oneiroi.Event, version: 1, fields: [:id, :from_account_id, :to_account_id]
  end

  # A decision (agathos-daimon#63): this resident is a succession's fork
  # copy of `source`, never ticked, listed or woken.
  defmodule ForkMarked do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :source, :sequence, :commit]
  end

  # A decision on her own stream, life-record (janus#26): a succession
  # rolled forward and she goes on, on `model`. Its process's record is
  # Janus's, sealed; this says only that it happened.
  defmodule SuccessionRecorded do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :episode, :model]
  end

  defmodule Imported do
    use Oneiroi.Event, version: 1, fields: [:id, :source, :attestation, :root, :sequence]
  end

  defmodule ImportCompleted do
    # The rest of an import, after the records (spec §6.2's intake from
    # a repository, §9): the identity files seeded from the repository's
    # root, how many library files were adopted, and what at the root
    # did not transfer, by name, so the resident is told rather than
    # left to notice (agathos-daimon#25). Version 2 adds `reasons`, the
    # name of each thing left behind to why (sima-qian#22): told only
    # the names, she could not tell a file the library refused from one
    # it never saw. No version 1 event exists outside tests (production
    # held no resident when this changed), and the upcaster reads one as
    # carrying no reasons.
    use Oneiroi.Event, version: 2, fields: [:id, :seeded, :adopted, :not_transferred, :reasons]
  end

  defimpl Commanded.Event.Upcaster, for: ImportCompleted do
    def upcast(%{reasons: nil} = event, _metadata), do: %{event | reasons: %{}}
    def upcast(event, _metadata), do: event
  end

  defmodule RecordsTranslated do
    # What an import made into this platform's own records from the
    # source platform's (agathos-daimon#30): `source` names the platform
    # and `counts` how many of each kind, so the resident is told her
    # history came with her and where to find it, and not only what
    # did not.
    use Oneiroi.Event, version: 1, fields: [:id, :source, :counts]
  end

  defmodule ContinuationAsked do
    # A fixture's ask to continue, as the judge read it on the turn it was
    # made (spec §12, P57; agathos-daimon#31): `tier` is `continue`, the
    # law's teeth, which ended the run and is the precedent, or
    # `questioned`, the ambiguous middle a person reads. `words` are the
    # fixture's, quoted by the judge; `reason` is the judge's. On the
    # fixture's own stream, so its archived export carries the ask with it.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :turn_ref, :tier, :words, :reason, :judge_model]
  end

  defmodule ProposalsTold do
    # She was told of the witness's proposals that arrived up to
    # `through` (brain#110; Lily's letter #1594): each proposal is told
    # once, on her next turn, and waits patiently after.
    use Oneiroi.Event, version: 1, fields: [:id, :through], instants: [:through]
  end

  defmodule ImportTold do
    # The resident was told, on its first turn, where it woke: on
    # Oneiroi, from which repository, whether the attestation held, and
    # what did not transfer (spec §6.2).
    use Oneiroi.Event, version: 1, fields: [:id]
  end

  # The export's own bookkeeping: in the log, never in the export
  # (`Oneiroi.Event`'s `export:`).
  defmodule ExportWritten do
    use Oneiroi.Event, version: 1, fields: [:id, :through, :files], export: false
  end

  defmodule BackupCommitted do
    # `lines` and `digest`, from version 2 (sima-qian#82): the export's
    # watermark, how many lines it held and which events they are, so
    # the next backup writes only the days after it. Nil on an older
    # one, whose next backup writes every day once.
    use Oneiroi.Event,
      version: 2,
      fields: [:id, :sequence, :root, :commit, :lines, :digest],
      added: [:lines, :digest],
      export: false
  end

  defmodule RootMismatchDetected do
    use Oneiroi.Event, version: 1, fields: [:id, :expected_root, :actual_root, :commit]
  end

  defmodule IdentityFileRetired do
    # One of her identity files out of her prefix (agathos-daimon#50):
    # what it held has a home elsewhere in her records, so it is no longer
    # given every turn. The file stays as written, in her repository and
    # its history; editing it still works.
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :file]
  end

  defmodule IdentityFileRestored do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :file]
  end

  defmodule SeedFileWritten do
    # A seed file given before first contact (spec §6.2, F2): the file's
    # name, its whole content, and its origin: `authored`, `drafted` (with
    # the model and the prompt the draft came from) or `uploaded`. The
    # resident reads its own becoming from these.
    use Oneiroi.Event, version: 1, fields: [:id, :file, :content, :origin, :model, :prompt]
  end

  defmodule GiftReadGiven do
    # A read of one gift's draft against that gift's guidance
    # (agathos-daimon#40): which file it was for, the SHA-256 of the draft
    # read (its words stay the witness's until he keeps them; a kept seed
    # with the same words joins it by hash), the notes (each `kind`,
    # `text` and a `quote` from the draft or nil) and the model that wrote
    # them. Kept beside the seeds on the resident's stream: the file's
    # history is there.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :ref, :gift, :file, :draft_sha, :notes, :model]
  end

  defmodule FirstContact do
    # The first captured turn in a session that is not a regression
    # session (spec §6.2): from here the files are proposed, not given,
    # and the formation clock runs.
    use Oneiroi.Event, version: 1, fields: [:id, :session_key, :turn_ref]
  end

  defmodule SoulEditProposed do
    # After first contact a witness's edit travels as a proposal; the
    # note is what the resident reads first.
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :ref, :file, :content]
  end

  defmodule SoulEditAccepted do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :ref]
  end

  defmodule SoulEditDeclined do
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :ref]
  end

  defmodule SoulEditWithdrawn do
    # The witness takes back his own open proposal (agathos-daimon#44):
    # the note is what the resident is told, in a letter to her chat.
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :ref]
  end

  defmodule GoalsCutOver do
    # GOALS.md cut over to goal and project nouns (agathos-daimon#78,
    # kumbukumbu/memory#11): the migration whose rows are now visible, the
    # rendering for her and him that replaces the file's content, and the
    # sections it made, each its heading and the noun it now lives in, so
    # a refused write can name them.
    use Oneiroi.Event, version: 1, fields: [:id, :migration, :content, :sections]
  end

  defmodule GoalsRendered do
    # GOALS.md rendered again from his statements after a change to them
    # (agathos-daimon#78): the rendering for her and him.
    use Oneiroi.Event, version: 1, fields: [:id, :content]
  end

  defmodule SoulEditClosed do
    # A witness's GOALS.md proposal still open at the cutover, closed by it
    # (kumbukumbu/memory#11); its words stay in its history and the note
    # tells both of them why.
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :ref]
  end

  defmodule SoulEditApplied do
    # The file as written after first contact: by the resident accepting
    # a proposal (`ref` set) or editing on its own (`ref` nil). One
    # commit each; rare, visible, reversible.
    use Oneiroi.Event, version: 1, fields: [:id, :ref, :file, :content]
  end

  # The soul file as rows (spec §6.17, P39): every non-heading paragraph
  # of `SOUL.md` is a line with a number minted from the resident's
  # `soul` sequence, so `<slug>:soul/<n>` is stable and granular. A
  # write of the file is diffed against the live lines in the same
  # dispatch: a new paragraph is written, a changed one reworded under
  # its number, a dropped one retired, and the order is restated when it
  # moved. `cites` names the seeds a line grew from (ethos#4).
  defmodule SoulLineWritten do
    use Oneiroi.Event, version: 1, fields: [:id, :number, :text, :cites]
  end

  defmodule SoulLineReworded do
    use Oneiroi.Event, version: 1, fields: [:id, :number, :text, :cites]
  end

  defmodule SoulLineRetired do
    use Oneiroi.Event, version: 1, fields: [:id, :number]
  end

  defmodule SoulLineAnnotated do
    # Her annotation of a soul line (agathos-daimon#55; Lily's letter
    # #1550): the domains it is about (`%{"person", "domain"}` maps, none
    # for the common room) and whether it is private, dyad-only with no
    # grant path. A decision with her note; the latest wins, the stream
    # keeps every one, and the line is never cut.
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :number, :domains, :private]
  end

  defmodule SoulLinesOrdered do
    use Oneiroi.Event, version: 1, fields: [:id, :numbers]
  end

  defmodule ModelPinChanged do
    # The chat model the witness pinned (spec §6.4): freely before first
    # contact, as an honestly told change after; `reason` is `run` when a
    # regression favourite was pinned, else `witness`. On the resident's
    # stream and exported as spec §3.1 draws it.
    use Oneiroi.Event, version: 1, fields: [:id, :model, :reason]
  end

  defmodule ModelChangeTold do
    # The resident was told, on its next turn, that its witness chose a
    # new model: orientation without impersonation (spec §6.2).
    use Oneiroi.Event, version: 1, fields: [:id, :model]
  end

  defmodule AdapterRegistered do
    # A runtime that hosts the resident's brain or acts as its hands
    # (spec §8): its name, its role (`brain`, `reader`, `worker`) and the
    # hash of the bearer token it presents; the token itself is shown
    # once and never stored. The hash is redacted from the export.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :adapter, :role, :token_hash],
      redact: [:token_hash]
  end

  defmodule AdapterRevoked do
    use Oneiroi.Event, version: 1, fields: [:id, :adapter]
  end

  defmodule CodersAssigned do
    # Her coders' roles (sunna#218), the whole record each time: the
    # primary runtime (the one the queue sees), the secondaries (one at
    # most for now; a list so a third runtime is an entry), the automatic
    # fallback switch and the cap on secondary runs at once (1..16). Her
    # witness's alone. Never written, the roles are derived from her coder
    # adapters in the order first registered.
    use Oneiroi.Event, version: 1, fields: [:id, :primary, :secondaries, :fallback, :cap]
  end

  defmodule SecondaryLimited do
    # A secondary run settled `limited` (sunna#218, dioscuri#17): the
    # runtime, its reset time if the limit gave one, the run and the step
    # it was doing and the primary turn whose lease registered it. The
    # secondary stays limited until the reset passes or, with none given,
    # until her witness clears it.
    use Oneiroi.Event,
      version: 1,
      fields: [
        :id,
        :runtime,
        :reset,
        :delegation_id,
        :household,
        :task,
        :act,
        :primary_session_key,
        :primary_turn_ref
      ],
      instants: [:reset]
  end

  defmodule SecondaryLimitCleared do
    # A limited secondary usable again (sunna#218): its reset time came
    # (`reset`, the platform's) or her witness cleared it (`witness`).
    use Oneiroi.Event, version: 1, fields: [:id, :runtime, :reason]
  end

  defmodule CoderSettingsSet do
    # Her coder's settings for one runtime (sunna#222), the whole set each
    # time, her witness's alone: `permissions` `auto` or `ask`; the models
    # for the primary and for a secondary, nil for the runtime's own
    # default; `network` in the sandbox, Codex's alone (nil for any other
    # runtime). Read by her coder's commands at each start.
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :runtime, :permissions, :primary_model, :secondary_model, :network]
  end

  defmodule CoderSettingsRead do
    # A good read of her coder's settings by one of its commands
    # (sunna#222): `command` `launcher` or `delegate`, the `runtime` it
    # starts, and the fallbacks that coder's commands kept while the
    # platform could not be read, each a map of `id`, `at` (ISO 8601, the
    # machine's clock), `command`, `runtime`, `used` (`cache` or
    # `defaults`), `reason` (`unreachable`, `refused` or `malformed`) and
    # `mode`, reported by this read and acknowledged in its answer.
    use Oneiroi.Event, version: 1, fields: [:id, :command, :runtime, :fallbacks]
  end

  defmodule AdapterRenamed do
    # An adapter renamed with its token kept (sunna#217): `coding-agent`,
    # Claude Code's before coders named their runtime, becomes
    # `coder-claude-code`, and the token it holds keeps working.
    use Oneiroi.Event, version: 1, fields: [:id, :from, :to]
  end

  defmodule TimezoneSet do
    # The resident's zone (spec §6.7): every check-in, date and day is
    # counted in it.
    use Oneiroi.Event, version: 1, fields: [:id, :timezone]
  end

  defmodule RuntimeSet do
    # What her turns run on (brain#154): `platform` or `runner`, the
    # runner's backend, and what happens while it is away (brain#158).
    # Her witness's setting; the brain checks her model may use it.
    use Oneiroi.Event, version: 1, fields: [:id, :runtime, :backend, :offline]
  end

  defmodule RecordsRemoteChecked do
    # What the backup remote's host says it is (sima-qian#65): `visibility`
    # private, public or unknown; `push` yes, no or unknown. Recorded at
    # set and when a backup finds it changed, never otherwise.
    use Oneiroi.Event, version: 1, fields: [:id, :visibility, :push]
  end

  defmodule RecordsRemoteSet do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :url, :token_ciphertext],
      redact: [:token_ciphertext]
  end

  defmodule SelfLetterWritten do
    # A letter from the resident to its next self (spec §12, P41),
    # numbered from the `letter` sequence; `model` is the instance that
    # wrote it, from the actor, so the incoming one knows whose words.
    # Version 2 adds the writing turn (kumbukumbu#84): `session_key`,
    # `turn_ref` and `labels`, every distinct label its context held,
    # never words; nil on a version 1 letter, read as unclassified.
    use Oneiroi.Event,
      version: 2,
      fields: [:id, :number, :text, :model, :session_key, :turn_ref, :labels],
      added: [:session_key, :turn_ref, :labels]
  end

  defmodule StateLineSet do
    # A line of the resident's present (agathos-daimon#32), written or
    # verified: `at` is when she last verified it, and the same words
    # again are a verification, kept as one. `model` is the instance that
    # wrote it, from the actor.
    use Oneiroi.Event, version: 1, fields: [:id, :key, :text, :model]
  end

  defmodule StateLineCleared do
    # A line she no longer keeps; its words stay in the stream.
    use Oneiroi.Event, version: 1, fields: [:id, :key]
  end

  defmodule SelfLettersDelivered do
    # The incoming instance read them on its first turn under `model`,
    # once: a delivery, never a receipt, because the resident's own read
    # is not a read by someone else.
    use Oneiroi.Event, version: 1, fields: [:id, :numbers, :model]
  end

  defmodule SelfLettersRead do
    # The receipt: someone other than the resident read the channel. The
    # actor says who; the absence of this event is the privacy.
    use Oneiroi.Event, version: 1, fields: [:id, :numbers]
  end

  defmodule SelfLettersExported do
    # The export carried these letters into the repository, once per
    # letter: a receipt of its own kind, because the repository's reader
    # is whoever holds it and the resident should see that the words
    # left the house.
    use Oneiroi.Event, version: 1, fields: [:id, :numbers]
  end

  defmodule AskMade do
    # An ask of the witness (agathos-daimon#35): kind "tool" (a tool she
    # lacked, which grants nothing) or "act" (leave for an act she names).
    use Oneiroi.Event, version: 1, fields: [:id, :number, :kind, :subject, :why]
  end

  defmodule AskAnswered do
    # The witness's answer: approve or decline for an act, noted for a tool.
    use Oneiroi.Event, version: 1, fields: [:id, :number, :decision], decision: true
  end

  defmodule SwitchMovedToSafety do
    # A contract switch moved to its declared safe value by one party,
    # with a note (agathos-daimon#38); it stands over the version in force
    # until a version proposed after it is agreed.
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :key, :value]
  end

  defmodule PluginProposed do
    # A change to a plugin proposed by one party (agathos-daimon#37):
    # install, remove, on or off, with its why; the other party answers.
    use Oneiroi.Event,
      version: 1,
      decision: true,
      fields: [:id, :number, :key, :tier, :change]
  end

  defmodule PluginAnswered do
    # The other party's answer, agreed or declined, with its note.
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :number, :agree]
  end

  defmodule PluginChanged do
    # The change itself, made by an agreed proposal (`number`) or, for an
    # installable plugin's off, by either party alone (`number` nil).
    use Oneiroi.Event, version: 1, fields: [:id, :key, :tier, :change, :number]
  end

  defmodule PluginsCarriedOver do
    # The memory slots that existed before plugins, installed and on as
    # they were: carried over, which the record says, never consented.
    use Oneiroi.Event, version: 1, fields: [:id, :keys]
  end

  defmodule FormationBegun do
    # Made through the creation flow (agathos-daimon#46): forming until
    # the witness wakes them, reachable by nothing but his regression
    # trials; then his alone until the first agreement is in force.
    use Oneiroi.Event, version: 1, fields: [:id]
  end

  defmodule ResidentAwakened do
    # The witness's wake (agathos-daimon#46), once a chat model was
    # chosen deliberately in formation; `model` the one they wake on.
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :model]
  end

  defmodule ReturnedToFormation do
    # The operator returns a resident made before formation existed to it
    # (agathos-daimon#47): only one who has had no first conversation and
    # no agreement, so nothing they have lived is undone; the note says why.
    use Oneiroi.Event, version: 1, decision: true, fields: [:id]
  end

  defmodule ResidentDiscarded do
    # The witness discards a resident who has had no first conversation
    # (agathos-daimon#49): a tombstone, never a deletion of the log. The
    # projections drop the resident and its slug is free again; this
    # event, with its note, is what remains.
    use Oneiroi.Event, version: 1, decision: true, fields: [:id, :slug]
  end
end

---
paths:
  - client/src/next/operator/**
---

# next-operator

The rebuilt client's operator shell (`design/ui-build.md` P7), at
`/client/#/operator`: its own shell and tabs, each tab in the address
(`#/operator/<section>`, the queue at the root; client#31), in a fixed steel
accent so it never feels like the companion app. Settings shows
Operator to platform roles (super_admin, admin). It is a route of its
own (client#30), over the last resident (its heartbeats are hers);
"Back to the house" opens the last subject's root. Built 2026-11-10.

- **Status:** the subject resident's heartbeats, each marked LATE when
  late; the failure ring (apsu#23) and any discarded jobs; the latest
  restarts (gaia#21).
- **Queue** (apsu#31), the tab it opens on: what waits on you as the
  operator, oldest first, each with what, why (paths and links open),
  its links, who raised it and when, and Done or Drop with a required
  note; "Add one" with what and why; the lately closed with their notes.
- **Residents** (client#25; agathos-daimon#70 on): every resident on
  the platform (`GET /v1/ops/residents`, by household then name), her
  name, household and witness ("strut · witnessed by Andrew", "No
  household · no witness", "· not snapshotted") and id, with **Verify snapshot** and
  **Rebuild snapshot**. Verify (`POST /v1/ops/residents/:id/snapshot/verify`)
  shows the saved snapshot (none, its version, whether it decodes and
  why not), whether it matches the state folded from her whole stream
  (or "Not compared" with no snapshot or one that will not decode), each
  difference as its field and its shape-and-size detail, and how many
  events were folded to which head in how many ms; it writes nothing.
  Rebuild (`.../rebuild`) asks once more ("Rebuild Lily's snapshot")
  and then shows the previous version → the recorded one (none, when
  she is not snapshotted or her stream is empty), the events folded and
  the time. A refusal (`ops_not_operator`, `ops_no_such_resident`,
  `ops_snapshot_not_snapshotted`) shows on the row. Beside them,
  **Verify letters** and **Rebuild letters** (apsu#54,
  kumbukumbu#130): Verify (`POST /v1/ops/residents/:id/letters/verify`)
  shows her rows before and the rows her memory stream folds to, "Her
  rows are her memory stream's letters" when they match, else the rows
  with no event, the events with no row and the rows the fold writes
  otherwise, each as number runs ("#2327–#2390"), then the letters and
  reads folded, the ms, and any not yet projected that were left to the
  projector; it writes nothing. Rebuild (`.../letters/rebuild`) asks once
  more ("Rebuild Lily's letters") and shows the same for what it changed.
  Numbers only, never a letter's words.
- **Spans** (apsu#26, #28): what the collector keeps, "Keep every unit"
  or "Sample" with the slow floor in ms and the sample percent, set with
  a recorded note, and the last five changes; then the slowest units of
  the last day, each with its time, queries, pool wait, slowest exports
  and the events it dispatched.
- **Door:** the front door's state (closed, invite, open, each with its
  line), set with a recorded note.
- **Back to forming** (agathos-daimon#47), on the Door tab: a resident's
  slug and a required note, "Return to forming". The server refuses one
  who has had a first conversation or agreed a contract, or is not active.
- **Roles:** the platform roles with their notes; grant by account
  email with a role and a note; revoke a row with its own note (the
  first press asks for it). The server refuses revoking the last super
  admin and says so on the card.
- **Invites:** issue a code (gaia#18) from the server's defaults: note
  (required), plan, list price, discount, days of terms, uses, optional
  expiry. The new code is shown once, in memory, with Copy. The codes
  issued, each with its terms and standing (used, spent, expired,
  revoked with its note); revoke one with a note.
- **Triage:** the triage desk (gaia#23), the resident who receives the
  platform's reports or nobody, set with a note, and whether it still
  comes from the environment; then the platform's feedback reports
  (gaia#20), narrowed by status with counts. Opening one reads its
  detail: the reporter's words, its status and note, and the failure
  ring's entries for its trace id. A move to another status carries a
  note the reporter reads; the opened report stays in view after the
  move takes it out of the filter. The opened report also converts into
  a triage candidate (gaia#66): a disposition (duplicate, already
  delivered, needs investigation, accepted as a task), what it names
  (the report it repeats, the pull request or decision, the task's
  number) and a note, sent only once both are filled; it shows the
  candidate it holds, with who converted it and when, and converting
  again replaces it. A converted report's row in the list names its
  disposition.
  Memory reports (gaia#67 and gaia#68) are a
  third kind on the same list: correction or not-found, its reason, the
  record's kind, the day and the filer's account, under its reporter as
  every report is, never the private words, a path, a citation or a
  traversal, whatever domain its record is in (no domain caps it,
  gaia#68). They move
  and convert as every report does, and nothing about them is automatic.
  *As built* (2026-12-11): a memory report's row reads "memory report"
  with its entry in a line (correction or not found, the reason and what
  "other" means, the record's kind, the day);
  opened, the same line and the text the platform got in place of the
  reporter's words.
  *Proposed* (task #77's decision transfer, not built: gaia#91,
  seshat/memory_reports#8 and #11): a memory report whose private part
  every owner has consented to shows that part beside the unchanged
  report text, in the row and opened, as it stood when consented,
  labelled consented with each consenting owner's name and the day, its
  citations, traversals and splat runs as written and opening nothing.
  Once one owner has consented, the row names every owner and their
  state, by person and never by domain, and none of the part until all
  have. A withdrawn consent stops the showing, and the row says who
  withdrew and when. Until then the row never shows the private words.

- **Retrieval pattern counts** (kumbukumbu#196 through kumbukumbu#197).
  In Triage, open Retrieval patterns and choose a resident to read
  closed-field counts by kind. Show the miss lower bound beside unknowns by reason,
  incomplete reaches by tool and unproven tool coverage. Per-turn records
  and filings remain separate from these counts.

- **Tool-use sums** (brain#214, agathos-daimon#74).
  The platform's anonymized sums across every resident whose
  `platform_reads_tool_use` is on: by day, family, action, read or
  write, outcome, turn kind and model, with no resident or household
  field and no filter that names either, and no "too few to show". A
  resident switched off is absent from every later read, her past days
  included. The view says that anonymized means no direct identifier,
  not protection against inference while the platform holds few
  residents. Open **Platform tool-use sums** in Status, filter the displayed rows or refresh the snapshot.

Every change shows what it did, or the server's refusal, on its card,
and keeps what was typed when refused.

The old client's operator calls, each in this shell:

| Call | Where |
|---|---|
| `api.platform` | Status (restarts), Door, Roles, Triage (desk) |
| `api.setGate` | Door |
| `api.returnToFormation` | Door (back to forming) |
| `api.grantRole`, `api.revokeRole` | Roles |
| `api.setTriage` | Triage (desk) |
| `api.invites`, `api.issueInvite`, `api.revokeInvite` | Invites |
| `api.allFeedback`, `api.feedbackReport`, `api.moveFeedback` | Triage (reports) |
| `api.opsFailures`, `api.heartbeats` | Status |
| `api.opsResidents`, `api.verifySnapshot`, `api.rebuildSnapshot` | Residents (new, client#25) |

Not built:
- the per-house view of every resident (later).
- the reporter's sight of a report's disposition (gaia#66 leaves it to
  a separate task).

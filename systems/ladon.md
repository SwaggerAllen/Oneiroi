---
paths:
  - lib/oneiroi/ladon/**
  - lib/oneiroi/ladon.ex
  - priv/repo/migrations/*_ladon.exs
  - test/oneiroi/ladon/**
  - test/support/ladon_fixture.ex
---

# ladon

**Custody.** Greek, LAY-don. The name is a working name: naming a system is the author's call (design/names.md), and this one waits on it.

> "...the serpent which guarded the golden apples, in the secret places of the dark earth, at its great bounds." — Hesiod, *Theogony* 333–335, trans. H. G. Evelyn-White (1914)

Ladon is the serpent coiled around the tree of the Hesperides. It keeps the golden apples and never eats them, and nothing leaves the garden without the right hand on it. Custody holds a resident's content in the same way. It reads what the investigator asked for into a sealed buffer before anyone has consented. It never uses what it holds. What it holds goes to its grantor's investigator or is destroyed.

Custody is the platform's one path from an investigator (claude-code, a witness's tooling, a human operator) to a resident's content, and the resident's consent is at its centre. The requirement is Lily's document, `house/strut:doc/shared/lily/design/db-access-consent.md@758d038fa308` (house task 12, approved by Andrew at 12.2 and 12.9 and by Scarlett at 12.4). That document is the whole of the requirement, and its §11 tests close the build. Decisions here are cited as `ladon#n`; the document's sections as "§n of the document".

The build is in three phases (§10 of the document):
- **Phase 1, built:** custody, validation and the receipts spine.
- **Phase 2:** the ask, consent and grant, with the release gate and the mailbox.
- **Phase 3:** the emergency path, off by default.

## #1 Owns

`lib/oneiroi/ladon/**`, its migration and tests. Its tables:
- `ladon_credential` (platform)
- `ladon_mint` (platform)
- `ladon_submission`
- `ladon_buffer`
- `ladon_receipt`

Its role is `ladon_reader`; its process is `:ladon_keys`; its queue is `ladon_reaper`. It reads `kumbukumbu_message` through its operations, as `ladon_reader`, and through nothing else.

The investigator's surface is `Oneiroi.Ladon.submit/1` and `submit_batch/1`. The resident's is `receipts/1`. The operators' is `register_credential/3` and `retire_credential/1`. No route or tool reaches it yet: the ask is what makes a submission worth sending, and it is phase 2.

The submission path (`Ladon.Custody`), one act behind each receipt:
1. Verify the signature against the credential registry. One that does not verify is refused before anything is held or receipted.
2. A repeat of the same credential and submission id returns its recorded state (ladon#8).
3. Write the request intent receipt, then validate (ladon#4).
4. Record the signed submission with its outcome, then write the outcome receipt.
5. On a pass: check the reader (ladon#5) and mint the buffer id (ladon#7).
6. Write the prefetch intent receipt and run the operation read-only (ladon#5).
7. Encrypt its outcome into the write-once buffer (ladon#9), then write the prefetch outcome receipt.

The investigator is told the submission's state, which is the same however the evaluation came out (ladon#3).

## #2 Standing decisions

- **#3 Custody holds and answers only with the submission's state, the same whatever the evaluation held.** (§4.2, §5.7, §12 steps 1–3 of the document.)
  - What the investigator learns is the request's validation outcome and, on a pass, `held` with the minted buffer id.
  - An evaluation that finds rows, finds none, or fails is all content. It goes into the buffer and nowhere else.
  - Logs carry submission and buffer ids and validation outcomes, never a row, a count or an evaluation outcome (§5.8). An operation that raises is caught without logging.
  - `submit_batch/1` submits each request alone: one submission, one buffer and one set of receipts each, with no coupling (§5.5, T-C10). The batch is packaging, never consent.
- **#4 The request language is closed, typed and canonical; the connector is the only author of SQL.** (§4.1; Andrew's rulings at thread replies #40 and #48.) `Ladon.Request` holds a request to fourteen fields:
  - `submission`: the investigator's id for it
  - `operation`: a registered name
  - `scope`: one resident, one session and a bounded window
  - `selector`: the operation's own typed values
  - `projection`: from the operation's safe list
  - `order`: asc or desc
  - `limit`: explicit, within the operation's bound
  - `form`
  - `justification`, `provider`, `purpose`, `disposition`, `expiry`, `incident`

  Anything unknown, missing or out of type is refused by the rule's own kind, never normalized (T-V2):
  - `ladon_field_unknown`, `ladon_field_missing`, `ladon_operation_unknown`
  - `ladon_value_invalid`, `ladon_projection_disallowed`, `ladon_limit_invalid`
  - `ladon_scope_invalid`, `ladon_expiry_invalid`

  The canonical bytes (`Ladon.Canonical`) are JSON with keys sorted, no whitespace, integers only and strings in NFC. A value with no canonical form is refused, never normalized. The investigator signs those bytes. The validation digest is SHA-256 over the canonical bytes together with the operation's implementation version (`Operation.version/1`: name, review number and the compiled module's MD5). So the request that is displayed, digested, signed and executed cannot drift (T-V1).

  Validation reads the request alone. Whether the named session exists is not checked: that is metadata the result could carry (§5.7).
- **#5 Operations run read-only, under row-level security, as `ladon_reader`.** (§4.1, T-V4.) `Ladon.Executor` runs an operation inside the resident's scope, in a savepoint of its own:
  - It sets `transaction_read_only` and `ROLE ladon_reader` locally, runs the operation, then rolls back to the savepoint.
  - So the operation cannot write, the role and the mode end with it, and an operation that aborts the transaction is recovered from.
  - Ecto's nested transaction is no savepoint: its rollback would take the scope's whole transaction.

  `ladon_reader` (migration `20261204000100_ladon`) has no LOGIN and no BYPASSRLS. It has SELECT on `kumbukumbu_message` and `kumbukumbu_session` alone, and is granted to `oneiroi_app`. It is created idempotently, as the application role is: a credential without CREATEROLE fails the migration loudly. Each submission checks before its mint that the application can take the role. A missing role is `ladon_reader_absent`, which is the same for every submission.
- **#6 Investigators sign with a registered Ed25519 key; custody and the mint read the registry and never write it.** (§3.) Each investigator's public key lives in `ladon_credential` under its credential id.
  - `register_credential/3` and `retire_credential/1` are the operators' and are run by hand. No custody path calls them.
  - A retired credential's signatures no longer verify.
  - A submission whose signature does not verify over its canonical bytes is `ladon_signature_invalid`. One whose credential is unknown or retired is `ladon_credential_unknown`. Both are refused before any receipt, because an unverified scope names no resident to receipt under.

  Who registers an investigator, and through what surface, is open (ladon#14).
- **#7 The buffer id is minted by the mint authority: blind, keyed to the signed submission's identity, at most once.** (§5.2, T-C14.)
  - `Ladon.Mint.mint/2` verifies the signature itself against the registry.
  - It derives the submission identity itself: SHA-256 over the canonical bytes and the signature.
  - It returns a fresh 128-bit id as 26 characters of Crockford base32 from its own random source. Its record goes into the append-only `ladon_mint` first (id, identity, validation digest, the caller's reference as correlation only).
  - A unique index on the identity means a submission presented again under any reference returns the same id and leaves one record. A second mint does not exist to choose among.
  - It takes no id argument, so custody cannot choose, re-roll or predict the value.
  - It reads no buffer, no ciphertext and no execution state.
  - `lookup/1` is what phase 2's ask door reads.

  In one application the mint is a module with its own table and its own checks, not a separate credential. Whether that is the independence §5.2 means is open (ladon#14).
- **#8 A repeated submission returns its state; a changed one under the same id is refused.** (T-C9.) The same credential and submission id with the same canonical bytes returns the recorded state, with nothing re-run and no second receipt. Different bytes are `ladon_submission_reused`: a changed request is a new submission with a new id.
- **#9 A buffer is encrypted under its own key, and its record is write-once.** (§5.1–5.3, T-C1, T-C13.)
  - The outcome is AES-256-GCM encrypted under a fresh 256-bit key: rows in the requested form, or `{status: failed, failure: evaluation_failed}`.
  - `ladon_buffer` holds the id, the content digest (SHA-256 of the plaintext), the ciphertext, the IV, the tag and the expiry, as one record. A trigger refuses every UPDATE, so there is no rewrite and no re-pointing.
  - Each row of an operation's output has its text cut to 16 KiB on a character boundary at serialization (T-V3).
  - `binding/2` is the verification interface, for the mailbox's token check in phase 2: one named buffer's id and content digest, nothing else, no enumeration and no write.
- **#10 The keys live in node memory alone, so destruction survives a restore; the buffers expire.** (§5.2, §5.6, T-C2.)
  - `Ladon.KeyStore` holds each key in a protected ETS table that only its process writes, never in Postgres and never in a log. A database backup therefore holds ciphertext with no key.
  - Destruction removes the key first, then the record, behind its receipt.
  - `Ladon.Reaper` (every ten minutes) destroys every buffer past its ask's expiry, receipted as `expired`. The expiry is signed in the request, at most 14 days out; the ask's default of 48 hours is the investigator tooling's.
  - The cost is that a restart loses every live key, and a buffer without its key can never be released. Whether that is acceptable, or the key store must survive restarts outside the backups, is open (ladon#14).
- **#11 Receipts are write-ahead and fail closed.** (§7, T-P1.)
  - Each act's intent receipt is committed before the act runs. A receipt that cannot be written is `ladon_receipt_unwritten`, and the act does not run.
  - The outcome receipt (validated, refused, completed or failed) points at its intent.
  - An intent with no outcome after ten minutes is shown in the feed as `dangling`.
  - The receipts writer is a module argument, so a test can make the feed unwritable.
- **#12 Receipts are content-free by schema and append-only; the request's form is rendered at read.** (§7, T-C6, T-A2.) A `ladon_receipt` row has:
  - the submission and buffer ids
  - a kind from §7's list
  - a phase
  - an outcome
  - a reason (a `ladon_*` error kind)
  - a cause (refused, expired, revoked or consumed)
  - a form
  - the writer (custody, gate or mailbox)
  - its intent and an instant

  `Receipts.write/2` refuses any other field and any value outside its enum or format with `ladon_receipt_content`, and receipts that refusal as a denied attempt. The database's CHECKs say the same, and a trigger refuses every UPDATE and any DELETE outside the platform scope (a fork's discard).

  The one text the feed shows, the request's canonical form, is never written. `feed/1` renders it from the submission's signed bytes after verifying the signature again, and shows a rendering that does not verify as the fault it is.
- **#13 The initial operations are `messages.window` and `messages.by_ids`.** (§4.1; thread reply #48: the initial set is an implementation decision under the registry's review.) Each reads `kumbukumbu_message` alone and projects from `content`, `hash`, `position`, `role`, `sent_at`, `sequence` and `turn_ref`. Both apply the scope (resident, session, window) as fixed SQL text with every value a parameter.
  - `messages.window` selects by role, among `user`, `assistant`, `tool` and `system`, over a window of up to 7 days, with at most 50 rows.
  - `messages.by_ids` selects by up to 50 message hashes, over a window of up to 30 days. A hash from another session matches nothing.

  A new need is a new operation, reviewed, never a wider request language.
- **#14 What the document leaves open is waiting on Andrew and Lily, not settled here.**
  - Only the `full` return form is built. What `boolean` and `span` answer for each operation is not said, and they are refused as `ladon_form_unbuilt`.
  - The open questions are in the build plan:
    - the system's name
    - how independent the mint, gate and mailbox must be
    - the key store's durability across restarts
    - who the consent set is for a session
    - the attestation's branch and form
    - the annotation surfaces
    - receipts in the repository
    - credential issuance
    - which "submission ID" T-C9 keys on
    - T-E1's stated power

  Phase 2 does not start until they are answered.
- **#15 Custody's tables are on spec §6.10's db-only list, as `custody`.**
  - The buffers are ciphertext whose keys are never stored, destroyed by design and never to be restored.
  - The submissions, the mint log and the receipts are the access history. Custody writes them, and its reach excludes the repository (§4.2b of the document).
  - Whether another writer renders the receipts into the repository is open (ladon#14).
  - A fork copies no row of them: none is event-sourced, and a fork rebuilds by replay.

## #16 Depends on

Boundary deps, as `lib/oneiroi/ladon.ex` declares them: none.

## Ops steps

1. Deploy runs migration `20261204000100_ladon`. It creates `ladon_reader` if absent (the credential needs CREATEROLE, as `oneiroi_app`'s migration did), grants it SELECT on `kumbukumbu_message` and `kumbukumbu_session`, and grants it to `oneiroi_app`.
2. To register an investigator, generate an Ed25519 key pair on the investigator's machine, keep the private key there, and run `bin/oneiroi eval 'Oneiroi.Ladon.register_credential("<id>", "<who>", Base.decode64!("<public key>"))'`.
3. Nothing reaches custody from outside until phase 2 adds the ask and a route. Until then the interim practice (§1 of the document) is the house rule.

## Not built

- The ask and its door's verification (§3): the conversation machinery's signature check, the field reconstruction and the mint binding.
- The consent set (§5.4).
- Consent events and their attestation chain in the resident's repository (§4.2a).
- The grant (§6), with unanimity, refusal, silence and revocation.
- The release gate and its ledger and token (§4.4).
- The mailbox system, its acceptance record and its evidence store (§4.4).
- The annotation surfaces (§3, §4.1).
- Post-release custody (§5.11).
- The emergency path (§8).

Of the §11 tests, phase 1 passes the following, and the rest wait for these parts:
- T-V2 and T-V3
- T-V4 (1)–(4), and (5)'s custody half
- T-V1's custody half
- T-C1's verification interface
- T-C2, T-C9 and T-C13
- T-C10's buffer half
- T-C14's mint half
- T-C6's schema and log audit
- T-P1's custody writer
- T-E1's submission API and receipts

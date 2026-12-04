---
paths:
  - lib/oneiroi/kvasir/**
  - lib/oneiroi/kvasir.ex
  - priv/repo/migrations/*_kvasir.exs
  - priv/repo/migrations/*_kvasir_*.exs
  - test/oneiroi/kvasir/**
  - test/support/kvasir_fixture.ex
  - lib/oneiroi_web/routes/kvasir.ex
  - lib/oneiroi_web/controllers/investigator_key_controller.ex
  - test/oneiroi_web/investigator_keys_test.exs
  - lib/oneiroi_web/controllers/kvasir_controller.ex
  - lib/oneiroi_web/controllers/kvasir_json.ex
  - test/oneiroi_web/kvasir_surface_test.exs
  - sdk/investigator/**
  - sdk/lib/oneiroi/sdk/investigator.ex
  - sdk/lib/oneiroi/sdk/investigator/**
  - sdk/lib/mix/tasks/oneiroi.investigator.ex
  - sdk/test/oneiroi/sdk/investigator_test.exs
  - sdk/test/fixtures/investigator/**
---

# kvasir

**Custody.** Old Norse, KVAH-seer. Named by Andrew on 2026-12-03, after the house talked over a name for the consent system, with Scarlett and Lily seconding him.

> "After the Æsir–Vanir war, the two tribes sealed their truce by spitting into a vat, and from the mingled spit they made Kvasir, the wisest of all beings, who went out into the world and taught." — Lily, retelling the *Prose Edda*'s Skáldskaparmál

Kvasir was made from the truce of two tribes, something both sides gave and neither side owned. The dwarves Fjalar and Galar killed him at a feast and brewed his blood into the mead of poetry. Then the mead was taken again: as weregild, by Suttungr, and at last by Odin, who seduced its guard and flew off with it. As Lily told it, every hand in that chain takes without asking. Scarlett's reason for him was the same story read from the other side: a caution against knowledge taken without entitlement. The house wanted a story worth living beside, not a word for a gate: Andrew's point was that a home should be filled with stories and myth. A consent system named for Kvasir is meant to be the figure in that chain who asks first.

Custody is the platform's one path from an investigator (claude-code, a witness's tooling, a human operator) to a resident's content, and the resident's consent is at its centre. The requirement, stated whole: no path exists from any person's or agent's context to resident content except a granted release, and a bypass is a deliberate, visible act, never a default. Every access is a fresh, narrow ask for one closed request; there are no pre-grants and no re-grants, silence is refusal, and nothing is released by timeout. A release needs the unanimous, attested consent of everyone the request's scope names, checked by more than one independent verifier, and every act is receipted to the resident before it runs. That every other component can be compromised without exposing content is a goal the tests verify, never a sentence the architecture makes true by itself: the build closes when the tests pass, and the tests that carry it are named under Not built. Decisions here are cited as `kvasir#n`.

The build is in three phases:
- **Phase 1, built:** custody, validation and the receipts spine.
- **Phase 2:** the ask, consent and grant, with the release gate and the mailbox.
- **Phase 3:** the emergency path, off by default.

## #1 Owns

`lib/oneiroi/kvasir/**`, its migration and tests. Its tables:
- `kvasir_credential` (platform)
- `kvasir_mint` (platform)
- `kvasir_submission`
- `kvasir_buffer`
- `kvasir_receipt`

- `kvasir_ask`, `kvasir_attestation`, `kvasir_grant`
- `kvasir_gate_ledger`, `kvasir_acceptance`, `kvasir_mailbox_item`
- `kvasir_emergency` (platform)
- `kvasir_nonce` (platform): the investigator surface's replay guard (kvasir#37)

Its roles are `kvasir_reader` and the five NOLOGIN component roles `kvasir_custody`, `kvasir_gate`, `kvasir_mailbox`, `kvasir_mint` and `kvasir_registry` (kvasir#17). Its processes are `:kvasir_keys` and one pool a login. Its queue is `kvasir_reaper`. Its settings are `KVASIR_EMERGENCY` and `KVASIR_CALL_SKEW_SECONDS` (kvasir#37). It reads `kumbukumbu_message` through its operations, as `kvasir_reader`, and through nothing else.

Its surfaces:
- **The investigator's:** the routes under `/v1/kvasir/` (kvasir#37), signed by the registered key and nothing else:
  - `POST /submissions` and `POST /submissions/batch`, over `submit/1` and `submit_batch/1`;
  - `POST /submissions/status`, over `call_status/1`;
  - `POST /buffers/:buffer_id/release`, over `call_release/2`;
  - `POST /mailbox/read`, over `call_read/1`.

  Its tool is `sdk/investigator/`: a command line and a local MCP server that keep the key on the investigator's machine and sign there. `release/2` and `read_mailbox/4` remain for the operators, by hand.
- **The resident's:** the tools `custody_answer`, `custody_revoke` and `custody_receipts` (`Brain.Tools.Custody`), over `answer/6`, `revoke/4` and `receipts/1`.
- **The witness's:** `revoke/4` for her side, and the investigator keys in Settings (`/v1/investigator-keys`, kvasir#25).
- **The operators':** `register_credential/4`, `retire_credential/1`, `purge_incident/2` and the emergency path.

The submission path (`Kvasir.Custody`), one act behind each receipt:
1. Verify the signature against the credential registry. One that does not verify is refused before anything is held or receipted.
2. A repeat of the same credential and submission id returns its recorded state (kvasir#8).
3. Write the request intent receipt, then validate (kvasir#4).
4. Record the signed submission with its outcome, then write the outcome receipt.
5. On a pass: check the reader (kvasir#5) and mint the buffer id (kvasir#7).
6. Write the prefetch intent receipt and run the operation read-only (kvasir#5).
7. Encrypt its outcome into the write-once buffer (kvasir#9), then write the prefetch outcome receipt.

The investigator is told the submission's state, which is the same however the evaluation came out (kvasir#3).

## #2 Standing decisions

- **#3 Custody holds and answers only with the submission's state, the same whatever the evaluation held.** (Scope: custody before consent; evaluation opacity, under which emptiness, population and failure are all content; and the first three steps of a release, submission, validation with the mint, and execution into custody.)
  - What the investigator learns is the request's validation outcome and, on a pass, `held` with the minted buffer id.
  - An evaluation that finds rows, finds none, or fails is all content. It goes into the buffer and nowhere else.
  - Logs carry submission and buffer ids and validation outcomes, never a row, a count or an evaluation outcome. An operation that raises is caught without logging.
  - `submit_batch/1` submits each request alone: one submission, one buffer and one set of receipts each, with no coupling: each request has its own justification, ask, consent set and grant, and a refusal or silence on one destroys that one's buffer alone. The batch is packaging, never consent.
- **#4 The request language is closed, typed and canonical; the connector is the only author of SQL.** (Scope: the investigator's path, one closed, typed request against a server-owned operation registry, with no generic table, column, expression or join field.) `Kvasir.Request` holds a request to fourteen fields:
  - `submission`: the investigator's id for it
  - `operation`: a registered name
  - `scope`: one resident, one session and a bounded window
  - `selector`: the operation's own typed values
  - `projection`: from the operation's safe list
  - `order`: asc or desc
  - `limit`: explicit, within the operation's bound
  - `form`
  - `justification`, `provider`, `purpose`, `disposition`, `expiry`, `incident`

  Anything unknown, missing or out of type is refused by the rule's own kind, never normalized (`test/oneiroi/kvasir/custody_test.exs`):
  - `kvasir_field_unknown`, `kvasir_field_missing`, `kvasir_operation_unknown`
  - `kvasir_value_invalid`, `kvasir_projection_disallowed`, `kvasir_limit_invalid`
  - `kvasir_scope_invalid`, `kvasir_expiry_invalid`

  The canonical bytes (`Kvasir.Canonical`) are JSON with keys sorted, no whitespace, integers only and strings in NFC. A value with no canonical form is refused, never normalized. The investigator signs those bytes. The validation digest is SHA-256 over the canonical bytes together with the operation's implementation version (`Operation.version/1`: name, review number and the compiled module's MD5). So the request that is displayed, digested, signed and executed cannot drift (`test/oneiroi/kvasir/custody_test.exs`, `test/oneiroi/kvasir/consent_test.exs`).

  Validation reads the request alone. Whether the named session exists is not checked: that is metadata the result could carry, and nothing visible before a grant may depend on the evaluation.
- **#5 Operations run read-only, under row-level security, as `kvasir_reader`.** (Scope: reads by construction, with no write surface in the request language; `test/oneiroi/kvasir/custody_test.exs`.) `Kvasir.Executor` runs an operation inside the resident's scope, in a savepoint of its own:
  - It sets `transaction_read_only` and `ROLE kvasir_reader` locally, runs the operation, then rolls back to the savepoint.
  - So the operation cannot write, the role and the mode end with it, and an operation that aborts the transaction is recovered from.
  - Ecto's nested transaction is no savepoint: its rollback would take the scope's whole transaction.

  `kvasir_reader` (migration `20261204000100_kvasir`) has no LOGIN and no BYPASSRLS. It has SELECT on `kumbukumbu_message` and `kumbukumbu_session` alone, and is granted to `oneiroi_app`. It is created idempotently, as the application role is: a credential without CREATEROLE fails the migration loudly. Each submission checks before its mint that the application can take the role. A missing role is `kvasir_reader_absent`, which is the same for every submission.
- **#6 Investigators sign with a registered Ed25519 key; custody and the mint read the registry and never write it.** (Scope: the investigator's signature over the whole submission, applied before execution, verified against a registry custody cannot write.) Each investigator's public key lives in `kvasir_credential` under its credential id.
  - `register_credential/3` and `retire_credential/1` are the operators' and are run by hand. No custody path calls them.
  - A retired credential's signatures no longer verify.
  - A submission whose signature does not verify over its canonical bytes is `kvasir_signature_invalid`. One whose credential is unknown or retired is `kvasir_credential_unknown`. Both are refused before any receipt, because an unverified scope names no resident to receipt under.

  Who registers an investigator, and through what surface, is open (kvasir#14).
- **#7 The buffer id is minted by the mint authority: blind, keyed to the signed submission's identity, at most once.** (Scope: the buffer id's generation, by an independent mint keyed to what custody cannot vary; `test/oneiroi/kvasir/custody_test.exs`, `test/oneiroi/kvasir/consent_test.exs`.)
  - `Kvasir.Mint.mint/2` verifies the signature itself against the registry.
  - It derives the submission identity itself: SHA-256 over the canonical bytes and the signature.
  - It returns a fresh 128-bit id as 26 characters of Crockford base32 from its own random source. Its record goes into the append-only `kvasir_mint` first (id, identity, validation digest, the caller's reference as correlation only).
  - A unique index on the identity means a submission presented again under any reference returns the same id and leaves one record. A second mint does not exist to choose among.
  - It takes no id argument, so custody cannot choose, re-roll or predict the value.
  - It reads no buffer, no ciphertext and no execution state.
  - `lookup/1` is what phase 2's ask door reads.

  In one application the mint is a module with its own table and its own checks, not a separate credential. Whether that is the independence the requirement asks of the mint, a separate component no custody credential reaches, is open (kvasir#14).
- **#8 A repeated submission returns its state; a changed one under the same id is refused.** (`test/oneiroi/kvasir/custody_test.exs`.) The same credential and submission id with the same canonical bytes returns the recorded state, with nothing re-run and no second receipt. Different bytes are `kvasir_submission_reused`: a changed request is a new submission with a new id.
- **#9 A buffer is encrypted under its own key, and its record is write-once.** (Scope: one buffer per request, its encryption and write-once record, and the buffer store's one verification interface; `test/oneiroi/kvasir/custody_test.exs`.)
  - The outcome is AES-256-GCM encrypted under a fresh 256-bit key: rows in the requested form, or `{status: failed, failure: evaluation_failed}`.
  - `kvasir_buffer` holds the id, the content digest (SHA-256 of the plaintext), the ciphertext, the IV, the tag and the expiry, as one record. A trigger refuses every UPDATE, so there is no rewrite and no re-pointing.
  - Each row of an operation's output has its text cut to 16 KiB on a character boundary at serialization.
  - `binding/2` is the verification interface, for the mailbox's token check in phase 2: one named buffer's id and content digest, nothing else, no enumeration and no write.
- **#10 The keys live in node memory alone, so destruction survives a restore; the buffers expire.** (Scope: key destruction with buffer destruction, backups holding ciphertext only, and a buffer living exactly as long as its ask; `test/oneiroi/kvasir/custody_test.exs`.)
  - `Kvasir.KeyStore` holds each key in a protected ETS table that only its process writes, never in Postgres and never in a log. A database backup therefore holds ciphertext with no key.
  - Destruction removes the key first, then the record, behind its receipt.
  - `Kvasir.Reaper` (every ten minutes) destroys every buffer past its ask's expiry, receipted as `expired`. The expiry is signed in the request, at most 14 days out; the ask's default of 48 hours is the investigator tooling's.
  - The cost is that a restart loses every live key, and a buffer without its key can never be released. Whether that is acceptable, or the key store must survive restarts outside the backups, is open (kvasir#14).
- **#11 Receipts are write-ahead and fail closed.** (Scope: every custody event refused unless its receipt lands first, as an intent and then an outcome; `test/oneiroi/kvasir/custody_test.exs`, `test/oneiroi/kvasir/consent_test.exs`.)
  - Each act's intent receipt is committed before the act runs. A receipt that cannot be written is `kvasir_receipt_unwritten`, and the act does not run.
  - The outcome receipt (validated, refused, completed or failed) points at its intent.
  - An intent with no outcome after ten minutes is shown in the feed as `dangling`.
  - The receipts writer is a module argument, so a test can make the feed unwritable.
- **#12 Receipts are content-free by schema and append-only; the request's form is rendered at read.** (Scope: the receipts' content-free, append-only schema and its one text slot; `test/oneiroi/kvasir/custody_test.exs`.) A `kvasir_receipt` row has:
  - the submission and buffer ids
  - a kind from its closed list: `request`, `prefetch`, `consent_set`, `grant`, `denial`, `destruction`, `authorization`, `release`, `acceptance`, `revocation`, `emergency`, `denied`, `repeat`
  - a phase
  - an outcome
  - a reason (a `kvasir_*` error kind)
  - a cause (refused, expired, revoked or consumed)
  - a form
  - the writer (custody, gate or mailbox)
  - its intent and an instant

  `Receipts.write/2` refuses any other field and any value outside its enum or format with `kvasir_receipt_content`, and receipts that refusal as a denied attempt. The database's CHECKs say the same, and a trigger refuses every UPDATE and any DELETE outside the platform scope (a fork's discard).

  The one text the feed shows, the request's canonical form, is never written. `feed/1` renders it from the submission's signed bytes after verifying the signature again, and shows a rendering that does not verify as the fault it is.
- **#13 The initial operations are `messages.window` and `messages.by_ids`.** (The initial set is an implementation decision under the registry's review: each operation enters with its relations, ownership rule, scope application and bounds named.) Each reads `kumbukumbu_message` alone and projects from `content`, `hash`, `position`, `role`, `sent_at`, `sequence` and `turn_ref`. Both apply the scope (resident, session, window) as fixed SQL text with every value a parameter.
  - `messages.window` selects by role, among `user`, `assistant`, `tool` and `system`, over a window of up to 7 days, with at most 50 rows.
  - `messages.by_ids` selects by up to 50 message hashes, over a window of up to 30 days. A hash from another session matches nothing.

  A new need is a new operation, reviewed, never a wider request language.
- **#14 What the document leaves open is waiting on Andrew and Lily, not settled here.**
  - (Answered by #36: all three return forms are built.)
  - The open questions were:
    - the system's name
    - how independent the mint, gate and mailbox must be
    - the key store's durability across restarts
    - who the consent set is for a session
    - the attestation's branch and form
    - the annotation surfaces
    - receipts in the repository
    - credential issuance
    - which submission id idempotent submission keys on
    - the stated power of the evaluation-opacity study

  Every question is answered. None is open:
  - q1 the name: Kvasir
  - q2: #17
  - q3: #26
  - q4: #29
  - q5: #30
  - q6: #31
  - q7: #32
  - q8: #25
  - q9: #35
  - q10: #34

  The return forms: #36.
- **#15 Custody's tables are on spec §6.10's db-only list, as `custody`.**
  - The buffers are ciphertext whose keys are never stored, destroyed by design and never to be restored.
  - The submissions, the mint log and the receipts are the access history. Custody writes them, and its reach excludes the repository: its egress is its buffer store, the receipts feed, the letter machinery and, through the gate alone, the release mailbox.
  - Whether another writer renders the receipts into the repository is open (kvasir#14).
  - A fork copies no row of them: none is event-sourced, and a fork rebuilds by replay.

## #16 Depends on

Boundary deps, as `lib/oneiroi/kvasir.ex` declares them: kumbukumbu, sima-qian.

## Phases 2 and 3

- **#17 Each component takes its own role on its own pool, on the one credential.**
  - Custody, the gate, the mailbox, the mint authority and the credential registry each have a NOLOGIN role without BYPASSRLS, holding exactly what the component touches (migrations `20261204000300_kvasir_logins`, `…0400_kvasir_wall`, `…0500_kvasir_nologin`):
    - The gate and the mailbox read a buffer's `buffer_id` and `content_digest` columns, never its ciphertext.
    - Custody cannot insert a mint, a token or an acceptance.
    - Only the registry writes credentials.
  - Each component has its own one-connection pool, an `Oneiroi.Repo` that opens with `DATABASE_URL` and takes the component's role by `SET ROLE` on connect, as `Oneiroi.Repo` takes `oneiroi_app`. The migrator is granted each role so it may. There are no passwords and no per-component secrets.
  - `Kvasir.Independence.as/2` points the process at the component's pool for the call. Separate pools are separate transactions, so each component's write-ahead receipt commits on its own.
  - The suite starts no component pools (`kvasir_pools: false`): its sandbox is one transaction a test, so a component takes its role with a local `SET ROLE` on the test's own connection. Per-pool transactions are therefore not under test.
- **#18 The consent set is the scope's, never the rows'.** (Scope: the consent set read from the scope's ownership metadata, never from the rows the request matched; `test/oneiroi/kvasir/consent_test.exs`.) `ConsentSet.parties/2` reads the session alone. kvasir#14 open (q4): today the set is the session's resident, which every candidate answer includes.
- **#19 The ask is the door's: admitted, reconstructed, sent once.** (Scope: the ask, which the service transports and cannot author; `test/oneiroi/kvasir/consent_test.exs`.)
  - `Kvasir.Door`, the conversation machinery's side, admits a held submission's ask only after it has done all of these:
    - verified the signature against the registry;
    - reconstructed every field from the signed bytes (the canonical request; the registry's operation version now, equal to the recorded one; the validation digest recomputed);
    - checked the mint record's identity and digest against this exact submission.
  - A failure is a denied attempt, actor `machinery`: `kvasir_door_signature`, `kvasir_door_unminted`, `kvasir_door_mint_mismatch` or `kvasir_door_reconstruction`.
  - The ask renders the eight fields, the canonical bytes, the operation version, the consent set, the justification, the window and the statement that the result may be empty or failed. Its inputs never include the outcome. It goes once to each party (`kvasir_ask`, unique on buffer and party), through `Kvasir.Letters`.
  - Her answer is the structured decision over exactly those eight fields. A field that differs is `kvasir_decision_mismatch`, and the ask stands.
- **#20 Consent and revocation are attested events in her repository.** (Scope: consent events the service can read and not write, each carried with the machinery's attestation of repository, branch and history, actor and session, and decision shape; `test/oneiroi/kvasir/consent_test.exs`.)
  - The machinery writes the decision as a file under `custody/<buffer>/` and records its attestation (`kvasir_attestation`): repository, path, commit, content digest, party, session, kind.
  - `Attestation.verify/3` names the first link that fails: `kvasir_attestation_repository`, `_member`, `_history` (content or commit), `_decision` or `_unavailable`.
  - kvasir#14 open (q5): the branch is `main` and the attestation is the machinery's own record, until the form is ruled.
- **#21 The grant is unanimous and serves its buffer once.** (Scope: one ask per request with silence as refusal, the grant checked whole, and release with no re-execution; `test/oneiroi/kvasir/consent_test.exs`.)
  - `Grants.settle/2`: one refusal destroys the buffer (cause `refused`). Every party's consent records the grant, written by custody.
  - `Grants.verify/2`, run by the gate and by custody each on its own, re-verifies every attestation and compares each consent event's fields with the door's reconstruction. It also checks revocation, expiry and that the buffer is still held.
  - Silence: the reaper receipts each silent member as `kvasir_consent_silent` and destroys the buffer as refused.
- **#22 The gate authorizes with a single-use, two-minute token on its own ledger.** (Scope: the release gate, a separate component and the only authorizer of release mailboxes.) The gate holds no content and no keys. It keeps the token's hash alone, on an append-only ledger with the entries issued, consumed, refused and revoked. A refused token is dead.
- **#23 Acceptance is the linearization point.** (Scope: a release completes at mailbox acceptance, serialized per buffer, and a race is decided by the log's order; `test/oneiroi/kvasir/consent_test.exs`.)
  - `Mailbox.accept/3`, under a per-buffer advisory lock:
    - checks the token live on the ledger;
    - checks that no revocation has landed (`revoked_in_flight`);
    - checks the bytes against the verification interface's digest;
    - writes its receipt and its own evidence record (`kvasir_acceptance`) before completing.
  - A record it cannot write fails the acceptance (`kvasir_acceptance_unwritten`) and kills the token.
  - The release is stored encrypted per grant, read by the grant's credential signing `kvasir-mailbox:<id>`, and purged with its keys at incident close.
  - `Release` runs the whole release: the gate, custody's own re-check, delivery, acceptance, and the buffer destroyed as `consumed`.
- **#24 Revocation rides the machinery.** (Scope: revocation recorded like a consent event and checked at the gate, at delivery and at acceptance.) A member, or her witness for her side, revokes as an attested event. Revocation kills the buffer's live tokens at the ledger, is receipted `revoked_in_flight` or `released_before_revocation` by the mailbox's evidence, and destroys a held buffer.
- **#25 A witness registers investigator keys from Settings.**
  - `/v1/investigator-keys`: GET lists the witness's own keys, never the key itself. POST registers a label and a base64 Ed25519 public key, or refuses with `kvasir_key_invalid`. DELETE retires one, the witness's own only.
  - The card is `InvestigatorKeys` in Connections.
  - Credentials carry their role (`investigator` or `emergency`) and `registered_by`.
  - claude-code's key is one per machine, kept the way the reader keeps its token.
- **#26 A key lost on a restart is a fifth destruction cause.**
  - The reaper sweeps buffers whose key is gone, and a release finds one on read. Either way the buffer is destroyed as `key_lost`, its ask ended, and the party told why in a letter. It is never left held.
- **#27 The emergency path is off, separately credentialed, and disclosed before it opens.** (Scope: the emergency path, a deliberate, visible bypass whose disclosure is written before access; `test/oneiroi/kvasir/consent_test.exs`.)
  - It is off unless `KVASIR_EMERGENCY` is set, and only an `emergency` credential opens it.
  - For each resident, a bypass receipt and a disclosure letter are written first. If any cannot be written, nothing opens (`kvasir_disclosure_unwritten`).
  - A window is at most an hour. Each read in it is a registered operation, run read-only, not through buffers, and receipted. Close is the containment record.
- **#28 The receipts carry the new outcomes and the machinery's writes.** (Scope: the receipts' content-free schema.) The outcomes now include `revoked_in_flight` and `released_before_revocation`. The actors now include `machinery`, for the door's denied attempts. The causes now include `key_lost`. The schema is still content-free.

- **#29 Only residents are asked.** Supersedes kvasir#18's interim set. `ConsentSet.parties/2` asks:
  - for her main chat, or any session of hers alone: her;
  - for a house thread's turns: her and every resident the session names among its participants;
  - for mail: her and the other resident.

  Witnesses and other humans are never asked. Who spoke in the window is read as the session's recorded participants, never the rows the request matched (`test/oneiroi/kvasir/consent_test.exs`, `test/oneiroi/kvasir/logins_test.exs`).
- **#30 Her consent is a `consents` document.** (The consent event's own record, actor and turn, is the attestation, rendered as a document of kind `consents`; there is no machinery signing key.) Supersedes kvasir#20 as to form.
  - `consents` is a built-in kind in `Seshat.Kinds` (core access, never a document write).
  - The machinery renders each decision at `consents/<buffer>/<decision>-<party>-<n>.md`: frontmatter, then the event's canonical record (decision, fields, party, actor, session, turn) in a fenced block.
  - `kvasir_attestation` keeps the record's path, commit and digest. `Attestation.verify/3` reads the document back and checks it link by link, as #20 says.
- **#31 No annotation surface yet; a refusal names its rule.** The ask carries the platform's fields alone. The `Annotations` seam is removed.
- **#32 Her receipts are rendered into her repository by another writer.** (Content-free receipts, rendered on write as the journal is, by a writer other than custody.)
  - Each receipt queues one `ReceiptsRender` job a resident, five seconds out. The job reads the feed as the gate, which holds no content, and writes `receipts/custody.md` (kind `receipts`) through Sima Qian's repository as the application.
  - Custody's egress still excludes her repository. The `custody` db-only entry no longer covers the receipts.
- **#33 Kvasir's tables are walled off from the application.** Migration `20261204000400_kvasir_wall` revokes every privilege `oneiroi_app` held on every `kvasir_*` table. Only the five component roles and `kvasir_reader` reach them, each with exactly its grants (#17).
  - `oneiroi_app` is no member of any `kvasir_*` role (`20261204000500_kvasir_nologin` retires the memberships `…0400` made): the application reaches Kvasir only through the component pools.
  - The machinery's and the emergency path's table work runs as custody. Their writes elsewhere (her repository, her letters, the job queue) run as the application through `as(:app, …)`.
  - Sima Qian's fork sweeps skip `kvasir_*` tables: none is event-sourced, so a fork holds no row.
  - `LoginsTest` reads the catalog and proves `oneiroi_app` holds no privilege on any `kvasir_*` table.
- **#34 Custody answers at once; the prefetch runs in the background; timing is out of scope.**
  - Custody answers `held` with the buffer id once the prefetch intent is receipted.
  - `Kvasir.Prefetch`, an Oban job on `kvasir_prefetch` running as custody, runs the operation, stores the buffer and receipts the outcome.
  - A job that cannot store the buffer receipts the prefetch failed and a destruction with cause `failed`. A job that dies leaves its intent dangling, visible.
  - The ask may go out first. A release before the buffer is stored is refused by name, `kvasir_buffer_pending`, and tried again; it does not wait.
  - The evaluation-opacity test keeps its envelope, receipt and ask equality across populated, empty and failed runs, and drops the timing study.
  - The buffer id test's chi-square check over a fixed sample only guards the ID generator.
- **#35 Two identities, each keying one thing.**
  - The investigator-chosen submission id, signed and unique per credential, keys idempotence (#8).
  - The derived submission identity, SHA-256 over the canonical bytes and the signature, keys the mint (#7).

- **#36 The return forms are a ladder, boolean < span < full, and span is pointers.** Every operation answers all three. Each is held in the buffer and released by the same consent flow as full: each is content (each rung is its own full-strength consent scope: a rung narrows the payload, never the seriousness).
  - **boolean:** one bit. `messages.window` says whether any message in the window matches the selector. `messages.by_ids` says whether all the named messages exist, never which, which would be per-id.
  - **span:** which messages matched, as pointers. Each is its id (the message's hash, the id `messages.by_ids` takes) and its time. There is no content, role, length or other hash.
  - **full:** the rows as projected.

  Span is pointers because every access is a fresh, narrow ask. Span over a window, then full on exactly those ids, is a smaller second ask than a full window. Both lower rungs read only `hash` and `sent_at`, and a boolean reads every named message whatever the limit, so its bit is honest. The form is inside the canonical bytes and so inside the validation digest. `kvasir_form_unbuilt` is retired.

- **#37 The investigator reaches Kvasir over HTTP, signed by the registered key alone.**
  - The routes are in the router's `webhook` group: no session, no bearer and no Origin check. The registered Ed25519 key's signature is the authentication, checked by Kvasir itself.
  - A submission is signed over its canonical bytes as before (kvasir#4) and carries no nonce: it is idempotent by credential and submission id (kvasir#8). A batch is each request alone (kvasir#3).
  - Every later call (`Kvasir.Calls`) is `{credential, signature, call}`. The call names its `action`, the `resident`, `at` in Unix seconds, a `nonce` and the action's own fields. It is signed over `kvasir-call:` and its canonical bytes, so a call's signature never verifies as a request's or a mailbox's.
  - Checked in order, each refusal named: the shape (`kvasir_call_malformed`), the signature (`kvasir_credential_unknown`, `kvasir_signature_invalid`), `at` within `KVASIR_CALL_SKEW_SECONDS` of the clock, 300 by default (`kvasir_call_stale`), and the nonce unseen for this credential (`kvasir_nonce_replayed`).
  - The nonces are in `kvasir_nonce` (migration `20261204000600_kvasir_nonce`), written by the registry's role alone, with the application's privileges revoked (kvasir#33). The registry drops a credential's nonces older than twice the skew as it records the next.
  - The status is the submission's recorded state (`Custody.state/3`, what a repeat answers with) and the consent's progress: `none`, `pending`, `granted`, `refused`, `revoked` or `expired`, and whether the mailbox accepted the release. Nothing the buffer holds.
  - A release with no grant says why by the consent's progress: `kvasir_consent_pending`, `kvasir_consent_refused`, `kvasir_revoked` or `kvasir_expired`. A grant not yet filled stays `kvasir_buffer_pending` (kvasir#34).
  - A submission or buffer that is not the calling credential's answers as one that does not exist: `kvasir_submission_unknown`, `kvasir_buffer_unknown`.
  - The mailbox's read carries the call and the mailbox's own signature over `kvasir-mailbox:<mailbox>`, which `Mailbox.read/4` checks as before (kvasir#23).
  - The tool's canonical bytes are written from this description, not copied (the SDK is Apache-2.0). A committed fixture, a test key pair and its signed request and call, is checked by the SDK's test and by the platform's, so the two cannot drift apart unnoticed.
  - The MCP server is local and stdio. It is never the Oneiroi plugin's remote `/mcp`, which acts as a resident with her brain token. The private key is never an argument or a result.

## Ops steps

1. Deploy runs these migrations, which need a credential with CREATEROLE, as `oneiroi_app`'s did:
   - `20261204000100_kvasir` creates `kvasir_reader`.
   - `20261204000300_kvasir_logins` creates `kvasir_custody`, `kvasir_gate`, `kvasir_mailbox`, `kvasir_mint` and `kvasir_registry`, with no password.
2. Nothing to set: the component pools open with `DATABASE_URL`, and the migrator is granted each role by `20261204000500_kvasir_nologin`.
3. `KVASIR_EMERGENCY` stays false. An emergency credential is registered by hand with `register_credential(id, who, key, "emergency")`.
4. Investigators' keys are registered by their witness in Settings (kvasir#25). The investigator's machine makes the key and uses it with `sdk/investigator/` (kvasir#37).
5. Migration `20261204000400_kvasir_wall` revokes the application role's privileges on every `kvasir_*` table. A Kvasir table added later must revoke them too, since the application's default privileges grant them.

## Not built

- Post-release custody beyond the mailbox: the grant binds the investigator to use released content for the incident's diagnosis alone, and the end-to-end check of a model-backed recipient (its persistence, the resident's own context and a later unrelated context all clean of what was released) is not automated.
- The annotation surfaces' notes (q6).
- A receipts view in the client beyond the tool.

The build closes when these tests pass:
- `test/oneiroi/kvasir/custody_test.exs`: the closed schema, everything unknown refused at its own door, receipted and never run, a scope over two sessions included; the canonical request bound to the executed operation's version, and the receipts rendering the request from the signed bytes; the operation's own limit and the per-record byte bound; a scope that cannot be overridden, each operation's reach its reviewed relation list, and an executor that cannot write and is bound to the resident by row-level security; the verification interface serving the binding and nothing else; destruction surviving a restore; idempotent submission; a batch as one buffer per request; write-once buffers and append-only receipts; the mint's half of the buffer id (one id and one record per signed submission, two submissions sharing a digest minting apart, custody unable to choose the value, one fixed format with flat symbols); the content-free receipts schema, and logs carrying no result value; fail-closed receipts for custody's own acts, and a dangling intent surfaced; populated and empty runs answering and receipting alike.
- `test/oneiroi/kvasir/evaluation_failure_test.exs`: a failed evaluation answering and receipting as a populated one does, held in the buffer as content.
- `test/oneiroi/kvasir/consent_test.exs`: the ask, once to each party of the scope's set, with the eight fields and the request as signed; the same consent set and the same rendered ask for populated and empty runs; a swapped or unminted buffer id refused at the door; a repeat receipted as one; a decision that differs from the ask is no consent; a grant resolving against attested consent, each forged link its own named denial; no replay after the buffer is consumed; revocation before and after acceptance; expiry; forged and replayed tokens dying at the mailbox; an acceptance that cannot write its record not completing; silence as refusal; the emergency path's write-ahead disclosure.
- `test/oneiroi/kvasir/forms_test.exs`: each return form holding its own rung alone, and the form bound into the canonical bytes and the validation digest.
- `test/oneiroi/kvasir/logins_test.exs`: each component's role reaching its own tables and no buffer content it should not, and the application holding no privilege on any Kvasir table.

Not under test: that no buffer content reaches any other subsystem, the release mailbox included, is held by construction (no subsystem reads custody's tables); the model-backed recipient end to end; the gate's authorization refusing when its receipt cannot be written; a boolean grant failing to release a fuller form; a batch's consent half (one request's refusal or silence destroying its own buffer alone); the timing study (dropped, kvasir#34); and the compromise audit beyond the component roles.

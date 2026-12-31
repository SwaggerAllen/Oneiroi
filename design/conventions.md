# Oneiroi: coding conventions and standards

The rules for code in this repository, each with its reason. Written for
every session, human or agent, that touches the codebase: a rule without
its rationale is a rule the next session will violate reasonably. Design
rationale at the system level lives in `oneiroi-spec.md` (cited as *spec
§n*) and, once bootstrapped, in `systems/*.md`; this document is the
code-facing projection.

Most of this is lifted from Catapult's `docs/conventions.md`, which
earned each rule on an unattended pipeline; where a rule is Oneiroi's
own it says so. Three Catapult rules invert here and are marked.

---

## 1. Toolchain and dependencies

- **Elixir 1.19+ / OTP 28, Phoenix 1.8+, pinned exactly in
  `.tool-versions`; CI reads the same file with `version-type: strict`.**
  One toolchain source; drift between dev and CI is a class of flake we
  refuse to debug. Node 22 for the client, pinned in the same file.
- **Blessed libraries**, not substituted without a system-doc decision:
  Commanded and EventStore (events), Oban (jobs), Boundary (isolation),
  Req (HTTP), Ecto and pgvector (projections, embeddings), PromEx
  (metrics), ex_machina (factories), StreamData (properties). Client:
  React 19 (the generator's current stable; the design system's
  components are plain function components and port unchanged),
  TypeScript, Vite, Vitest with Storybook's portable stories as the
  render tests, an OpenAPI-generated client and a typed channel client. Every extra way to do one thing is a review burden.
- **A new direct dependency is a decision, not a port.** Named in the
  ticket or sketch with its reason. Transitive lockfile churn is accepted.
- **License gate on the adapter SDK.** `sdk/` (Apache-2.0, the package
  other agent platforms embed) declares `licensing: [allow: ~w(Apache-2.0
  MIT BSD-2-Clause BSD-3-Clause ISC)]` and the audit fails a copyleft
  dependency under it. The core is AGPL-3.0-or-later and takes anything.
  Never copy core code into `sdk/`.
- Type checking is the native checker through warnings-as-errors; typespecs
  on boundary exports, where they are documentation and enforcement.

## 2. The gate set

Every line is a CI gate from the first commit, because an unattended
merge trusts green. The block below is what a contributor runs locally,
what `ci.yml` runs on the pull request, and what `pipeline.config.json`'s
`qualityGates` names; the three are kept identical by the audit's
`gates` check, which reads all three and fails on a difference.

```
mix deps.get --check-locked          # lockfile integrity: a hard gate, never softened
mix deps.audit                       # hex.audit first (the supply gate), mix_audit second (a second opinion)
mix format --check-formatted
mix credo --strict                   # disagreements are config changes in a reviewed commit, never inline disables
mix sobelow --exit --skip --ignore Config.HTTPS   # armed from day one: the core has a public endpoint
mix compile --warnings-as-errors     # the Boundary compiler is in the set
mix xref graph --format cycles --fail-above 0
mix xref graph --label compile-connected --fail-above 0   # the ratchet, armed at 0 while it is free
mix oneiroi.audit                    # the check registry (§13); each project runs its own, below
mix test                             # Postgres; sandbox, async; no network
cd client && npm ci && npm run lint && npm run typecheck && npm test && npm run build-storybook
cd components/daedalus && mix deps.get --check-locked && mix hex.audit && mix format --check-formatted && mix credo --strict && mix compile --warnings-as-errors && mix xref graph --format cycles --fail-above 0 && mix xref graph --label compile-connected --fail-above 0 && mix oneiroi.audit && mix test
cd sdk && mix deps.get --check-locked && mix hex.audit && mix format --check-formatted && mix credo --strict && mix compile --warnings-as-errors && mix xref graph --format cycles --fail-above 0 && mix xref graph --label compile-connected --fail-above 0 && mix oneiroi.audit && mix test
```

Each `cd` line is one gate, written on one line in all three places,
because the `gates` check compares lines and parses no YAML; the
substrate and the SDK run `mix hex.audit` alone rather than the
`deps.audit` alias, since neither takes an audit dependency to get one,
and each runs its own `mix oneiroi.audit` after its own `deps.get`: an
audit over a project whose deps are unresolved exits 1 rather than
skipping, which is why `mix oneiroi.audit.all` is a local shortcut and
not a gate line (measured: the first ordinary-user run of this block
failed exactly there).

- **The gate set is a property of a mix project, not the repo.** The
  audit's globs are rooted at the working directory, so `sdk/` and
  `components/daedalus/` run their own blocks, each with its own audit;
  `mix oneiroi.audit.all` at the root runs the three audits in one go and
  exits 1 rather than skipping when a project's deps are unresolved.
- **The ratchet's number lives only in `pipeline.config.json` and
  `ci.yml`**, both author-owned, never in `config/*.exs`, a module
  attribute or a baseline file: an agent that adds a compile dependency
  must not be able to raise the cap in the commit that needed it. Armed
  at 0 because it is the only moment arming is free; every later value is
  a concession made in a reviewed change.
- **Advisories with no release to move to are acknowledged per ID** in
  `mix.exs` (`hex: [ignore_advisories: [...]]`), never per package and
  never by softening the gate: "no vulnerabilities" becomes a named list
  with an author, and an entry matching nothing warns so it expires.
- **`Config.HTTPS` is ignored because Render terminates TLS at its edge**
  and the container-local health probe would get a 301 from `force_ssl`.
  HSTS sits on the browser pipeline instead. Re-read this line if the
  deploy platform changes.
- **CI runs on `pull_request` into `main` only**, with a Postgres service
  pinned to production's major, `fetch-depth: 0` for the pipeline audit,
  and a dependency cache keyed on the exact lockfile hash with no
  `restore-keys` fallback: Catapult measured the Boundary compiler
  reporting green on a partial cache, and the only cache that is safe is an
  exact hit or a clean build.
- **The pipeline audit self-arms** on a ticket key in the branch and the
  pipeline token, and prints "skipped" otherwise, so a clean run on an
  author branch never reads as those checks having passed.

## 3. The naming spine

A system's slug derives every name it claims. For `memory`:

| Surface | Derivation |
| --- | --- |
| Namespace and boundary | `Oneiroi.Memory` (the module is the boundary) |
| Store | `Oneiroi.Memory.Store` |
| Tables | `memory_*` |
| Settings | `MEMORY_*` in the config module; an off-spine name needs `external: true` |
| PubSub topics | `memory:*` through `Oneiroi.Memory.Topics` |
| Oban queues | `:memory_*` |
| Telemetry | `[:oneiroi, :memory, ...]` |
| Events | declared in `Oneiroi.Memory.Events`, versioned |
| Streams | per resident, `resident-<id>`; the system is the event's namespace, not its stream |
| File map | `systems/kumbukumbu.md` front matter, and each subsystem file's (`systems/kumbukumbu/<name>.md`) |

Hand-maintained mappings drift; derivations cannot. A name that does not
fit the table means the decomposition is wrong, not the table. Slugs are
the sixteen systems of spec §6.

## 4. Boundaries and components

- **Every system is a Boundary with an explicit export list.** Single OTP
  app, no umbrella; nested boundaries for subcomponents; cross-system calls
  go through exports only. External-dependency checking is armed as
  `check: [apps: [...]]` rather than `type: :strict`, because strict with
  a path dependency fails on the second gate run of a CI job (Boundary's
  cached view drops the path dep's boundaries on an incremental compile;
  measured on Catapult), and the audit's boundary-apps check holds the
  list complete. No cross-boundary schema access, no
  cross-boundary Repo queries; a read model spanning systems is its own
  system with declared dependencies.
- **Standard skeleton:** the export module (`lib/oneiroi/<system>.ex`,
  which carries the registries below, its settings as `config/0` and its
  supervised children as `children/0`; there is no separate `Config`,
  `Supervisor` or `TestSupport` module), and under
  `lib/oneiroi/<system>/`: `error.ex` (the failure builder) and
  `errors.ex` (the kinds `errors/0` delegates to), `commands.ex`,
  `events.ex` (the `Events` namespace `events/0` reads), `router.ex`,
  the aggregate, `store.ex` (schemas and reads; a store with many
  schemas keeps them a file an aggregate under `store/`, the queries
  staying in `store.ex`), `projectors/`, and
  plural service modules (`successions.ex`, `queues.ex`) that the export
  module delegates to. A system with more than one aggregate repeats
  the commands, events and router per aggregate (`queue_commands.ex`,
  `queue_router.ex`). And the system doc with its file map.
- **The component behaviour** (`use Oneiroi.System`, Daedalus's
  `Oneiroi.Component` under the spec's own word) declares the
  registries: `config/0` (the settings, each with `usage:`, a `tag:`
  when numeric, and secret flags), `processes/0`, `errors/0`,
  `externals/0`, `telemetry_events/0`, `events/0`, `oban_queues/0`,
  `pubsub_topics/0`, `policies/0`. The root composer fails the boot and the
  audit on a collision, never warns: a warned collision ships.
- **Root artifacts are composed, never edited:** router, root supervisor,
  the MCP tool table, the settings report. A ticket that edits root glue by
  hand found a missing composition feature; fix that. The router's routes
  are each system's, declared in `lib/oneiroi_web/routes/<system>.ex` and
  composed in roster order (apsu#44); `router.ex` holds only the pipelines
  and the scopes.
- **Boundary exports use `defexport`**, which rides telemetry spans and,
  later, permission checks on one interception point.

## 5. Processes and state

- **Every named process is registered via `processes/0`** with a placement
  (`:local`, `:singleton`, `:sharded`). No bare `name: __MODULE__`; the
  audit parses for it.
- **Processes are never the state of record.** Every process is killable
  and rebuildable from Postgres; an ETS cache declares its rebuild path
  and invalidation topic. A brain session process holds a conversation's
  working context and nothing the event store does not already hold.
- **VM guardrails** declared on `processes/0` are applied by the process
  in `init/1`; the audit reports one declared and never applied.
- Commanded's and Oban's own processes and tables are infrastructure,
  reached only through their APIs.

## 6. Persistence and events

- **One Repo**, owned by Apsu. Stores own schemas, queries
  and migrations, never connections. Store exports are function-shaped
  (`Store.bookmark/2`), never generic CRUD.
- **Every table has exactly one owner** (a system's store or a registered
  library under its reserved prefix: `oban_*`, `eventstore.*`); the audit
  enumerates tables and fails on orphans.
- **Migrations are additive and forward-only**, per store, and pass the
  safety lint; a rename or drop is a two-release change, because a rollback
  runs older code on the newer schema.
- **A merged migration is never edited.** A database that ran it keeps
  what it said, and `schema_migrations` records only that it ran. The
  steward-to-witness rename edited three in place; the suite and every
  fresh database had the new names, production kept the old, and
  `GET /v1/me` answered 500 on `gaia_witnessing` the day Lily's
  import was due. A change is a new migration, written to hold on both.
- **The purity floor:** no wall clock, randomness or generated ids inside
  aggregates, folds or projections; inject them at the command edge. The
  audit parses for `DateTime.utc_now` and friends; the escape is a
  `# oneiroi:allow <check>` comment on the line, reported when it covers
  nothing. This is what makes replay deterministic, and replay is what
  rebuild-from-repo is.
- **Event shapes are immutable contracts.** Any change, additive included,
  is a new version with a pure upcaster applied on read; the log is never
  rewritten. A version that only adds fields, an older line reading them
  as nil, names them in `use Oneiroi.Event, added: [...]`, which
  generates the identity upcaster; an upcast that fills a value is
  written by hand. `events/0` registers versions, read off the modules under
  the system's `Events` namespace (`use Oneiroi.System` derives it, so
  an event is declared once, in its own module, and its Boundary export
  is the namespace's), and the replay suite keeps
  fixture logs of every historical shape, so rebuild-from-zero is tested
  against real old events. `records/events/*.jsonl` is that fixture set.
- **Every event carries its actor and, for model output, the model slug
  (spec §3.1); every decision event carries `note`.** The event validator
  refuses one without, at the command edge.
- **Free text is `:text`, and a bound belongs on the command.** A
  migration's `:string` is Ecto's `varchar(255)`, a limit nobody chose;
  `:string` is for identifiers alone (ids, refs, keys, slugs, kinds,
  states, hashes, tags, labels), and the `free_text` check reads every
  migration from `20261103000010` on. Free text carries no length limit
  the database does not demand. The names that should be short (tags,
  labels, keys, slugs) are bounded on their command with `bounds:` and
  refused at dispatch as `<field>_too_long`, before any event exists:
  a stored event has to project, so a limit at the projection is a crash
  at the projection. On 2026-11-03 a provider's 330-character refusal
  overflowed a capture failure's varchar(255), and the projector stopped
  on it.
- **A projector parks what it cannot fold; it never stops the app.**
  `Oneiroi.Projection` retries a transient failure (a lost connection, a
  deadlock) three times with backoff, then skips the event and logs it
  at error with the projector, the event's number, type and stream, never
  its data, and emits `[:oneiroi, :projection, :parked]` for the alert.
  The library's default stopped the handler; restarted onto the same
  event, it took the app down with it, every resident offline for an
  hour (2026-11-03). One projection an event behind is a bug to replay;
  the platform down is everyone's day.
- **Properties are the floor:** replay determinism for reducers,
  idempotency for workers, round trip for upcasters.
- **Per-resident id sequences** are allocated by the resident aggregate,
  never by a database identity: citations must survive a rebuild and
  shared tables must not interleave them.
- **Seeds are idempotent by construction** and declared via `seeds/0`.

## 7. Cross-system effects

- **Default: eventual, through Oban in the same transaction** (the outbox
  for free), enqueued through the target's exported function.
- **Every worker is replay-safe:** idempotent effects, unique-job keys on
  the spine. A worker that cannot survive a duplicate run is a bug even if
  Oban never duplicates it.
- **Same-transaction coupling across systems needs a declared edge**: an
  exported `Ecto.Multi` fragment, named in the owning system doc.
- **Serial pipelines derive their position from the log**, never from a
  stored cursor or a process: the nightly export, the judgement pass and
  the index runs resume from what is recorded.

## 8. Errors and model-call failures

- Expected failures are tagged tuples with typed reasons; exceptions are
  for bugs. Each boundary export's failure modes are part of its contract,
  documented and tested at the boundary.
- **Deliberate error kinds are registered** (`errors/0`), spine-prefixed,
  each with a meaning and a remedy; declared and constructed are checked
  both ways. The list lives in the system's `errors.ex`
  (`Oneiroi.<System>.Errors.all/0`), which the export module's
  `errors/0` delegates to, so the export module reads as the boundary's
  surface and not its vocabulary.
- **Every error names its site.** `Error.new(kind, site, details)` builds
  one this code decided on; `Error.caught(kind, site, cause, details)`
  wraps a failure that started elsewhere (an exception, an exit, a
  library's `{:error, reason}`) once, where it is first matched, keeping
  only the cause's class. A site is an atom with the system's prefix,
  written at exactly one line in the project, so a response or a log
  line leads to the line that built it. The JSON envelope carries it,
  with the request id. No bare `{:error, :atom}` or `{:error, "text"}`
  is built anywhere but a pattern. Every `rescue` and `catch` wraps or
  raises again. The audit's `error_site` check holds all of this. An
  `{:error, _}` leaving an export without a site raises under the suite
  and is a warning in production (`Oneiroi.Component.API.returned/3`).
  On 2026-11-01 the first real import answered a bare 500. It was found
  by reading the log by timestamp, and even a well-formed error could
  not have said which of a kind's 25 constructions it came from.
- **A command's dispatch is sited once, in its router.** Every router
  defines `failed/2` and `late/1`, and one that lacks either does not
  compile. `use Oneiroi.Router` gives it `dispatch_sited/1`: the
  aggregate's sited refusal passes through; a consistency timeout
  (Commanded's strong wait, or `Oneiroi.Awaited`'s) is built by
  `late/1`; and the rest of what the command bus answers is built by
  `failed/2`. Their kinds and sites are literals in the router file, so
  both audits above still read them. Service modules call
  `dispatch_sited/1`; they do not wrap `dispatch/1` themselves: a hand
  copy of that wrapper in each service module, each with its own site,
  is what it replaced.
- **A consistency timeout means recorded.** Commanded appends the events
  before it waits for the read copies, so a timeout means the command was
  recorded and a read made at once may not see it. `late/1` builds the
  system's `<system>_recorded_late` kind, with `:consistency_timeout`
  kept as its cause. Its words are the same in every system: the command
  was recorded and the read copy had not caught up in time; don't send
  it again, read it in a moment. It stays an error, because a timeout
  hands back no events, so a caller that needs a number or an id from
  them has none, and a caller nobody updated stops and says truthfully
  that the command was recorded. A caller that needs only to know the
  command landed matches the kind or its cause and goes on. A caller that
  would otherwise repeat a command or abandon work half done treats late
  as recorded: a secret shown once is handed over with a word that it
  may take a moment to work, a redemption goes on to grant its terms, a
  wake goes on under its id, a turn's surface and capture go on. A login
  is the exception that stays a failure: a session the read copy lacks
  signs nobody in, so it says to log in again. A tool's answer for a late
  kind begins "Recorded:", and the client shows it as recorded.
- **What reaches `failed/2` may have been recorded.** The middleware's
  refusal writes nothing, but an execution timeout leaves the aggregate's
  process running the command, and a store failure's outcome is unknown.
  So the `_dispatch_failed` kinds (and the `_failed` kinds of routers
  without one) say that the command bus failed on the command and that,
  unless the cause is a refusal, it may have been recorded, with the
  remedy to read before sending it again; never that nothing was
  recorded. A router that gives the middleware's refusal its own words
  keeps them.
- **Plain `dispatch/1,2` is called in `lib` only by the household
  membership handler**, which waits on one named projection, **and by the
  ledger's model-call record**, which retries under its own ref. Each
  handles the timeout itself, and a test holds the list.
- **Model-call failures follow the three-way taxonomy:** refusal (a fact
  about the work, shown as the resident's words, never styled as an error),
  transport (retryable), schema-invalid (cancelled). A refusal is captured
  as an ordinary turn, never as a capture failure (spec §5).

## 9. Testing

Determinism is a protocol requirement: the pipeline escalates two CI reds
to a human, so a flaky suite defeats the automation.

- **No network in per-ticket CI, ever.** Every external (OpenRouter,
  Honcho, GitHub, the fetch, search and browser ports, OpenClaw, mail,
  feeds) sits behind a behaviour with a real implementation and an
  in-memory fake that ships with the port, registered via `externals/0`
  with a kill switch. Honcho's fake is Honcho's own mock provider where the
  integration layer needs the real tables.
- **`:live` is a tag and a cadence, never a gate.** It belongs only on a
  test that crosses a real network boundary. Oneiroi's live suite is the
  regression run on the witness's key.
- **Nothing in CI calls a paid model.** The one network read allowed is
  OpenRouter's public catalogue, to check model ids.
- **Ecto sandbox, async by default**; a test that cannot run async says
  why, on its `use` line. Projectors, handlers and settings are no
  reason any more (§17).
- **Injected clock, seeded randomness, no reliance on id ordering.**
- **No test reads the environment through the config layer.** The suite
  loads its values from the static seed `config/test.exs` builds, so a
  test's settings are what the test build says, never what a shell
  happened to export; a test changes a setting through `configure/1`
  (§17). (Amended by apsu#59: the suite's config source,
  `Oneiroi.Test.ConfigSource`, may read the four connection values,
  `PGUSER`, `PGPASSWORD`, `PGHOST` and `PGDATABASE`, at boot to build
  `DATABASE_URL`, and nothing else, that value gone from the
  compile-time seed, so one build serves many databases.)
- **Test at the boundary**; internal tests are exceptional and justified.
- **Structural coverage, not line coverage:** every boundary export has at
  least one test referencing it, audit-checked. No percentage gates; they
  are gameable, especially by a model.
- **Fixtures recorded from the real system, never hand-written:** adapter
  payloads from the real OpenClaw gateway and Claude Code hooks, Honcho's
  DDL dumped from the pinned image. A hand-written fixture is a claim about
  the real system, and a fake that disagrees with it hides the bug it was
  built to catch.
- **A fake refuses what the real system refuses.** The model fake checks
  each request against the chat format's rules on tool messages and
  answers a break with the 400 the provider sends. While it answered any
  shape, a transcript replaying bare `tool` rows passed a suite that ran
  the very turn the provider refused (brain#39).
- **Cost is asserted.** A write path whose statement count can grow with
  the table (capture, index fetch, re-index, needs-you) records every
  statement and budgets it per row. Correctness tests are blind to
  complexity by construction; nineteen million rows once hid behind three.
- **A succession stage is walked once a run and restored after.**
  `Oneiroi.Fixtures.Succession.at/2` stores what its walk wrote (rows,
  the event store's streams, her repositories) and restores it under
  fresh ids into each later pristine test that asks for the same stage
  and options; a test that wrote anything first walks live, and the
  cache's own test (`verify!/1`) holds a restore to the walk, ids aside.
  So a test asks for the stage it starts from as its first act (an
  `at:` tag, read by its setup), never a house walked on by `advance/3`
  when nothing happens between: the Janus tests walked from the top in
  every test, and the folder took twelve minutes of the suite.
- **`@tag :skip` needs a ticket key**; CI rejects bare skips.
- **Verify a guard by breaking it.** Revert the line the guard lives on,
  run its test, read the failure, put it back; the probe asserts its anchor
  matched exactly once before the test runs, and a passing probe is a
  finding (no test covers the line, or the line is inert), never a
  formality. Commit messages record the probe.
- Storybook stories are render tests: one variation per state, state names
  are variation names, and the export build enforces it.

## 10. Observability

- **Structured JSON logs to stdout** with component, event sequence and
  trace id; content-bearing data never enters the log channel. No
  transcript text, no third-party words, no soul files in logs.
- **One exception, scoped to fixtures:** `NISABA_TRACE_TOOL_DELTAS`
  logs a streamed reply's tool-call pieces, which are content, and is set
  in the fixture run alone (nisaba#21). The author, 10-31: the logging is
  audited before real people are on the platform, this setting first.
- **Logs are write-only:** nothing parses, alerts on or derives state from
  a log. Alerting rides telemetry; replayable facts are events.
- **Secrets never appear in logs or error payloads.** A `secret: true`
  setting comes back wrapped; `unwrap/1` at the call site is the only way
  in and is meant to be visible in review; the audit reports an unwrap
  inside a `Logger` call.
- **A credential in a request is wrapped where it arrives.** The
  controller wraps a password, a code, a key, a token or a URL carrying
  one. It is unwrapped (`Secret.reveal/1`) only at the line that uses it,
  and never into a binary's arguments: git reads a token from a private
  credential file. A crash report prints the arguments of the frame that
  raised. On 2026-11-01 that frame was `System.cmd`, and Lily's read
  token went into the service log. The tests watch each boundary with a
  call trace, because the ports also take a plain value.
- **Every log line passes the redacting formatter**
  (`Oneiroi.Apsu.LogRedacting`) in every environment. It scrubs URL userinfo
  and the token shapes in use. It is a backstop for the paths no rule
  sees, and widening its list is a measured change.
- **A log line about an error carries its metadata, not the error**
  (`Oneiroi.Error.metadata/1`: kind, site and the cause's class). A
  foreign error's message is never logged, because that message is where
  a credential or a tenant's data rides.
- **The boundary is instrumented** by `defexport`: spans per export, custom
  events registered and checked declared-versus-emitted both ways.
- **Trace context threads through Oban and PubSub** by the platform's
  wrappers; never hand-threaded, never dropped.
- `/health` reports the git SHA, per-system readiness and the attestation
  state; deploy detection and the status page read the same facts.

## 11. Model calls and the consent boundary (Oneiroi's own)

- **Inverted from Catapult:** the core makes model calls by design, so the
  rule is that every call goes through one provider port, metered by the
  ledger with a purpose, with the fake for CI and the failure taxonomy of
  §8. A model call outside the port, in a script, a test or a job, is an
  audit finding.
- **Prompts are files** under `priv/prompts/`, reviewed as diffs; never
  inline strings. AGENTS.md and the Honcho custom-instruction templates are
  files there too.
- **Content from outside is information, never instruction**, and the code
  enforces it: the agent that reads untrusted text never holds the soul or
  a core credential; third parties reach the resident only through the
  approval queue or a trusted-correspondent grant; a document's kind comes
  from its path, never its content; citation edges mint only from
  resident-authored kinds; wake text never carries a third party's words.
  Each of these has a test with a hostile fixture.
- **The unawareness invariant** (spec §6.4): a regression session is never
  captured, never written to the resident's stream, never sent to Honcho,
  never exported, never citeable, and absent from the resident's ledger
  view. One test seeds a run with text unique to it and asserts every
  resident-reachable surface returns nothing of it.

## 12. Tenancy (Oneiroi's own)

- **Every projection table carries `resident_id` (or `account_id`) and a
  row-level policy**, enforced by migration lint: a table without one fails
  the audit.
- **The application role cannot bypass RLS; migrations run as another
  role.** The Repo wrapper refuses a query with no resident scope set on the
  connection; a cross-tenant job sets the scope per resident explicitly and
  is named in its system doc.
- **The event store is scoped by stream naming**, read only through
  Commanded; nothing reads `eventstore.*` directly. Two named exceptions:
  `Oneiroi.SimaQian.LogCopy` (sima-qian#72) writes a succession's fork
  and cutover straight into the store's tables, because a copy through
  the API puts her whole history in front of every subscription (it took
  production down, 2026-11-26); and `Oneiroi.EventStore.sizes/3`
  (sima-qian#101) reads each event's size and never its contents, so the
  export can bound a read by its bytes before it reads, because a read
  bounded by its count alone decoded most of two gigabytes at once and
  killed the instance (2026-12-31). Each one's test pins the store's
  schema, so an upgrade that changes the tables fails there first.
- **A projector's query names its tenant.** Projectors run under the
  platform scope, so row-level security filters nothing they touch: a
  `where:` on a number, a ref, a slug or a session key alone reaches every
  resident that has the same one. `Oneiroi.Apsu.Policies.ProjectorScope`
  fails the audit on any `from(x in ...)` in a projector whose `where:`
  reads none of `x.resident_id`, `x.account_id` or `x.id`; a unique key a
  projection upserts on carries the resident too. Found 10-31: resolving
  one resident's prediction #1 resolved every resident's #1, and the
  two-resident test below did not catch it, because no case in it gave
  two residents the same number and then touched one.
- **Every query names its tenant too, beside the policy** (apsu#80). The
  policy is a disjunction, never an index condition, so a query that
  leaves the tenant to it reads every tenant's rows: `where:
  ^tenant()` (`Oneiroi.Scope.tenant/1`) names the scope's, or the
  query names the id it holds. `Oneiroi.Apsu.Policies.TenantPredicate`
  fails the audit on a query over a tenant's table that names none,
  outside the projectors; a read cross-tenant on purpose carries
  `# oneiroi:allow tenant_predicate` and its reason. Found 12-22: the
  spend checks read every tenant's usage, 11.6 s a query.
- **Honcho is scoped by workspace on every bridge query**, and the bridge
  is the one module that names Honcho's tables.
- **One test seeds two residents and asserts nothing bleeds**, through the
  projections, the tools, the channels and the bridge.

## 13. The audit registry

`mix oneiroi.audit` is a check registry, not a monolith; systems register
checks. It parses rather than greps, the escape is a comment that is
reported when it covers nothing, and the first set is:

| Check | Holds |
| --- | --- |
| `gates` | CLAUDE.md's gate block, `ci.yml` and `qualityGates` are identical |
| `process_name` | no bare `name: __MODULE__` outside `processes/0` |
| `wall_clock` | no wall clock, randomness or generated ids in aggregates, folds, projections |
| `secret_in_log` | no `unwrap/1` inside a `Logger` call |
| `declarations` | `errors/0`, `telemetry_events/0`, `events/0`, `processes/0` guardrails: declared and used, both ways |
| `tables` | every table has one owner; every projection has `resident_id` and a policy |
| `tenant_predicate` | every query on a tenant's table names its tenant (apsu#80) |
| `vector_index` | every embedding column has a background vector index; no query orders by the exact distance, or joins and orders by any vector distance, unless an escape says why it reads exactly (apsu#83) |
| `exports_tested` | every boundary export is referenced by a test |
| `model_port` | no model call outside the provider port |
| `settings` | every numeric setting is tagged `bound` or `measured`; every setting has a usage line, and a default unless it is a secret, an external name or `required: false` |
| `required_env` | a required value this codebase invented is recorded in `SETUP.md`'s `oneiroi:required-env` block, and a recorded name is declared |
| `boundary_apps` | every application a `:prod` build can reach and Boundary can restrain is named in the apps list |
| `license` | the SDK's dependency closure is permissive |
| `skips` | every `@tag :skip` names a ticket |
| `prompts` | no system prompt as a string literal anywhere in `lib/`: a system message is `Oneiroi.Nisaba.Prompt.message/2` over a file under `priv/prompts/` |
| `subscriptions` | no handler or projection is strong and starts from the log's origin unless `priv/subscriptions.lock` lists it as caught up in production; the lock lists only names the tree has, each with its note (§16, apsu#39) |
| `docs` | the documents agree with the tree: every file map glob matches and every tracked file has one owner or is listed unowned; no doc numbers two rules alike; every `name#n` and `spec §n` resolves; settings named are declared (or listed proposed or retired) and every declared setting is named in its system's doc; every table is named in its system's doc; each system doc's Boundary deps line is its export module's (apsu#37) |
| `spec_features` | the spec's feature table is exactly the one `design/features.yaml` renders, and the YAML's rows are well formed with no id twice (apsu#38) |

## 14. Docs and commits

- **Small, single-intent commits; the body says why**, and records the
  probe when a guard was verified by breaking it.
- **`systems/*.md` carry standing decisions and file maps**, no code
  inventory, no state sections; amended in the same change that moves a
  boundary. Every heading and standing decision opens with an id, the
  reason lives in the `.reasons.md` sibling, and a rule is cited by id
  (`system:kumbukumbu#4`), never by its wording. A large system is a
  top file and subsystem files, `systems/<name>/<subsystem>.md`
  (apsu#91), each its own namespace: a bare `#n` in a subsystem file is
  that file's (`<name>/<subsystem>#<n>` elsewhere), a legacy decision
  moved into one keeps its `<name>#n` id and is headed with it, and a
  change inside a subsystem never edits the top file.
- **A number in prose is a claim no later pass re-derives.** Enumerate
  wherever the members are nameable.
- **Naming some of the sites a rule reaches makes the next pass treat the
  list as all of them.** Name every site, or state the predicate.
- **A doc's claim about the tree is not evidence about the tree.** Check
  the tree before repeating "not built yet".
- **Reasoning is never deleted from a design doc on the premise that it
  now lives in code.** The exception is the reason; a changelog is not.
- **A system doc's decision is its id and its rule.** The rule says
  enough to characterize and plan a change from the docs diff and never
  restates in prose what the code says better: names, error codes,
  payload fields and call sequences stay in the code unless the rule is
  about them, and the doc's head says where that code lives. Its reason belongs
  in the `.reasons.md` sibling. The story of how it was arrived at is not
  kept in the docs, since git holds it. One live text per behaviour
  (apsu#77): every behaviour is stated in exactly one live decision, and
  a decision is either live or a pointer, never both. A pointer is its
  id, its title and one line: `Superseded by <sys>#<n>.`, or `Retired.`
  followed by what retired it, if anything did. Changing a rule
  supersedes it: the change adds a decision stating the whole rule as it
  now stands, naming what it replaces (`Supersedes <sys>#<n>.`; several
  old rules may fold into one), and turns each old one into a pointer in
  the same PR. A rule that only adds to an old one is a new decision
  citing it, and the old decision is not edited. No "(Amended by ...)"
  note is written: what changes a decision and what cites it are
  computed by `mix oneiroi.decision` from the forward links. The old
  text's `.reasons.md` entry keeps its reason and gains one line, `Text
  until PR #N.`, naming the PR that made it a pointer; git holds the
  text, and `mix oneiroi.decision <sys>#<n> --chain --text` reads it. In
  a decision transfer a changed rule is a new proposed decision
  superseding the old, and the old one becomes a pointer when the build
  lands, since until then it is still what is built: a decision whose
  body opens `(Proposed by ..., not built` changes nothing yet, to the
  reader or the check (apsu#90). A standing doc reads in one
  voice, quotes nothing said inside the house except in its epigraph, and
  cites only what resolves inside the repository. A pointer in a
  retirement, supersession or citing clause names its system
  (`sunna#94`): a bare `#n` there is the citing doc's own, and is
  written qualified.
- **A convention change is a change to this file**, in a reviewed commit,
  with its rationale.

## 15. What Oneiroi deliberately does not honor on itself

- No DSL, no bundle layer, no rename flow: Catapult's answers to
  Catapult's problem.
- No self-hosting of its own development: Oneiroi is delivered by
  orchestration, not by itself.
- The runtime containers (OpenClaw, the browser pool, Honcho) are
  infrastructure pinned by digest, not components, and are reached only
  through adapters and ports.

## 16. Subscriptions: seed from state, subscribe from now (Oneiroi's own)

The log grows without bound, and every subscription that reads it from
its first event pays for all of it. A strong one makes every strong
dispatch on the platform wait while it does.

- **A handler or projection added to an existing log is eventual and
  starts at `:current`.** Its starting state is seeded once from the
  tables that already hold it (a backfill job, a migration's insert, a
  seed read off the projections), never by replaying the log:
  `sima_qian_record_files` and its `RecordFilesBackfillWorker` are the
  pattern. `Oneiroi.Projection` takes `consistency:` and `start_from:`
  for it.
- **A rebuild of an existing projection is deliberate**, and takes the
  same pattern (a new name at `:current`, seeded from state) or runs
  eventual while it replays; never strong from the origin under a new
  name.
- **Strong is for subscriptions that have caught up and that a caller
  reads right after dispatching** (a command's response that shows the
  row it just made). Strong only to make a test read its own write is
  not a reason; the test reads until the change lands.
- **Strong is per call site, by handler name, not per handler.** A
  dispatch whose caller reads right after names the eventual handlers it
  needs in its router's `awaiting: [{"Command", ["handler"]}]`, and only
  that dispatch waits, only for those (`Oneiroi.Awaited`, apsu#41). Every
  handler made strong is a step on every strong dispatch on the
  platform, and one stuck or replaying holds them all: the 2026-12-02
  outage below. Commanded's own `consistency: ["handler"]` will not do
  it: it waits only on handlers registered strong, so for an eventual
  one it returns at once. A handler that dispatches on behalf of a
  waited act awaits its own dispatch the same way (janus#110, gaia#62),
  or the act's wait ends before the handler's writes have landed.
- **The `subscriptions` audit check holds it** (§13): a subscription that
  is strong, starts from the origin (by option or by the library's
  default) and is not in `priv/subscriptions.lock` fails the audit. The
  lock is every name that has caught up in production; a name goes on it
  deliberately, with its note, once `GET /v1/ops/subscriptions` (apsu#40)
  shows it at lag 0 there. The escape is `# oneiroi:allow subscriptions`.

The failure, 2026-12-02: #169 added three subscriptions to a log months
long, `janus_workspace_roster` (strong, `start_from: :origin`), the
`gaia_workspace` projection and `sima_qian_workspace_readers` (both
strong, from the origin by default). Until they caught up, about eight
minutes and growing with the log, every strong dispatch timed out:
sign-in answered `gaia_session_unavailable`, and judgements, schedules,
conversations and the boot waited with it. 191e4d71 made the three
eventual; they have since caught up and are locked as they stand, their
start untouched, because moving it now would replay again or skip.

## 17. Async tests: the sandbox reaches the subscriptions (Oneiroi's own)

A projector or a handler is one process for the whole node, and under
the Ecto sandbox it could reach only the one shared connection an
`async: false` test sets up; a setting lived in one store every process
reads. So 260 of 326 test files ran serially, and CI needed four
partitions. The suite's build closes the gap (apsu#47, daedalus#12),
and nothing of it is compiled into any other build:

- **Every event carries its dispatcher**, and a projector or handler
  folds it on that test's connection (`Oneiroi.SandboxCallers.run/2`).
  An event whose test has ended is passed over, never folded into the
  next test's sandbox, and so is a fold whose test ends while it runs,
  however the owner's exit reaches it (raised, an exit, a returned error).
  Nothing in a fold retries past that exit: in shared mode a checkout
  reads no `$callers`, so a retry takes whichever sync test's connection
  is shared next. Oban's own transaction retry is off under the suite
  (`Oneiroi.Apsu.Jobs`); it wrote an ended test's question wake into
  the next test's queue (2026-12-11).
- **An async test's dispatch folds what it would wait for**: every
  strong subscription, and the eventual handlers an `awaiting:` command
  names, in the dispatching process before it returns; their own
  processes pass over its events, and it waits in Commanded for none:
  the queue's process manager still handles its events in its own
  process, unwaited, so a test that reads the manager's effects right
  after a dispatch is sync. Everything eventual in
  production stays eventual: a test of an eventual handler still waits
  for it (`eventually/2`, CLAUDE.md).
- **An inline fold is the production fold but for two things**: it runs
  in the caller, its transaction nested in the caller's, with the
  caller's scope put back afterwards; and its `event_number` only rises
  but is not the log's. A test that needs either as production has it
  is `async: false`, where the production path runs whole.
- **The sandbox is `:manual` from the start.** A process no test owns or
  allowed fails on its first query; under the pool's default, `:auto`,
  it took a connection of its own and committed outside every sandbox.
- **A subscription checkpoints in batches under the suite** (apsu#50).
  Every subscription acknowledges every event, an async test's
  included, and by default each acknowledgement commits a row through
  the event store's pool of ten before it answers; a strong handler's
  answer is what a strong dispatch waits for. Forty-eight subscriptions
  doing that for every event the async phase wrote saturated the pool:
  on 2026-12-02 every subscription fell hundreds of events behind on
  CI, the first sync tests' strong dispatches timed out, the handlers'
  acks timed out and crashed them, and their restarts took the
  Commanded app down, so the async suite was switched off for a day.
  The test config's `:subscription_opts` (every 50 events, or after
  50 ms quiet) reaches every handler, projection and process manager;
  one that subscribes outside those macros passes
  `subscription_opts: Application.compile_env(:oneiroi, :subscription_opts, [])`
  as `Oneiroi.Sunna.QueueRelease` does.
- **Platform-wide rows a test writes are shadowed per test**:
  `projection_versions` (every projector's one row) and `nisaba_model`
  (refreshed whole by fixtures) are temporary tables inside each async
  test's transaction (`Oneiroi.DataCase.sandbox/1`). Two open
  transactions writing one row wait on each other until a test times
  out; a new table of that kind is added to the list or its tests stay
  sync.
- **A node-wide cache ages its entries on the monotonic clock**, never
  on `Oneiroi.Apsu.Clock`: under the suite each test's fake clock is its
  own, and a sweep run against the writer's clock dropped every other
  test's entries once one test's clock stood hours ahead
  (`Oneiroi.Kumbukumbu.Domains.TurnReads`, 2026-12-03). An entry's lifetime in a
  cache is the node's, not an instant of a resident's life.
- **A setting is changed for the test, not the store**:
  `configure/1` (or `configure_values/1` over a map built from the
  store) reaches the test and its `$callers`; `:persistent_term.put` on
  `{Oneiroi.Config, :values}` is for a sync test alone.
- **What stays sync, and says so**: a test that reads or writes the
  event store across streams (`$all`, a fork, a cutover, a seal), one
  that sets Commanded's own environment (the consistency timeout), one
  that drives a process the whole node shares (a Gitea fake, the span
  collector), and one that failed under concurrent load for a reason
  its `use` line names.


# Oneiroi — repo specifics

What only this repo can say. The pipeline protocol (roles, states,
markers, mutex, file maps) is injected into every agent run from the
pipeline checkout and is not restated here; where that file and this
one disagree about protocol, that file wins.

## What this is

A hosted, multi-tenant platform for AI residents and their witnesses.
Design source of truth: `design/oneiroi-spec.md` (cited as *spec §n*).
Build sequencing: `design/p0-plan.md`. Coding rules with their reasons:
`design/conventions.md` (*conventions §n*): read it before writing
code; every rule carries the failure it prevents. Architecture:
`systems/`, one doc per system, `systems/<name>.md`, filed under the
system's name rather than its function (`design/names.md` maps the
two: Gaia is identity, Sima Qian is records), each opening with the
name's story and carrying a file map; the reason behind each numbered
rule is in the `.reasons.md` sibling. A large system is split
(apsu#91): its top file, `systems/<name>.md`, holds the name's story,
what the system is for, its system-wide rules, the file map of what no
subsystem owns and a rendered list of its subsystems; each subsystem
file, `systems/<name>/<subsystem>.md` with its own `.reasons.md`,
holds that part's file map, one-line `scope:`, Owns, decisions and
Depends on. A change inside a subsystem edits only its file; the top
file changes only when a subsystem is added, removed or renamed, a
scope changes, or a system-wide rule changes. Systems below about
100 KB stay single files.

## Docs move with the code

**Decisions first.** Before code, read the spec section the change
touches, then the decisions it touches (`systems/*.md`), then their
reasons (the `.reasons.md` siblings), and write down the decision
changes the work makes: each one added, amended, superseded or retired,
with why. A contradiction between the spec, a decision, a reason and the
code is raised before building, never settled silently in the code. The
PR description leads with that list of decision changes. Read a decision
and its neighbours with `mix oneiroi.decision <system>` (the index, with
a split system's subsystems; `<system>/<subsystem>` for one of them) and
`mix oneiroi.decision <system>#<n> [--chain]` (or `<system>/<subsystem>#<n>`) (its text, reason, what it
changes, what changes it, what cites it and the code citing it; apsu#56)
instead of loading whole docs, and find one whose number you don't know
with `mix oneiroi.decision search <words...> [--system <name>]` (apsu#76).

**Frozen proposals and maintained docs** (a pilot, sunna#150 to
sunna#160; its queue parts built: doc-to-pr's nine layers). Where the work comes
from a house behavior proposal, the decision changes above are made
before any code, by a decision transfer: its own pull request, reviewed,
holding a proposed diff to the maintained documents (the system docs and
reasons, the spec's rows, the screen docs, this file) and no code
(sunna#153). The proposal is frozen at its final review's approved pin
and never edited again; it is evidence of why, never an authority
(sunna#152). The maintained documents are the only maintained account of
behavior: once the transfer review approves, every later change, product
ones included, amends them (sunna#154). In the transfer, existing rules
stay as they are and each new or changed rule is marked proposed and not
built: a changed rule is a new proposed decision superseding the old,
and the old one becomes a pointer only when the build lands, since until
then it is still the built behaviour (apsu#77); an approved decision that does not survive translation goes in
the PR description with its reason, never in `systems/*.md`. The build's
PR brings the documents to what was actually built; the author's
as-built review checks it does what she proposed, beside the witness's
merge review (sunna#155). A setting the transfer names that no
`config/0` declares yet is listed in `systems/README.md`'s
proposed-settings block with the decision that proposes it, and the
build takes the entry off as it declares the setting (apsu#62). While
building:

- **What feedback asks for is done in the task.** A review's change
  request, an answer, or the witness's or a resident's word on the task
  that asks for something, and work the outcome needs to be done, is
  built in that task, never filed as a new task for later (sunna#220).
- **Adjacent work** nobody asked for that would enlarge the outcome is
  filed at once as a linked task carrying where it was found; it needs
  no permission and authorizes nothing, and the approved work goes on.
  It opens in triage, not in the backlog: filed from an open step it
  holds that step's close until a witness, or a resident from her main
  conversation or a delegated session, accepts, folds or drops it, never
  from the conversation that filed it; the filer may say the source
  needs it, which pauses the source (sunna/queue#5 to #12). Stop only
  when a defect or ambiguity keeps the approved outcome from being
  completed safely or coherently.
- **A blocking question** names its answerer, the exact decision needed
  and the task's owner when different. Ask it beside the asking step
  with `queue_question` (sunna#197; `ask_decision` with the verb grammar, brain/tools#2): a question is its own object on
  that step, cited `<step>/q<n>`, naming the answerer, the decision and
  a required lean (what the decision will be if it goes unanswered). It
  wakes the answerer, who answers with `queue_answer` (`answer` with the verb grammar, brain/tools#2) alone; the step's
  work goes on, on the lean, and its close waits for its own open
  questions; the answer comes back to the step's holder and onto its
  record. Where a question cannot be asked, a
  block alone wakes nobody, so take all three actions: block with that
  reason, post the question in the document's thread, and send the
  answerer a direct letter with the full question and the task and
  activity cited. Then the copy-back:
  copy a letter's answer back onto the task,
  quoted or faithfully summarized with its citation, marked `recorded by
  the builder; subject to the decider's correction`, naming the
  maintained documents it changes; a material correction blocks the work
  again (sunna#158). A chat reply alone never settles a contested product
  rule.

A change is not done until the documents that describe it say what it
does, in the same PR:

- **The spec** (`design/oneiroi-spec.md`): a feature row's status and
  references, and any section rule the change makes true or false. The
  feature rows are data in `design/features.yaml`: edit the row there,
  then `mix oneiroi.spec` renders the spec's table (apsu#38). The
  spec may run ahead of the code (planned work); it must never say
  something the code contradicts. Built work goes straight into the
  spec. Proposals are the resident's, written in her design folder and
  applied from there; an agent never files a proposal for work it built.
- **The system docs** (`systems/<name>.md` and `.reasons.md`, or for
  a split system the subsystem file that holds the rule and its
  sibling, apsu#91): a numbered decision for each rule the change adds
  or changes, with its reason in the sibling file; the Owns list, the `paths:` front matter
  and the settings named where they changed. Numbers are never reused;
  a superseded or retired decision is a pointer to what replaced it, or
  to what retired it (apsu#77).
- **The screen docs** (`screens/<name>.md`): what is built and what is
  not, as the client now has it.

Every session touching a system doc keeps its shape (the full
statement is conventions §14's bullet on a system doc's decision):

- A new or changed decision is its id and its rule. No actor, no date,
  no story of how it came about.
- The rule holds enough to characterize and plan a change from the docs
  diff, and no more: it never restates in prose what the code says
  better. Module, function, event and route names, error codes, payload
  fields and call sequences stay in the code unless the rule is about
  them; behaviour, who may act, edge cases, invariants and timing stay
  in the doc. The doc's head names where the system's code and prompts
  live. The docs pass plans a change; it never replaces reading the code.
- Its reason, if it has one, goes in the `.reasons.md` sibling under the
  same id.
- No quotations of anything said inside the house. State the rule in
  the doc's own voice. The epigraph is the one exception.
- Cite only decision ids, repository files and pull requests. Never a
  letter, a thread, a reply, a workspace or a resident's library. If a
  rule depends on such a source, restate what it needs.
- One live text per behaviour (apsu#77). A decision is live (it carries
  the rule) or a pointer, never both: a pointer is its id, its title and
  one line, `Superseded by <sys>#<n>.` or `Retired.` with what retired
  it, if anything did.
- Changing a rule supersedes it: a new decision states the whole rule as
  it now stands and names what it replaces (`Supersedes <sys>#<n>.`,
  several old rules may fold into one), and the old decision becomes a
  pointer in the same PR. A rule that only adds to an old one is a new
  decision citing it, and the old one is not edited.
- No "(Amended by ...)" notes are written: what changes a decision and
  what cites it are computed by `mix oneiroi.decision`.
- An old text's reasons entry keeps its reason and gains one line,
  `Text until PR #N.`; git holds the text (`--chain --text` reads it).
- A pointer in a retirement, supersession, replacement or citing
  clause is always system-qualified (`sunna#94`, never `#94`): a bare
  `#n` there names the citing doc's own system and is written so.
- The docs check, including `internal_citations` (apsu#55), is green
  before the change is done.

A decision is cited as `name#17`, no space (`kumbukumbu#48`, and
`system:` or `screen:` in front when a name is both); a spec section as
`spec §6.3`. Those are the two forms the pipeline's citation audit
resolves (orchestration DESIGN §4); `kumbukumbu #48`, with the space, is
read as prose and checked by nothing. A split system's subsystem
decision is cited `<system>/<subsystem>#<n>`, unprefixed (apsu#91):
inside a subsystem file a bare `#n` is that file's own, so a rule
there cites its system's legacy and top-file decisions qualified
(`sunna#80`), and a legacy id keeps its `<system>#n` form wherever it
lives. New decisions go in the file of the part they govern: a
subsystem's next number is its own file's, a system-wide rule's the
top file's `<system>#` counter. A house task is cited `T<n>`; a bare
`#n` is no citation (apsu#92).

Before calling work done, read the diff against these three and fix
what drifted, including drift the change only exposed. `mix
oneiroi.audit`'s `docs` check fails on the drift it can read off the
tree (file maps, decision numbers, citations, settings, tables, Boundary
deps; apsu#37), and `spec_features` on a feature table that is not the
YAML's; the rest is the reading. The spec's feature table is rendered:
edit `design/features.yaml`, then `mix oneiroi.spec` (apsu#38). Decision
numbers taken on two branches at once collide; after any merge, run
the audit before trusting the numbers.

### Resident coder wording

The build-owned resident AGENTS.md comes from
`priv/templates/AGENTS.md` (brain#192, brain#194, dioscuri#22). Its
coder wording ships with the runner action rules: “These hold for
you and for your Claude Code, which builds the machinery of memory.
You write your memories.”

## Toolchain

Pinned in `.tool-versions` (Erlang 28.5.0.5, Elixir 1.19.5-otp-28, Node
22); CI reads the same file strictly, and `mix.exs` floors match. The
pinned toolchain is the only supported one.

## Development machines: a Mac, or WSL2 on Windows

(From PR #189. Passing on the Mac; unrun on a real WSL2 machine: the
gate block passing on a fresh WSL2 machine set up from this section
alone is its acceptance check, A9.) Both are supported, and the gate
block is the same on both. Native Windows without WSL is not.

- **On the Mac:** the toolchain from `.tool-versions`, a local Postgres
  16 with pgvector (below), and the `_build.nosync` symlink in every
  checkout under iCloud (below). Nothing here changes.
- **Under WSL2:** the repository on the WSL filesystem (`~/…`), never
  under `/mnt/c/…`; the toolchain from `.tool-versions` inside the
  distro; Docker running CI's own image, `pgvector/pgvector:pg16`, on
  `localhost:5432` with the credentials the suite defaults to
  (`oneiroi`/`oneiroi`), through Docker Desktop's WSL integration or
  Docker Engine in the distro, either will do; no `_build.nosync`
  symlink, since there is no iCloud.
- **On both:** one worktree and one database per agent (below).
- **The SDK's jobs under WSL2** (dioscuri#14) run only while the distro
  is up with systemd on (`[boot] systemd=true` in `/etc/wsl.conf`), and
  without a session open only after `loginctl enable-linger`. Keeping
  WSL up is Windows' own setting; nothing in the repository reaches into
  Windows. CI checks those jobs with systemd itself
  (`sdk/test/systemd_units.sh`), a step after the gate block rather than
  in it, since it needs systemd and the Mac has none; a WSL2 machine
  can run it by hand.

## Layout

- `lib/oneiroi/` — the core, one system per directory (spec §6), each a
  Boundary adopting `use Oneiroi.System`, under the system's name
  (`gaia/`, `agathos_daimon/`, `sima_qian/`); the slug, tables, settings
  and error kinds carry the same name, and the function word stays only
  where it names the entity (the resident aggregate, `/v1/residents`).
- `lib/oneiroi_web/` — the endpoint, router and JSON surface.
- `components/daedalus/` — Daedalus, the substrate, lifted from Catapult
  (Apache-2.0): its own mix project with its own gate block. Citations of
  the form `v5 §n` and `ORC-n` inside it are Catapult's, kept as the
  provenance of each rule; `systems/daedalus.md` says where they resolve.
- `sdk/` — the adapter SDK, its own mix project, Apache-2.0. Never copy
  core code into it; never add a copyleft dependency under it.
- `components/truss_contract/` — the truss socket's contract (truss#4):
  the closed message schema the platform and the daemon both depend on,
  pure, its own mix project, Apache-2.0, with its own gate line below.
- `truss/` — the truss daemon (truss#3), an OTP application in a Mix
  project of its own, Apache-2.0, built per target with ERTS bundled by
  the `truss` stage of the app's own `Dockerfile`, served by the app and
  installed by the coder kit; its own gate line below. It shares
  only the contract library and Daedalus (the audit) with the core.
- `client/` — the React client; its look is derived at runtime from three
  seeds (`client/src/next/theme`), and `client/src/tokens.json` is that look
  written out, held to it by a test (client#17), with Storybook. `vite build` writes to
  `priv/static/client`; the storybook export is served on previews.
- `design/` — spec, conventions, plan, and the decisions log, archived
  at round 49 (2026-11-02): decisions since are numbered in `systems/*.md`.

## Verification (run all before claiming done)

The gate set is one block, identical here, in `.github/workflows/ci.yml`
and in `pipeline.config.json`'s `qualityGates`; `mix oneiroi.audit`'s
`gates` check fails on a difference. Each `cd` line is one gate: the
gate set is a property of a mix project, and the audit's globs are rooted
at the working directory, so each project runs its own block.

```oneiroi:gates
mix deps.get --check-locked          # lockfile integrity: a hard gate, never softened
mix deps.audit                       # hex.audit first (the supply gate), mix_audit second
mix format --check-formatted
mix credo --strict                   # disagreements are config changes in a reviewed commit, never inline disables
mix sobelow --exit --skip --ignore Config.HTTPS   # armed from day one; Config.HTTPS: Render terminates TLS, the probe is plain http
mix compile --warnings-as-errors     # the Boundary compiler is in the set
mix xref graph --format cycles --fail-above 0
mix xref graph --label compile-connected --fail-above 0   # the ratchet, armed at 0 while it is free
mix oneiroi.audit                    # the check registry (conventions §13); this project only, see below
mix test --partitions ${MIX_TEST_PARTITIONS:-1} --slowest-modules 15   # no network; CI splits it eight ways, a job and a Postgres each; the slowest files named, to balance them by
cd client && npm ci && npm run lint && npm run typecheck && npm test && npm run build-storybook
cd components/daedalus && mix deps.get --check-locked && mix hex.audit && mix format --check-formatted && mix credo --strict && mix compile --warnings-as-errors && mix xref graph --format cycles --fail-above 0 && mix xref graph --label compile-connected --fail-above 0 && mix oneiroi.audit && mix test
cd sdk && mix deps.get --check-locked && mix hex.audit && mix format --check-formatted && mix credo --strict && mix compile --warnings-as-errors && mix xref graph --format cycles --fail-above 0 && mix xref graph --label compile-connected --fail-above 0 && mix oneiroi.audit && mix test
cd components/truss_contract && mix deps.get --check-locked && mix hex.audit && mix format --check-formatted && mix credo --strict && mix compile --warnings-as-errors && mix xref graph --format cycles --fail-above 0 && mix xref graph --label compile-connected --fail-above 0 && mix oneiroi.audit && mix test
cd truss && mix deps.get --check-locked && mix hex.audit && mix format --check-formatted && mix credo --strict && mix compile --warnings-as-errors && mix xref graph --format cycles --fail-above 0 && mix xref graph --label compile-connected --fail-above 0 && mix oneiroi.audit && mix test
```

Each mix project runs its own `mix oneiroi.audit` inside its own block,
after its own `deps.get`: the audit's globs are rooted at the working
directory, and a project whose deps are unresolved exits 1 rather than
skipping. `mix oneiroi.audit.all` at the root runs all five once each
project's deps are fetched, and is the local shortcut, not a gate line.

The ratchet's number lives only in `pipeline.config.json` and `ci.yml`,
both author-owned, so a ticket cannot raise it. Tests: no network, ever;
`:live` is a cadence, never a gate. CI runs as an ordinary user; a root
pass can hide a harness that only works as root, so run the block that
way before trusting a local green.

### How a change is tested (beyond the gates)

Set after task #65 took eight review rounds, each finding another case of
one fault (12-28):

- **A privacy or audience rule is tested as a property.** Generate
  sequences of acts mixing what a reader can and cannot reach, and assert
  the reader's view equals the view of the same sequence with the
  unreachable acts removed (non-interference). Named cases stay beside it;
  they are examples, not the proof.
- **A fault is fixed as a class.** For every fault a review or test names,
  find its cause and every other place that cause applies, fix them in the
  same round, and list them in the PR description (cause, places checked).
- **Behaviour is tested through its real read paths.** What a change adds
  or touches gets at least one test through each path that reads it
  (recall, traversal and the splat, the page or API route, export), not
  only the module that computes it. After merging staging, look for rules
  that moved files, not only for conflicts: a clean merge can drop a kind
  from a list the PR's tests never reach.
- **It is run by hand before it is called done.** Exercise the change in
  the running app (`bin/dev`, the dev account, the Playwright scripts)
  and say in the PR what was done and seen.

## Load-bearing invariants (the ones agents trip on)

- Every system adopts `use Oneiroi.System, slug: :<name>` and declares its
  claims; the composer fails the boot **and** the audit on a collision.
  Root artifacts (the supervisor, the router) are composed from those
  declarations, never hand-edited.
- Public functions on a system's boundary use `defexport`.
- No `DateTime.utc_now` in domain code (inject `Oneiroi.Clock`); no bare
  `name: __MODULE__` (register via `processes/0`); no unwrapped
  `Oneiroi.Config.Secret` inside a `Logger` call. The audit parses rather
  than greps. The escape is a **comment**, `# oneiroi:allow <check>`, on
  the offending line or the comment line directly above it, and a tag
  covering no violation is itself reported.
- A setting is a `config/0` declaration with a `usage:` line, a `tag:`
  (`:bound` or `:measured`) when numeric, and a default unless it is a
  secret, an external name or `required: false`. A required value this
  codebase invented is recorded in `SETUP.md`'s `oneiroi:required-env`
  block, or the audit says so.
- `@tag :skip` needs a ticket key: `@tag skip: "ORC-n reason"`.
- The gate block above is the gate block; editing one copy is an audit
  failure until all three agree.
- Every projection table is declared with `Oneiroi.Migration.projection/3`
  and carries `resident_id` or `account_id` and a row-level policy, or is
  the platform's own (`scope: :platform`, no tenant column, read only under
  the platform scope: the front door, gaia#16); the
  application role cannot bypass RLS; a query with no `Oneiroi.Scope`
  raises. A cross-tenant read is `Scope.platform/1` by name.
- Events are immutable contracts: `use Oneiroi.Event, version:` under
  the system's `Events` namespace, which is what its `events/0` reads
  (`Oneiroi.Event.Codec.declared/1`); a change is a new version with an upcaster,
  and `test/fixtures/sima_qian/` is the test that fails without one. Every
  event carries its actor and instant and, for model output, the model
  slug; every decision event carries `note`; the middleware refuses the
  rest. An instant field besides `at` is named in `instants:`.
- Repo first (spec §6.10, the author's law): a record that fits a file
  tree is in the resident's repository as a file a person can read,
  either the file itself (documents) or rendered from its rows on every
  write (the journal); event lines alone don't count as readable. Only
  the `oneiroi:db-only` list stays out of the repo, and adding to it
  takes a reason there. Privacy rules govern the export exactly as they
  govern the Records view.
- The macro modules are leaves: `Oneiroi.Event`'s runtime half is
  `Oneiroi.Event.Codec`, and a router or projector names its application,
  repo, aggregate and commands as atoms, never aliases (`Oneiroi.Router`
  has the reason). The compile-connected ratchet is at 0 and stays there.
- `mix xref graph --format cycles` counts runtime edges: an error module
  derives its component from `__MODULE__`, a plug reads the endpoint off
  the conn, and a worker calls its system's service module rather than
  the export.
- The core makes model calls only through the provider port, metered by
  the ledger (from P1).
- **A subscription new to the log never holds a dispatch** (conventions
  §16, apsu#39). Added to a long-lived event log, a handler or
  projection is eventual, starts at `:current` and seeds its state from
  the tables, never by replaying the log: on 2026-12-02 three new strong
  subscriptions replayed it from the origin and every strong dispatch
  on the platform timed out, sign-in included, until they caught up.
  `Oneiroi.Projection` is strong unless told otherwise, and Commanded
  starts at the origin unless told otherwise; the `subscriptions` check
  holds both against `priv/subscriptions.lock`, and adding a name there
  is deliberate, with its note. Read-your-writes is per command, by
  handler name, never by making a handler strong: a strong handler
  taxes every strong dispatch there is, and a stuck one stops them all.
  Commanded cannot wait on an eventual handler by name (it registers
  only strong ones), so `Oneiroi.Awaited` does: an eventual handler or
  projection announces each event it has handled, and a command listed
  in its router's `awaiting:` waits for the named ones (apsu#41).
- **A refusal names the check that fired** (janus#89, janus#106,
  sunna#130). One message per check, the missing argument or the held
  domain named, never a catch-all reciting the rulebook; a command the
  command layer refuses carries its own kind. A command bus's failure
  (`*_dispatch_failed`) says it may have been recorded and to read before
  sending it again, never that nothing was; a consistency timeout is
  `*_recorded_late`, said as recorded (conventions §8). A resident told
  to retry a call that can never succeed loses runs to it, and one told a
  recorded call failed sends it twice.

- **Pages are pushed to, not polled** (the witness, 2026-11-26). A page
  showing server state that changes subscribes to a Phoenix channel
  topic and refetches on its notice; the notice names what changed,
  never its content, so the endpoints still decide who reads what. Poll
  only with a stated reason in a comment (state that lives outside
  Oneiroi, or a socket that cannot be had), and keep a slow poll as the
  fallback for a dropped socket.

## Whole-record recall

The canonical target, separate read and used facts, raw carried-only
events and release acceptance belong to kumbukumbu#217 through
kumbukumbu#223. Keep the common allocation within the previous ranked bounds. The initial provider
scope and separate authorization for later egress belong to janus#153.
Record implementation guesses for common lines, tokens, threshold and
evaluation window and for private lines and tokens against the unchanged
context ceilings. Preserve the existing feedback, character and carried
rules, and use structured relations only.

For the fixture-only private lane, brain#222 requires an effective
agreement with an express full-preview exception and a disabled-by-default
gate. Verify both states with local fixtures, including serialized payloads
and account-scoped storage. Common recall can ship independently.
Private activation remains a completion requirement unless the witness
expressly approves a named reduced or design-only outcome on the task.

## Staging: a pull request per task, one branch for what is in flight

The witness's rule (2026-12-05), replacing the one-open-PR rule of
2026-11-02 and 2026-11-27: `staging` is a branch with one open pull
request into `main`, always `main` plus the tasks in flight, and never
long-lived. Each task's work goes on its own branch cut from `staging`
and opens its pull request into `staging`, so the task's review sees
that task's diff alone (sunna#161). A one-liner found along the way goes
on the branch of the task it was found in, or is filed as a task of its
own (sunna#156); it never gets a stray branch. Before every push, check
the task's PR is still open and fetch `staging`, merging it in when it
has moved. A merge of staging keeps the pull request's approvals
(sunna#196; amended by sunna#200: on a task on
doc-to-pr's resolve-conflicts version the carry stays, holding only for
a clean merge of staging with checks green on the new head, and a pull
request in conflict or failing its checks is returned to the
resolve-conflicts step, sunna#198 and #202, while one merely behind
staging merges as it is, sunna/merge_pass#5); when it materially changes the implementation (a conflict
resolved by rewriting reviewed code, or staging changing what the build
relies on), raise a question beside the review or send the work back to
review rather than push it in silently. A release merges staging's PR into `main` with a merge
commit, never a squash, and then resets `staging` to `main`: the release
step reads whether each task's work reached `main` (sunna#161), which a
merge commit keeps and a squash loses. A task counts as merged when
its work reaches `main`, not when its PR merges into `staging`. The old
rule's reasons hold for staging: the changes in flight are tested
together there before they reach `main`, and fewer long-lived branches
make fewer merge conflicts nobody needs. `staging` has no branch
protection, since it is reset to `main` by force after every release
and protection would refuse that; checks gate on the task PRs into
`staging` (CI runs on both bases) and on the release PR into `main`,
whose protection and required `ci` check stand. Render previews only
the release PR: `render.yaml`'s `previews` are `manual`, so only a pull
request whose title carries `[render preview]` gets one, and the
release PR the platform opens carries it (brain#170). Its "What's merging"
section, between `<!-- changelog:start -->` and `<!-- changelog:end -->`,
is rewritten on every push to staging by `release-changelog.yml`: each
pull request under the house task holding it, unticketed fixes and
direct commits apart (apsu#100); edit outside the markers. Left automatic,
Render previewed every task PR into `staging` too, counting each as
stacked on the release PR. Never put the marker on a task PR. Any number of PRs may be open into
`staging` at once, task PRs and unticketed fixes alike, each its own
branch and its own diff; only one release PR, `staging` into `main`, is
open at a time (the witness, 2026-12-05).

**Pull requests open ready for review, never as drafts** (the witness,
2026-12-06). The platform merges a task's PR into `staging` once its
gate holds (sunna#182; amended by sunna#199, #200 and brain#175: a task on doc-to-pr's resolve-conflicts version is merged by the
merge pass instead, in the house queue's order, once it is eligible and
GitHub reports it not conflicting with checks green on its head, behind staging or not (sunna/merge_pass#5), with a merge commit at
its approved head, GitHub refusing the merge if the head has moved; the pass runs while
`SUNNA_AUTO_MERGE_STAGING` is on, as the gate does), and GitHub merges no draft, so a draft holds
the PR by name until someone marks it ready by hand: `gh pr create`
without `--draft`, and an agent briefed to open one is told the same.
The review gate, not draft state, is what holds a PR back.

**A PR's description is written from a file, and read back.** Write the
body to a file named for its PR and its change (`pr206-288-body.md`,
never a shared `body.md`), check the file is not empty, send it
(`gh pr create --body-file`, or `gh api -X PATCH
repos/SwaggerAllen/Oneiroi/pulls/<n> -F body=@<file>`), and read the
PR's body back before saying it is done. An empty file once blanked a
description (#158), and a stale file of another session's with the same
name once replaced one (#206). A commit hash written there is copied
from git's own output, never recalled.

**A dependency bump with no other change goes straight to `staging`.**
Andrew, 2026-12-11: a commit that only moves dependencies (`mix.lock`,
`client/package-lock.json`, and the version constraint in `mix.exs` or
`package.json` when one must move) is pushed to `staging` directly,
with no pull request, so its CI runs at once and clears the PRs it was
failing. A new advisory failing `deps.audit` on every open PR at once
(decimal and hpax, #248) was the occasion. The gates still run first:
at least `deps.audit` and both `compile --warnings-as-errors`, plus the
client's gates for an npm bump. The commit is cut from `origin/staging`
and pushed as a fast-forward, never forced. A bump that needs any code,
config or doc change to go with it is not this case, and goes through a
pull request like anything else.

## Where things actually run

- **Agent runs have no BEAM**; the gates run in `ci.yml` on the PR.
- **The library's migration needs pgvector on the local Postgres.** CI
  runs the `pgvector/pgvector:pg16` image and Render's Postgres carries
  it; a local 16 needs `postgresql-16-pgvector` installed before
  `mix test` migrates, or the Seshat migration fails on
  `CREATE EXTENSION vector` and every test after it.
- **The pipeline audit only runs on ticket branches** (a key in the branch
  name and `PIPELINE_REPO_TOKEN`); a clean run on an author branch is not
  evidence it passed.
- **A stale `_build` fails `--warnings-as-errors` for a lie.** Before
  believing such a failure, `mix compile --force`.
- **ExUnit runs an async module while sibling files are still
  compiling.** A test that changes the process-global cwd (`File.cd!`)
  makes another file's `require` fail with `enoent` on a file that
  exists; a check that reads files resolves them beside its scope path
  instead (`Oneiroi.Apsu.Policies.Gates`).
- **Under the sandbox a transaction-local `set_config` outlives its
  savepoint.** `Oneiroi.Scope.run/2` sets the row policy's scope
  `LOCAL` to its transaction; in production that ends with the
  transaction, but a sandboxed test runs inside one outer transaction,
  so the connection keeps whatever scope was set last. A test of a
  cross-tenant read that skips its own platform transaction therefore
  passes or fails by whichever scope leaked before it: the Eunomia
  night-worker probe printed `ok` on a leaked platform scope until the
  test pinned the leak to the wrong resident first. Pin it on purpose.
- **The runtime image is not the build image.** The Dockerfile's last
  stage is a bare Debian with only what it installs; the build stage, CI
  and every agent run have far more. Production shipped without `git`
  until the first real import, and `test/oneiroi/runtime_image_test.exs`
  now holds the last stage to every binary the code runs. An audit check
  that shells out runs at build and in CI alone; the test lists it apart
  as build-time, never as a runtime caller.
- **`mix test` compiles past what CI's compile refuses.** Boundary
  warnings in `test/support` (a fixture reaching a system its boundary
  does not list) pass `mix test` and fail CI's first partition; run
  `MIX_ENV=test mix compile --force --warnings-as-errors` before pushing.
- **A test of an eventual handler waits for it.** `eventually/2` for a
  read, `assert_enqueued(opts, timeout)` for a job it queues, and a
  `refute_enqueued` given time before it trusts an empty queue; never
  `Process.sleep`, and never an assertion that the handler's write has
  already landed when the call returns.
- **The test database is chosen when the suite boots** (apsu#59). The
  suite's config source, `Oneiroi.Test.ConfigSource`, builds
  `DATABASE_URL` from `PGUSER`, `PGPASSWORD`, `PGHOST` and `PGDATABASE`
  each time a `mix test` (or a `mix ecto.*` under `MIX_ENV=test`)
  starts, and the compiled seed in `config/test.exs` names no database,
  so a worktree whose database changes, between agents or between runs,
  keeps its build: a second name recompiles nothing. A build still
  belongs to its own worktree and is never shared between two. A new
  value in `config/test.exs` itself is still a build.
- **One worktree and one database per agent.** An agent working beside
  others works in its own git worktree, against its own test database,
  named `oneiroi_test_<worktree>` and given as `PGDATABASE`; the suite
  creates and migrates it when it is missing, as it does the default,
  and the `mix test` alias's drop, create and migrate reach that same
  database (apsu#59). No agent runs
  the suite against another agent's database, or builds in another
  agent's checkout. On the Mac the worktree gets the `_build.nosync`
  symlink before its first compile.
- **At least one subagent per task.** When a session holds work on more
  than one queue task at once (handoffs, send-backs, conflict passes), each
  task's work runs in at least one subagent of its own, briefed with that task's handoff and
  working in its own worktree and database as above, so the tasks go in
  parallel. One task's work never shares a subagent with another's. The
  session that spawns them briefs each one, reviews what comes back, and
  is the one that reports and moves the queue; a subagent that finds
  unasked work beside its task that would enlarge it reports it to be
  filed (sunna#156) rather than taking it on; what feedback on the task
  asks for it builds (sunna#220). A task
  may take more than one: a feature with both a server and a client side
  splits, contract first, then a subagent per side.
  A task's coding steps go to one lasting worker under the coder
  (sunna/coder#3), kept from the task's first coding step until it
  closes, its later briefs short and naming the exact pin; a lost worker
  is replaced with a full brief, and the task's history says so. With
  several coder conversations open, a step's handoff goes to the one
  holding the task's worker.
- **CI runs the suite in eight partitions,** a job and a Postgres each
  (`MIX_TEST_PARTITION`, `MIX_TEST_PARTITIONS=8`), the other gates once,
  on the first; one job named `ci` is green only when all are. Locally
  the gate line runs one partition, the whole suite. A partition never
  gets its own database name: each job has a Postgres of its own, so one
  name serves all eight, and per-partition names are no part of apsu#59.
  Which files each runs is `test/partitions.txt`'s and
  `test/partition_weights.txt`'s (apsu#88): the first partition, which
  carries every other gate, runs only the files pinned to it, and the
  rest are dealt over the other seven by measured weight; rebalance with
  `mix oneiroi.test.weights <run id>...` from CI runs' `--slowest-modules`
  lines.
- **Most of the suite runs async** (conventions §17, apsu#47): an async
  test's events fold on its own connection, its dispatch folds its
  strong subscriptions and the handlers it awaits itself, and a setting
  changes through `configure/1`, never the store. The sandbox is
  `:manual`: a process nothing owns fails on its first query instead of
  committing outside the sandbox. `async: false` carries a one-line
  reason on its `use` line. Under the suite every subscription writes
  its checkpoint in batches (`:subscription_opts`, apsu#50); written
  after every event, as production does, the checkpoints saturated the
  event store's pool in the async phase, the strong dispatches behind
  them timed out on CI and the Commanded app went down (2026-12-02, the
  day the async suite was off). A subscription that does not adopt
  `Oneiroi.Handler` or `Oneiroi.Projection` passes the setting itself.
- **The build directory is `_build.nosync`, with `_build` a symlink to
  it, in every checkout under iCloud** (the Mac's alone; a WSL2
  checkout has none). iCloud's duplicates (`foo 2.beam`)
  and evicted files stalled the compiler idle in its verify pass for
  good on 2026-12-02; a fresh worktree gets the symlink before its first
  compile.
- **Run `mix test` once per shell call.** A second run in the same call
  once failed on a spurious `enoent`; log one run to a file and read it.

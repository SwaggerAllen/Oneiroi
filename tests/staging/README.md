# Staging checks (apsu#78)

These are manual dispatch workflows. None needs the resident pipeline,
a model provider nor a live coder. A run never provisions a service,
changes a PR, or starts the real queue. The one thing a run writes is
the release gate's commit status, below.

## The release gate

Before a release, run the gate once on the tip of staging, by hand:

```sh
sha=$(gh pr view --repo SwaggerAllen/Oneiroi staging --json headRefOid --jq .headRefOid)
gh workflow run staging-performance.yml --ref main -f profile=gate -f expected_sha="$sha"
```

A gate run has three jobs. On the preview, `turns` then `mixed` (about
14 minutes). Beside it, on a disposable Postgres in the runner, the
`upgrade` rehearsal (expected 30 to 45 minutes on a hosted runner; four
minutes of seed, migration and checks on 32 local cores, the rest two
builds).
When both finish, the `status` job, the only job with `statuses: write`,
marks the pinned commit with the context **`staging-performance`**:
`success` only when every part passed on that commit, `failure` on a
FAIL, `error` on BLOCKED or INVALID (a part skipped or cancelled
included), linked to the run. A push to staging moves the release PR's
head to a commit with no mark, so the release waits for a new gate run.
Nothing schedules the gate and nothing re-runs it.

**Branch protection (set by hand, in Settings → Branches → the rule
for `main`, or the ruleset that targets it):** under *Require status
checks to pass before merging*, add `staging-performance` beside `ci`.
Pin its source to *GitHub Actions* so only a workflow's token can set it.
The context appears in the search box only after a gate run has posted
it once. Leave *Require branches to be up to date* as it is. Every pull
request into main then needs a gate run on its head, so a fix that must
reach main goes through staging and a gate run, or by an administrator's
bypass.

What the gate catches and what it cannot:

- *Turn start* (`turns`): the long-history resident's turn starts at
  production's scale, through the adapter's real route. Work that scales
  with her history inside one request shows as latency, a 422 or 500, a
  span row's pool wait or a pool line in the failure ring.
- *Upgrade* (`upgrade`): main seeds a tenth of that history and indexes it, the
  staging commit migrates, then meets its first writes and turn starts.
  A migration that leaves every document planned as changed shows as a
  first write that meters the library's embedding tokens, or runs long,
  or a memory peak.
- *Not caught*: the in-memory provider answers at once, so a provider
  call made inside a transaction holds the connection for no time here;
  it shows in production as a pool timeout under a real provider's
  latency. Load from several residents at once, the real Gitea, and the
  production instance's own pool size and data are outside both profiles.

## Queue rehearsal

Choose **Staging journeys → queue** on main after release. This job checks
out staging, records its SHA in the run summary and runs ExUnit with
a disposable Postgres service. The optional expected_sha must match that
checkout. The job works independently of the Render preview and its
credentials. Locally, use a dedicated worktree test database because
the repository's mix test alias recreates it.

```sh
gh workflow run staging-journeys.yml --ref main -f suite=queue
```

- **J03** fills four documentation slots and closes and reopens their
  batch through the queue API. The task page must name the same holders
  before and after reopening. While the batch is closed the waiting
  step must become eligible and the old handoffs must survive.
- **J04** signs in twice and delivers one session's stale save and resume
  after the other's reorder. Both must fail with the stale revision error.
  The queue must stay paused until the witness reads the saved revision.
  The work loop must then claim the newly first activity.
- **J05** simulates the daemon protocol for Codex and Claude Code.
  Supersession, reconnect and delayed replies must leave the replacement
  wake distinct and pending. The pending wake suite also covers busy,
  offline and recovery paths.

These tests exercise the Phoenix endpoint in process and use simulated
daemon frames. They leave browser interactions and live runtime delivery
to separate checks.

## Set up browser and performance checks once per preview revision

1. Install the workflows on main through normal review and release.
   Create the GitHub environment `staging-tests` restricted to main.
   Protect the environment before adding credentials. Use a reviewed
   staging release PR in this repo with the Render preview title marker.
2. Follow the [paired fixture procedure](fixtures/README.md) on a fresh
   isolated preview. Only after verifying isolation, put its manifest
   into that environment as the secret `STAGING_FIXTURES`. For example,
   on a trusted workstation with the privately transferred file,
   `gh secret set STAGING_FIXTURES --env staging-tests < /private/path/manifest.json`.
   Treat the manifest as a password. Never use real account data.
3. For a new staging commit prepare a fresh fixture on an empty isolated
   store. An old manifest deliberately blocks dispatch. Remove the secret
   when retiring the preview. This version uses operator provisioning.
   Database isolation, absence of external credentials and egress controls
   are prerequisites. GitHub metadata alone cannot prove them.

## Run

Use Actions → Staging journeys or Staging performance → Run workflow
on main. The optional expected_sha input pins the full commit. The
workflows share one concurrency group. Wait for any active run before
dispatching another. A newer pending GitHub run may replace a pending one.

```sh
gh workflow run staging-journeys.yml --ref main
gh workflow run staging-performance.yml --ref main -f profile=probe
gh workflow run staging-performance.yml --ref main -f profile=history
gh workflow run staging-performance.yml --ref main -f profile=mixed
gh workflow run staging-performance.yml --ref main -f profile=turns
gh workflow run staging-performance.yml --ref main -f profile=upgrade
```

Only `gate` posts a status. `upgrade` needs no preview, fixture or
secret: it pins the open release PR's head (or `expected_sha`, which must
be that head) and runs entirely on the runner.

The browser and performance runner only accepts a successful Render deployment of this repo's
open staging → main release. It derives the exact preview hostname from
the PR number, matches service and SHA to the manifest, checks health and
rechecks deployment metadata every 30 seconds and on exit. No Render
management credential is used. A deploy can change between polls. Use
Cancel workflow to stop a run. Normal completion closes signed-in sessions.
After forced cancellation retire sessions or discard the isolated preview.

| Case | Action | Required evidence |
|---|---|---|
| J01 | Sign in, navigate through Work, reload, sign out and revisit | Correct owner and enabled activity, then sign-in and a refused read |
| J02 | Open each task and activity, then reload | Matching number, unique title, binding text and usable controls within five seconds. Timings include the click and browser assertions. |
| J06 | Switch accounts in the same browser | Positive access first, then refused task, journal and socket join. Watch for the old title in API responses, incoming frames, rendering and browser storage. |
| J07 | Read synthetic correspondence and follow a letter citation | The peek resolves the same sender and body. Witness viewing leaves the message unread for the resident in another tab and after reload. |
| J08 | Submit a turn, watch progress, reconnect, reload and press Stop | One submission and one stop. The running state recovers, then the captured reply appears once and survives reload. |
| J09 | Use Settings at 390 × 844 and save a device theme | Keyboard navigation, Escape and focus return, dialog width, scoped axe checks for labels, names, ARIA and tab order, and persistence after reload. |
| probe | First read then ten sequential k6 reads per size | Exact task and live binding on every response, five-second timeout, no dropped iterations |
| history | First read, one minute warmup, six seconds drain, five minutes at one arrival per second, one minute recovery per size | 300 measured reads per size, zero drops and p95 at most 750 ms |
| mixed | For each size, 100 seconds at 2 reads/s and 100 seconds at 4 reads/s, with a gap between stages | 600 reads per size, half task detail and one quarter each queue overview and backlog. No dropped reads. Every response must match the fixture. |
| turns | 3 warm-up and 40 timed turn starts for the long-history resident, one at a time two seconds apart, with her Claude Code adapter's token; then the span rows and failure ring for the interval, with the fixture operator's ops token (about 4 minutes) | Every start answers 201 with a turn; p95 at most 5 s; none at 15 s or more (the pool's bound); the hook's own 20 s limit ends a start. No span row of these starts failed or waited 1 s for a connection; no memory-watch or pool line in the ring. Missing span rows make the run INVALID. |
| upgrade | main, a production build with the in-memory provider, seeds a tenth of the long history on a disposable Postgres and waits for its jobs; the pinned commit migrates as the image's start does; then five first writes, ten turn starts and the jobs they queue | Migration succeeds within 120 s and 1.2 GB; each write succeeds within 10 s and meters at most 5,000 embedding tokens; the turn budgets above; jobs settle within 30 minutes; node peak at most 1.2 GB; no pool wait of 1 s; no memory-watch or pool line. A seed other than that tenth, or unindexed, is INVALID. Turn starts stop at the first failure. |

The long history's sizes are production's long-history resident's of
2026-12-21: 135,000 messages of about 2 KB (four a turn, in 41
conversations, the longest 15,000, the one timed) and 1,125 scenes. No
count was measured for the rest, so journal rows (750, ten a day), documents
(600 of about 6 KB), bookmarks (1,500) and nouns (300) are set at 75
days of daily use. `fixtures/history.exs` holds them, the manifest
records what was written, and a run refuses a manifest whose counts
differ. The budgets are provisional. The p95 is a turn the witness waits
on before her prompt is seen; 15 s is the pool's checkout bound and 20 s
the turn-start hook's own limit; 1.2 GB is the memory watch's bound
(apsu#67), below the instance's 2 GiB kill; 5,000 tokens, in the
in-memory provider's count of about one a word, is some eight fixture
documents, where one write meters about 640 and the seeded tenth's 60
documents about 38,000; 120 s is downtime, since a service with
a disk stops the old instance before the new one starts.

The turn-start profile reads the preview's own records of the run: the
span rows (apsu#28, every unit kept unless an operator chose a sample)
and the failure ring (apsu#23), which a restart empties. A restart under
load shows instead as failed starts. Only counts, timings and the error
sites are reported, never a message.

J07 requires a fresh seed with the synthetic outside message. Recreate older
fixtures on an empty preview before running this version. J08 uses the real
session and WebSocket join. Playwright scripts the running state, progress
frames, turn submission, Stop response and subsequent transcript reads.
This checks how the browser recovers without spending tokens. It cannot
verify server cancellation or persistence. J09 covers the theme dialog only.

The mixed profile uses authenticated reads only. It reports counts, medians
and maxima per route and rate. The higher-rate task detail has 200 samples
and a provisional p95 budget of 750 ms. The other route and rate combinations
have too few samples for a percentile verdict. This profile uses one
session per size, with one minute of recovery between sizes.

The short probe reports median and maximum. Its sample is too small
for a percentile verdict. All profiles run small first. The history
target is provisional. Results describe this build and this runner's path,
including network effects. They cannot establish production capacity.
Use the UTC interval and deploy ID to find corresponding Render and
Grafana data when preview telemetry is configured.

Only PASS exits successfully. BLOCKED means a target, login or fixture
prerequisite failed. INVALID means incomplete sampling or a changed
deployment. FAIL records a broken journey, unexpected response or exceeded
budget. Check measurement validity even on a failure. Only the bounded
JSON summary is uploaded (seven days). No traces, cookies, raw failures
or response bodies go in the public report. Reproduce a failure locally
for detailed diagnostics. If a product change invalidates an expectation,
check screens/next-house.md and the approved behavior before changing it.

## Rehearse locally

From tests/staging with the repo's Node version, run
`npm ci --ignore-scripts && npm run check && npm test`. The guard tests
include a production URL, stale revision, changed deployment, empty 200,
missing binding, slow p95 and dropped reads.

For the real browser check, follow the [local seed instructions](fixtures/README.md)
and retain that test database and the private manifest. From the repository
root with the same MIX_ENV=test and PGDATABASE, run one application only.
Concurrent application processes can time out while confirming login events.

```sh
(cd client && npm ci && npm run build)
export TEST_TLS_DIR="$(mktemp -d)"
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=oneiroi.test \\
  -keyout "$TEST_TLS_DIR/key.pem" -out "$TEST_TLS_DIR/cert.pem"
mix run --no-start tests/staging/fixtures/local_server.exs
```

In a second terminal from tests/staging, install Chromium and run

```sh
./node_modules/.bin/playwright install chromium --only-shell
ORIGIN=https://oneiroi.test FIXTURES="$(cat /tmp/oneiroi-staging.json)" \\
  ./node_modules/.bin/playwright test --config local.config.ts
```

Only this local config permits a self-signed certificate. It maps the test
host to loopback and rejects all other DNS names. Stop the server, remove
the generated key directory, test-results and manifest and dispose of the
synthetic database after the rehearsal. The recipes cover the unread,
no-matching-turn case. They do not exercise replay, scheduler writes,
provider calls or genuine delivery.

import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolveTarget, releaseHead, checkManifest, unchanged, Blocked } from './target.mjs';
import {
  historySizes,
  percentile,
  prompt,
  ringFindings,
  spanFindings,
  startTurns,
  turnBudget,
  turnsVerdict,
} from './performance/turns.mjs';
import { parseTime, upgradeBudget, upgradeVerdict, bounded, scaledSizes, seededAsAsked } from './upgrade.mjs';
import { context, gateVerdict, postStatus, statusFor, describe } from './status.mjs';
import { matches } from './performance/check.js';
import { cycle, mixedVerdict } from './performance/mixed-profile.js';
import { performanceVerdict, journeyVerdict } from './verdict.mjs';

const sha = 'a'.repeat(40);
const app = { slug: 'render' };
const pr = {
  number: 4,
  title: 'Release [render preview]',
  head: { sha, repo: { full_name: 'SwaggerAllen/Oneiroi' }, ref: 'staging' },
  base: { ref: 'main' },
};
const deploy = {
  id: 91,
  ref: 'staging',
  environment: 'staging - oneiroi PR #4',
  sha,
  performed_via_github_app: app,
};
const status = {
  state: 'success',
  environment_url: 'https://oneiroi-pr-4.onrender.com',
  target_url: 'https://dashboard.render.com/web/srv-xyz/deploys/dep-abc',
  performed_via_github_app: app,
};
function from(rows) {
  return async () => rows.shift();
}
const valid = () => resolveTarget(from([[pr], [deploy], [status]]), sha);
test('exact preview, app provenance and deploy identity', async () => {
  const target = await valid();
  assert.equal(target.serviceId, 'srv-xyz');
  assert.ok(unchanged(target, await valid()));
  assert.ok(!unchanged(target, { ...target, deployId: 'dep-next' }));
  for (const rows of [
    [[], [], []],
    [[pr, pr]],
    [[pr], []],
    [[pr], [{ ...deploy, sha: 'b'.repeat(40) }]],
    [[pr], [deploy], [{ ...status, environment_url: 'https://oneiroi.onrender.com' }]],
    [[pr], [deploy], [{ ...status, performed_via_github_app: null }]],
    [[pr], [deploy], [{ ...status, state: 'in_progress' }]],
  ])
    await assert.rejects(resolveTarget(from(rows), sha), Blocked);
});
const row = {
  email: 'one',
  password: 'test',
  title: 'small',
  activity: 'review',
  words: 'waiting',
  number: 1,
  rows: 1000,
};
const long = {
  resident: '3370bf6c-1435-446d-a42b-287059af91b9',
  session: 'xZBQOHxlqBbfhKEoGg2MJQ',
  token: 't'.repeat(43),
  counts: { ...historySizes },
};
test('credentials must belong to this deploy and two distinct histories', async () => {
  const target = await valid();
  const data = {
    sha,
    serviceId: target.serviceId,
    small: row,
    aged: { ...row, number: 2, email: 'two', title: 'aged', rows: 400000 },
    long,
    ops: 'o'.repeat(43),
  };
  checkManifest(target, data);
  for (const change of [
    { sha: 'old' },
    { serviceId: 'srv-other' },
    { aged: row },
    { aged: { ...data.aged, rows: 10 } },
    { long: undefined },
    { ops: '' },
    { long: { ...long, token: '' } },
    { long: { ...long, counts: { ...long.counts, messages: 13500 } } },
    { long: { ...long, counts: { ...long.counts, scenes: undefined } } },
  ])
    assert.throws(() => checkManifest(target, { ...data, ...change }), Blocked);
});
test('empty success, incorrect task or missing binding cannot count', () => {
  const page = {
    task: row,
    layers: [[{ name: row.activity, binding: { state: 'live', words: row.words } }]],
  };
  assert.ok(matches(page, row));
  for (const bad of [
    {},
    { ...page, layers: [] },
    { ...page, task: { ...row, number: 2 } },
    { ...page, layers: [[{ name: row.activity }]] },
  ])
    assert.ok(!matches(bad, row));
});
test('short samples, dropped traffic, slow reads and missing journeys', () => {
  const good = { count: 300, dropped: 0, median: 50, max: 900, p95: 600 };
  assert.equal(performanceVerdict(good, 'history'), 'PASS');
  assert.equal(performanceVerdict({ ...good, p95: 800 }, 'history'), 'FAIL');
  assert.equal(performanceVerdict({ ...good, count: 299 }, 'history'), 'INVALID');
  assert.equal(performanceVerdict({ ...good, count: 301 }, 'history'), 'INVALID');
  assert.equal(performanceVerdict({ ...good, dropped: 1 }, 'history'), 'INVALID');
  assert.equal(journeyVerdict([]), 'INVALID');
  const browser = ['J01', 'J02', 'J02', 'J06', 'J07', 'J08', 'J09'].map((id, i) => ({
    id,
    status: 'passed',
    timing: i === 1 ? { small_ms: 125 } : { aged_ms: 250 },
  }));
  assert.equal(journeyVerdict(browser), 'PASS');
  for (const id of ['J07', 'J08', 'J09']) {
    assert.equal(journeyVerdict(browser.filter((r) => r.id !== id)), 'INVALID');
  }
  browser[2].status = 'failed';
  assert.equal(journeyVerdict(browser), 'FAIL');
});

test('mixed load checks the queued task and requires each route sample independently', () => {
  assert.ok(cycle[1].matches({ paused: true, tasks: [row] }, row));
  assert.ok(
    cycle[3].matches(
      { revision: '', entries: [{ kind: 'task', number: row.number, open: true }], finished: [] },
      row,
    ),
  );
  assert.ok(!cycle[1].matches({ paused: true, tasks: [{ ...row, title: 'wrong' }] }, row));
  assert.ok(!cycle[3].matches({ revision: '', entries: [], finished: [] }, row));

  const summary = {
    low: {
      dropped: 0,
      task: { count: 100, median: 50, max: 60 },
      queue: { count: 50, median: 25, max: 40 },
      backlog: { count: 50, median: 25, max: 40 },
    },
    high: {
      dropped: 0,
      task: { count: 200, median: 50, max: 60, p95: 55 },
      queue: { count: 100, median: 25, max: 40 },
      backlog: { count: 100, median: 25, max: 40 },
    },
  };
  assert.equal(mixedVerdict(summary), 'PASS');
  summary.high.task.p95 = 800;
  assert.equal(mixedVerdict(summary), 'FAIL');
  summary.high.queue.count -= 1;
  assert.equal(mixedVerdict(summary), 'INVALID');
});

test('a gate pins the open release head and nothing else', async () => {
  assert.equal((await releaseHead(from([[pr]]), sha)).sha, sha);
  assert.equal((await releaseHead(from([[pr]]))).sha, sha);
  await assert.rejects(releaseHead(from([[pr]]), 'b'.repeat(40)), Blocked);
  await assert.rejects(releaseHead(from([[{ ...pr, title: 'Release' }]]), sha), Blocked);
});

// The long history's sizes are the seed's own, read from the file it runs.
test('the manifest checks the sizes the seed writes', () => {
  const source = readFileSync(new URL('./fixtures/history.exs', import.meta.url), 'utf8');
  const block = /@sizes %\{([\s\S]*?)\n  \}/.exec(source)[1];
  const seeded = Object.fromEntries(
    [...block.matchAll(/(\w+): ([\d_]+)/g)].map(([, k, v]) => [k, Number(v.replaceAll('_', ''))]),
  );
  for (const [k, n] of Object.entries(historySizes)) {
    if (k === 'first_session' || k === 'sessions') continue;
    assert.equal(seeded[k], n, k);
  }
  assert.equal(seeded.first_session, historySizes.first_session);
  assert.equal(seeded.sessions, historySizes.sessions);
  // Production's long-history resident (apsu#78).
  assert.equal(historySizes.messages, 135000);
  assert.equal(historySizes.scenes, 1125);
});

test('turn budgets sit inside the bounds they are derived from', () => {
  // The hook gives up at 20 s; the pool's checkout bound is 15 s.
  const hook = /ONEIROI_TIMEOUT:-(\d+)/.exec(
    readFileSync(new URL('../../sdk/claude-code/scripts/common.sh', import.meta.url), 'utf8'),
  )[1];
  assert.equal(turnBudget.timeoutMs, Number(hook) * 1000);
  assert.ok(turnBudget.maxMs <= 15000 && turnBudget.maxMs < turnBudget.timeoutMs);
  assert.ok(turnBudget.p95Ms < turnBudget.maxMs);
  assert.ok(turnBudget.count >= 20, 'enough samples for a p95');
  // Run time: a passing run at the budget stays near five minutes, and
  // the slowest possible run, every start at the hook's limit, still leaves
  // the mixed profile (about ten minutes with its pause) inside the job's 30.
  const starts = turnBudget.warmup + turnBudget.count;
  assert.ok(starts * (turnBudget.p95Ms + turnBudget.gapMs) <= 6 * 60000);
  assert.ok(starts * (turnBudget.timeoutMs + turnBudget.gapMs) + 12000 + 10 * 60000 <= 30 * 60000);
  assert.equal(upgradeBudget.turnMaxMs, turnBudget.maxMs);
  assert.equal(upgradeBudget.turnP95Ms, turnBudget.p95Ms);
  assert.equal(upgradeBudget.memoryMb, 1200);
  // One write's own chunks are far below; a library re-embedded is far above.
  // Measured 2026-12-22: the in-memory provider metered 637 for one fixture document's write.
  const documentTokens = 640;
  assert.ok(upgradeBudget.writeEmbedTokens > 4 * documentTokens);
  assert.ok(upgradeBudget.writeEmbedTokens < (historySizes.documents / upgradeBudget.divisor) * documentTokens / 4);
});

test('the upgrade seed: a tenth of the long history, as the seed lays it out', () => {
  const tenth = scaledSizes(10);
  assert.equal(tenth.messages, 13500);
  assert.equal(tenth.sessions, 4);
  assert.equal(tenth.message_bytes, historySizes.message_bytes);
  assert.ok(seededAsAsked(tenth, 10));
  // What a local seed at a twentieth wrote, 2026-12-22: whole turns a conversation.
  const twentieth = { messages: 6748, sessions: 2, first_session: 748, scenes: 56, journal: 37, documents: 30, bookmarks: 75, nouns: 15, message_bytes: 2000 };
  assert.ok(seededAsAsked(twentieth, 20));
  assert.ok(!seededAsAsked(twentieth, 10));
  assert.ok(!seededAsAsked({ ...tenth, messages: 13500 - 16 }, 10));
  assert.ok(!seededAsAsked({ ...tenth, nouns: 31 }, 10));
  assert.deepEqual(scaledSizes(1), historySizes);
});

test('turn starts are well formed, bounded and stop at the first failure', async () => {
  assert.equal(prompt(3), prompt(3));
  assert.notEqual(prompt(3), prompt(4));
  assert.equal(percentile([5, 1, 4, 2, 3], 50), 3);
  assert.equal(percentile([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 100], 95), 19);
  const ok = { status: 201, body: { turn_ref: 'r', sections: [] } };
  const nap = async () => {};
  const all = await startTurns(async () => ok, nap);
  assert.equal(all.length, turnBudget.warmup + turnBudget.count);
  assert.ok(all.every((s) => s.ok));
  let n = 0;
  const failing = await startTurns(async () => (++n === 5 ? { status: 422, body: {} } : ok), nap);
  assert.equal(failing.length, 5);
  assert.equal(failing[4].status, 422);
  const thrown = await startTurns(async () => {
    throw new Error('timeout');
  }, nap);
  assert.deepEqual(thrown.map((s) => s.ok), [false]);
  const empty = await startTurns(async () => ({ status: 201, body: {} }), nap);
  assert.equal(empty.length, 1);
});

const resident = long.resident;
const since = Date.parse('2026-12-21T10:00:00Z');
const span = (o) => ({
  at: '2026-12-21T10:01:00Z',
  name: 'POST /v1/residents/:id/turn-start',
  subject_id: resident,
  duration_ms: 400,
  queue_ms: 0,
  db_ms: 120,
  failed: false,
  ...o,
});
const samples = (ms = 300) =>
  Array.from({ length: turnBudget.warmup + turnBudget.count }, () => ({ ok: true, status: 201, ms }));

test('span rows and the failure ring are read for this run, resident and route only', () => {
  const rows = [
    span(),
    span({ at: '2026-12-21T09:00:00Z', duration_ms: 99999 }),
    span({ subject_id: 'other', queue_ms: 5000 }),
    span({ name: 'GET /v1/household/queue', failed: true }),
  ];
  assert.deepEqual(spanFindings(rows, since, resident), {
    count: 1,
    max_ms: 400,
    max_queue_ms: 0,
    max_db_ms: 120,
    failed: 0,
  });
  assert.equal(spanFindings(null, since, resident), null);
  const ring = ringFindings(
    [
      { at: '2026-12-21T10:02:00Z', level: 'warning', message: 'memory watch: 1300 MB total' },
      { at: '2026-12-21T10:02:00Z', level: 'error', error_site: 'x', message: 'DBConnection.ConnectionError' },
      { at: '2026-12-21T10:02:00Z', level: 'warning', component: 'brain', message: 'unclassified tool surface' },
      { at: '2026-12-21T09:00:00Z', level: 'error', message: 'memory watch: old' },
    ],
    since,
  );
  assert.deepEqual(ring, { memory: 1, pool: 1, errors: 1, sites: ['x'] });
});

test('turn verdicts: slow, failed, pool-bound, memory-bound and unobserved runs', () => {
  const spans = { count: 43, max_ms: 400, max_queue_ms: 0, max_db_ms: 100, failed: 0 };
  const ring = { memory: 0, pool: 0, errors: 0, sites: [] };
  assert.equal(turnsVerdict({ samples: samples(), spans, ring }), 'PASS');
  assert.equal(turnsVerdict({ samples: samples(6000), spans, ring }), 'FAIL');
  const one = samples();
  one[20] = { ...one[20], ms: 15000 };
  assert.equal(turnsVerdict({ samples: one, spans, ring }), 'FAIL');
  assert.equal(turnsVerdict({ samples: [...samples().slice(1), { ok: false, status: 500, ms: 1 }], spans, ring }), 'FAIL');
  assert.equal(turnsVerdict({ samples: samples().slice(1), spans, ring }), 'INVALID');
  assert.equal(turnsVerdict({ samples: samples(), spans: { ...spans, max_queue_ms: 1000 }, ring }), 'FAIL');
  assert.equal(turnsVerdict({ samples: samples(), spans: { ...spans, failed: 1 }, ring }), 'FAIL');
  assert.equal(turnsVerdict({ samples: samples(), spans, ring: { ...ring, memory: 1 } }), 'FAIL');
  assert.equal(turnsVerdict({ samples: samples(), spans, ring: { ...ring, pool: 2 } }), 'FAIL');
  // Other errors are named in the report and do not decide the run.
  assert.equal(turnsVerdict({ samples: samples(), spans, ring: { ...ring, errors: 3 } }), 'PASS');
  assert.equal(turnsVerdict({ samples: samples(), spans: null, ring }), 'INVALID');
  assert.equal(turnsVerdict({ samples: samples(), spans, ring: null }), 'INVALID');
  assert.equal(turnsVerdict({ samples: samples(), spans: { ...spans, count: 10 }, ring }), 'INVALID');
  assert.equal(turnsVerdict({ samples: samples(), spans: null, ring: { ...ring, pool: 1 } }), 'FAIL');
});

const phases = { before: 'success', migrate: 'success', after: 'success' };
const migrate = { ms: 20000, rss_mb: 300 };
const after = () => ({
  divisor: 10,
  counts: scaledSizes(10),
  seed: { embed_tokens: 1400000, jobs: { ms: 600000, left: 0 } },
  writes: upgradeBudget.writes.map((name) => ({ name, ms: 400, ok: true, embed_tokens: 1500 })),
  turns: Array.from({ length: 10 }, () => ({ status: 201, ms: 600 })),
  jobs: { ms: 30000, left: 0, embed_tokens: 200000 },
  memory: { baseline_mb: 300, peak_mb: 700 },
  db: { max_queue_ms: 3, max_query_ms: 900 },
  ring: [{ level: 'warning', component: 'brain', memory_watch: false, pool: false }],
});

test('upgrade verdicts: migration, first writes, turns, jobs, memory and the pool', () => {
  assert.deepEqual(parseTime('34.56 512000\n'), { ms: 34560, rss_mb: 500 });
  assert.equal(parseTime(''), null);
  assert.equal(upgradeVerdict(phases, migrate, after()), 'PASS');
  assert.equal(upgradeVerdict({ ...phases, before: 'failure' }, null, null), 'BLOCKED');
  assert.equal(upgradeVerdict({ ...phases, migrate: 'failure' }, migrate, null), 'FAIL');
  assert.equal(upgradeVerdict({ ...phases, after: 'failure' }, migrate, null), 'FAIL');
  assert.equal(upgradeVerdict(phases, null, after()), 'FAIL');
  assert.equal(upgradeVerdict(phases, { ...migrate, ms: 200000 }, after()), 'FAIL');
  assert.equal(upgradeVerdict(phases, { ...migrate, rss_mb: 1500 }, after()), 'FAIL');
  const change = (f) => {
    const a = after();
    f(a);
    return upgradeVerdict(phases, migrate, a);
  };
  // 2026-12-21: the first write re-embedded the whole library in its request.
  assert.equal(change((a) => (a.writes[0].embed_tokens = 900000)), 'FAIL');
  assert.equal(change((a) => (a.writes[1].ms = 60000)), 'FAIL');
  assert.equal(change((a) => (a.writes[2].ok = false)), 'FAIL');
  assert.equal(change((a) => (a.turns[3].status = 422)), 'FAIL');
  assert.equal(change((a) => (a.turns[3].ms = 16000)), 'FAIL');
  assert.equal(change((a) => (a.jobs.left = 4)), 'FAIL');
  assert.equal(change((a) => (a.memory.peak_mb = 1900)), 'FAIL');
  assert.equal(change((a) => (a.db.max_queue_ms = 15000)), 'FAIL');
  assert.equal(change((a) => a.ring.push({ level: 'error', pool: true })), 'FAIL');
  assert.equal(change((a) => a.ring.push({ level: 'warning', memory_watch: true })), 'FAIL');
  // The turns stop at the first failure, and it still fails the run.
  assert.equal(change((a) => (a.turns = [{ status: 500, ms: 22419 }])), 'FAIL');
  // A short, oversized or unindexed seed measures nothing.
  assert.equal(change((a) => (a.counts.messages = 6748)), 'INVALID');
  assert.equal(change((a) => (a.counts.scenes += 1)), 'INVALID');
  assert.equal(change((a) => (a.divisor = 20)), 'INVALID');
  assert.equal(change((a) => delete a.divisor), 'INVALID');
  assert.equal(change((a) => (a.seed.jobs.left = 9)), 'INVALID');
  assert.equal(change((a) => (a.seed.embed_tokens = 0)), 'INVALID');
  assert.equal(change((a) => a.writes.pop()), 'INVALID');
  assert.equal(change((a) => a.turns.pop()), 'INVALID');
  const kept = bounded(migrate, after());
  assert.equal(kept.turns.count, 10);
  assert.deepEqual(kept.ring, { memory: 0, pool: 0, errors: 0, sites: [] });
  assert.ok(!JSON.stringify(kept).includes('token'.repeat(2)));
});

test('the gate passes only when every part passed on the pinned commit', () => {
  const pass = (name) => ({ name, verdict: 'PASS', sha });
  assert.equal(gateVerdict([pass('preview'), pass('upgrade')], sha), 'PASS');
  assert.equal(gateVerdict([pass('preview'), { ...pass('upgrade'), verdict: 'FAIL' }], sha), 'FAIL');
  assert.equal(gateVerdict([pass('preview'), { ...pass('upgrade'), verdict: 'INVALID' }], sha), 'INVALID');
  assert.equal(gateVerdict([{ ...pass('preview'), verdict: 'BLOCKED' }, { ...pass('upgrade'), verdict: 'FAIL' }], sha), 'FAIL');
  assert.equal(gateVerdict([pass('preview'), { ...pass('upgrade'), sha: 'b'.repeat(40) }], sha), 'BLOCKED');
  assert.equal(gateVerdict([pass('preview'), { name: 'upgrade' }], sha), 'BLOCKED');
  assert.equal(gateVerdict([pass('preview'), pass('upgrade')], ''), 'BLOCKED');
  assert.equal(gateVerdict([], sha), 'BLOCKED');
  assert.deepEqual(['PASS', 'FAIL', 'BLOCKED', 'INVALID', undefined].map(statusFor), [
    'success',
    'failure',
    'error',
    'error',
    'error',
  ]);
  assert.ok(describe([pass('preview'), pass('upgrade')], 'PASS').length <= 140);
});

test('the status goes to the pinned commit, under one context, linking this run', async () => {
  const url = 'https://github.com/SwaggerAllen/Oneiroi/actions/runs/123';
  const sent = [];
  const post = async (path, body) => {
    sent.push({ path, body });
    return 201;
  };
  assert.equal(await postStatus(post, { sha, verdict: 'PASS', url, description: 'PASS' }), 'success');
  assert.equal(await postStatus(post, { sha, verdict: 'FAIL', url, description: 'FAIL' }), 'failure');
  assert.equal(await postStatus(post, { sha, verdict: 'INVALID', url, description: 'x' }), 'error');
  assert.deepEqual(sent[0], {
    path: '/statuses/' + sha,
    body: { state: 'success', context, target_url: url, description: 'PASS' },
  });
  assert.equal(context, 'staging-performance');
  await assert.rejects(postStatus(post, { sha: 'main', verdict: 'PASS', url }));
  await assert.rejects(postStatus(post, { sha, verdict: 'PASS', url: 'https://example.com/runs/1' }));
  await assert.rejects(postStatus(async () => 403, { sha, verdict: 'PASS', url }));
  assert.equal(sent.length, 3);
});

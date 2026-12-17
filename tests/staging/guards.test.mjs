import test from 'node:test';
import assert from 'node:assert/strict';
import { resolveTarget, checkManifest, unchanged, Blocked } from './target.mjs';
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
test('credentials must belong to this deploy and two distinct histories', async () => {
  const target = await valid();
  const data = {
    sha,
    serviceId: target.serviceId,
    small: row,
    aged: { ...row, number: 2, email: 'two', title: 'aged', rows: 400000 },
  };
  checkManifest(target, data);
  for (const change of [
    { sha: 'old' },
    { serviceId: 'srv-other' },
    { aged: row },
    { aged: { ...data.aged, rows: 10 } },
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

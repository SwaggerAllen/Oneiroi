import { spawn } from 'node:child_process';
import { mkdtempSync, writeFileSync, rmSync } from 'node:fs';
import { setTimeout as delay } from 'node:timers/promises';
import { Blocked, checkManifest, github, resolveTarget, unchanged } from './target.mjs';
import { matches } from './performance/check.js';
import { mixedVerdict } from './performance/mixed-profile.js';
import {
  prompt,
  ringFindings,
  spanFindings,
  startTurns,
  turnBudget,
  turnsSummary,
  turnsVerdict,
} from './performance/turns.mjs';
import { performanceVerdict, journeyVerdict } from './verdict.mjs';

const profile = process.argv[2];
// A gate run times the turn starts, then the mixed reads (apsu#78).
const reads = profile === 'gate' ? 'mixed' : profile;
const report = { started: new Date(), results: [], verdict: 'BLOCKED' };
const abort = new AbortController();
let target;
let invalid = false;
let active = false;
let stage = 'target';
let timer;

async function checkDeploy() {
  try {
    if (unchanged(target, await resolveTarget(github, target.sha))) return;
  } catch {
    /* Loss of provenance also invalidates a comparison. */
  }
  invalid = true;
  abort.abort();
  throw new Blocked('deployment changed or unverifiable');
}

async function watch() {
  try {
    await checkDeploy();
  } catch {
    return;
  }
  if (!abort.signal.aborted) timer = setTimeout(watch, 30000);
}

function child(command, args, env) {
  // Children receive no GitHub token. Never echo tool output or errors.
  return new Promise((resolve, reject) => {
    const proc = spawn(command, args, {
      signal: abort.signal,
      timeout: 420000,
      stdio: ['ignore', 'pipe', 'ignore'],
      env: { PATH: process.env.PATH, HOME: process.env.HOME, ORIGIN: target.origin, ...env },
    });
    let stdout = '';
    proc.stdout.on('data', (chunk) => {
      stdout += chunk;
    });
    proc.on('error', reject);
    proc.on('close', (code) => resolve({ code, stdout }));
  });
}

async function request(path, options = {}) {
  return fetch(target.origin + path, {
    redirect: 'error',
    signal: AbortSignal.timeout(5000),
    ...options,
  });
}

async function measure(size, row) {
  stage = size + ' login';
  const { email, password, ...expected } = row;
  const headers = { Origin: target.origin, 'Content-Type': 'application/json' };
  const login = await request('/v1/session', {
    method: 'POST',
    headers,
    body: JSON.stringify({ email, password }),
  });
  const cookie = login.headers
    .getSetCookie()
    .find((c) => c.startsWith('__Host-oneiroi='))
    ?.split(';')[0];
  if (login.status !== 201 || !cookie) throw new Blocked('synthetic login unavailable');
  try {
    stage = size + ' first read';
    const start = performance.now();
    const first = await request('/v1/household/queue/tasks/' + row.number, {
      headers: { Cookie: cookie },
    });
    if (!first.ok || !matches(await first.json(), row)) throw new Error();
    const firstMs = Math.round(performance.now() - start);
    stage = size + ' measurement';
    const script = reads === 'mixed' ? 'performance/mixed.js' : 'performance/task.js';
    const result = await child('k6', ['run', '--quiet', '--no-usage-report', script], {
      PROFILE: reads,
      SESSION: cookie,
      ROW: JSON.stringify(expected),
    });
    if (result.code !== 0) throw new Error();
    const stats = JSON.parse(result.stdout);
    report.results.push({ size, firstMs, ...stats });
    return reads === 'mixed' ? mixedVerdict(stats) : performanceVerdict(stats, reads);
  } finally {
    const logout = await request('/v1/session', {
      method: 'DELETE',
      headers: { ...headers, Cookie: cookie },
    });
    if (logout.status !== 204) throw new Error();
  }
}

// The long-history resident's turn starts, one at a time, with her adapter's
// token; then the platform's span rows and failure ring for the interval,
// read with the fixture operator's ops token. Neither token is reported.
async function measureTurns(long, ops) {
  stage = 'turn starts';
  // The server's clock stamps the rows: a margin for skew, and the
  // concurrency group keeps another run's turns out of it.
  const since = Date.now() - 30000;
  const path = '/v1/residents/' + long.resident + '/turn-start';
  const headers = { Authorization: 'Bearer ' + long.token, 'Content-Type': 'application/json' };
  const samples = await startTurns(
    async (i) => {
      const res = await request(path, {
        method: 'POST',
        headers,
        body: JSON.stringify({ session_key: long.session, text: prompt(i) }),
        signal: AbortSignal.any([abort.signal, AbortSignal.timeout(turnBudget.timeoutMs)]),
      });
      return { status: res.status, body: await res.json().catch(() => null) };
    },
    (ms) => delay(ms, undefined, { signal: abort.signal }),
  );
  stage = 'turn telemetry';
  // The span collector writes its rows every five seconds.
  await delay(12000, undefined, { signal: abort.signal });
  const read = async (route) => {
    try {
      const res = await request(route, { headers: { Authorization: 'Bearer ' + ops } });
      return res.ok ? await res.json() : null;
    } catch {
      return null;
    }
  };
  const spans = spanFindings(
    await read('/v1/ops/spans?hours=1&limit=500&name=turn-start'),
    since,
    long.resident,
  );
  const ring = ringFindings((await read('/v1/ops/failures'))?.failures, since);
  report.results.push({ size: 'long', turns: turnsSummary(samples), spans, ring });
  return turnsVerdict({ samples, spans, ring });
}

async function run() {
  if (!['journeys', 'history', 'probe', 'mixed', 'turns', 'gate'].includes(profile))
    throw new Blocked('unknown suite');
  if (profile === 'gate' && !/^[a-f0-9]{40}$/.test(process.env.EXPECTED_SHA ?? ''))
    throw new Blocked('a gate run pins its commit');
  report.profile = profile;
  target = await resolveTarget(github, process.env.EXPECTED_SHA);
  report.sha = target.sha;
  report.deploy = target.deployId;
  stage = 'fixture validation';
  const data = JSON.parse(process.env.STAGING_FIXTURES || 'null');
  checkManifest(target, data);
  stage = 'health';
  if (!(await request('/health')).ok) throw new Blocked('preview unhealthy');
  active = true;
  timer = setTimeout(watch, 30000);
  if (profile === 'journeys') {
    stage = 'browser';
    const dir = mkdtempSync('/tmp/oneiroi-browser-');
    const result = await child(
      process.execPath,
      ['node_modules/@playwright/test/cli.js', 'test', '--output', dir],
      {
        FIXTURES: JSON.stringify(data),
        ...(process.env.PLAYWRIGHT_BROWSERS_PATH
          ? { PLAYWRIGHT_BROWSERS_PATH: process.env.PLAYWRIGHT_BROWSERS_PATH }
          : {}),
      },
    ).finally(() => rmSync(dir, { recursive: true, force: true }));
    report.results = result.stdout
      .trim()
      .split('\n')
      .filter(Boolean)
      .map((line) => JSON.parse(line));
    return result.code === 0 ? journeyVerdict(report.results) : 'FAIL';
  }
  if (profile === 'turns' || profile === 'gate') {
    await checkDeploy();
    const verdict = await measureTurns(data.long, data.ops);
    if (verdict !== 'PASS' || profile === 'turns') return verdict;
    await delay(60000, undefined, { signal: abort.signal });
  }
  for (const size of ['small', 'aged']) {
    await checkDeploy();
    const verdict = await measure(size, data[size]);
    if (verdict !== 'PASS') return verdict;
    if (reads === 'history' || (reads === 'mixed' && size === 'small'))
      await delay(60000, undefined, { signal: abort.signal });
  }
  return 'PASS';
}

rmSync('report.json', { force: true });
try {
  report.verdict = await run();
} catch (e) {
  report.verdict = e instanceof Blocked || !active ? 'BLOCKED' : 'FAIL';
  report.reason = e instanceof Blocked ? e.message : stage;
} finally {
  clearTimeout(timer);
  if (active) await checkDeploy().catch(() => {});
  abort.abort();
  if (invalid) {
    report.measurement = 'INVALID';
    if (report.verdict !== 'FAIL') report.verdict = 'INVALID';
  }
  report.finished = new Date();
  const json = JSON.stringify(report, null, 2);
  writeFileSync('report.json', json);
  console.log(json);
  process.exitCode = report.verdict === 'PASS' ? 0 : 1;
}

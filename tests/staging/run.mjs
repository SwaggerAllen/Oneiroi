import { spawn } from 'node:child_process';
import { mkdtempSync, writeFileSync, rmSync } from 'node:fs';
import { setTimeout as delay } from 'node:timers/promises';
import { Blocked, checkManifest, github, resolveTarget, unchanged } from './target.mjs';
import { matches } from './performance/check.js';
import { mixedVerdict } from './performance/mixed-profile.js';
import { performanceVerdict, journeyVerdict } from './verdict.mjs';

const profile = process.argv[2];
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
    const script = profile === 'mixed' ? 'performance/mixed.js' : 'performance/task.js';
    const result = await child('k6', ['run', '--quiet', '--no-usage-report', script], {
      PROFILE: profile,
      SESSION: cookie,
      ROW: JSON.stringify(expected),
    });
    if (result.code !== 0) throw new Error();
    const stats = JSON.parse(result.stdout);
    report.results.push({ size, firstMs, ...stats });
    return profile === 'mixed' ? mixedVerdict(stats) : performanceVerdict(stats, profile);
  } finally {
    const logout = await request('/v1/session', {
      method: 'DELETE',
      headers: { ...headers, Cookie: cookie },
    });
    if (logout.status !== 204) throw new Error();
  }
}

async function run() {
  if (!['journeys', 'history', 'probe', 'mixed'].includes(profile)) throw new Blocked('unknown suite');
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
  for (const size of ['small', 'aged']) {
    await checkDeploy();
    const verdict = await measure(size, data[size]);
    if (verdict !== 'PASS') return verdict;
    if (profile === 'history' || (profile === 'mixed' && size === 'small'))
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

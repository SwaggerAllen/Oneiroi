// The upgrade rehearsal's verdict (apsu#78): the previous release seeded
// at a tenth of production's long history, the candidate's migrations, then its first
// writes, turn starts and the jobs they queue, on a disposable database.
import { readFileSync, writeFileSync, appendFileSync } from 'node:fs';
import { Blocked, github, releaseHead } from './target.mjs';
import { historySizes, percentile } from './performance/turns.mjs';

export const upgradeBudget = {
  // The seed's divisor. At full size the seed took 80 minutes on 32 local
  // cores, past a hosted runner's job; a tenth keeps every kind of row and
  // a whole-library re-embed still several times the write budget.
  // Turn starts at full size are the preview's turns profile.
  divisor: 10,
  // A service with a disk stops the old instance before the new one
  // starts, so the migration's time is downtime. Provisional.
  migrateMs: 120000,
  // The memory watch's bound (apsu#67), set below the instance's 2 GiB kill.
  memoryMb: 1200,
  // A write the resident waits on, well inside the pool's 15 s bound.
  writeMs: 10000,
  // In the in-memory provider's tokens, about one a word: one 6 KB
  // document's write meters about 640, and the seeded library's 60
  // documents about 38,000, so the budget sits well between.
  writeEmbedTokens: 5000,
  turns: 10,
  turnP95Ms: 5000,
  turnMaxMs: 15000,
  queueMs: 1000,
  writes: ['document_edit', 'document_new', 'journal', 'digest', 'bookmark'],
};

// /usr/bin/time -f '%e %M': elapsed seconds and the peak resident set in KB.
export function parseTime(text) {
  const [seconds, kb] = String(text ?? '')
    .trim()
    .split(/\s+/)
    .slice(-2)
    .map(Number);
  if (!Number.isFinite(seconds) || !Number.isFinite(kb)) return null;
  return { ms: Math.round(seconds * 1000), rss_mb: Math.round(kb / 1024) };
}

// The history the seed is asked for: the counted sizes divided down as
// StagingFixture.History.scaled/1 divides them, bytes left as they are.
export function scaledSizes(divisor, sizes = historySizes) {
  const out = { ...sizes };
  for (const k of Object.keys(out)) if (k !== 'message_bytes') out[k] = Math.max(Math.floor(out[k] / divisor), 1);
  out.sessions = Math.max(out.sessions, 2);
  return out;
}

// The seed lays messages out in whole turns, so its counts of them may
// fall short of the ask by a turn a conversation; the rest are exact.
export function seededAsAsked(counts, divisor, turnMessages = 4) {
  const want = scaledSizes(divisor);
  const slack = { messages: turnMessages * want.sessions, first_session: turnMessages };
  return Object.entries(want).every(([k, n]) => {
    const got = counts?.[k];
    return Number.isInteger(got) && got <= n && n - got < (slack[k] ?? 1);
  });
}

// `phases`: each phase's outcome as the workflow saw it.
export function upgradeVerdict(phases, migrate, after, budget = upgradeBudget) {
  if (phases.before !== 'success') return 'BLOCKED';
  if (phases.migrate !== 'success' || !migrate) return 'FAIL';
  if (migrate.ms > budget.migrateMs || migrate.rss_mb > budget.memoryMb) return 'FAIL';
  if (phases.after !== 'success' || !after) return 'FAIL';
  if (after.divisor !== budget.divisor || !seededAsAsked(after.counts, budget.divisor)) return 'INVALID';
  if (after.seed?.jobs?.left !== 0 || !(after.seed?.embed_tokens > 0)) return 'INVALID';
  const writes = after.writes ?? [];
  if (writes.map((w) => w.name).join() !== budget.writes.join()) return 'INVALID';
  if (writes.some((w) => !w.ok || w.ms > budget.writeMs || w.embed_tokens > budget.writeEmbedTokens))
    return 'FAIL';
  // The turns stop at the first that fails, so a failure comes first.
  const turns = after.turns ?? [];
  if (turns.some((t) => t.status !== 201)) return 'FAIL';
  if (turns.length !== budget.turns) return 'INVALID';
  const ms = turns.map((t) => t.ms);
  if (percentile(ms, 95) > budget.turnP95Ms || Math.max(...ms) >= budget.turnMaxMs) return 'FAIL';
  if (after.jobs?.left !== 0) return 'FAIL';
  if (!(after.memory?.peak_mb <= budget.memoryMb)) return 'FAIL';
  if (!(after.db?.max_queue_ms < budget.queueMs)) return 'FAIL';
  if ((after.ring ?? []).some((r) => r.memory_watch || r.pool)) return 'FAIL';
  return 'PASS';
}

// What the public summary keeps: counts, timings and kinds only.
export function bounded(migrate, after) {
  if (!after) return { migrate };
  const ms = (after.turns ?? []).map((t) => t.ms);
  const errors = (after.ring ?? []).filter((r) => r.level === 'error');
  return {
    migrate,
    divisor: after.divisor,
    counts: after.counts,
    seed: after.seed,
    writes: after.writes,
    turns: { count: ms.length, median: percentile(ms, 50), p95: percentile(ms, 95), max: Math.max(0, ...ms) },
    jobs: after.jobs,
    memory: after.memory,
    db: after.db,
    ring: {
      memory: (after.ring ?? []).filter((r) => r.memory_watch).length,
      pool: (after.ring ?? []).filter((r) => r.pool).length,
      errors: errors.length,
      sites: [...new Set(errors.map((r) => r.error_site ?? r.component ?? '?'))].slice(0, 10),
    },
  };
}

function output(pairs) {
  if (!process.env.GITHUB_OUTPUT) return;
  for (const [k, v] of Object.entries(pairs)) appendFileSync(process.env.GITHUB_OUTPUT, k + '=' + v + '\n');
}

function read(path) {
  try {
    return readFileSync(path, 'utf8');
  } catch {
    return null;
  }
}

if (import.meta.url === 'file://' + process.argv[1]) {
  const [command, ...args] = process.argv.slice(2);
  const env = process.env;
  if (command === 'pin') {
    // The commit a run rehearses is the release PR's head, pinned when given.
    try {
      const { sha } = await releaseHead(github, env.EXPECTED_SHA || undefined);
      output({ sha });
      console.log('upgrade rehearsal pinned to ' + sha);
    } catch (e) {
      const reason = e instanceof Blocked ? e.message : 'release head unreadable';
      writeFileSync('report.json', JSON.stringify({ profile: 'upgrade', verdict: 'BLOCKED', reason }));
      output({ verdict: 'BLOCKED' });
      process.exitCode = 1;
    }
  } else if (command === 'verdict') {
    const [afterPath, timePath] = args;
    const phases = { before: env.BEFORE, migrate: env.MIGRATE, after: env.AFTER };
    const migrate = parseTime(read(timePath));
    let after = null;
    try {
      after = JSON.parse(read(afterPath) ?? 'null');
    } catch {
      after = null;
    }
    const verdict = upgradeVerdict(phases, migrate, after);
    const report = {
      profile: 'upgrade',
      sha: env.SHA,
      base: env.BASE_SHA,
      verdict,
      phases,
      ...bounded(migrate, after),
    };
    const json = JSON.stringify(report, null, 2);
    writeFileSync('report.json', json);
    console.log(json);
    output({ verdict, sha: env.SHA });
    process.exitCode = verdict === 'PASS' ? 0 : 1;
  } else {
    console.error('usage: upgrade.mjs pin | verdict <after.json> <migrate.time>');
    process.exitCode = 2;
  }
}

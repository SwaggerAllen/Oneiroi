// The turn-start profile (apsu#78): the long-history resident's turns
// started one at a time through the route her Claude Code's turn-start
// hook calls, with that adapter's token, then the platform's own record of
// each request read back through the ops routes.

// The long-history resident as seeded (fixtures/history.exs), checked
// against the manifest so a short seed cannot pass for production's.
export const historySizes = {
  messages: 135000,
  message_bytes: 2000,
  sessions: 41,
  first_session: 15000,
  scenes: 1125,
  journal: 750,
  documents: 600,
  bookmarks: 1500,
  nouns: 300,
};

export const turnBudget = {
  warmup: 3,
  count: 40,
  gapMs: 2000,
  // The hook's own limit: past it the witness's turn starts without context.
  timeoutMs: 20000,
  // Provisional: a turn the witness waits on before her prompt is seen.
  p95Ms: 5000,
  // The pool's 15 s bound; a request near it holds a connection near it.
  maxMs: 15000,
  // Sequential load waits for no connection; a second's wait is a full pool.
  queueMs: 1000,
};

// The seed's own syllables, so the words reach what her history holds.
const syllables = 'ka lo mi ren sa tu vel or an is em ul ter nor bri cal den fa gor hal'.split(' ');

export function prompt(i) {
  const words = [];
  let x = i * 7919 + 17;
  for (let n = 0; n < 40; n++) {
    let word = '';
    for (let s = 0; s < 2 + (x % 2); s++) {
      x = (x * 1103515245 + 12345) % 2147483648;
      word += syllables[x % syllables.length];
    }
    words.push(word);
  }
  return words.join(' ');
}

export function wellFormed(status, body) {
  return status === 201 && typeof body?.turn_ref === 'string' && Array.isArray(body.sections);
}

// `start(i)` resolves to {status, body}; a throw (a timeout, a reset) is a failed start.
export async function startTurns(start, sleep, budget = turnBudget) {
  const samples = [];
  for (let i = 0; i < budget.warmup + budget.count; i++) {
    const begun = performance.now();
    let ok = false;
    let status = 0;
    try {
      const answer = await start(i);
      status = answer.status;
      ok = wellFormed(answer.status, answer.body);
    } catch {
      ok = false;
    }
    samples.push({ ok, status, ms: Math.round(performance.now() - begun) });
    if (!ok) break;
    await sleep(budget.gapMs);
  }
  return samples;
}

export function percentile(values, p) {
  if (values.length === 0) return undefined;
  const sorted = [...values].sort((a, b) => a - b);
  return sorted[Math.min(sorted.length - 1, Math.ceil((p / 100) * sorted.length) - 1)];
}

const after = (since) => (row) => typeof row?.at === 'string' && Date.parse(row.at) >= since;

// The span rows of this run's turn starts for this resident.
export function spanFindings(rows, since, resident) {
  if (!Array.isArray(rows)) return null;
  const mine = rows.filter(
    (r) => after(since)(r) && r.subject_id === resident && /turn-start/.test(r.name ?? ''),
  );
  const most = (key) => Math.max(0, ...mine.map((r) => Number(r[key]) || 0));
  return {
    count: mine.length,
    max_ms: most('duration_ms'),
    max_queue_ms: most('queue_ms'),
    max_db_ms: most('db_ms'),
    failed: mine.filter((r) => r.failed).length,
  };
}

const memoryLine = /^memory watch/;
const poolLine = /DBConnection|connection not available|checkout|pool/i;

// The failure ring since the run began: its memory and pool lines fail a
// run; other warnings and errors are counted and named, never quoted.
export function ringFindings(rows, since) {
  if (!Array.isArray(rows)) return null;
  const mine = rows.filter(after(since));
  const text = (r) => [r.error_kind, r.error_site, r.message].filter(Boolean).join(' ');
  return {
    memory: mine.filter((r) => memoryLine.test(r.message ?? '')).length,
    pool: mine.filter((r) => poolLine.test(text(r))).length,
    errors: mine.filter((r) => r.level === 'error').length,
    sites: [...new Set(mine.filter((r) => r.level === 'error').map((r) => r.error_site ?? r.component ?? '?'))].slice(0, 10),
  };
}

export function turnsSummary(samples, budget = turnBudget) {
  const measured = samples.slice(budget.warmup).map((s) => s.ms);
  return {
    count: measured.length,
    median: percentile(measured, 50),
    p95: percentile(measured, 95),
    max: measured.length ? Math.max(...measured) : undefined,
    statuses: [...new Set(samples.map((s) => s.status))],
  };
}

export function turnsVerdict({ samples, spans, ring }, budget = turnBudget) {
  if (samples.some((s) => !s.ok)) return 'FAIL';
  if (samples.length !== budget.warmup + budget.count) return 'INVALID';
  const { p95, max } = turnsSummary(samples, budget);
  if (p95 > budget.p95Ms || max >= budget.maxMs) return 'FAIL';
  if (ring && (ring.memory > 0 || ring.pool > 0)) return 'FAIL';
  if (
    spans &&
    (spans.failed > 0 || spans.max_queue_ms >= budget.queueMs || spans.max_ms >= budget.maxMs)
  )
    return 'FAIL';
  // The collector keeps every unit unless an operator chose a sample.
  if (!spans || !ring || spans.count < samples.length) return 'INVALID';
  return 'PASS';
}

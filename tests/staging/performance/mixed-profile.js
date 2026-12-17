import { matches } from './check.js';

export const stages = {
  low: { rate: 2, duration: 100, start: 0 },
  high: { rate: 4, duration: 100, start: 106 },
};

const task = {
  name: 'task',
  path: (row) => '/v1/household/queue/tasks/' + row.number,
  matches,
  budget: 750,
};

const queue = {
  name: 'queue',
  path: () => '/v1/household/queue',
  matches: (body, row) =>
    body?.paused === true &&
    Array.isArray(body.tasks) &&
    body.tasks.length === 1 &&
    body.tasks[0]?.number === row.number &&
    body.tasks[0]?.title === row.title,
  budget: 500,
};

const backlog = {
  name: 'backlog',
  path: () => '/v1/household/queue/backlog',
  matches: (body, row) =>
    typeof body?.revision === 'string' &&
    Array.isArray(body.entries) &&
    body.entries.length === 1 &&
    body.entries[0]?.kind === 'task' &&
    body.entries[0]?.number === row.number &&
    body.entries[0]?.open === true &&
    Array.isArray(body.finished) &&
    body.finished.length === 0,
  budget: 500,
};

// One iteration makes one request. Each stage is an exact multiple of this cycle.
export const cycle = [task, queue, task, backlog];

export function mixedVerdict(stats) {
  for (const [name, stage] of Object.entries(stages)) {
    const result = stats?.[name];
    if (!result || result.dropped !== 0) return 'INVALID';
    for (const route of new Set(cycle)) {
      const count =
        (stage.rate * stage.duration * cycle.filter((r) => r === route).length) / cycle.length;
      const sample = result[route.name];
      if (sample?.count !== count || !Number.isFinite(sample.max) || !Number.isFinite(sample.median))
        return 'INVALID';
      if (count >= 200 && !Number.isFinite(sample.p95)) return 'INVALID';
    }
  }
  for (const name of Object.keys(stages)) {
    for (const route of new Set(cycle)) {
      const { max, p95, count } = stats[name][route.name];
      if (max >= 5000 || (count >= 200 && p95 > route.budget)) return 'FAIL';
    }
  }
  return 'PASS';
}

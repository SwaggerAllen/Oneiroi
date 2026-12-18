import http from 'k6/http';
import exec from 'k6/execution';
import { sleep } from 'k6';
import { Trend } from 'k6/metrics';
import { matches } from './check.js';

const fixture = JSON.parse(__ENV.ROW);
const history = __ENV.PROFILE === 'history';
const latency = new Trend('task_ms', true);
const expected = history ? 300 : 10;
const url = __ENV.ORIGIN + '/v1/household/queue/tasks/' + fixture.number;

export const options = {
  scenarios: history
    ? {
        warm: {
          executor: 'constant-arrival-rate',
          rate: 1,
          timeUnit: '1s',
          duration: '1m',
          preAllocatedVUs: 6,
        },
        measure: {
          executor: 'constant-arrival-rate',
          rate: 1,
          timeUnit: '1s',
          startTime: '1m6s',
          duration: '5m',
          preAllocatedVUs: 6,
        },
      }
    : { measure: { executor: 'shared-iterations', iterations: expected, vus: 1, maxDuration: '1m' } },
  maxRedirects: 0,
  summaryTrendStats: ['med', 'p(95)', 'max', 'count'],
};

export default function () {
  // k6 can start an extra iteration exactly at the duration boundary.
  const limit = exec.scenario.name === 'warm' ? 60 : expected;
  if (exec.scenario.iterationInTest >= limit) return;
  const res = http.get(url, { headers: { Cookie: __ENV.SESSION }, timeout: '5s' });
  if (res.status !== 200) exec.test.abort('unexpected task status');
  let page;
  try {
    page = res.json();
  } catch {
    exec.test.abort('invalid task JSON');
  }
  if (!matches(page, fixture)) exec.test.abort('wrong task or handoff');
  if (exec.scenario.name === 'measure') latency.add(res.timings.duration);
  if (!history) sleep(1);
}

export function handleSummary(data) {
  const stats = data.metrics.task_ms?.values;
  return {
    stdout: JSON.stringify({
      count: stats?.count ?? 0,
      median: stats?.med,
      max: stats?.max,
      p95: history ? stats?.['p(95)'] : undefined,
      dropped: data.metrics.dropped_iterations?.values.count ?? 0,
    }),
  };
}

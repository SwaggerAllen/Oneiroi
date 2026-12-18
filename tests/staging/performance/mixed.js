import http from 'k6/http';
import exec from 'k6/execution';
import { Trend } from 'k6/metrics';
import { cycle, stages } from './mixed-profile.js';

const fixture = JSON.parse(__ENV.ROW);
const routes = [...new Set(cycle)];
const metrics = Object.fromEntries(
  Object.keys(stages).map((stage) => [
    stage,
    Object.fromEntries(
      routes.map((route) => [route.name, new Trend(stage + '_' + route.name + '_ms', true)]),
    ),
  ]),
);

export const options = {
  scenarios: Object.fromEntries(
    Object.entries(stages).map(([name, stage]) => [
      name,
      {
        executor: 'constant-arrival-rate',
        rate: stage.rate,
        timeUnit: '1s',
        duration: stage.duration + 's',
        startTime: stage.start + 's',
        gracefulStop: '5s',
        preAllocatedVUs: 20,
      },
    ]),
  ),
  maxRedirects: 0,
  summaryTrendStats: ['med', 'p(95)', 'max', 'count'],
  thresholds: Object.fromEntries(
    Object.keys(stages).map((name) => ['dropped_iterations{scenario:' + name + '}', ['count>=0']]),
  ),
};

export default function () {
  const { name, iterationInTest } = exec.scenario;
  const stage = stages[name];
  // k6 can start one last iteration on the duration boundary.
  if (iterationInTest >= stage.rate * stage.duration) return;
  const route = cycle[iterationInTest % cycle.length];
  const res = http.get(__ENV.ORIGIN + route.path(fixture), {
    headers: { Cookie: __ENV.SESSION },
    timeout: '5s',
  });
  if (res.status !== 200) exec.test.abort('unexpected ' + route.name + ' status');
  let body;
  try {
    body = res.json();
  } catch {
    exec.test.abort('invalid ' + route.name + ' JSON');
  }
  if (!route.matches(body, fixture)) exec.test.abort('unexpected ' + route.name + ' response');
  metrics[name][route.name].add(res.timings.duration);
}

export function handleSummary(data) {
  const report = {};
  for (const name of Object.keys(stages)) {
    const result = { dropped: data.metrics['dropped_iterations{scenario:' + name + '}']?.values.count };
    for (const route of routes) {
      const values = data.metrics[name + '_' + route.name + '_ms']?.values;
      result[route.name] = {
        count: values?.count ?? 0,
        median: values?.med,
        max: values?.max,
        p95: values?.count >= 200 ? values['p(95)'] : undefined,
      };
    }
    report[name] = result;
  }
  return { stdout: JSON.stringify(report) };
}

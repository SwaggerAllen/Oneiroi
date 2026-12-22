import { historySizes } from './performance/turns.mjs';

const repo = 'SwaggerAllen/Oneiroi';

export class Blocked extends Error {}

function requireMatch(ok, reason) {
  if (!ok) throw new Blocked(reason);
}

export async function github(path) {
  const response = await fetch('https://api.github.com/repos/' + repo + path, {
    headers: { Authorization: 'Bearer ' + process.env.GH_TOKEN },
    redirect: 'error',
    signal: AbortSignal.timeout(8000),
  });
  requireMatch(response.ok, 'GitHub metadata unavailable');
  return response.json();
}

// No URLs from workflow inputs or the fixture file. Both the PR and the
// deployment status have to independently identify this exact preview.
// The open staging → main release PR and its head, which a gate run pins.
export async function releaseHead(read, expected) {
  const prs = await read('/pulls?state=open&head=SwaggerAllen:staging&base=main');
  const pr = prs[0];
  requireMatch(
    prs.length === 1 &&
      pr.head.repo.full_name === repo &&
      pr.head.ref === 'staging' &&
      pr.base.ref === 'main' &&
      Number.isSafeInteger(pr.number) &&
      pr.number > 0 &&
      pr.title.includes('[render preview]'),
    'release preview required',
  );
  const sha = pr.head.sha;
  requireMatch(/^[a-f0-9]{40}$/.test(sha) && (!expected || expected === sha), 'staging SHA mismatch');
  return { pr, sha };
}

export async function resolveTarget(read, expected) {
  const { pr, sha } = await releaseHead(read, expected);
  const env = 'staging - oneiroi PR #' + pr.number;
  const [deploy] = await read(
    '/deployments?ref=staging&environment=' + encodeURIComponent(env) + '&per_page=1',
  );
  requireMatch(
    deploy?.performed_via_github_app?.slug === 'render' &&
      deploy.sha === sha &&
      deploy.environment === env &&
      deploy.ref === 'staging' &&
      Number.isSafeInteger(deploy.id),
    'no matching Render deploy',
  );
  const [status] = await read('/deployments/' + deploy.id + '/statuses?per_page=1');
  const origin = 'https://oneiroi-pr-' + pr.number + '.onrender.com';
  const ids = /^https:\/\/dashboard\.render\.com\/web\/(srv-[a-z0-9]+)\/deploys\/(dep-[a-z0-9]+)$/.exec(
    status?.target_url,
  );
  requireMatch(
    ids &&
      status.state === 'success' &&
      status.environment_url === origin &&
      status.performed_via_github_app?.slug === 'render',
    'preview unavailable or untrusted',
  );
  return { origin, sha, serviceId: ids[1], deployId: ids[2], deployment: deploy.id };
}

export function checkManifest(target, data) {
  requireMatch(
    data?.serviceId === target.serviceId && data.sha === target.sha,
    'seed a matching isolated preview',
  );
  for (const row of [data.small, data.aged]) {
    requireMatch(
      Number.isSafeInteger(row?.number) &&
        row.number > 0 &&
        ['title', 'activity', 'words', 'email', 'password'].every(
          (k) => typeof row[k] === 'string' && row[k].trim(),
        ),
      'incomplete test data',
    );
  }
  requireMatch(data.small.rows === 1000 && data.aged.rows === 400000, 'wrong history sizes');
  requireMatch(
    ['number', 'email', 'title'].every((k) => data.small[k] !== data.aged[k]),
    'fixtures overlap',
  );
  const long = data.long;
  requireMatch(
    /^[0-9a-f-]{36}$/.test(long?.resident ?? '') &&
      ['session', 'token'].every((k) => typeof long[k] === 'string' && long[k].length >= 16) &&
      typeof data.ops === 'string' &&
      data.ops.length >= 32,
    'incomplete long history',
  );
  requireMatch(
    Object.entries(historySizes).every(([k, n]) => long.counts?.[k] === n),
    'wrong long history sizes',
  );
}

export function unchanged(first, now) {
  return (
    first.sha === now.sha &&
    first.deployId === now.deployId &&
    first.serviceId === now.serviceId &&
    first.deployment === now.deployment &&
    first.origin === now.origin
  );
}
